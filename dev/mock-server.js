// 動作確認用の模擬サーバー（本番では使わない）。
// 注意: 管理者ごとの閲覧範囲（02_admin_scope.sql）には未対応。admin-all.html はこのサーバーでは開けない。
// Supabase の代わりに sql/schema.sql の関数と同じ応答を返し、画面のファイルも配信する。
// 使い方: node dev/mock-server.js [port]   → http://localhost:8131/
// 管理者パスワード（テスト用）: test-admin
const http = require('http'), fs = require('fs'), path = require('path'), crypto = require('crypto');
const ROOT = path.join(__dirname, '..'), PORT = +process.argv[2] || 8131, ADMIN = 'test-admin';
const trainees = [], sessions = new Map(), logs = [];
const newPw = () => Array.from(crypto.randomBytes(8), b => 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'[b % 31]).join('');
const norm = s => String(s || '').trim().toUpperCase();
const admin = p => { if (p !== ADMIN) { const e = new Error('unauthorized'); e.http = 400; throw e; } };
const fn = {
  gs_login({ p_login, p_pw }) {
    const t = trainees.find(t => t.login_id === norm(p_login) && t.active);
    if (!t || t.pw !== norm(p_pw)) return null;
    const token = crypto.randomUUID(); sessions.set(token, t.login_id);
    return { token, name: t.name, login_id: t.login_id };
  },
  gs_log({ p_token, p_vehicle, p_mode, p_scene }) {
    const id = sessions.get(p_token), t = trainees.find(t => t.login_id === id && t.active);
    if (!t) return false;
    if (!['car', 'truck'].includes(p_vehicle) || !['exam', 'practice', 'scene'].includes(p_mode)) return true;
    logs.push({ login_id: id, vehicle: p_vehicle, mode: p_mode, scene: p_mode === 'scene' ? p_scene : null, at: new Date().toISOString() });
    return true;
  },
  gs_admin_list({ p_admin }) {
    admin(p_admin);
    return trainees.map(t => {
      const l = logs.filter(x => x.login_id === t.login_id), c = (v, m) => l.filter(x => x.vehicle === v && x.mode === m).length;
      return { login_id: t.login_id, name: t.name, active: t.active, created_at: t.created_at,
        car_exam: c('car', 'exam'), car_practice: c('car', 'practice'), car_scene: c('car', 'scene'),
        truck_exam: c('truck', 'exam'), truck_practice: c('truck', 'practice'), truck_scene: c('truck', 'scene'),
        last_at: l.length ? l[l.length - 1].at : null };
    }).sort((a, b) => (b.last_at || '').localeCompare(a.last_at || '') || b.created_at.localeCompare(a.created_at));
  },
  gs_admin_scenes({ p_admin, p_login }) {
    admin(p_admin);
    const m = new Map();
    for (const x of logs) if (x.login_id === norm(p_login) && x.mode === 'scene') {
      const k = x.vehicle + '|' + x.scene, r = m.get(k) || { vehicle: x.vehicle, scene: x.scene, cnt: 0, last_at: x.at };
      r.cnt++; r.last_at = x.at; m.set(k, r);
    }
    return [...m.values()].sort((a, b) => a.vehicle.localeCompare(b.vehicle) || a.scene - b.scene);
  },
  gs_admin_create({ p_admin, p_name }) {
    admin(p_admin);
    const name = String(p_name || '').trim(); if (!name) { const e = new Error('name required'); e.http = 400; throw e; }
    const login_id = 'YS' + String(trainees.length + 1).padStart(4, '0'), pw = newPw();
    trainees.push({ login_id, pw, name, active: true, created_at: new Date().toISOString() });
    return { login_id, password: pw, name };
  },
  gs_admin_reset({ p_admin, p_login }) {
    admin(p_admin);
    const t = trainees.find(t => t.login_id === norm(p_login)); if (!t) { const e = new Error('not found'); e.http = 400; throw e; }
    t.pw = newPw(); for (const [k, v] of sessions) if (v === t.login_id) sessions.delete(k);
    return { login_id: t.login_id, password: t.pw };
  },
  gs_admin_set_active({ p_admin, p_login, p_active }) {
    admin(p_admin);
    const t = trainees.find(t => t.login_id === norm(p_login)); if (!t) return false;
    t.active = !!p_active; if (!t.active) for (const [k, v] of sessions) if (v === t.login_id) sessions.delete(k);
    return true;
  }
};
const MIME = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8' };
http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  const m = u.pathname.match(/^\/rest\/v1\/rpc\/(\w+)$/);
  if (m && req.method === 'POST') {
    let body = ''; req.on('data', c => body += c); req.on('end', () => {
      try {
        if (!fn[m[1]]) throw Object.assign(new Error('no such function'), { http: 404 });
        const out = fn[m[1]](JSON.parse(body || '{}'));
        res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(out));
      } catch (e) { res.writeHead(e.http || 500, { 'Content-Type': 'application/json' }); res.end(JSON.stringify({ message: e.message })); }
    });
    return;
  }
  if (u.pathname === '/config.js') { // 本物の config.js の代わりに、この模擬サーバーを向く設定を返す
    res.writeHead(200, { 'Content-Type': MIME['.js'] }); res.end(`window.GS_CONFIG={url:location.origin,key:'mock'};`); return;
  }
  const f = path.join(ROOT, path.normalize(decodeURIComponent(u.pathname === '/' ? '/index.html' : u.pathname)));
  if (!f.startsWith(ROOT) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end('not found'); return; }
  res.writeHead(200, { 'Content-Type': MIME[path.extname(f)] || 'application/octet-stream', 'Cache-Control': 'no-store' }); fs.createReadStream(f).pipe(res);
}).listen(PORT, '127.0.0.1', () => console.log('mock server http://localhost:' + PORT + '/'));
