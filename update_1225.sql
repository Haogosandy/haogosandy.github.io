-- 豪哥鮮遞 2026-12-25 更新：漿漿組、特價標籤、出貨日 1/15、宅配門檻、頁面顯示門市地址
-- 可以重複執行。

alter table catalog add column if not exists badge text not null default '';

insert into catalog (name, spec, price, weigh, category, icon, description, active, sort, badge)
select '漿漿組', '3 條一組（花枝漿、花枝蝦漿、飛魚卵墨魚漿各 1 條）', 300, false, 'standing', 'cuttle',
       '花枝漿系列三種口味各一條，一次吃到全部', true, 7, '特價'
where not exists (select 1 from catalog where name = '漿漿組' and category = 'standing');

update ny_settings set ship_from = '2027-01-15',
  notice = '1/15 起陸續出貨。預購日期與出貨日如有調整，會在 LINE 群組另行通知。'
where id = 1;

create or replace function get_newyear() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'title', s.title, 'order_deadline', s.order_deadline, 'ship_from', s.ship_from, 'notice', s.notice,
    'accepting', s.is_open and (now() at time zone 'Asia/Taipei')::date <= s.order_deadline,
    'products', coalesce((select json_agg(json_build_object('id', p.id, 'slug', p.slug, 'name', p.name, 'weight', p.weight,
        'price', p.price, 'category', p.category, 'blurb', p.blurb, 'tags', p.tags) order by p.sort) from ny_products p where p.active), '[]'::json),
    'standing', coalesce((select json_agg(json_build_object('id', c.id, 'name', c.name, 'spec', c.spec, 'price', c.price,
        'icon', c.icon, 'description', c.description, 'badge', c.badge) order by c.sort) from catalog c
        where c.active and c.category = 'standing' and c.price > 0 and not c.weigh), '[]'::json),
    'shop_address', (select st.address from settings st limit 1),
    'groups', coalesce((select json_agg(json_build_object('id', g.id, 'name', g.name) order by g.sort) from groups g where g.active), '[]'::json))
  from ny_settings s where s.id = 1
$$;

create or replace function get_standing() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'open', s.standing_open,
    'items', coalesce((select json_agg(json_build_object('id', c.id, 'name', c.name, 'spec', c.spec, 'price', c.price,
        'icon', c.icon, 'description', c.description, 'badge', c.badge) order by c.sort, c.name)
      from catalog c where c.active and c.category = 'standing' and c.price > 0 and not c.weigh), '[]'::json))
  from ny_settings s where s.id = 1
$$;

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
  -- 宅配門檻：個人訂單滿 3,000；團體訂購（社區、學校、醫院等，備註開頭為【團體訂購】）滿 5,000
  if p_method = 'delivery' and v_total < (case when btrim(coalesce(p_note,'')) like '【團體訂購】%' then 5000 else 3000 end) then
    raise exception 'DELIVERY_MIN';
  end if;
  update ny_orders set total = v_total where id = o.id;
  return get_ny_order(o.code);
end $$;

revoke all on function place_ny_order(text,text,text,jsonb,text,date,text,text,uuid) from public;
grant execute on function get_newyear() to anon, authenticated;
grant execute on function get_standing() to anon, authenticated;
grant execute on function place_ny_order(text,text,text,jsonb,text,date,text,text,uuid) to anon, authenticated;

-- 門市地址（竹北店）
update settings set address = '302新竹縣竹北市鹿場里成功八路162號';

-- 清除上線前的 7 筆測試年貨訂單（2026-12-25 已執行；重跑不會影響其他訂單）
delete from ny_orders where code in ('LJVAX6MG','86A98UY2','JM2DRE42','BMG8R9SG','F5L3QX7Q','6MY99ZYV','48VN4SW5');
