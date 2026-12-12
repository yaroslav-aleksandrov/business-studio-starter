import http from 'node:http';
import fs from 'node:fs';
import { randomBytes, scryptSync, scrypt, timingSafeEqual, createHmac } from 'node:crypto';
import { promisify } from 'node:util';
import { isIP } from 'node:net';

const derive = promisify(scrypt);
const name = '__Host-studio-session';
const duration = 8 * 60 * 60;
if (process.argv[2] === '--init') {
  const pw = fs.readFileSync(0);
  if (pw.length < 20 || pw.length > 256) process.exit(2);
  const salt = randomBytes(16);
  process.stdout.write(JSON.stringify({
    salt: salt.toString('hex'), hash: scryptSync(pw, salt, 32).toString('hex'),
    key: randomBytes(32).toString('hex')
  }));
  process.exit(0);
}
const origin = process.env.STUDIO_ORIGIN;
if (!origin || new URL(origin).protocol !== 'https:' || new URL(origin).origin !== origin) {
  throw new Error('Invalid public origin');
}
const cfg = JSON.parse(fs.readFileSync(process.env.CREDENTIALS_DIRECTORY + '/studio-auth.json'));
for (const [k, n] of [['salt', 32], ['hash', 64], ['key', 64]]) {
  if (cfg[k]?.length !== n || !/^[a-f0-9]+$/.test(cfg[k])) throw new Error('Invalid auth credential');
}
const sign = (t) => createHmac('sha256', Buffer.from(cfg.key, 'hex')).update(t).digest();
function accepted(cookie = '') {
  const matches = cookie.split(';').map(x => x.trim()).filter(x => x.startsWith(name + '='));
  if (matches.length !== 1) return false;
  const token = matches[0].slice(name.length + 1);
  if (!/^\d{10}\.[a-f0-9]{32}\.[a-f0-9]{64}$/.test(token)) return false;
  const [exp, nonce, mac] = token.split('.');
  const now = Math.floor(Date.now() / 1000);
  return Number(exp) > now && Number(exp) <= now + duration &&
    timingSafeEqual(sign(exp + '.' + nonce), Buffer.from(mac, 'hex'));
}
function session(res, token, age) {
  res.setHeader('Set-Cookie', name + '=' + token + '; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=' + age);
}
const login = '/__studio/login';
const logout = '/__studio/logout';
const attempts = new Map();
let verifying = 0;
const page = '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Business Studio</title><h1>Business Studio</h1><form action="/__studio/login" method="post"><label>Studio access password <input type="password" name="password" autocomplete="current-password" maxlength="256" required></label> <button>Continue</button></form></html>';
const server = http.createServer({maxHeaderSize: 16384, requestTimeout: 8000, headersTimeout: 5000}, async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Content-Security-Policy', "default-src 'none'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'");
  res.setHeader('X-Content-Type-Options', 'nosniff');
  const finish = (code, body = '') => { res.statusCode = code; res.end(body); };
  const redirect = (url) => { res.setHeader('Location', url); finish(303); };
  try {
    if (req.url === '/__studio/check' && req.method === 'GET') {
      return accepted(req.headers.cookie) ? finish(204) : redirect(login);
    }
    if (req.url === login && req.method === 'GET') {
      if (accepted(req.headers.cookie)) return redirect('/');
      res.setHeader('Content-Type', 'text/html; charset=utf-8');
      return finish(200, page);
    }
    if (req.method !== 'POST' || (req.url !== login && req.url !== logout)) return finish(404);
    if (req.headers.origin !== origin) return finish(403);
    if (req.url === logout) { session(res, '', 0); return redirect(login); }
    if (req.headers['content-type']?.split(';')[0] !== 'application/x-www-form-urlencoded') return finish(415);
    // Caddy sets X-Real-IP on this route; never trust a public value for this header.
    const ip = req.headers['x-real-ip'];
    if (typeof ip !== 'string' || !isIP(ip)) return finish(400);
    const now = Date.now();
    for (const [k, v] of attempts) if (v.until <= now) attempts.delete(k);
    if ((attempts.get(ip)?.count ?? 0) >= 8 || (!attempts.has(ip) && attempts.size >= 4096) || verifying >= 4) {
      res.setHeader('Retry-After', '60');
      return finish(429, 'Too many attempts. Try again later.');
    }
    const chunks = [];
    let size = 0;
    for await (const chunk of req) {
      size += chunk.length;
      if (size > 2048) return finish(413);
      chunks.push(chunk);
    }
    const fields = new URLSearchParams(Buffer.concat(chunks).toString());
    const values = fields.getAll('password');
    const pw = values[0] ?? '';
    if (values.length !== 1 || Buffer.byteLength(pw) > 256) return finish(400);
    // Recheck after the asynchronous request-body read.
    const current = attempts.get(ip) ?? {count:0, until:now + 600000};
    if (current.count >= 8 || verifying >= 4 || (!attempts.has(ip) && attempts.size >= 4096)) return finish(429);
    current.count++;
    attempts.set(ip, current);
    verifying++;
    let actual;
    try { actual = await derive(pw, Buffer.from(cfg.salt, 'hex'), 32); } finally { verifying--; }
    if (!timingSafeEqual(actual, Buffer.from(cfg.hash, 'hex'))) {
      res.setHeader('Content-Type', 'text/html; charset=utf-8');
      return finish(401, page.replace('<form', '<p>Incorrect password.</p><form'));
    }
    attempts.delete(ip);
    const t = Math.floor(Date.now() / 1000 + duration) + '.' + randomBytes(16).toString('hex');
    session(res, t + '.' + sign(t).toString('hex'), duration);
    return redirect('/');
  } catch {
    return finish(500);
  }
});
server.maxConnections = 128;
server.setTimeout(8000);
server.listen(3002, '127.0.0.1');
