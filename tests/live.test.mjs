// 第三層：正式站唯讀巡檢 —— 只「看」不「寫」，不會產生任何訂單或資料。
// 用公開的 publishable key（本來就放在網站上），模擬一般客人能做的事。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

const cfg = fs.readFileSync(new URL('../config.js', import.meta.url), 'utf8');
const URL_ = (cfg.match(/supabaseUrl\s*:\s*['"]([^'"]+)/) || [])[1];
const KEY = (cfg.match(/supabaseKey\s*:\s*['"]([^'"]+)/) || [])[1];
const SITE = process.env.SITE_URL || 'https://haogosandy.github.io';
const H = { apikey: KEY, Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json' };
const rpc = (fn, body = {}) => fetch(`${URL_}/rest/v1/rpc/${fn}`, { method: 'POST', headers: H, body: JSON.stringify(body) });

test('config.js 只放公開金鑰，沒有放到秘密金鑰', () => {
  assert.ok(URL_ && KEY, 'config.js 讀不到 supabaseUrl／supabaseKey');
  assert.match(KEY, /^sb_publishable_/);
  const code = cfg.replace(/\/\/.*$/gm, '').replace(/\/\*[\s\S]*?\*\//g, '');   // 去掉註解，只看真正的程式
  assert.doesNotMatch(code, /sb_secret_|service_role|eyJhbGciOi/);
});

for (const page of ['/', '/newyear.html', '/admin.html']) {
  test(`正式網站 ${page} 打得開`, async () => {
    const r = await fetch(SITE + page);
    assert.equal(r.status, 200);
    const html = await r.text();
    assert.ok(html.includes('豪哥鮮遞'));
  });
}

test('get_newyear：年菜資料完整', async () => {
  const r = await rpc('get_newyear'); assert.equal(r.status, 200);
  const g = await r.json();
  assert.ok(g.products?.length > 0, '沒有年菜品項');
  assert.ok(g.order_deadline && g.ship_from, '缺截單日或出貨日');
  assert.ok(g.ship_from > g.order_deadline || g.ship_from >= g.order_deadline, '出貨日比截單日早');
  assert.ok(g.shop_address, '缺門市地址');
  assert.ok(g.standing.some(x => x.name === '漿漿組' && x.badge === '特價' && x.price === 300), '漿漿組不見了或價格／標籤不對');
  for (const p of g.products) assert.ok(p.price > 0, `${p.name} 價格是 0`);
});

test('get_standing：常備菜與醬料都在', async () => {
  const r = await rpc('get_standing'); assert.equal(r.status, 200);
  const s = await r.json();
  const names = (s.items || s.standing || []).map(x => x.name);
  for (const n of ['花枝丸', '漿漿組', '澎湖丁香醬', '澎湖小卷醬', '海鮮干貝醬', '純干貝醬', '吻仔魚醬']) assert.ok(names.includes(n), `少了 ${n}`);
});

test('資安：一般訪客讀不到客人資料表', async () => {
  for (const t of ['ny_orders', 'ny_order_lines', 'customers', 'orders', 'admins', 'line_inbox', 'line_bot_replies', 'ny_events']) {
    const r = await fetch(`${URL_}/rest/v1/${t}?select=*&limit=1`, { headers: H });
    const body = r.ok ? await r.json() : [];
    assert.ok(!r.ok || body.length === 0, `訪客讀得到 ${t}！`);
  }
});

test('資安：管理員功能拒絕訪客', async () => {
  for (const fn of ['ny_funnel', 'ny_digest', 'ny_purge_personal', 'line_inbox_purge']) {
    const r = await rpc(fn, fn === 'ny_digest' ? { p_token: 'x' } : fn === 'ny_purge_personal' ? { p_before: '2000-01-01' } : {});
    assert.ok(r.status >= 400, `訪客可以呼叫 ${fn}（${r.status}）`);
  }
});

test('查詢訂單：亂猜的編號查不到東西', async () => {
  const r = await rpc('get_ny_order', { p_code: 'ZZZZZZZZ' });
  assert.equal(r.status, 200);
  assert.equal(await r.json(), null);
});

test('LINE 機器人網址活著', async () => {
  const r = await fetch(`${URL_}/functions/v1/line-webhook`);
  assert.equal(r.status, 200);
});
