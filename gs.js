// 外免切替シミュレーター：Supabase との通信（ログイン・練習記録・管理）
// 表には直接アクセスせず、sql/schema.sql の関数（RPC）だけを呼びます。
(function () {
  const C = window.GS_CONFIG || {};
  const KEY = 'gs_session';

  function ready() { return !!(C.url && C.key); }

  async function rpc(fn, args) {
    if (!ready()) { const e = new Error('not configured'); e.code = 'config'; throw e; }
    const r = await fetch(C.url.replace(/\/+$/, '') + '/rest/v1/rpc/' + fn, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', apikey: C.key, Authorization: 'Bearer ' + C.key },
      body: JSON.stringify(args || {})
    });
    const t = await r.text();
    let d = null;
    try { d = t ? JSON.parse(t) : null; } catch (e) { /* 本文がJSONでない */ }
    if (!r.ok) {
      const e = new Error((d && d.message) || ('HTTP ' + r.status));
      e.status = r.status;
      throw e;
    }
    return d;
  }

  function session() {
    try {
      const s = JSON.parse(localStorage.getItem(KEY) || 'null');
      return s && s.token && s.login_id ? s : null;
    } catch (e) { return null; }
  }

  // 成功: {token,name,login_id} ／ ID・パスワード違い: null ／ 通信などの失敗: 例外
  async function login(id, pw) {
    const d = await rpc('gs_login', { p_login: id, p_pw: pw });
    if (!d || !d.token) return null;
    try { localStorage.setItem(KEY, JSON.stringify(d)); } catch (e) { /* 保存できなくても続行 */ }
    return d;
  }

  function logout() { try { localStorage.removeItem(KEY); } catch (e) { /* 何もしない */ } }

  // true: 受け付けた ／ false: ログインが無効（期限切れ・利用停止） ／ null: 通信失敗など
  async function log(vehicle, mode, scene) {
    const s = session();
    if (!s) return false;
    try {
      const ok = await rpc('gs_log', { p_token: s.token, p_vehicle: vehicle, p_mode: mode, p_scene: scene == null ? null : scene });
      return ok === false ? false : true;
    } catch (e) { return null; }
  }

  window.GS = { ready, rpc, session, login, logout, log };
})();
