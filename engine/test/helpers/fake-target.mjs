#!/usr/bin/env node
// The other computer of /delegate, for tests of the laptop: speaks exactly the contract at the top of src/work.mjs
// (WP-DELEGATE.md §5.1), but no agent runs. A test says what GET answers:
//   const t = await target({ port, dir, work: 'private' | 'shared' | undefined, version });
//   t.says({ state: 'checking' }, { state: 'working' })   one per GET, the last one stays
//   t.after({ state: 'working' })                          the same, from the moment part 2 is there
//   t.finish(id, { state, reason, files, removed, exec, apps, left, report })   the work is over and has this result
//   t.refuse[1] = 507; t.cut = 'middle' | 'reply'          a part is refused, breaks off half-way, or its reply is lost
// t.deaf = n: the next n requests get 403, as from a Mac whose Tailscale is slow to say who asks.
// t.hits: every request as "METHOD path?query"; t.parts[id][1|2]: {order, dir}, unpacked; t.down() and t.up().
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';

const sha = b => crypto.createHash('sha256').update(b).digest('hex');
const tar = (...a) => { const r = spawnSync('/usr/bin/tar', a, { encoding: 'utf8', env: { COPYFILE_DISABLE: '1', LC_ALL: 'en_US.UTF-8' } }); if (r.status !== 0) throw new Error(r.stderr); };
const OVER = ['done', 'failed', 'stopped'];

export async function target({ port, dir, work, version = '3.4.0' }) {
  const t = { port, work, version, program: 'modularos-c', hits: [], parts: {}, jobs: {}, refuse: {}, cut: null, script: [{ state: 'working' }], next: null };
  t.says = (...s) => { t.script = s; };
  t.after = (...s) => { t.next = s; };
  t.finish = (id, { state = 'done', reason, files = {}, removed = [], sums = {}, exec = [], apps = [], left = [], report = '' } = {}) => {
    const out = path.join(dir, `result-${id}`), file = `${out}.tgz`, known = Object.assign({}, ...Object.values(t.parts[id] ?? {}).map(p => p.order.files));
    fs.rmSync(out, { recursive: true, force: true });
    fs.mkdirSync(path.join(out, 'files'), { recursive: true });
    const list = [];
    for (const [p, body] of Object.entries(files)) {
      const f = path.join(out, 'files', p);
      if (path.resolve(f).startsWith(out)) { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, body); }
      list.push({ path: p, change: known[p] ? 'changed' : 'new', sum: sums[p] ?? sha(body), ...(exec.includes(p) && { exec: true }) });
    }
    for (const p of removed) list.push({ path: p, change: 'removed' });
    fs.writeFileSync(path.join(out, 'report.md'), report);
    fs.writeFileSync(path.join(out, 'result.json'), JSON.stringify({ v: 1, state, ...(reason && { reason }), files: list, apps, left }));
    t.pack?.(out);
    tar('-czf', file, '-C', out, ...fs.readdirSync(out));
    const b = fs.readFileSync(file);
    t.jobs[id].file = file;
    t.says({ state, ...(reason && { reason }), size: b.length, sum: sha(b) });
  };

  async function handle(req, res, wait) {
    t.hits.push(`${req.method} ${req.url}`);
    const url = new URL(req.url, 'http://x'), q = Object.fromEntries(url.searchParams), key = `${req.method} ${url.pathname}`;
    const reply = (code, json) => { const b = json ? JSON.stringify(json) : ''; res.writeHead(code, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(b), connection: 'close' }); res.end(b); };
    if (t.deaf) { t.deaf--; return reply(403); }
    if (key === 'GET /v1/hello') return reply(200, { program: t.program, v: 1, version: t.version, work: t.work });
    if (url.pathname !== '/v1/work') return reply(404);
    if (!t.work) return reply(403);
    if (!/^[0-9a-f]{12}$/.test(q.id)) return reply(400);
    const j = t.jobs[q.id], now = () => t.script[0];
    if (req.method === 'GET') {
      if (t.mute) return req.socket.destroy();
      if (!j) return reply(404);
      if (q.get === 'result') { if (!j.file) return reply(404); const b = fs.readFileSync(j.file); res.writeHead(200, { 'content-length': b.length, connection: 'close' }); return res.end(t.broken ? b.fill(0) : b); }
      const s = j.taken ? { state: 'taken' } : now();
      if (t.script.length > 1) t.script.shift();
      return reply(200, s);
    }
    if (q.do) {
      if (!j) return reply(404);
      if (q.do === 'stop') { if (!OVER.includes(now().state)) t.onstop ? t.onstop(q.id) : t.says({ state: 'stopped' }); return reply(200); }
      if (!j.taken && !OVER.includes(now().state)) return reply(409);
      j.taken = true;
      return reply(200);
    }
    if (!['1', '2'].includes(q.part) || !/^[0-9a-f]{64}$/.test(q.sum)) return reply(400);
    if (t.refuse[q.part]) return reply(t.refuse[q.part]);
    const had = t.parts[q.id]?.[q.part];
    if (had) return reply(had.sum === q.sum ? 200 : 409);
    if (q.part === '2' && now()?.state !== 'needs') return reply(j ? 409 : 404);
    if (wait) res.writeContinue();
    const chunks = [];
    let n = 0;
    for await (const c of req) { chunks.push(c); n += c.length; if (t.cut === 'middle' && n >= Math.min(65536, req.headers['content-length'] / 2)) { t.cutAt?.(); return req.socket.destroy(); } }
    const b = Buffer.concat(chunks), at = path.join(dir, `${q.id}-${q.part}`);
    if (sha(b) !== q.sum) return reply(422);
    fs.mkdirSync(at, { recursive: true });
    fs.writeFileSync(`${at}.tgz`, b);
    tar('-xzf', `${at}.tgz`, '-C', at);
    t.jobs[q.id] ??= {};
    (t.parts[q.id] ??= {})[q.part] = { sum: q.sum, dir: at, order: JSON.parse(fs.readFileSync(path.join(at, 'order.json'), 'utf8')) };
    if (q.part === '2') t.says(...t.next ?? [{ state: 'working' }]);
    if (t.cut === 'reply') { t.cutAt?.(); return req.socket.destroy(); }
    return reply(200);
  }
  let server;
  t.up = () => new Promise((ok, no) => {
    server = http.createServer((q, r) => handle(q, r, false).catch(() => q.socket.destroy()));
    server.on('checkContinue', (q, r) => handle(q, r, true).catch(() => q.socket.destroy()));
    server.on('error', no).listen(port, '127.0.0.1', ok);
  });
  t.down = () => new Promise(r => { server.close(r); server.closeAllConnections(); });
  await t.up();
  return t;
}
