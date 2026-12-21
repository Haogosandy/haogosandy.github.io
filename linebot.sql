-- =====================================================================
-- LINE +1 第二階段：LINE 官方帳號機器人自動收訊息
--   • 機器人在群組裡「只聽不說」，把文字訊息存進收件匣 line_inbox
--   • 後台「LINE +1 匯入」按「載入機器人收到的訊息」→ 解析成草稿 → 員工確認
--   • 隱私：匯入後原文立刻清空；沒匯入的訊息 21 天自動刪除
-- 需要先執行 lineimport.sql。可重複執行。
-- =====================================================================

-- 機器人加入過的 LINE 群組（後台把它對應到我們的 groups）
create table if not exists line_bot_groups (
  line_group_id text primary key,
  name          text not null default '',
  joined_at     timestamptz not null default now(),
  left_at       timestamptz
);
alter table groups add column if not exists line_group_id text unique;

-- 收件匣
create table if not exists line_inbox (
  id                bigserial primary key,
  line_group_id     text not null,
  user_id           text not null default '',
  display_name      text not null default '',
  message_id        text unique,
  quoted_message_id text,
  text              text not null default '',
  sent_at           timestamptz not null,
  processed_at      timestamptz,
  created_at        timestamptz not null default now()
);
create index if not exists line_inbox_g on line_inbox(line_group_id, processed_at, sent_at);

alter table line_bot_groups enable row level security;
alter table line_inbox      enable row level security;
drop policy if exists admin_all on line_bot_groups;
drop policy if exists admin_all on line_inbox;
create policy admin_all on line_bot_groups for all to authenticated using (is_admin()) with check (is_admin());
create policy admin_all on line_inbox      for all to authenticated using (is_admin()) with check (is_admin());
-- webhook 用 service role 寫入，不經過這些規則；一般訪客完全碰不到

-- 匯入完成：標記已處理並清空原文（只留發言者與時間，方便對帳）
create or replace function line_inbox_done(p_ids bigint[]) returns int
language plpgsql volatile security definer set search_path = public as $$
declare n int;
begin
  if not is_admin() then raise exception 'NOT_ADMIN'; end if;
  update line_inbox set processed_at = now(), text = '' where id = any(p_ids) and processed_at is null;
  get diagnostics n = row_count;
  return n;
end $$;

-- 清理：已處理 3 天後刪除；沒處理的 21 天後刪除（webhook 每次收到訊息時順便執行）
create or replace function line_inbox_purge() returns void
language sql volatile security definer set search_path = public as $$
  delete from line_inbox where (processed_at is not null and processed_at < now() - interval '3 days')
                            or created_at < now() - interval '21 days';
$$;

revoke all on function line_inbox_done(bigint[]) from public;
revoke all on function line_inbox_purge() from public;
grant execute on function line_inbox_done(bigint[]) to authenticated;
revoke all on function line_inbox_done(bigint[]) from anon;
revoke all on function line_inbox_purge() from anon, authenticated;
do $$ begin grant execute on function line_inbox_purge() to service_role; exception when undefined_object then null; end $$;
