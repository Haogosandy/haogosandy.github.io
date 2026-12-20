-- =====================================================================
-- 常備菜（預製品）訂單：主頁和年菜頁都能下單，同一個後台分頁管理
--   • 年菜頁：年菜＋加購常備菜 → kind = 'newyear'
--   • 主頁：只訂常備菜          → kind = 'standing'
--   兩種都存在 ny_orders / ny_order_lines，後台「常備菜訂單」分頁一起看。
--   需要先執行 newyear.sql（已包在 update_1219.sql 裡）。可重複執行。
-- =====================================================================

alter table ny_orders add column if not exists kind text not null default 'newyear';
do $$ begin
  alter table ny_orders add constraint ny_orders_kind_chk check (kind in ('newyear', 'standing'));
exception when duplicate_object then null; end $$;
create index if not exists ny_orders_kind on ny_orders(kind, created_at desc);

alter table ny_settings add column if not exists standing_open boolean not null default true;

-- ---------- 主頁用：常備菜菜單（公開，不含任何帳號資訊） ----------
create or replace function get_standing() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'open', s.standing_open,
    'items', coalesce((select json_agg(json_build_object('id', c.id, 'name', c.name, 'spec', c.spec, 'price', c.price,
        'icon', c.icon, 'description', c.description) order by c.sort, c.name)
      from catalog c where c.active and c.category = 'standing' and c.price > 0 and not c.weigh), '[]'::json))
  from ny_settings s where s.id = 1
$$;

-- ---------- 主頁用：只訂常備菜 ----------
create or replace function place_standing_order(
  p_name text, p_phone text, p_method text, p_items jsonb,
  p_address text default '', p_note text default '', p_line_name text default ''
) returns json
language plpgsql volatile security definer set search_path = public as $$
declare s ny_settings; o ny_orders; v_total int; v_cnt int; v_dup text;
  v_name text := btrim(coalesce(p_name,'')); v_phone text := regexp_replace(coalesce(p_phone,''), '[^0-9+]', '', 'g');
begin
  select * into s from ny_settings where id = 1;
  if not s.standing_open then raise exception 'CLOSED'; end if;
  if char_length(v_name) < 1 or char_length(v_name) > 30 then raise exception 'BAD_NAME'; end if;
  if v_phone !~ '^\+?[0-9]{8,12}$' then raise exception 'BAD_PHONE'; end if;
  if p_method not in ('pickup','delivery') then raise exception 'BAD_METHOD'; end if;
  if p_method = 'delivery' and char_length(btrim(coalesce(p_address,''))) < 6 then raise exception 'BAD_ADDRESS'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 30 then raise exception 'NO_ITEMS'; end if;
  if exists (select 1 from jsonb_array_elements(p_items) e where (e->>'qty') !~ '^[0-9]+$' or (e->>'qty')::int not between 1 and 50) then raise exception 'BAD_QTY'; end if;
  select count(*) into v_cnt from catalog c
   where c.active and c.category = 'standing' and c.price > 0 and not c.weigh
     and c.id::text in (select e->>'id' from jsonb_array_elements(p_items) e);
  if v_cnt <> (select count(distinct e->>'id') from jsonb_array_elements(p_items) e) then raise exception 'BAD_ITEM'; end if;

  -- 重複下單防護：同一支手機 2 分鐘內送出完全相同的品項 → 回傳上一筆
  select o2.code into v_dup from ny_orders o2
   where o2.phone = v_phone and o2.created_at > now() - interval '2 minutes' and o2.status <> 'cancelled'
     and (select string_agg(coalesce(l.product_id, l.catalog_id)::text || 'x' || l.qty, ',' order by coalesce(l.product_id, l.catalog_id)::text)
            from ny_order_lines l where l.order_id = o2.id)
       = (select string_agg(id || 'x' || q, ',' order by id)
            from (select e->>'id' as id, sum((e->>'qty')::int) as q from jsonb_array_elements(p_items) e group by 1) z)
   order by o2.created_at desc limit 1;
  if v_dup is not null then return get_ny_order(v_dup); end if;

  insert into ny_orders (name, phone, line_name, method, address, note, kind)
  values (v_name, v_phone, left(btrim(coalesce(p_line_name,'')), 40), p_method,
          case when p_method = 'delivery' then left(btrim(p_address), 150) else '' end,
          left(btrim(coalesce(p_note,'')), 300), 'standing')
  returning * into o;

  insert into ny_order_lines (order_id, product_id, catalog_id, name, weight, price, qty)
  select o.id, null, c.id, c.name, c.spec, c.price, x.qty
  from (select (e->>'id')::uuid as id, sum((e->>'qty')::int)::int as qty from jsonb_array_elements(p_items) e group by 1) x
  join catalog c on c.id = x.id and c.category = 'standing';

  select coalesce(sum(price * qty), 0) into v_total from ny_order_lines where order_id = o.id;
  update ny_orders set total = v_total where id = o.id;
  return get_ny_order(o.code);
end $$;

-- 查詢訂單：多回傳 kind，主頁和年菜頁都能用同一個編號查
create or replace function get_ny_order(p_code text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('code', o.code, 'kind', o.kind, 'name', o.name, 'method', o.method, 'status', o.status,
    'want_date', o.want_date, 'total', o.total, 'created_at', o.created_at, 'paid_last5', o.paid_last5,
    'pay', (select case when st.pay_enabled and st.pay_account <> '' then json_build_object('bank', st.pay_bank,
        'account', st.pay_account, 'holder', st.pay_holder, 'note', st.pay_note) end from ny_settings st where st.id = 1),
    'lines', coalesce((select json_agg(json_build_object('name', l.name, 'weight', l.weight, 'price', l.price, 'qty', l.qty) order by l.name)
      from ny_order_lines l where l.order_id = o.id), '[]'::json))
  from ny_orders o where o.code = upper(btrim(coalesce(p_code,'')))
$$;

revoke all on function get_standing() from public;
revoke all on function place_standing_order(text,text,text,jsonb,text,text,text) from public;
grant execute on function get_standing() to anon, authenticated;
grant execute on function get_ny_order(text) to anon, authenticated;
grant execute on function place_standing_order(text,text,text,jsonb,text,text,text) to anon, authenticated;

-- ---------- 自動對帳：記錄是哪一筆存摺入帳對上這張訂單 ----------
alter table ny_orders add column if not exists paid_at timestamptz;
alter table ny_orders add column if not exists pay_ref text not null default '';
