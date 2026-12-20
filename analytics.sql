-- 豪哥鮮遞 數據蒐集（2026-12-19）：匿名行為事件、來源追蹤、轉換漏斗、重複下單防護。
-- 只記錄匿名事件（隨機 session 編號、點了哪個品項、從哪個渠道來），不記錄姓名、電話、地址。
-- 可以重複執行。

create table if not exists ny_events (
  id         bigint generated always as identity primary key,
  session_id text not null,
  event      text not null check (event in ('page_view','category_select','view_item','add_to_cart','begin_checkout','purchase')),
  item       text not null default '',
  qty        int  not null default 0,
  source     text not null default '',
  created_at timestamptz not null default now()
);
alter table ny_events add column if not exists page text not null default '';
alter table ny_events drop constraint if exists ny_events_event_check;
alter table ny_events add constraint ny_events_event_check
  check (event in ('page_view','category_select','view_item','add_to_cart','begin_checkout','purchase','click','admin_login'));
create index if not exists ny_events_time on ny_events(created_at);
create index if not exists ny_events_session on ny_events(session_id);
alter table ny_events enable row level security;
drop policy if exists admin_all on ny_events;
create policy admin_all on ny_events for all to authenticated using (is_admin()) with check (is_admin());
grant select, insert, update, delete on ny_events to authenticated;

-- 網站寫入事件：只能新增、欄位有長度限制、每個 session 一天最多 400 筆
drop function if exists ny_track(text, text, text, int, text);
create or replace function ny_track(p_session text, p_event text, p_item text default '', p_qty int default 0,
                                    p_source text default '', p_page text default '')
returns void language plpgsql volatile security definer set search_path = public as $$
begin
  if p_session !~ '^[a-z0-9]{8,32}$' then return; end if;
  if p_event not in ('page_view','category_select','view_item','add_to_cart','begin_checkout','purchase','click','admin_login') then return; end if;
  if (select count(*) from ny_events where session_id = p_session and created_at > now() - interval '24 hours') >= 400 then return; end if;
  insert into ny_events (session_id, event, item, qty, source, page)
  values (p_session, p_event, left(coalesce(p_item, ''), 40), greatest(0, least(coalesce(p_qty, 0), 50)),
          lower(left(regexp_replace(coalesce(p_source, ''), '[^A-Za-z0-9_-]', '', 'g'), 30)),
          lower(left(regexp_replace(coalesce(p_page, ''), '[^A-Za-z0-9_-]', '', 'g'), 20)));
end $$;
revoke all on function ny_track(text, text, text, int, text, text) from public;
grant execute on function ny_track(text, text, text, int, text, text) to anon, authenticated;

-- 轉換漏斗報表（只有管理員能看）
create or replace function ny_funnel(p_from date default null) returns json
language plpgsql stable security definer set search_path = public as $$
declare r json; v_from timestamptz := coalesce(p_from, '2026-12-01')::timestamptz;
begin
  if not is_admin() and session_user not in ('postgres', 'supabase_admin') then raise exception 'NOT_ADMIN'; end if;
  with e as (select * from ny_events where created_at >= v_from),
  buy as (
    select e.session_id, e.source, o.id as order_id, o.total, o.status
    from e join ny_orders o on o.code = e.item where e.event = 'purchase' and o.status <> 'cancelled'
  ),
  steps as (
    select ev, (select count(distinct session_id) from e where e.event = ev) as sessions
    from unnest(array['page_view','view_item','add_to_cart','begin_checkout','purchase']) with ordinality as t(ev, ord)
    order by ord
  )
  select json_build_object(
    'from', v_from,
    'steps', (select json_agg(json_build_object('event', ev, 'sessions', sessions)) from steps),
    'fulfilled', (select count(*) from buy where status = 'shipped'),
    'sources', coalesce((select json_agg(x order by x.sessions desc) from (
        select coalesce(nullif(s.source, ''), '（直接進站）') as source,
               count(distinct s.session_id) as sessions,
               count(distinct b.order_id) as orders,
               coalesce(sum(b.total), 0) as revenue
        from (select distinct session_id, first_value(source) over (partition by session_id order by created_at) as source from e) s
        left join buy b on b.session_id = s.session_id
        group by 1) x), '[]'::json),
    'categories', coalesce((select json_agg(x order by x.n desc) from (
        select item as category, count(distinct session_id) as n from e where event = 'category_select' group by 1) x), '[]'::json),
    'items', coalesce((select json_agg(x order by x.ordered desc, x.carts desc) from (
        select i.item,
               count(distinct i.session_id) filter (where i.event = 'view_item') as views,
               count(distinct i.session_id) filter (where i.event = 'add_to_cart') as carts,
               coalesce((select sum(l.qty) from ny_order_lines l join ny_orders o on o.id = l.order_id
                          where o.status <> 'cancelled' and o.created_at >= v_from and l.name = i.item), 0) as ordered
        from e i where i.event in ('view_item','add_to_cart') and i.item <> '' group by i.item) x), '[]'::json),
    'traffic', json_build_object(
        'visits', (select count(*) from e where event = 'page_view'),
        'visitors', (select count(distinct session_id) from e where event = 'page_view'),
        'admin_logins', (select count(*) from e where event = 'admin_login'),
        'by_page', coalesce((select json_agg(x order by x.views desc) from (
            select coalesce(nullif(page, ''), 'newyear') as page, count(*) as views, count(distinct session_id) as visitors
            from e where event = 'page_view' group by 1) x), '[]'::json),
        'daily', coalesce((select json_agg(x order by x.day) from (
            select to_char(created_at at time zone 'Asia/Taipei', 'MM-DD') as day,
                   count(*) filter (where coalesce(nullif(page, ''), 'newyear') = 'home') as home,
                   count(*) filter (where coalesce(nullif(page, ''), 'newyear') = 'newyear') as newyear
            from e where event = 'page_view' and created_at > now() - interval '14 days' group by 1) x), '[]'::json),
        'clicks', coalesce((select json_agg(x order by x.n desc) from (
            select coalesce(nullif(page, ''), 'newyear') as page, item, count(*) as n, count(distinct session_id) as people
            from e where event = 'click' and item <> '' group by 1, 2 order by 3 desc limit 20) x), '[]'::json)),
    'orders', (select count(*) from ny_orders where status <> 'cancelled' and created_at >= v_from),
    'avg_order', (select coalesce(round(avg(total)), 0) from ny_orders where status <> 'cancelled' and created_at >= v_from),
    'addon_rate', (select case when count(*) = 0 then 0 else round(100.0 * count(*) filter (where exists (
        select 1 from ny_order_lines l where l.order_id = o.id and l.catalog_id is not null)) / count(*)) end
        from ny_orders o where o.status <> 'cancelled' and o.created_at >= v_from)
  ) into r;
  return r;
end $$;
revoke all on function ny_funnel(date) from public, anon;
grant execute on function ny_funnel(date) to authenticated;
