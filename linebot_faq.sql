-- 群組小編：FAQ 回覆紀錄（防洗版用，只存群組、題目與時間）。可重複執行。
create table if not exists line_bot_replies (
  id bigserial primary key,
  line_group_id text not null,
  faq_key text not null,
  created_at timestamptz not null default now()
);
create index if not exists line_bot_replies_g on line_bot_replies(line_group_id, faq_key, created_at);
alter table line_bot_replies enable row level security;
drop policy if exists line_bot_replies_admin on line_bot_replies;
create policy line_bot_replies_admin on line_bot_replies for select using (is_admin());
delete from line_bot_replies where created_at < now() - interval '7 days';
