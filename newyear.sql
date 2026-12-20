-- =========================================================
-- 豪哥鮮遞・新春年菜預購（可以重複執行）
-- 需要先執行過 schema.sql（會用到 groups、is_admin、new_order_code）
-- =========================================================
create table if not exists ny_settings (
  id             int primary key default 1 check (id = 1),
  title          text not null default '新春年菜預購',
  order_deadline date not null default '2027-01-05',
  ship_from      date not null default '2027-01-12',
  notice         text not null default '預購日期與出貨日如有調整，會在 LINE 群組另行通知。',
  notify_email   text not null default '',
  digest_token   text not null default encode(gen_random_bytes(16), 'hex'),
  last_digest_at timestamptz,
  is_open        boolean not null default true
);
insert into ny_settings (id) values (1) on conflict do nothing;
-- 銀行轉帳（免平台手續費）：帳號只存在資料庫，下單後才顯示給該筆訂單的客人
alter table ny_settings add column if not exists pay_enabled boolean not null default false;
alter table ny_settings add column if not exists pay_bank    text not null default '';
alter table ny_settings add column if not exists pay_account text not null default '';
alter table ny_settings add column if not exists pay_holder  text not null default '';
alter table ny_settings add column if not exists pay_note    text not null default '請在 3 天內轉帳，轉帳後回到這頁填寫帳號後五碼。';

create table if not exists ny_products (
  id       uuid primary key default gen_random_uuid(),
  slug     text not null unique,
  name     text not null,
  weight   text not null default '',
  price    int  not null check (price >= 0),
  category text not null check (category in ('cold','soup','main')),
  blurb    text not null default '',
  tags     text[] not null default '{}',
  active   boolean not null default true,
  sort     int not null default 0
);

create table if not exists ny_orders (
  id         uuid primary key default gen_random_uuid(),
  code       text not null unique default new_order_code(),
  name       text not null,
  phone      text not null,
  line_name  text not null default '',
  group_id   uuid references groups(id) on delete set null,
  method     text not null check (method in ('pickup','delivery')),
  address    text not null default '',
  want_date  date,
  note       text not null default '',
  status     text not null default 'new' check (status in ('new','confirmed','paid','shipped','cancelled')),
  total      int  not null default 0,
  created_at timestamptz not null default now()
);
create table if not exists ny_order_lines (
  id         uuid primary key default gen_random_uuid(),
  order_id   uuid not null references ny_orders(id) on delete cascade,
  product_id uuid references ny_products(id) on delete set null,
  name       text not null,
  weight     text not null default '',
  price      int  not null,
  qty        int  not null check (qty > 0)
);
create index if not exists ny_lines_order on ny_order_lines(order_id);
alter table ny_orders add column if not exists paid_last5 text not null default '';
alter table ny_orders add column if not exists paid_reported_at timestamptz;
alter table ny_order_lines add column if not exists catalog_id uuid references catalog(id) on delete set null;

do $$
declare t text;
begin
  foreach t in array array['ny_settings','ny_products','ny_orders','ny_order_lines'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists admin_all on %I', t);
    execute format('create policy admin_all on %I for all to authenticated using (is_admin()) with check (is_admin())', t);
  end loop;
end $$;
grant select, insert, update, delete on ny_settings, ny_products, ny_orders, ny_order_lines to authenticated;

insert into ny_products (slug, name, weight, price, category, blurb, tags, sort)
select * from (values
  ('wuwei-mushroom',      '五味海香菇',  '300克',  200, 'cold', '酸甜微辣的五味醬，冰涼直接上桌就是開胃前菜。', array['開胃','下酒'], 1),
  ('thai-mushroom',       '泰式海香菇',  '300克',  200, 'cold', '酸辣泰式風味，配酒、配飯都適合。', array['開胃','下酒'], 2),
  ('basil-mushroom',      '塔香海香菇',  '300克',  200, 'cold', '九層塔香氣十足，熱炒風味的下酒菜。', array['下酒'], 3),
  ('wuwei-scallop',       '五味帆立貝',  '300克',  300, 'cold', '帆立貝拌五味醬，宴客冷盤的體面選擇。', array['宴客','送禮'], 4),
  ('wuwei-whelk',         '五味鳳螺',    '300克',  300, 'cold', '鳳螺口感Q彈，五味醬酸甜帶辣。', array['下酒'], 5),
  ('spicy-abalone',       '辣味鮑魚燒',  '300克',  350, 'cold', '整顆鮑魚辣燒入味，年菜桌上的亮點。', array['宴客','送禮'], 6),
  ('drunken-shrimp',      '花雕醉蝦',    '450克',  350, 'cold', '花雕酒香搭紅棗、枸杞，冰鎮後風味最好。', array['宴客','送禮'], 7),
  ('octopus-garlic-soup', '石巨螺肉蒜',  '1500克', 360, 'soup', '澎湖風味螺肉蒜，加熱就是年夜飯的一鍋好湯。', array['圍爐'], 11),
  ('tripe-soup',          '豬肚四寶湯',  '1500克', 360, 'soup', '大份量湯品，加熱就能全家分享。', array['圍爐'], 12),
  ('herbal-heart-soup',   '藥膳豬心湯',  '1500克', 360, 'soup', '藥膳湯品，冬天圍爐剛剛好。', array['圍爐'], 13),
  ('shrimp-thick-soup',   '蝦仁海鮮羹',  '1050克', 300, 'soup', '料多實在的海鮮羹，加熱即可上桌。', array['圍爐'], 14),
  ('pork-knuckle',        '筍香封元蹄',  '1400克', 600, 'main', '封肉元蹄佐筍絲，年夜飯的經典大菜。', array['年菜','送禮'], 21),
  ('octopus-braised-pork','石巨蒜滷肉',  '600克',  450, 'main', '澎湖石巨與五花肉一起滷，鹹香下飯。', array['年菜'], 22),
  ('sakura-rice',         '櫻花蝦米糕',  '1550克', 480, 'main', '櫻花蝦米糕，退冰後完全加熱即可享用。', array['年菜','送禮'], 23)
) v(slug, name, weight, price, category, blurb, tags, sort)
where not exists (select 1 from ny_products);

-- ---------- 客人用：讀取年菜菜單 ----------
create or replace function get_newyear() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'title', s.title, 'order_deadline', s.order_deadline, 'ship_from', s.ship_from, 'notice', s.notice,
    'accepting', s.is_open and (now() at time zone 'Asia/Taipei')::date <= s.order_deadline,
    'products', coalesce((select json_agg(json_build_object('id', p.id, 'slug', p.slug, 'name', p.name, 'weight', p.weight,
        'price', p.price, 'category', p.category, 'blurb', p.blurb, 'tags', p.tags) order by p.sort) from ny_products p where p.active), '[]'::json),
    'standing', coalesce((select json_agg(json_build_object('id', c.id, 'name', c.name, 'spec', c.spec, 'price', c.price,
        'icon', c.icon, 'description', c.description) order by c.sort) from catalog c
        where c.active and c.category = 'standing' and c.price > 0 and not c.weigh), '[]'::json),
    'groups', coalesce((select json_agg(json_build_object('id', g.id, 'name', g.name) order by g.sort) from groups g where g.active), '[]'::json))
  from ny_settings s where s.id = 1
$$;

-- ---------- 客人用：送出年菜訂單 ----------
create or replace function place_ny_order(
  p_name text, p_phone text, p_method text, p_items jsonb,
  p_address text default '', p_want_date date default null, p_note text default '',
  p_line_name text default '', p_group uuid default null
) returns json
language plpgsql volatile security definer set search_path = public as $$
declare s ny_settings; o ny_orders; v_total int := 0; v_cnt int; v_dup text;
  v_name text := btrim(coalesce(p_name,'')); v_phone text := regexp_replace(coalesce(p_phone,''), '[^0-9+]', '', 'g');
begin
  select * into s from ny_settings where id = 1;
  if not s.is_open or (now() at time zone 'Asia/Taipei')::date > s.order_deadline then raise exception 'CLOSED'; end if;
  if char_length(v_name) < 1 or char_length(v_name) > 30 then raise exception 'BAD_NAME'; end if;
  if v_phone !~ '^\+?[0-9]{8,12}$' then raise exception 'BAD_PHONE'; end if;
  if p_method not in ('pickup','delivery') then raise exception 'BAD_METHOD'; end if;
  if p_method = 'delivery' and char_length(btrim(coalesce(p_address,''))) < 6 then raise exception 'BAD_ADDRESS'; end if;
  if p_want_date is not null and p_want_date < s.ship_from then raise exception 'BAD_DATE'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 30 then raise exception 'NO_ITEMS'; end if;
  if exists (select 1 from jsonb_array_elements(p_items) e where (e->>'qty')::int not between 1 and 50) then raise exception 'BAD_QTY'; end if;
  select (select count(*) from ny_products p where p.active and p.id::text in (select e->>'id' from jsonb_array_elements(p_items) e))
       + (select count(*) from catalog c where c.active and c.category = 'standing' and c.price > 0 and not c.weigh
            and c.id::text in (select e->>'id' from jsonb_array_elements(p_items) e))
    into v_cnt;
  if not exists (select 1 from ny_products p where p.active and p.id::text in (select e->>'id' from jsonb_array_elements(p_items) e)) then
    raise exception 'NEED_NY';
  end if;
  if v_cnt <> (select count(distinct e->>'id') from jsonb_array_elements(p_items) e) then raise exception 'BAD_ITEM'; end if;
  if p_group is not null and not exists (select 1 from groups where id = p_group) then p_group := null; end if;

  -- 重複下單防護：同一支手機 2 分鐘內送出完全相同的品項 → 回傳上一筆（網路重送、連按兩次）
  select o2.code into v_dup from ny_orders o2
   where o2.phone = v_phone and o2.created_at > now() - interval '2 minutes' and o2.status <> 'cancelled'
     and (select string_agg(coalesce(l.product_id, l.catalog_id)::text || 'x' || l.qty, ',' order by coalesce(l.product_id, l.catalog_id)::text)
            from ny_order_lines l where l.order_id = o2.id)
       = (select string_agg(id || 'x' || q, ',' order by id)
            from (select e->>'id' as id, sum((e->>'qty')::int) as q from jsonb_array_elements(p_items) e group by 1) z)
   order by o2.created_at desc limit 1;
  if v_dup is not null then return get_ny_order(v_dup); end if;

  insert into ny_orders (name, phone, line_name, group_id, method, address, want_date, note)
  values (v_name, v_phone, left(btrim(coalesce(p_line_name,'')), 40), p_group, p_method,
          case when p_method = 'delivery' then left(btrim(p_address), 150) else '' end,
          p_want_date, left(btrim(coalesce(p_note,'')), 300))
  returning * into o;

  insert into ny_order_lines (order_id, product_id, catalog_id, name, weight, price, qty)
  select o.id, p.id, null, p.name, p.weight, p.price, x.qty
  from (select (e->>'id')::uuid as id, sum((e->>'qty')::int)::int as qty from jsonb_array_elements(p_items) e group by 1) x
  join ny_products p on p.id = x.id
  union all
  select o.id, null, c.id, c.name, c.spec, c.price, x.qty
  from (select (e->>'id')::uuid as id, sum((e->>'qty')::int)::int as qty from jsonb_array_elements(p_items) e group by 1) x
  join catalog c on c.id = x.id and c.category = 'standing';

  select coalesce(sum(price * qty), 0) into v_total from ny_order_lines where order_id = o.id;
  update ny_orders set total = v_total where id = o.id;
  return get_ny_order(o.code);
end $$;

-- ---------- 客人用：用訂單編號查詢 ----------
create or replace function get_ny_order(p_code text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('code', o.code, 'name', o.name, 'method', o.method, 'status', o.status,
    'want_date', o.want_date, 'total', o.total, 'created_at', o.created_at, 'paid_last5', o.paid_last5,
    'pay', (select case when st.pay_enabled and st.pay_account <> '' then json_build_object('bank', st.pay_bank,
        'account', st.pay_account, 'holder', st.pay_holder, 'note', st.pay_note) end from ny_settings st where st.id = 1),
    'lines', coalesce((select json_agg(json_build_object('name', l.name, 'weight', l.weight, 'price', l.price, 'qty', l.qty) order by l.name)
      from ny_order_lines l where l.order_id = o.id), '[]'::json))
  from ny_orders o where o.code = upper(btrim(coalesce(p_code,'')))
$$;

-- ---------- 客人回報轉帳後五碼（要對上手機末三碼） ----------
create or replace function ny_report_payment(p_code text, p_phone_tail text, p_last5 text) returns json
language plpgsql volatile security definer set search_path = public as $$
declare o ny_orders;
begin
  select * into o from ny_orders where code = upper(btrim(coalesce(p_code, '')));
  if o.id is null or right(o.phone, 3) <> btrim(coalesce(p_phone_tail, '')) then raise exception 'NOT_FOUND'; end if;
  if btrim(coalesce(p_last5, '')) !~ '^[0-9]{5}$' then raise exception 'BAD_LAST5'; end if;
  if o.status in ('cancelled', 'shipped') then raise exception 'CLOSED'; end if;
  update ny_orders set paid_last5 = btrim(p_last5), paid_reported_at = now() where id = o.id;
  return get_ny_order(o.code);
end $$;
revoke all on function ny_report_payment(text, text, text) from public;
grant execute on function ny_report_payment(text, text, text) to anon, authenticated;

-- ---------- 每三天寄信用：取出上次寄信之後的新訂單（要用 digest_token 才能讀） ----------
create or replace function ny_digest(p_token text, p_mark boolean default true) returns json
language plpgsql volatile security definer set search_path = public as $$
declare s ny_settings; r json; v_until timestamptz := now();
begin
  select * into s from ny_settings where id = 1;
  if p_token is null or p_token <> s.digest_token then raise exception 'BAD_TOKEN'; end if;
  select json_build_object(
    'since', s.last_digest_at, 'until', v_until, 'notify_email', s.notify_email,
    'order_deadline', s.order_deadline, 'ship_from', s.ship_from,
    'new_orders', coalesce((select json_agg(json_build_object('code', o.code, 'name', o.name, 'phone', o.phone, 'line_name', o.line_name,
        'group', (select g.name from groups g where g.id = o.group_id), 'method', o.method, 'address', o.address,
        'want_date', o.want_date, 'note', o.note, 'total', o.total, 'created_at', o.created_at,
        'lines', (select json_agg(json_build_object('name', l.name, 'qty', l.qty, 'price', l.price)) from ny_order_lines l where l.order_id = o.id))
        order by o.created_at)
      from ny_orders o where o.status <> 'cancelled' and o.created_at <= v_until
        and (s.last_digest_at is null or o.created_at > s.last_digest_at)), '[]'::json),
    'all_count', (select count(*) from ny_orders where status <> 'cancelled'),
    'all_total', (select coalesce(sum(total), 0) from ny_orders where status <> 'cancelled'),
    'product_totals', coalesce((select json_agg(x order by x.qty desc) from (
        select l.name, sum(l.qty)::int as qty from ny_order_lines l join ny_orders o on o.id = l.order_id
        where o.status <> 'cancelled' group by l.name) x), '[]'::json)
  ) into r;
  if p_mark then update ny_settings set last_digest_at = v_until where id = 1; end if;
  return r;
end $$;

revoke all on function place_ny_order(text,text,text,jsonb,text,date,text,text,uuid) from public;
revoke all on function ny_digest(text,boolean) from public;
grant execute on function get_newyear() to anon, authenticated;
grant execute on function get_ny_order(text) to anon, authenticated;
grant execute on function place_ny_order(text,text,text,jsonb,text,date,text,text,uuid) to anon, authenticated;
-- ny_digest 不開放給 anon（自動寄信暫停中；要開再 grant）
