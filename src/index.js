// AltLedger web: one private page for every WoW Forever character on all your accounts.
//
// AltLedger Sync (on your PC) posts its merged AltLedger-AllCharacters.json to /api/upload.
// The page at / shows it after you sign in with SITE_PASSWORD.
//
// KV keys (binding DATA):
//   snapshot       the latest upload: { receivedAt, syncTime, characters: [...] }
//   history        daily gold and level per character: { days: { "YYYY-MM-DD": { key: { m, l } } } }
//   legacy         Legacy challenges marked by hand: { checks: { id: { by, at } } }
//   fail:<ip>      failed sign-in count, expires after 15 minutes

import APP_HTML from './app.html';
import LOGIN_HTML from './login.html';

// Shown next to the AltLedger name on every page. Raise it with each change.
const VERSION = '1.3.1';

const COOKIE = 'al_session';
const SESSION_DAYS = 30;
const MAX_UPLOAD_BYTES = 20 * 1024 * 1024;
const HISTORY_DAYS = 400;
const MAX_FAILS = 10;

const enc = new TextEncoder();

export default {
  async fetch(request, env) {
    try {
      return await route(request, env);
    } catch (err) {
      console.error(err && err.stack || err);
      return text('Something went wrong on the server.', 500);
    }
  },
};

async function route(request, env) {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, '') || '/';
  const method = request.method;

  if (path === '/health') return text(`ok ${VERSION}`);
  if (path === '/robots.txt') return text('User-agent: *\nDisallow: /\n');

  if (path === '/api/upload') {
    if (method !== 'POST') return json({ error: 'Use POST.' }, 405);
    return upload(request, env);
  }

  if (!env.SITE_PASSWORD) {
    return html(LOGIN_HTML.replace('{{MESSAGE}}',
      'The site password is not set yet. Run <code>npx wrangler secret put SITE_PASSWORD</code>.'), 503);
  }

  if (path === '/login') {
    if (method === 'POST') return login(request, env);
    return html(LOGIN_HTML.replace('{{MESSAGE}}', ''));
  }
  if (path === '/logout') {
    return new Response(null, {
      status: 303,
      headers: { Location: '/login', 'Set-Cookie': `${COOKIE}=; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=0` },
    });
  }

  const signedIn = await checkSession(request, env);

  if (path === '/api/data') {
    if (!signedIn) return json({ error: 'Sign in first.' }, 401);
    if (method !== 'GET') return json({ error: 'Use GET.' }, 405);
    const [snapshot, history, legacy] = await Promise.all([
      env.DATA.get('snapshot', 'json'),
      env.DATA.get('history', 'json'),
      env.DATA.get('legacy', 'json'),
    ]);
    return json({
      snapshot: snapshot || null,
      history: history || { days: {} },
      legacy: legacy || { checks: {} },
      itemLinkBase: env.ITEM_LINK_BASE || '',
    });
  }

  if (path === '/api/legacy') {
    if (!signedIn) return json({ error: 'Sign in first.' }, 401);
    if (method !== 'POST') return json({ error: 'Use POST.' }, 405);
    return saveLegacy(request, env, url);
  }

  if (path === '/') {
    if (!signedIn) return redirect('/login');
    return html(APP_HTML);
  }

  return text('Not found.', 404);
}

// ---------------------------------------------------------------------------
// Upload from AltLedger Sync
// ---------------------------------------------------------------------------
async function upload(request, env) {
  if (!env.UPLOAD_TOKEN) return json({ error: 'UPLOAD_TOKEN is not set on the server.' }, 503);
  const auth = request.headers.get('Authorization') || '';
  const given = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
  if (!given || !(await sameText(given, String(env.UPLOAD_TOKEN).trim()))) return json({ error: 'Wrong upload token.' }, 401);

  const len = Number(request.headers.get('Content-Length') || 0);
  if (len > MAX_UPLOAD_BYTES) return json({ error: 'Upload is too large.' }, 413);
  const body = await request.text();
  if (body.length > MAX_UPLOAD_BYTES) return json({ error: 'Upload is too large.' }, 413);

  let data;
  try {
    data = JSON.parse(body.replace(/^\uFEFF/, ''));
  } catch {
    return json({ error: 'That is not valid JSON.' }, 400);
  }
  const characters = cleanCharacters(data && data.characters);
  if (!characters) return json({ error: 'Expected { "characters": [...] } from AltLedger Sync.' }, 400);
  if (characters.length === 0) return json({ error: 'No characters in the upload, so the site kept what it had.' }, 422);

  const now = Math.floor(Date.now() / 1000);
  const snapshot = {
    receivedAt: now,
    syncTime: Number(data.syncTime) || now,
    characters,
  };
  await env.DATA.put('snapshot', JSON.stringify(snapshot));

  const historyChanged = await recordHistory(env, characters, now);
  return json({ ok: true, characters: characters.length, historyUpdated: historyChanged });
}

function cleanCharacters(list) {
  if (!Array.isArray(list)) return null;
  const out = [];
  for (const c of list) {
    if (!c || typeof c !== 'object' || typeof c.key !== 'string' || !c.key) continue;
    const d = c.data && typeof c.data === 'object' ? c.data : {};
    out.push({
      key: c.key,
      account: typeof c.account === 'string' ? c.account : '?',
      lastUpdate: Number(c.lastUpdate) || Number(d.lastUpdate) || 0,
      data: d,
    });
  }
  return out;
}

async function recordHistory(env, characters, now) {
  const day = dayKey(now, env.TIME_ZONE);
  const history = (await env.DATA.get('history', 'json')) || { days: {} };
  if (!history.days || typeof history.days !== 'object') history.days = {};
  const entry = {};
  for (const c of characters) {
    const m = Number(c.data.money);
    const l = Number(c.data.level);
    entry[c.key] = { m: Number.isFinite(m) ? m : 0, l: Number.isFinite(l) ? l : 0 };
  }
  if (JSON.stringify(history.days[day]) === JSON.stringify(entry)) return false;
  history.days[day] = entry;
  const keys = Object.keys(history.days).sort();
  for (const k of keys.slice(0, Math.max(0, keys.length - HISTORY_DAYS))) delete history.days[k];
  await env.DATA.put('history', JSON.stringify(history));
  return true;
}

function dayKey(unixSeconds, timeZone) {
  const d = new Date(unixSeconds * 1000);
  try {
    return new Intl.DateTimeFormat('en-CA', {
      timeZone: timeZone || 'UTC', year: 'numeric', month: '2-digit', day: '2-digit',
    }).format(d);
  } catch {
    return d.toISOString().slice(0, 10);
  }
}

// ---------------------------------------------------------------------------
// Legacy challenges marked by hand
// ---------------------------------------------------------------------------
// Body: { id, done, by }. done=false clears the mark. by is a character key or "".
async function saveLegacy(request, env, url) {
  const origin = request.headers.get('Origin');
  if (origin && origin !== url.origin) return json({ error: 'Wrong origin.' }, 403);
  if (!(request.headers.get('Content-Type') || '').includes('application/json')) {
    return json({ error: 'Send JSON.' }, 415);
  }
  let body;
  try { body = await request.json(); } catch { return json({ error: 'That is not valid JSON.' }, 400); }
  const id = typeof body.id === 'string' ? body.id : '';
  if (!/^[a-z]+:[^\u0000-\u001f]{1,120}$/i.test(id)) return json({ error: 'Unknown challenge.' }, 400);
  const by = typeof body.by === 'string' ? body.by.slice(0, 120) : '';

  const legacy = (await env.DATA.get('legacy', 'json')) || { checks: {} };
  if (!legacy.checks || typeof legacy.checks !== 'object') legacy.checks = {};
  if (body.done) legacy.checks[id] = { by, at: Math.floor(Date.now() / 1000) };
  else delete legacy.checks[id];
  await env.DATA.put('legacy', JSON.stringify(legacy));
  return json({ ok: true, legacy });
}

// ---------------------------------------------------------------------------
// Sign-in
// ---------------------------------------------------------------------------
async function login(request, env) {
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const failKey = `fail:${ip}`;
  const fails = Number(await env.DATA.get(failKey)) || 0;
  if (fails >= MAX_FAILS) {
    return html(LOGIN_HTML.replace('{{MESSAGE}}', 'Too many wrong tries. Wait 15 minutes, then try again.'), 429);
  }

  let password = '';
  try {
    const form = await request.formData();
    password = String(form.get('password') || '');
  } catch { /* empty form */ }

  if (!password || !(await sameText(password, env.SITE_PASSWORD))) {
    await env.DATA.put(failKey, String(fails + 1), { expirationTtl: 900 });
    await new Promise((r) => setTimeout(r, 800));
    return html(LOGIN_HTML.replace('{{MESSAGE}}', 'That password is not right.'), 401);
  }

  if (fails) await env.DATA.delete(failKey);
  const exp = Date.now() + SESSION_DAYS * 86400 * 1000;
  const token = `${exp}.${await sign(env, exp)}`;
  return new Response(null, {
    status: 303,
    headers: {
      Location: '/',
      'Set-Cookie': `${COOKIE}=${token}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=${SESSION_DAYS * 86400}`,
    },
  });
}

async function checkSession(request, env) {
  const cookie = request.headers.get('Cookie') || '';
  const m = cookie.match(new RegExp(`(?:^|;\\s*)${COOKIE}=([^;]+)`));
  if (!m) return false;
  const [expText, sig] = m[1].split('.');
  const exp = Number(expText);
  if (!exp || !sig || exp < Date.now()) return false;
  return sameText(sig, await sign(env, exp));
}

// The cookie is signed with the site password, so changing the password signs everyone out.
async function sign(env, exp) {
  const key = await crypto.subtle.importKey('raw', enc.encode(`altledger:${env.SITE_PASSWORD}`),
    { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('HMAC', key, enc.encode(`session:${exp}`));
  return b64url(sig);
}

// Compares two strings in constant time (by comparing their SHA-256 hashes).
async function sameText(a, b) {
  const [ha, hb] = await Promise.all([
    crypto.subtle.digest('SHA-256', enc.encode(String(a))),
    crypto.subtle.digest('SHA-256', enc.encode(String(b))),
  ]);
  const x = new Uint8Array(ha);
  const y = new Uint8Array(hb);
  let diff = 0;
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
  return diff === 0;
}

function b64url(buf) {
  let s = '';
  for (const byte of new Uint8Array(buf)) s += String.fromCharCode(byte);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

// ---------------------------------------------------------------------------
// Responses
// ---------------------------------------------------------------------------
const SECURITY_HEADERS = {
  'X-Robots-Tag': 'noindex, nofollow',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'Cache-Control': 'no-store',
};

function html(body, status = 200) {
  return new Response(body.replaceAll('{{VERSION}}', VERSION), {
    status,
    headers: {
      ...SECURITY_HEADERS,
      'Content-Type': 'text/html; charset=utf-8',
      'X-Frame-Options': 'DENY',
    },
  });
}

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { ...SECURITY_HEADERS, 'Content-Type': 'application/json; charset=utf-8' },
  });
}

function text(body, status = 200) {
  return new Response(body, { status, headers: { ...SECURITY_HEADERS, 'Content-Type': 'text/plain; charset=utf-8' } });
}

function redirect(location) {
  return new Response(null, { status: 303, headers: { ...SECURITY_HEADERS, Location: location } });
}
