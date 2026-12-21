// =====================================================================
// LINE 官方帳號 webhook（Supabase Edge Function）
//
// • 機器人在群組裡「只聽不說」：把文字訊息存進 line_inbox，不回任何訊息。
// • 每個請求都檢查 LINE 的簽章（X-Line-Signature），不是 LINE 送來的一律拒絕。
// • 部署設定：Verify JWT 要關掉（LINE 不會帶 Supabase 的登入憑證；安全靠簽章檢查）。
// • Secrets：LINE_CHANNEL_SECRET、LINE_CHANNEL_ACCESS_TOKEN（在 LINE Developers 後台取得）。
//   SUPABASE_URL、SUPABASE_SERVICE_ROLE_KEY 是 Supabase 自動提供的，不用自己設。
// =====================================================================
import { createClient } from 'npm:@supabase/supabase-js@2';

const SECRET = Deno.env.get('LINE_CHANNEL_SECRET') || '';
const TOKEN = Deno.env.get('LINE_CHANNEL_ACCESS_TOKEN') || '';
const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });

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
        await db.from('line_bot_groups').upsert({ line_group_id: gid, name: s?.groupName || '', joined_at: new Date().toISOString(), left_at: null });
      } else if (ev.type === 'leave') {
        await db.from('line_bot_groups').update({ left_at: new Date().toISOString() }).eq('line_group_id', gid);
      } else if (ev.type === 'message' && ev.message?.type === 'text') {
        const uid = String(src.userId || '');
        await db.from('line_bot_groups').upsert({ line_group_id: gid }, { onConflict: 'line_group_id', ignoreDuplicates: true });
        await db.from('line_inbox').upsert({
          line_group_id: gid, user_id: uid,
          display_name: uid ? await displayName(gid, uid) : '',
          message_id: String(ev.message.id), quoted_message_id: ev.message.quotedMessageId ? String(ev.message.quotedMessageId) : null,
          text: String(ev.message.text || '').slice(0, 1000),
          sent_at: new Date(Number(ev.timestamp) || Date.now()).toISOString(),
        }, { onConflict: 'message_id', ignoreDuplicates: true });     // LINE 重送同一則不會重複
      }
    } catch (_) { /* 單一事件失敗不影響其他事件 */ }
  }
  if (Math.random() < 0.05) await db.rpc('line_inbox_purge');           // 偶爾清理過期訊息
  return new Response('ok');
});
