/**
 * 豪哥鮮遞・年貨預購 每 3 天自動寄新訂單通知（已填好設定，只要貼上金鑰）
 * 用 店家 Gmail 帳號 開 script.google.com 執行。
 */
var CONFIG = {
  SUPABASE_URL: 'https://ofnflpppiyrckpnwlles.supabase.co',
  SUPABASE_KEY: 'sb_publishable_3cODjT0YfeQ-R7kghI73Fg_dCi4ZaTv',
  DIGEST_TOKEN: '把後台複製的金鑰貼在這裡',
  ADMIN_URL: 'https://haogosandy.github.io/admin.html#newyear',
  NOTIFY_EMAIL: ''  // 收件人；留空就用後台「預購設定」裡填的 email
};

function setup() {
  ScriptApp.getProjectTriggers().forEach(function (t) { ScriptApp.deleteTrigger(t); });
  ScriptApp.newTrigger('sendDigest').timeBased().everyDays(3).atHour(9).inTimezone('Asia/Taipei').create();
  Logger.log('已設定：每 3 天早上 9 點寄送年貨新訂單通知');
}

function sendDigest() { run_(true); }
function testSend() { run_(false); }

function run_(mark) {
  var url = CONFIG.SUPABASE_URL, key = CONFIG.SUPABASE_KEY, token = CONFIG.DIGEST_TOKEN, admin = CONFIG.ADMIN_URL;
  if (!token || token.indexOf('貼在這裡') >= 0) throw new Error('請先把後台「年貨預購 → 自動寄信用的金鑰」貼到 DIGEST_TOKEN');

  var res = UrlFetchApp.fetch(url.replace(/\/$/, '') + '/rest/v1/rpc/ny_digest', {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    headers: { apikey: key },
    payload: JSON.stringify({ p_token: token, p_mark: mark })
  });
  if (res.getResponseCode() !== 200) throw new Error('讀取訂單失敗：' + res.getContentText());
  var d = JSON.parse(res.getContentText());
  var to = CONFIG.NOTIFY_EMAIL || d.notify_email;

  var tz = 'Asia/Taipei', fmt = function (t) { return t ? Utilities.formatDate(new Date(t), tz, 'M/d HH:mm') : ''; };
  var money = function (n) { return '$' + Number(n || 0).toLocaleString('en-US'); };
  var esc = function (s) { return String(s == null ? '' : s).replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); };
  var orders = d.new_orders || [];
  var newSum = orders.reduce(function (s, o) { return s + (o.total || 0); }, 0);

  var rows = orders.map(function (o) {
    var items = (o.lines || []).map(function (l) { return esc(l.name) + ' ×' + l.qty; }).join('<br>');
    var how = o.method === 'delivery' ? '宅配<br><span style="color:#6a6f7d">' + esc(o.address) + '</span>' : '到店自取';
    return '<tr>' +
      td(esc(o.code) + '<br><span style="color:#6a6f7d">' + fmt(o.created_at) + '</span>') +
      td('<b>' + esc(o.name) + '</b><br>' + esc(o.phone) + (o.line_name ? '<br>LINE：' + esc(o.line_name) : '') + (o.group ? '<br>' + esc(o.group) : '')) +
      td(items) + td(how + (o.want_date ? '<br>希望 ' + esc(o.want_date) : '')) +
      td('<b>' + money(o.total) + '</b>' + (o.note ? '<br><span style="color:#c8372d">' + esc(o.note) + '</span>' : '')) + '</tr>';
  }).join('');
  var totals = (d.product_totals || []).map(function (p) { return '<tr>' + td(esc(p.name)) + td('<b>' + p.qty + '</b> 份') + '</tr>'; }).join('');

  var period = (d.since ? fmt(d.since) : '開始預購') + ' ～ ' + fmt(d.until);
  var html =
    '<div style="font-family:\'PingFang TC\',\'Microsoft JhengHei\',sans-serif;color:#1b2440;max-width:720px">' +
    '<div style="background:#13294b;color:#fff;padding:22px 24px;border-radius:14px 14px 0 0">' +
    '<div style="font-size:13px;color:#9db0cc;letter-spacing:.2em">豪哥鮮遞・新春年菜預購</div>' +
    '<div style="font-size:24px;font-weight:700;margin-top:6px">' + (mark ? '' : '【測試】') + '這 3 天收到 ' + orders.length + ' 筆新訂單</div>' +
    '<div style="font-size:14px;color:#d9e2f0;margin-top:4px">' + period + '・新訂單金額 ' + money(newSum) + '</div></div>' +
    '<div style="border:1px solid #e6dccb;border-top:0;padding:20px 24px;border-radius:0 0 14px 14px;background:#fffdf8">' +
    (orders.length ? '<table style="border-collapse:collapse;width:100%;font-size:14px"><tr>' + th('編號') + th('訂購人') + th('品項') + th('取貨') + th('金額') + '</tr>' + rows + '</table>'
                   : '<p style="color:#6a6f7d">這段期間沒有新的年貨訂單。</p>') +
    '<h3 style="margin:24px 0 8px">目前累計：' + d.all_count + ' 筆，' + money(d.all_total) + '</h3>' +
    (totals ? '<table style="border-collapse:collapse;font-size:14px;min-width:260px">' + totals + '</table>' : '') +
    '<p style="margin:24px 0 8px"><a href="' + esc(admin) + '" style="display:inline-block;background:#c8372d;color:#fff;text-decoration:none;padding:12px 22px;border-radius:999px;font-weight:700">登入後台查看所有年貨訂單</a></p>' +
    '<p style="font-size:13px;color:#6a6f7d">登入帳號：店家 Gmail 帳號（密碼請向店家管理員索取，信中不提供密碼）<br>' +
    '預購截止 ' + esc(d.order_deadline) + '・' + esc(d.ship_from) + ' 起出貨</p></div></div>';

  MailApp.sendEmail({ to: to, subject: (mark ? '' : '【測試】') + '豪哥鮮遞年貨預購｜' + orders.length + ' 筆新訂單（' + period + '）', htmlBody: html, name: '豪哥鮮遞' });
  Logger.log('已寄出給 ' + to + '，新訂單 ' + orders.length + ' 筆');
}

function th(s) { return '<th style="text-align:left;background:#c8372d;color:#fff;padding:8px 10px;font-weight:600">' + s + '</th>'; }
function td(s) { return '<td style="border-bottom:1px solid #e6dccb;padding:9px 10px;vertical-align:top">' + s + '</td>'; }
