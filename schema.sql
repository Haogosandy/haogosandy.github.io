-- =========================================================
-- 豪哥鮮遞 資料庫結構（Supabase / PostgreSQL）
-- 使用方式：Supabase 後台 → SQL Editor → 貼上整份 → Run
-- 可以重複執行（會略過已經存在的東西）
-- =========================================================

create extension if not exists pgcrypto;

-- ---------- 管理員名單：只有列在這裡的 email 能進後台 ----------
create table if not exists admins (
  email text primary key
);

-- ---------- 店家設定（只有一列） ----------
create table if not exists settings (
  id int primary key default 1 check (id = 1),
  shop_name   text not null default '豪哥鮮遞',
  tagline     text not null default '澎湖直送・每週四取貨',
  pickup_text text not null default '每週四 16:00–21:00 現場取貨',
  close_text  text not null default '每週二 16:00 截單',
  address     text not null default '',
  line_url    text not null default '',
  ig_url      text not null default '',
  survey_url  text not null default '',
  notice      text not null default '',
  updated_at  timestamptz not null default now()
);
alter table settings add column if not exists fb_url  text not null default '';
alter table settings add column if not exists map_url text not null default '';
insert into settings (id, ig_url, fb_url) values (1, 'https://www.instagram.com/haogo_sandy/', 'https://www.facebook.com/p/%E8%B1%AA%E5%93%A5%E9%AE%AE%E9%81%9E%E7%AB%B9%E5%8C%97%E5%BA%97-100064250973351/') on conflict do nothing;

-- ---------- 菜單庫：常備菜單 + 常見漁獲範本 ----------
create table if not exists catalog (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  spec        text not null default '',
  price       int  not null default 0 check (price >= 0),
  weigh       boolean not null default false,          -- 秤重計價
  category    text not null default 'catch' check (category in ('catch','standing')),
  icon        text not null default 'fish',
  description text not null default '',
  active      boolean not null default true,
  sort        int  not null default 0,
  created_at  timestamptz not null default now()
);

-- ---------- 場次（每週四一場） ----------
create table if not exists weeks (
  id          uuid primary key default gen_random_uuid(),
  pickup_date date not null unique,
  close_at    timestamptz not null,                    -- 截單時間
  is_open     boolean not null default true,           -- 是否開放網站下單
  note        text not null default '',
  created_at  timestamptz not null default now()
);

-- ---------- 每場的品項（漁獲每週不同；常備菜單自動帶入） ----------
create table if not exists week_items (
  id          uuid primary key default gen_random_uuid(),
  week_id     uuid not null references weeks(id) on delete cascade,
  catalog_id  uuid references catalog(id) on delete set null,
  name        text not null,
  spec        text not null default '',
  price       int  not null default 0 check (price >= 0),
  weigh       boolean not null default false,
  category    text not null default 'catch' check (category in ('catch','standing')),
  icon        text not null default 'fish',
  description text not null default '',
  stock       int check (stock is null or stock >= 0), -- 空白 = 不限量
  visible     boolean not null default true,           -- 是否顯示在網站
  sort        int  not null default 0
);
create index if not exists week_items_week on week_items(week_id);

-- ---------- 客戶 ----------
create table if not exists customers (
  id             uuid primary key default gen_random_uuid(),
  name           text not null,
  line_name      text not null default '',
  phone_tail     text not null default '',              -- 手機末三碼，用來分辨同名客人
  district       text not null default '',              -- 住哪一區（論文：位置）
  other_channels text not null default '',              -- 平常還在哪裡買魚（論文：競爭者）
  source         text not null default 'line',          -- 第一次從哪裡來
  consent        boolean not null default false,        -- 同意店家保存資料
  note           text not null default '',
  created_at     timestamptz not null default now()
);
create index if not exists customers_name on customers(lower(name));

-- ---------- 訂單 ----------
create or replace function new_order_code() returns text
language sql volatile set search_path = public, extensions as $$
  select string_agg(substr('23456789ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + (get_byte(b, i) % 32), 1), '')
  from (select gen_random_bytes(8) as b) r, generate_series(0, 7) as i
$$;

create table if not exists orders (
  id          uuid primary key default gen_random_uuid(),
  week_id     uuid not null references weeks(id) on delete cascade,
  customer_id uuid not null references customers(id) on delete restrict,
  source      text not null default 'line' check (source in ('line','web','walkin')),
  code        text not null unique default new_order_code(),
  note        text not null default '',
  status      text not null default 'active' check (status in ('active','cancelled')),
  confirmed   boolean not null default false,
  paid        boolean not null default false,
  pay_method  text not null default '',
  picked      boolean not null default false,
  picked_at   timestamptz,
  created_at  timestamptz not null default now()
);
create index if not exists orders_week on orders(week_id);
create index if not exists orders_customer on orders(customer_id);

create table if not exists order_lines (
  id           uuid primary key default gen_random_uuid(),
  order_id     uuid not null references orders(id) on delete cascade,
  week_item_id uuid not null references week_items(id) on delete cascade,
  qty          int  not null check (qty > 0),
  amount       int  check (amount is null or amount >= 0),   -- 秤重品項：取貨時填實際金額
  unique (order_id, week_item_id)
);
create index if not exists order_lines_item on order_lines(week_item_id);


-- ---------- 群組（LINE 群組／取貨區域，ERP 用顏色區分） ----------
create table if not exists groups (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  color       text not null default '#13294b',
  region      text not null default '',
  members     int  not null default 0,
  invite_code text unique default substr(new_order_code(), 1, 6),   -- 之後網站邀請碼使用
  pickup_text text not null default '',
  note        text not null default '',
  active      boolean not null default true,
  sort        int  not null default 0,
  created_at  timestamptz not null default now()
);
alter table orders    add column if not exists group_id uuid references groups(id) on delete set null;
alter table customers add column if not exists group_id uuid references groups(id) on delete set null;
create index if not exists orders_group on orders(group_id);

insert into groups (name, color, region, members, sort)
select * from (values
  ('竹北＋桃園團', '#2a6fdb', '竹北・桃園', 172, 1),
  ('本舖',         '#13294b', '',          330, 2),
  ('歡迎加入豪哥鮮遞（現場 QR）', '#2f9e8f', '現場掃碼', 126, 3),
  ('大河戀澎湖海鮮團購', '#7b5cd6', '社群', 21, 4),
  ('台南團',       '#e0533d', '台南', 127, 5),
  ('台北團',       '#c9961a', '台北', 45, 6),
  ('竹科團',       '#3a9d4a', '竹科', 50, 7)
) v(name, color, region, members, sort)
where not exists (select 1 from groups);

-- =========================================================
-- 權限：只有管理員能直接讀寫資料表；客人只能透過下面的函式
-- =========================================================
create or replace function is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from admins
    where lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  )
$$;

do $$
declare t text;
begin
  foreach t in array array['admins','settings','catalog','weeks','week_items','customers','orders','order_lines','groups'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists admin_all on %I', t);
    execute format('create policy admin_all on %I for all to authenticated using (is_admin()) with check (is_admin())', t);
  end loop;
end $$;

-- 已售出數量（不含取消的訂單）
create or replace function sold_qty(p_item uuid) returns int
language sql stable security definer set search_path = public as $$
  select coalesce(sum(l.qty), 0)::int
  from order_lines l join orders o on o.id = l.order_id
  where l.week_item_id = p_item and o.status = 'active'
$$;

-- =========================================================
-- 客人用：讀取網站資料（店家設定、目前場次、品項與剩餘數量）
-- =========================================================
create or replace function get_shop() returns json
language plpgsql stable security definer set search_path = public as $$
declare w weeks; o weeks; today date := (now() at time zone 'Asia/Taipei')::date;
begin
  -- 線上預訂軌：最近一場「還沒截單」的場次
  select * into w from weeks
   where is_open and now() < close_at and pickup_date >= today
   order by pickup_date asc limit 1;
  -- 現場軌：已經截單、但還沒到（或就是今天）取貨日的場次，顯示剩下可以到店選購的品項
  select * into o from weeks
   where pickup_date >= today and (not is_open or now() >= close_at)
     and (w.id is null or (id <> w.id and pickup_date <= w.pickup_date))
   order by pickup_date asc limit 1;

  return json_build_object(
    'settings', (select json_build_object(
        'shop_name', shop_name, 'tagline', tagline, 'pickup_text', pickup_text,
        'close_text', close_text, 'address', address, 'line_url', line_url,
        'ig_url', ig_url, 'fb_url', fb_url, 'map_url', map_url, 'survey_url', survey_url, 'notice', notice)
      from settings where id = 1),
    'week', case when w.id is null then null else json_build_object(
        'id', w.id, 'pickup_date', w.pickup_date, 'close_at', w.close_at,
        'accepting', true, 'note', w.note) end,
    'items', coalesce((select json_agg(json_build_object(
        'id', i.id, 'name', i.name, 'spec', i.spec, 'price', i.price, 'weigh', i.weigh,
        'category', i.category, 'icon', i.icon, 'description', i.description,
        'remaining', case when i.stock is null then null else greatest(i.stock - sold_qty(i.id), 0) end)
        order by i.category, i.sort, i.name)
      from week_items i where i.week_id = w.id and i.visible), '[]'::json),
    'onsite', case when o.id is null then null else json_build_object(
        'id', o.id, 'pickup_date', o.pickup_date, 'note', o.note,
        'items', coalesce((select json_agg(json_build_object(
            'id', i.id, 'name', i.name, 'spec', i.spec, 'price', i.price, 'weigh', i.weigh,
            'category', i.category, 'icon', i.icon, 'description', i.description,
            'remaining', case when i.stock is null then null else greatest(i.stock - sold_qty(i.id), 0) end)
            order by i.category, i.sort, i.name)
          from week_items i where i.week_id = o.id and i.visible
            and (i.stock is null or i.stock > sold_qty(i.id))), '[]'::json)) end,
    'standing', coalesce((select json_agg(json_build_object(
        'name', c.name, 'spec', c.spec, 'price', c.price, 'weigh', c.weigh,
        'icon', c.icon, 'description', c.description) order by c.sort, c.name)
      from catalog c where c.active and c.category = 'standing'), '[]'::json)
  );
end $$;

-- =========================================================
-- 客人用：送出訂單（會檢查截單時間與庫存，避免超賣）
-- p_items 格式：[{"id": "<week_item id>", "qty": 2}, ...]
-- 同一位客人同一場在網站重複下單，會合併到同一張訂單
-- =========================================================
create or replace function place_order(
  p_week uuid, p_name text, p_phone_tail text, p_line_name text,
  p_items jsonb, p_note text default '', p_district text default '',
  p_other_channels text default '', p_consent boolean default false
) returns json
language plpgsql volatile security definer set search_path = public as $$
declare
  w weeks; c_id uuid; o orders; it record; v_sold int;
  v_name text := btrim(coalesce(p_name, ''));
  v_tail text := btrim(coalesce(p_phone_tail, ''));
begin
  if char_length(v_name) < 1 or char_length(v_name) > 30 then raise exception 'BAD_NAME'; end if;
  if v_tail !~ '^[0-9]{3}$' then raise exception 'BAD_PHONE'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 40 then
    raise exception 'NO_ITEMS';
  end if;

  select * into w from weeks where id = p_week;
  if w.id is null or not w.is_open or now() >= w.close_at then raise exception 'CLOSED'; end if;

  -- 每個品項都必須屬於這一場、而且有顯示在網站
  if (select count(distinct (e->>'id')) from jsonb_array_elements(p_items) e)
     <> (select count(*) from week_items i
          where i.week_id = p_week and i.visible
            and i.id::text in (select e->>'id' from jsonb_array_elements(p_items) e)) then
    raise exception 'BAD_ITEM';
  end if;

  -- 依 id 順序鎖住品項，同時有人下單也不會超賣
  for it in
    select i.*, x.qty as want
    from week_items i
    join (select (e->>'id')::uuid as id, sum((e->>'qty')::int) as qty
            from jsonb_array_elements(p_items) e group by 1) x on x.id = i.id
    order by i.id
    for update of i
  loop
    if it.want is null or it.want < 1 or it.want > 50 then raise exception 'BAD_QTY'; end if;
    if it.stock is not null then
      v_sold := sold_qty(it.id);
      if v_sold + it.want > it.stock then
        raise exception 'SOLD_OUT:%:%', it.name, greatest(it.stock - v_sold, 0);
      end if;
    end if;
  end loop;

  -- 找到或建立客戶（同名＋同手機末三碼 = 同一人）
  select id into c_id from customers
   where lower(btrim(name)) = lower(v_name) and phone_tail = v_tail
   order by created_at limit 1;
  if c_id is null then
    insert into customers (name, phone_tail, line_name, district, other_channels, source, consent)
    values (v_name, v_tail, left(btrim(coalesce(p_line_name,'')), 40),
            case when p_consent then left(btrim(coalesce(p_district,'')), 40) else '' end,
            case when p_consent then left(btrim(coalesce(p_other_channels,'')), 120) else '' end,
            'web', coalesce(p_consent, false))
    returning id into c_id;
  else
    update customers set
      line_name = case when btrim(coalesce(p_line_name,'')) <> '' then left(btrim(p_line_name), 40) else line_name end,
      district = case when p_consent and btrim(coalesce(p_district,'')) <> '' then left(btrim(p_district), 40) else district end,
      other_channels = case when p_consent and btrim(coalesce(p_other_channels,'')) <> '' then left(btrim(p_other_channels), 120) else other_channels end,
      consent = consent or coalesce(p_consent, false)
    where id = c_id;
  end if;

  -- 同一場已有網站訂單 → 合併
  select * into o from orders
   where week_id = p_week and customer_id = c_id and source = 'web' and status = 'active'
   order by created_at limit 1;
  if o.id is null then
    insert into orders (week_id, customer_id, source, note)
    values (p_week, c_id, 'web', left(btrim(coalesce(p_note,'')), 200))
    returning * into o;
  elsif btrim(coalesce(p_note,'')) <> '' then
    update orders set note = left(btrim(note || ' ' || p_note), 200) where id = o.id;
  end if;

  insert into order_lines (order_id, week_item_id, qty)
  select o.id, (e->>'id')::uuid, sum((e->>'qty')::int)
  from jsonb_array_elements(p_items) e group by 2
  on conflict (order_id, week_item_id) do update set qty = order_lines.qty + excluded.qty;

  return get_order(o.code);
end $$;

-- =========================================================
-- 客人用：用訂單編號查詢自己的訂單
-- =========================================================
create or replace function get_order(p_code text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'code', o.code, 'name', c.name, 'pickup_date', w.pickup_date,
    'note', o.note, 'status', o.status, 'paid', o.paid, 'picked', o.picked,
    'lines', coalesce((select json_agg(json_build_object(
        'name', i.name, 'spec', i.spec, 'qty', l.qty, 'price', i.price,
        'weigh', i.weigh, 'amount', l.amount) order by i.category, i.sort, i.name)
      from order_lines l join week_items i on i.id = l.week_item_id
      where l.order_id = o.id), '[]'::json))
  from orders o join customers c on c.id = o.customer_id join weeks w on w.id = o.week_id
  where o.code = upper(btrim(coalesce(p_code, '')))
$$;

-- =========================================================
-- 管理員用：建立新場次（自動帶入常備菜單，可選擇沿用某一場的漁獲）
-- =========================================================
create or replace function create_week(p_date date, p_copy_from uuid default null) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid;
begin
  if not is_admin() then raise exception 'NOT_ADMIN'; end if;
  insert into weeks (pickup_date, close_at)
  values (p_date, ((p_date - 2)::timestamp + time '16:00') at time zone 'Asia/Taipei')
  returning id into v_id;

  insert into week_items (week_id, catalog_id, name, spec, price, weigh, category, icon, description, sort)
  select v_id, id, name, spec, price, weigh, 'standing', icon, description, sort
  from catalog where active and category = 'standing';

  if p_copy_from is not null then
    insert into week_items (week_id, catalog_id, name, spec, price, weigh, category, icon, description, stock, sort)
    select v_id, catalog_id, name, spec, price, weigh, category, icon, description, stock, sort
    from week_items where week_id = p_copy_from and category = 'catch';
  end if;
  return v_id;
end $$;

-- =========================================================
-- 管理員用：合併兩張訂單（週二結算時，同一人在 LINE 和網站各下一次）
-- =========================================================
create or replace function merge_orders(p_keep uuid, p_drop uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
declare k orders; d orders;
begin
  if not is_admin() then raise exception 'NOT_ADMIN'; end if;
  select * into k from orders where id = p_keep for update;
  select * into d from orders where id = p_drop for update;
  if k.id is null or d.id is null or k.id = d.id or k.week_id <> d.week_id then raise exception 'BAD_MERGE'; end if;

  insert into order_lines (order_id, week_item_id, qty, amount)
  select p_keep, week_item_id, qty, amount from order_lines where order_id = p_drop
  on conflict (order_id, week_item_id) do update
    set qty = order_lines.qty + excluded.qty,
        amount = case when order_lines.amount is null and excluded.amount is null then null
                      else coalesce(order_lines.amount,0) + coalesce(excluded.amount,0) end;

  update orders set
    note = btrim(k.note || case when d.note <> '' then ' ' || d.note else '' end),
    paid = k.paid or d.paid, confirmed = k.confirmed or d.confirmed
  where id = p_keep;
  delete from orders where id = p_drop;
end $$;

-- 管理員用：合併兩位重複的客戶資料
create or replace function merge_customers(p_keep uuid, p_drop uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
declare d customers;
begin
  if not is_admin() then raise exception 'NOT_ADMIN'; end if;
  if p_keep = p_drop then raise exception 'BAD_MERGE'; end if;
  select * into d from customers where id = p_drop;
  if d.id is null then raise exception 'BAD_MERGE'; end if;
  update orders set customer_id = p_keep where customer_id = p_drop;
  update customers k set
    line_name = case when k.line_name = '' then d.line_name else k.line_name end,
    phone_tail = case when k.phone_tail = '' then d.phone_tail else k.phone_tail end,
    district = case when k.district = '' then d.district else k.district end,
    other_channels = case when k.other_channels = '' then d.other_channels else k.other_channels end,
    consent = k.consent or d.consent,
    note = btrim(k.note || case when d.note <> '' then ' ' || d.note else '' end)
  where k.id = p_keep;
  delete from customers where id = p_drop;
end $$;

-- ---------- 資料表權限（新的 Supabase 專案不會自動開放，要明確給登入者；真正擋人的是上面的 RLS） ----------
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;

-- ---------- 函式權限 ----------
revoke all on function place_order(uuid,text,text,text,jsonb,text,text,text,boolean) from public;
revoke all on function create_week(date,uuid) from public;
revoke all on function merge_orders(uuid,uuid) from public;
revoke all on function merge_customers(uuid,uuid) from public;
revoke all on function sold_qty(uuid) from public;
grant execute on function get_shop() to anon, authenticated;
grant execute on function get_order(text) to anon, authenticated;
grant execute on function place_order(uuid,text,text,text,jsonb,text,text,text,boolean) to anon, authenticated;
grant execute on function is_admin() to authenticated;
grant execute on function sold_qty(uuid) to authenticated;
grant execute on function create_week(date,uuid) to authenticated;
grant execute on function merge_orders(uuid,uuid) to authenticated;
grant execute on function merge_customers(uuid,uuid) to authenticated;


-- =========================================================
-- 統計檢視（只有管理員讀得到：security_invoker 讓資料表權限照樣生效）
-- =========================================================
create or replace view customer_stats with (security_invoker = true) as
select c.id as customer_id,
  count(distinct o.id) filter (where o.status = 'active') as orders,
  count(distinct o.id) filter (where o.status = 'active' and o.source = 'web') as web_orders,
  min(w.pickup_date) filter (where o.status = 'active') as first_date,
  max(w.pickup_date) filter (where o.status = 'active') as last_date,
  coalesce(sum(case when i.weigh or i.price = 0 then coalesce(l.amount, 0) else l.qty * i.price end)
           filter (where o.status = 'active'), 0)::int as spend
from customers c
left join orders o on o.customer_id = c.id
left join weeks w on w.id = o.week_id
left join order_lines l on l.order_id = o.id
left join week_items i on i.id = l.week_item_id
group by c.id;

create or replace view week_stats with (security_invoker = true) as
select w.id as week_id, w.pickup_date,
  count(distinct o.id) as orders,
  count(distinct o.id) filter (where o.source = 'web') as web_orders,
  count(distinct o.id) filter (where o.source = 'line') as line_orders,
  count(distinct o.customer_id) as customers,
  coalesce(sum(case when i.weigh or i.price = 0 then coalesce(l.amount, 0) else l.qty * i.price end), 0)::int as revenue
from weeks w
left join orders o on o.week_id = w.id and o.status = 'active'
left join order_lines l on l.order_id = o.id
left join week_items i on i.id = l.week_item_id
group by w.id, w.pickup_date;


create or replace view group_week_stats with (security_invoker = true) as
select w.id as week_id, w.pickup_date, o.group_id,
  count(distinct o.id) as orders,
  count(distinct o.customer_id) as customers,
  coalesce(sum(case when i.weigh or i.price = 0 then coalesce(l.amount, 0) else l.qty * i.price end), 0)::int as revenue
from weeks w
join orders o on o.week_id = w.id and o.status = 'active'
left join order_lines l on l.order_id = o.id
left join week_items i on i.id = l.week_item_id
group by w.id, w.pickup_date, o.group_id;

create or replace view item_week_stats with (security_invoker = true) as
select i.id as item_id, w.id as week_id, w.pickup_date, i.name, i.category, i.stock,
  coalesce(sum(l.qty) filter (where o.status = 'active'), 0)::int as sold,
  coalesce(sum(case when i.weigh or i.price = 0 then coalesce(l.amount, 0) else l.qty * i.price end)
           filter (where o.status = 'active'), 0)::int as revenue
from week_items i
join weeks w on w.id = i.week_id
left join order_lines l on l.week_item_id = i.id
left join orders o on o.id = l.order_id
group by i.id, w.id, w.pickup_date;

revoke all on group_week_stats from anon;
revoke all on item_week_stats from anon;
grant select on group_week_stats to authenticated;
grant select on item_week_stats to authenticated;

revoke all on customer_stats from anon;
revoke all on week_stats from anon;
grant select on customer_stats to authenticated;
grant select on week_stats to authenticated;

-- =========================================================
-- 常備菜單範本（價格請到後台「菜單庫」改成實際價格）
-- =========================================================
insert into catalog (name, spec, price, category, icon, description, sort)
select * from (values
  ('澎湖海菜',   '一包', 0, 'standing', 'seaweed', '澎湖潮間帶手採', 1),
  ('花枝丸',     '一包', 300, 'standing', 'ball', '整塊花枝打漿', 2),
  ('飛魚卵香腸', '一包', 0, 'standing', 'roe', '咬下去有爆卵口感', 3),
  ('墨魚香腸',   '一包', 0, 'standing', 'roe', '墨魚汁入腸', 4),
  ('花枝蝦餅',   '一包', 0, 'standing', 'cake', '煎到金黃最好吃', 5),
  ('鮮蝦捲',     '一包', 0, 'standing', 'shrimp', '炸或氣炸皆可', 6)
) v(name, spec, price, category, icon, description, sort)
where not exists (select 1 from catalog);
