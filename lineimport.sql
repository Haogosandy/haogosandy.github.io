-- =====================================================================
-- LINE +1 AI 匯入（第一階段）
--   • AI 只產生草稿；只有管理員按「確認匯入」才會呼叫 confirm_line_import 寫入訂單
--   • 原始聊天紀錄不存：只存每則訊息的雜湊值（防重複）和一句摘要
--   • 記錄每次匯入的成效（訊息數、草稿數、被修改幾筆、花幾秒）
-- 需要先有 schema.sql。可重複執行。
-- =====================================================================

-- 防重複：群組＋發言者＋訊息時間＋內容 的雜湊值
create table if not exists line_msg_hashes (
  hash       text primary key,
  week_id    uuid references weeks(id) on delete cascade,
  group_id   uuid references groups(id) on delete set null,
  order_id   uuid references orders(id) on delete set null,
  summary    text not null default '',          -- 原始訊息摘要（最多 40 字）
  created_at timestamptz not null default now()
);

-- 每次匯入的成效紀錄（作品集數字）
create table if not exists line_imports (
  id            uuid primary key default gen_random_uuid(),
  week_id       uuid references weeks(id) on delete set null,
  group_id      uuid references groups(id) on delete set null,
  admin_email   text not null default '',
  msg_count     int not null default 0,         -- 貼上的訊息則數
  draft_count   int not null default 0,         -- AI 產生的草稿數
  edited_count  int not null default 0,         -- 員工改過的草稿數
  dropped_count int not null default 0,         -- 員工取消勾選的草稿數
  imported      int not null default 0,         -- 實際寫入的筆數
  duplicates    int not null default 0,         -- 因重複而略過
  seconds_spent int not null default 0,         -- 從按「AI 解析」到「確認匯入」
  model         text not null default '',
  created_at    timestamptz not null default now()
);

-- AI 解析的呼叫紀錄（流量限制用：每位管理員每分鐘最多 10 次）
create table if not exists line_parse_log (
  id          bigserial primary key,
  admin_email text not null,
  msg_count   int not null default 0,
  created_at  timestamptz not null default now()
);
create index if not exists line_parse_log_t on line_parse_log(admin_email, created_at desc);

alter table line_msg_hashes enable row level security;
alter table line_imports    enable row level security;
alter table line_parse_log  enable row level security;
drop policy if exists admin_all on line_msg_hashes;
drop policy if exists admin_all on line_imports;
drop policy if exists admin_all on line_parse_log;
create policy admin_all on line_msg_hashes for all to authenticated using (is_admin()) with check (is_admin());
create policy admin_all on line_imports    for all to authenticated using (is_admin()) with check (is_admin());
create policy admin_all on line_parse_log  for all to authenticated using (is_admin()) with check (is_admin());

-- 流量限制：Edge Function 呼叫 AI 之前先呼叫這個
create or replace function line_parse_allow(p_msgs int) returns boolean
language plpgsql volatile security definer set search_path = public as $$
declare v_email text := lower(coalesce(auth.jwt() ->> 'email', '')); n int;
begin
  if not is_admin() then raise exception 'NOT_ADMIN'; end if;
  select count(*) into n from line_parse_log where admin_email = v_email and created_at > now() - interval '1 minute';
  if n >= 10 then return false; end if;
  insert into line_parse_log (admin_email, msg_count) values (v_email, greatest(0, p_msgs));
  delete from line_parse_log where created_at < now() - interval '30 days';
  return true;
end $$;

-- ---------- 確認匯入：把員工確認過的草稿寫進 orders / order_lines ----------
-- p_drafts: [{hash, summary, customer_id, action: add|modify|cancel, items:[{week_item_id, qty}]}]，依訊息時間排序
-- p_stats : {msg_count, draft_count, edited_count, dropped_count, seconds_spent, model}
create or replace function confirm_line_import(p_week uuid, p_group uuid, p_drafts jsonb, p_stats jsonb default '{}')
returns json
language plpgsql volatile security definer set search_path = public as $$
declare d jsonb; it jsonb; v_order uuid; v_cust uuid; v_act text; v_qty int; v_item uuid;
  n_new int := 0; n_mod int := 0; n_cancel int := 0; n_dup int := 0; touched uuid[] := '{}';
begin
  if not is_admin() then raise exception 'NOT_ADMIN'; end if;
  if not exists (select 1 from weeks where id = p_week) then raise exception 'BAD_WEEK'; end if;
  if jsonb_typeof(p_drafts) <> 'array' or jsonb_array_length(p_drafts) > 500 then raise exception 'BAD_DRAFTS'; end if;

  for d in select * from jsonb_array_elements(p_drafts) loop
    -- 同一則訊息已經匯入過 → 略過
    if coalesce(d->>'hash', '') !~ '^[0-9a-f]{64}$' then raise exception 'BAD_HASH'; end if;
    if exists (select 1 from line_msg_hashes where hash = d->>'hash') then n_dup := n_dup + 1; continue; end if;

    v_cust := nullif(d->>'customer_id', '')::uuid;
    v_act  := coalesce(d->>'action', 'add');
    if v_cust is null or not exists (select 1 from customers where id = v_cust) then raise exception 'NO_CUSTOMER'; end if;
    if v_act not in ('add','modify','cancel') then raise exception 'BAD_ACTION'; end if;

    -- 這位客人在這一場的 LINE 訂單（沒有就建一張）
    select id into v_order from orders
     where week_id = p_week and customer_id = v_cust and source = 'line' and status = 'active'
     order by created_at limit 1;

    if v_act = 'cancel' and coalesce(jsonb_array_length(d->'items'), 0) = 0 then
      if v_order is not null then update orders set status = 'cancelled' where id = v_order; n_cancel := n_cancel + 1; end if;
    else
      if v_order is null then
        if v_act = 'cancel' then
          insert into line_msg_hashes (hash, week_id, group_id, summary) values (d->>'hash', p_week, p_group, left(coalesce(d->>'summary',''), 40));
          continue;
        end if;
        insert into orders (week_id, customer_id, group_id, source, confirmed, note)
        values (p_week, v_cust, p_group, 'line', false, 'LINE +1 AI 匯入') returning id into v_order;
        n_new := n_new + 1;
      elsif not (v_order = any(touched)) then
        n_mod := n_mod + 1;
      end if;
      for it in select * from jsonb_array_elements(coalesce(d->'items', '[]')) loop
        v_item := (it->>'week_item_id')::uuid;
        v_qty  := greatest(0, least(99, coalesce((it->>'qty')::int, 0)));
        if not exists (select 1 from week_items where id = v_item and week_id = p_week) then raise exception 'BAD_ITEM'; end if;
        if v_act = 'add' then
          if v_qty > 0 then
            insert into order_lines (order_id, week_item_id, qty) values (v_order, v_item, v_qty)
            on conflict (order_id, week_item_id) do update set qty = least(99, order_lines.qty + excluded.qty);
          end if;
        elsif v_act = 'modify' and v_qty > 0 then
          insert into order_lines (order_id, week_item_id, qty) values (v_order, v_item, v_qty)
          on conflict (order_id, week_item_id) do update set qty = excluded.qty;
        else  -- cancel 某個品項，或改成 0
          delete from order_lines where order_id = v_order and week_item_id = v_item;
        end if;
      end loop;
      -- 品項全部被取消 → 整張單取消
      if not exists (select 1 from order_lines where order_id = v_order) then
        update orders set status = 'cancelled' where id = v_order; n_cancel := n_cancel + 1;
      end if;
      touched := touched || v_order;
    end if;

    insert into line_msg_hashes (hash, week_id, group_id, order_id, summary)
    values (d->>'hash', p_week, p_group, v_order, left(coalesce(d->>'summary',''), 40));
  end loop;

  insert into line_imports (week_id, group_id, admin_email, msg_count, draft_count, edited_count, dropped_count, imported, duplicates, seconds_spent, model)
  values (p_week, p_group, lower(coalesce(auth.jwt() ->> 'email', '')),
          coalesce((p_stats->>'msg_count')::int, 0), coalesce((p_stats->>'draft_count')::int, 0),
          coalesce((p_stats->>'edited_count')::int, 0), coalesce((p_stats->>'dropped_count')::int, 0),
          n_new + n_mod + n_cancel, n_dup, least(86400, coalesce((p_stats->>'seconds_spent')::int, 0)),
          left(coalesce(p_stats->>'model', ''), 60));

  return json_build_object('new_orders', n_new, 'modified', n_mod, 'cancelled', n_cancel, 'duplicates', n_dup);
end $$;

revoke all on function line_parse_allow(int) from public;
revoke all on function confirm_line_import(uuid, uuid, jsonb, jsonb) from public;
grant execute on function line_parse_allow(int) to authenticated;
grant execute on function confirm_line_import(uuid, uuid, jsonb, jsonb) to authenticated;
