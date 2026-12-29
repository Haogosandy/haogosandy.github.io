// 第一層：資料庫規則測試
// 在記憶體裡開一個 Postgres（PGlite），照正式站的順序跑所有 .sql，
// 再用「一般訪客 anon」和「管理員」兩種身分呼叫下單函式，檢查每條規則。
import { test, before, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';

const ROOT = new URL('../', import.meta.url).pathname;
// 正式站執行過的順序
const FILES = ['schema.sql', 'update_1220.sql', 'lineimport.sql', 'linebot.sql', 'linebot_faq.sql', 'update_1225.sql', 'update_1229.sql'];
const SETUP = `
    create schema auth; create schema extensions;
    create role anon nologin; create role authenticated nologin; create role service_role nologin;
    create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims', true),''),'{}')::jsonb $$;
    grant usage on schema auth to anon, authenticated; grant execute on function auth.jwt() to anon, authenticated;
    grant usage on schema public to anon, authenticated;
    alter default privileges in schema public grant all on tables to anon, authenticated;
    alter default privileges in schema public grant all on sequences to anon, authenticated;`;
async function freshDb() {
  const d = new PGlite({ extensions: { pgcrypto } });
  await d.exec(SETUP);
  for (const f of FILES) await d.exec(fs.readFileSync(ROOT + f, 'utf8'));
  return d;
}
const activeStanding = async (d) => (await d.query(`select name from catalog where category='standing' and active`)).rows.map(r => r.name);
let db;
let P = {};                      // 年菜品項 slug → id
let ST = {};                     // 常備菜名稱 → id

async function asAnon(sql, params) {          // 用「一般訪客」身分執行
  await db.exec(`set role anon; select set_config('request.jwt.claims','{}',false);`);
  try { return (await db.query(sql, params)).rows; } finally { await db.exec('reset role'); }
}
async function asAdmin(sql, params) {         // 用「管理員」身分執行
  await db.exec(`set role authenticated; select set_config('request.jwt.claims','{"email":"boss@example.com"}',false);`);
  try { return (await db.query(sql, params)).rows; } finally { await db.exec(`reset role; select set_config('request.jwt.claims','{}',false);`); }
}
const errOf = async (p) => { try { await p; return 'OK'; } catch (e) { return String(e.message).replace(/^.*?([A-Z_]{4,}).*$/s, '$1'); } };
let phoneSeq = 10000000;
const phone = () => '09' + String(phoneSeq++).padStart(8, '0');
const nyOrder = (o) => asAnon(
  'select place_ny_order($1,$2,$3,$4::jsonb,$5,null,$6) r',
  [o.name ?? '測試客', o.phone ?? phone(), o.method ?? 'pickup', JSON.stringify(o.items), o.address ?? '', o.note ?? '']
).then(r => r[0].r);

before(async () => {
  // 模擬 Supabase 的環境：auth schema、anon／authenticated 角色，而且「預設把新表的權限都給 anon」
  // （比正式站更寬鬆，所以如果某張表忘了開 RLS，這裡一定抓得到）
  db = await freshDb();
  await db.exec(`
    insert into admins(email) values ('boss@example.com') on conflict do nothing;
    update ny_settings set is_open = true, order_deadline = '2099-01-01', ship_from = '2099-01-05', standing_open = true where id = 1;
    insert into ny_products(slug,name,weight,price,category) values
      ('shrimp','花雕醉蝦','450克',350,'cold'),('knuckle','筍香封元蹄','1400克',600,'main'),('roe','烏魚子','1片',3500,'main')
    on conflict (slug) do nothing;`);
  P = Object.fromEntries((await db.query('select slug,id from ny_products')).rows.map(r => [r.slug, r.id]));
  ST = Object.fromEntries((await db.query(`select name,id from catalog where category='standing'`)).rows.map(r => [r.name, r.id]));
});
beforeEach(async () => { await db.exec('truncate ny_orders cascade'); });   // 每個測試從空的訂單開始，避免防灌單規則互相干擾

test('照正式站順序整套重跑一次，品項不會重複、也不會被下架', { todo: '同上：update_1220 會把新品下架' }, async () => {
  const d = await freshDb();
  const before = await activeStanding(d);
  for (const f of FILES) await d.exec(fs.readFileSync(ROOT + f, 'utf8'));
  assert.equal((await d.query(`select count(*)::int c from catalog where name='漿漿組'`)).rows[0].c, 1, '重跑後漿漿組不能變成兩筆');
  assert.deepEqual((await activeStanding(d)).sort(), before.sort());
});

// 已知問題：README 說 update_1220.sql 可以重複執行，但它會把「不在 12/20 菜單上」的品項下架，
// 包含後來新增的漿漿組和 5 款醬料，而且之後的更新包不會把它們重新上架。等確認修法後把 todo 拿掉。
test('只重跑 update_1220.sql，不會把漿漿組和醬料下架', { todo: '等確認修法' }, async () => {
  const d = await freshDb();
  await d.exec(fs.readFileSync(ROOT + 'update_1220.sql', 'utf8'));
  const act = await activeStanding(d);
  for (const n of ['漿漿組', '澎湖丁香醬', '純干貝醬']) assert.ok(act.includes(n), `${n} 被下架了`);
});

test('get_newyear：訪客看得到品項、常備菜、截單日與門市地址', async () => {
  await db.exec(`update settings set address='新竹縣竹北市成功八路 162 號'`);
  const g = (await asAnon('select get_newyear() j'))[0].j;
  assert.ok(g.products.length >= 3);
  assert.ok(g.order_deadline && g.ship_from);
  assert.equal(g.shop_address, '新竹縣竹北市成功八路 162 號');
  const set = g.standing.find(x => x.name === '漿漿組');
  assert.ok(set, '常備菜要有漿漿組'); assert.equal(set.price, 300); assert.equal(set.badge, '特價');
  for (const n of ['澎湖丁香醬', '澎湖小卷醬', '海鮮干貝醬', '純干貝醬', '吻仔魚醬']) assert.ok(g.standing.find(x => x.name === n), `少了 ${n}`);
});

test('年菜下單成功：金額由伺服器計算，不相信前端傳的價格', async () => {
  const r = await nyOrder({ items: [{ id: P.shrimp, qty: 2, price: 1 }, { id: P.knuckle, qty: 1 }] });
  assert.match(r.code, /^[A-Z0-9]{8}$/);
  assert.equal(r.total, 350 * 2 + 600);
});

test('年菜下單：各種錯誤輸入都會被擋下', async () => {
  const it = [{ id: P.shrimp, qty: 1 }];
  assert.equal(await errOf(nyOrder({ items: it, phone: '123' })), 'BAD_PHONE');
  assert.equal(await errOf(nyOrder({ items: it, name: '' })), 'BAD_NAME');
  assert.equal(await errOf(nyOrder({ items: it, method: 'drone' })), 'BAD_METHOD');
  assert.equal(await errOf(nyOrder({ items: [] })), 'NO_ITEMS');
  assert.equal(await errOf(nyOrder({ items: [{ id: P.shrimp, qty: 0 }] })), 'BAD_QTY');
  assert.equal(await errOf(nyOrder({ items: [{ id: P.shrimp, qty: 99 }] })), 'BAD_QTY');
  assert.equal(await errOf(nyOrder({ items: [{ id: '00000000-0000-0000-0000-000000000000', qty: 1 }] })), 'NEED_NY');  // 沒有年菜品項
  assert.equal(await errOf(nyOrder({ items: [{ id: P.shrimp, qty: 1 }, { id: '00000000-0000-0000-0000-000000000000', qty: 1 }] })), 'BAD_ITEM');
  assert.equal(await errOf(nyOrder({ items: [{ id: P.roe, qty: 1 }], method: 'delivery', address: '短' })), 'BAD_ADDRESS');
});

test('宅配門檻：個人滿 3,000、團體滿 5,000', async () => {
  const addr = '新竹縣竹北市某某路 100 號';
  assert.equal(await errOf(nyOrder({ items: [{ id: P.knuckle, qty: 4 }], method: 'delivery', address: addr })), 'DELIVERY_MIN'); // 2,400
  assert.equal(await errOf(nyOrder({ items: [{ id: P.knuckle, qty: 5 }], method: 'delivery', address: addr })), 'OK');           // 3,000
  assert.equal(await errOf(nyOrder({ items: [{ id: P.roe, qty: 1 }, { id: P.knuckle, qty: 1 }], method: 'delivery', address: addr, note: '【團體訂購】竹科' })), 'DELIVERY_MIN'); // 4,100
  assert.equal(await errOf(nyOrder({ items: [{ id: P.roe, qty: 1 }, { id: P.knuckle, qty: 3 }], method: 'delivery', address: addr, note: '【團體訂購】竹科' })), 'OK'); // 5,300
  assert.equal(await errOf(nyOrder({ items: [{ id: P.shrimp, qty: 1 }], method: 'pickup' })), 'OK');                             // 自取沒有門檻
});

test('截單後不能再下單', async () => {
  await db.exec(`update ny_settings set order_deadline = '2020-01-01' where id = 1`);
  try { assert.equal(await errOf(nyOrder({ items: [{ id: P.shrimp, qty: 1 }] })), 'CLOSED'); }
  finally { await db.exec(`update ny_settings set order_deadline = '2099-01-01' where id = 1`); }
});

test('重複送出：同一支手機 2 分鐘內同樣的單，只算一筆', async () => {
  const ph = phone(), it = [{ id: P.shrimp, qty: 1 }];
  const a = await nyOrder({ items: it, phone: ph }), b = await nyOrder({ items: it, phone: ph });
  assert.equal(a.code, b.code);
  assert.equal((await db.query('select count(*)::int c from ny_orders')).rows[0].c, 1);
});

test('防灌單：同一支手機 24 小時最多 3 筆', async () => {
  const ph = phone();
  for (const q of [1, 2, 3]) await nyOrder({ items: [{ id: P.shrimp, qty: q }], phone: ph });
  assert.equal(await errOf(nyOrder({ items: [{ id: P.shrimp, qty: 4 }], phone: ph })), 'TOO_MANY');
});

test('查詢訂單：只能用訂單編號查到自己那一筆，亂猜查不到', async () => {
  const r = await nyOrder({ items: [{ id: P.shrimp, qty: 1 }] });
  const mine = (await asAnon('select get_ny_order($1) j', [r.code]))[0].j;
  assert.equal(mine.code, r.code);
  const none = (await asAnon('select get_ny_order($1) j', ['ZZZZZZZZ']))[0].j;
  assert.equal(none, null);
});

test('常備菜下單：成功、錯誤品項、關閉時擋下', async () => {
  const items = [{ id: ST['漿漿組'], qty: 1 }, { id: ST['純干貝醬'], qty: 2 }];
  const r = (await asAnon('select place_standing_order($1,$2,$3,$4::jsonb) r', ['測試客', phone(), 'pickup', JSON.stringify(items)]))[0].r;
  assert.equal(r.total, 300 + 350 * 2);
  const bad = asAnon('select place_standing_order($1,$2,$3,$4::jsonb) r', ['測試客', phone(), 'pickup', JSON.stringify([{ id: P.shrimp, qty: 1 }])]);
  assert.equal(await errOf(bad), 'BAD_ITEM', '年菜品項不能混進常備菜單');
  await db.exec('update ny_settings set standing_open = false where id = 1');
  try {
    assert.equal(await errOf(asAnon('select place_standing_order($1,$2,$3,$4::jsonb) r', ['測試客', phone(), 'pickup', JSON.stringify(items)])), 'CLOSED');
  } finally { await db.exec('update ny_settings set standing_open = true where id = 1'); }
});

test('資安：一般訪客讀不到任何客人資料（就算資料表權限全開也一樣）', async () => {
  await nyOrder({ items: [{ id: P.shrimp, qty: 1 }], name: '王小明' });
  await db.exec(`insert into line_inbox(line_group_id,user_id,message_id,text,sent_at) values ('g1','u1','m1','+1 花枝丸',now()) on conflict do nothing`);
  const sensitive = ['ny_orders', 'ny_order_lines', 'customers', 'orders', 'admins', 'line_inbox', 'line_bot_groups', 'line_bot_replies', 'line_imports', 'ny_events'];
  for (const t of sensitive) {
    let rows = [];
    try { rows = await asAnon(`select * from ${t} limit 5`); } catch { rows = []; }   // 權限錯誤也算擋下
    assert.equal(rows.length, 0, `訪客讀得到 ${t}！`);
  }
});

test('資安：一般訪客不能直接寫入訂單、也不能改價格', async () => {
  assert.notEqual(await errOf(asAnon(`insert into ny_orders(code,name,phone,method,total) values ('HACK0001','x','0912345678','pickup',1)`)), 'OK');
  await asAnon(`update ny_products set price = 1`).catch(() => {});
  assert.equal((await db.query(`select price from ny_products where slug='shrimp'`)).rows[0].price, 350, '價格被訪客改掉了');
});

test('資安：管理員專用功能，訪客呼叫會被拒絕', async () => {
  for (const sql of ['select line_inbox_done(array[1]::bigint[])', 'select ny_funnel()', `select confirm_line_import(gen_random_uuid(), null, '[]'::jsonb)`]) {
    assert.notEqual(await errOf(asAnon(sql)), 'OK', `訪客可以執行：${sql}`);
  }
});

test('管理員看得到訂單', async () => {
  await nyOrder({ items: [{ id: P.shrimp, qty: 1 }] });
  const rows = await asAdmin('select code from ny_orders');
  assert.equal(rows.length, 1);
});

test('LINE 收件匣：處理完會清掉文字，過期會被刪除', async () => {
  await db.exec(`insert into line_inbox(line_group_id,user_id,message_id,text,sent_at,created_at) values ('g1','u1','m-old','+1',now()-interval '30 days',now()-interval '30 days'),('g1','u1','m-new','+1 花枝丸',now(),now()) on conflict do nothing`);
  const id = (await db.query(`select id from line_inbox where message_id='m-new'`)).rows[0].id;
  await asAdmin('select line_inbox_done($1::bigint[])', [[id]]);
  assert.equal((await db.query(`select text from line_inbox where id=$1`, [id])).rows[0].text, '');
  await db.exec('select line_inbox_purge()');
  assert.equal((await db.query(`select count(*)::int c from line_inbox where message_id='m-old'`)).rows[0].c, 0);
});
