// =====================================================================
// LINE 官方帳號 webhook（Supabase Edge Function）
//
// • 機器人在群組裡收 +1：把文字訊息存進 line_inbox。
// • 群組小編：新人加入時說歡迎；問到常見問題（訂購、取貨時間、地址、宅配）時用固定模板回覆，
//   同一群組同一題 10 分鐘內只回一次。用 reply 回覆，不算主動推播額度。
// • 每個請求都檢查 LINE 的簽章（X-Line-Signature），不是 LINE 送來的一律拒絕。
// • 部署設定：Verify JWT 要關掉（LINE 不會帶 Supabase 的登入憑證；安全靠簽章檢查）。
// • Secrets：LINE_CHANNEL_SECRET、LINE_CHANNEL_ACCESS_TOKEN（在 LINE Developers 後台取得）。
//   SUPABASE_URL、SUPABASE_SERVICE_ROLE_KEY 是 Supabase 自動提供的，不用自己設。
// =====================================================================
import { createClient } from 'npm:@supabase/supabase-js@2';

const SECRET = Deno.env.get('LINE_CHANNEL_SECRET') || '';
const TOKEN = Deno.env.get('LINE_CHANNEL_ACCESS_TOKEN') || '';
// 新版金鑰（sb_secret_…）優先，舊版 service role key 備用
function serverKey() {
  const raw = Deno.env.get('SUPABASE_SECRET_KEYS');
  if (raw) { try { const o = JSON.parse(raw); const v = o.default || Object.values(o)[0]; if (v) return String(v); } catch (_) { /* ignore */ } }
  return Deno.env.get('SUPABASE_SECRET_KEY') || Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
}
const db = createClient(Deno.env.get('SUPABASE_URL')!, serverKey(), { auth: { persistSession: false } });
const SITE = 'https://haogosandy.github.io/?src=line';
const WELCOME = '歡迎加入豪哥鮮遞 🐟 新春年菜預購到 1/12，線上下單：https://haogosandy.github.io/newyear.html?src=line\n平常的漁獲會發在群組，回「+1」就能預訂，週四在竹北店取貨。訂購方式也寫在群組公告裡喔！';
const FAQ: [string, RegExp, string][] = [
  ['order', /(怎麼|如何|要怎樣|怎樣)(訂|下單|預訂|購買|買)/, `回覆 +1 就能預訂，也可以到官網下單：\n${SITE}`],
  ['pickup', /取貨時間|(幾點|什麼時候|哪時候|何時).{0,4}(取貨|拿貨|可以拿)/, '每週四 16:00–21:00 在竹北店取貨。'],
  ['address', /(地址|店在哪|在哪裡取|取貨地點|店的位置)/, '竹北店：新竹縣竹北市成功八路 162 號。'],
  ['delivery', /(宅配|寄送|運費|可以寄|能寄)/, '個人訂單滿 $3,000、團體訂購（社區、學校、醫院等）滿 $5,000 可以宅配到家。'],
];
async function reply(token: string, text: string) {
  if (!TOKEN || !token) return;
  const r = await fetch('https://api.line.me/v2/bot/message/reply', { method: 'POST', headers: { Authorization: 'Bearer ' + TOKEN, 'Content-Type': 'application/json' }, body: JSON.stringify({ replyToken: token, messages: [{ type: 'text', text }] }) });
  if (!r.ok) console.error('reply failed', r.status, await r.text());
}
// 同一群組同一題 10 分鐘內只回一次（表不存在也照回）
async function allowReply(gid: string, key: string) {
  try {
    const since = new Date(Date.now() - 10 * 60 * 1000).toISOString();
    const { data, error } = await db.from('line_bot_replies').select('id').eq('line_group_id', gid).eq('faq_key', key).gte('created_at', since).limit(1);
    if (error) return true;
    if (data && data.length) return false;
    await db.from('line_bot_replies').insert({ line_group_id: gid, faq_key: key });
  } catch (_) { /* ignore */ }
  return true;
}
const must = (label: string, res: { error: unknown }) => { if (res.error) console.error(label, JSON.stringify(res.error)); };

async function validSignature(body: string, sig: string | null) {
  if (!SECRET || !sig) return false;
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(SECRET), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(body)));
  const expected = btoa(String.fromCharCode(...mac));
  if (expected.length !== sig.length) return false;
  let diff = 0; for (let i = 0; i < sig.length; i++) diff |= expected.charCodeAt(i) ^ sig.charCodeAt(i);
  return diff === 0;
}
async function lineGet(path: string) {
  if (!TOKEN) return null;
  const r = await fetch('https://api.line.me' + path, { headers: { Authorization: 'Bearer ' + TOKEN } });
  return r.ok ? r.json() : null;
}
const nameCache = new Map<string, string>();
async function displayName(groupId: string, userId: string) {
  const k = groupId + '|' + userId;
  if (nameCache.has(k)) return nameCache.get(k)!;
  const { data } = await db.from('line_inbox').select('display_name').eq('line_group_id', groupId).eq('user_id', userId).neq('display_name', '').order('id', { ascending: false }).limit(1);
  let n = data && data[0] ? data[0].display_name : '';
  if (!n) { const p = await lineGet(`/v2/bot/group/${groupId}/member/${userId}`); n = p?.displayName || ''; }
  nameCache.set(k, n);
  return n;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('ok');
  const body = await req.text();
  if (!(await validSignature(body, req.headers.get('x-line-signature')))) return new Response('bad signature', { status: 401 });
  let events: any[] = [];
  try { events = JSON.parse(body).events || []; } catch { return new Response('ok'); }

  for (const ev of events) {
    try {
      const src = ev.source || {};
      if (src.type !== 'group' || !src.groupId) continue;              // 只處理群組；一對一聊天不存
      const gid = String(src.groupId);
      if (ev.type === 'join') {
        const s = await lineGet(`/v2/bot/group/${gid}/summary`);
        must('join upsert', await db.from('line_bot_groups').upsert({ line_group_id: gid, name: s?.groupName || '', joined_at: new Date().toISOString(), left_at: null }));
      } else if (ev.type === 'memberJoined') {
        await db.from('line_bot_groups').upsert({ line_group_id: gid }, { onConflict: 'line_group_id', ignoreDuplicates: true });
        await reply(ev.replyToken, WELCOME);
      } else if (ev.type === 'leave') {
        await db.from('line_bot_groups').update({ left_at: new Date().toISOString() }).eq('line_group_id', gid);
      } else if (ev.type === 'message' && ev.message?.type === 'text') {
        const uid = String(src.userId || '');
        const text = String(ev.message.text || '');
        if (!(await db.from('line_bot_groups').select('line_group_id').eq('line_group_id', gid).maybeSingle()).data) {
          const s = await lineGet(`/v2/bot/group/${gid}/summary`);
          must('group upsert', await db.from('line_bot_groups').upsert({ line_group_id: gid, name: s?.groupName || '' }, { onConflict: 'line_group_id', ignoreDuplicates: true }));
        }
        must('inbox upsert', await db.from('line_inbox').upsert({
          line_group_id: gid, user_id: uid,
          display_name: uid ? await displayName(gid, uid) : '',
          message_id: String(ev.message.id), quoted_message_id: ev.message.quotedMessageId ? String(ev.message.quotedMessageId) : null,
          text: String(ev.message.text || '').slice(0, 1000),
          sent_at: new Date(Number(ev.timestamp) || Date.now()).toISOString(),
        }, { onConflict: 'message_id', ignoreDuplicates: true }));    // LINE 重送同一則不會重複
        if (!/^\s*\+\s*\d/.test(text)) {                              // +1 訊息不觸發 FAQ
          const hit = FAQ.find(([, re]) => re.test(text));
          if (hit && await allowReply(gid, hit[0])) await reply(ev.replyToken, hit[2]);
        }
      }
    } catch (e) { console.error('event failed', ev?.type, String(e)); }   // 單一事件失敗不影響其他事件
  }
  if (Math.random() < 0.05) await db.rpc('line_inbox_purge');           // 偶爾清理過期訊息
  return new Response('ok');
});
