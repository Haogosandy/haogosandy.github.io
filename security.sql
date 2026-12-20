-- 豪哥鮮遞 資安補強（2026-12-19）
-- 在 schema.sql、newyear.sql 之後執行；可以重複執行。

-- 1) 防灌單：同一支手機 24 小時內最多 3 筆年菜訂單；全站 10 分鐘內最多 20 筆
create or replace function ny_order_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from ny_orders where phone = new.phone and created_at > now() - interval '24 hours') >= 3 then
    raise exception 'TOO_MANY';
  end if;
  if (select count(*) from ny_orders where created_at > now() - interval '10 minutes') >= 20 then
    raise exception 'BUSY';
  end if;
  return new;
end $$;
drop trigger if exists ny_order_guard on ny_orders;
create trigger ny_order_guard before insert on ny_orders for each row execute function ny_order_guard();

-- 每週網站訂單：全站 10 分鐘內最多 30 筆網站訂單（LINE 手動輸入的不受限）
-- 目的：避免有人用假訂單把當週庫存佔光
create or replace function web_order_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.source = 'web' and
     (select count(*) from orders where source = 'web' and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'BUSY';
  end if;
  return new;
end $$;
drop trigger if exists web_order_guard on orders;
create trigger web_order_guard before insert on orders for each row execute function web_order_guard();

-- 2) 自動寄信功能已暫停：關掉這個對外入口（之後要開再加回來）
revoke execute on function ny_digest(text, boolean) from anon;

-- 3) 個資保存期限：出貨結束後清掉年菜訂單的電話、地址、LINE 名稱、備註（只有管理員能執行）
--    用法：select ny_purge_personal('2027-03-31');  → 清掉該日之前建立的訂單個資，金額與品項保留做統計
create or replace function ny_purge_personal(p_before date) returns int
language plpgsql volatile security definer set search_path = public as $$
declare n int;
begin
  if not is_admin() and session_user not in ('postgres', 'supabase_admin') then raise exception 'NOT_ADMIN'; end if;
  update ny_orders set phone = '', address = '', line_name = '', note = '', name = left(name, 1) || '○○'
   where created_at < p_before and phone <> '';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function ny_purge_personal(date) from public, anon;
grant execute on function ny_purge_personal(date) to authenticated;
