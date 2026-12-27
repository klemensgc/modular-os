// The team's mailbox: a computer in the tailnet that is always on (scripts/box.mjs) keeps sealed letters for a Mac
// that does not answer. A letter is anything one Mac sends another: a question, an answer, "opened", "closed", a file,
// and the receipt for each of them (got-...). Its head is sealed with a key only these two Macs have, so the mailbox
// can neither read, change nor make one; an attachment or a file is a separate body, whose key is in the head.
// Two Macs learn each other's key only straight from each other. No key (never met, or an older version): no letter.
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import { P } from './paths.mjs';
import { readJson, writeJson, now, KEEP } from './util.mjs';
import { httpJson, isMac } from './tailnet.mjs';
import { upload } from './files.mjs';

const file = () => path.join(P.data, 'mailbox.json'), b64 = b => b.toString('base64'), raw = s => Buffer.from(s, 'base64');
function mine() {
  try { const s = readJson(file()); if (s.priv && s.key && s.keys) return s; } catch {} // none yet, or broken: a new key, as after a new install
  const { privateKey, publicKey } = crypto.generateKeyPairSync('x25519', { privateKeyEncoding: { format: 'der', type: 'pkcs8' }, publicKeyEncoding: { format: 'der', type: 'spki' } });
  writeJson(file(), { priv: b64(privateKey), key: b64(publicKey), keys: {} });
  return mine();
}
export const myKey = () => mine().key, knownMacs = () => Object.keys(mine().keys);
// Set up again, a Mac has a new key: the last one it said itself, when asked, counts.
function learn(node, key) {
  const s = mine();
  if (isMac(node) && typeof key === 'string' && key.length < 100 && s.keys[node.id] !== key) writeJson(file(), { ...s, keys: { ...s.keys, [node.id]: key } });
}

// key: 32 bytes and a 12-byte nonce, never used twice: it comes from the salt of this one letter. way: from, to and
// the letter's name, so a letter opens only between these two, in this direction and under this name.
const cipher = (key, tag) => (tag ? crypto.createDecipheriv('aes-256-gcm', key.subarray(0, 32), key.subarray(32)).setAuthTag(tag) : crypto.createCipheriv('aes-256-gcm', key.subarray(0, 32), key.subarray(32)));
function keyFor(node, way, salt) {
  const { priv, keys } = mine(), der = (k, type) => ({ key: raw(k), format: 'der', type });
  const secret = crypto.diffieHellman({ privateKey: crypto.createPrivateKey(der(priv, 'pkcs8')), publicKey: crypto.createPublicKey(der(keys[node], 'spki')) });
  return Buffer.from(crypto.hkdfSync('sha256', secret, salt, `modularos-box ${way.join(' ')}`, 44));
}
function seal(node, way, j) {
  const salt = crypto.randomBytes(32), c = cipher(keyFor(node, way, salt)), text = Buffer.concat([c.update(JSON.stringify(j)), c.final()]);
  return b64(Buffer.concat([salt, c.getAuthTag(), text]));
}
function unseal(node, way, head) {
  const b = raw(head), d = cipher(keyFor(node, way, b.subarray(0, 32)), b.subarray(32, 48));
  return JSON.parse(Buffer.concat([d.update(b.subarray(48)), d.final()]));
}

// Each computer on the network once an hour: its key, or that it is the mailbox. Any other reply, or none: soon again.
const met = new Map(), boxes = new Set(), busy = new Map(), looking = new Set();
// This Mac was away: everything anew, but for what is being taken right now.
export function afresh() { met.clear(); for (const [l, t] of busy) if (t < Infinity) busy.delete(l); }
export const meet = (list, soon) => Promise.all(list.filter(p => (p.online ? !(performance.now() < met.get(p.id)) : met.delete(p.id) && false)).map(async p => {
  const r = await httpJson(p, 'GET', `/v1/hello?key=${encodeURIComponent(myKey())}`, null, 1500), h = r?.status === 200 && r.json;
  met.set(p.id, performance.now() + (h ? 3600e3 : soon));
  if (h?.program === 'modularos-box') boxes.add(p.id); else if (h) { boxes.delete(p.id); learn(p, h.key); }
}));
// A Mac says another key than we know: ask it itself. The key in a call proves nothing: a link opened there can make one.
export const hint = (node, key) => { if (key && mine().keys[node.id] !== key) met.delete(node.id); };

// None for a shared computer: nobody knows its key, and it is on.
const open = st => (isMac(st.self) ? st.peers.filter(p => boxes.has(p.id) && p.online) : []);
// A silent one is no mailbox until it answers hello again, a minute later: it holds up nothing else.
const silent = b => { boxes.delete(b.id); met.delete(b.id); };
async function call(b, act, j) {
  const r = boxes.has(b.id) && await httpJson(b, j ? 'POST' : 'GET', `/v1/${act}`, j);
  if (r === null) silent(b);
  return r?.status === 404 ? null : r?.status === 200 && r.json; // null: it is not there. false: we don't know
}
const put = (b, me, to, name, j) => call(b, 'letter', { to, name, head: seal(to, [me, to, name], j) });
const limit = (name, size) => AbortSignal.timeout(Math.min(2e9, 5000 + Math.ceil(size / (name.startsWith('file-') ? 20 : 100)))); // one that drips: 20 or 100 KB a second at least

// Leaves a letter in every mailbox (anything can call itself one), unless it or its receipt is there already. One we
// cannot open is not ours, or has an old key; one over three days old nobody takes. size, source(): its attachment
// or file. Gives the mailboxes that have it.
export async function leave(st, to, name, at, route, body, size, source) {
  const me = st.self.id, got = `got-${name}`;
  if (!mine().keys[to] || size > 60e9) return []; // more than one key may seal
  const one = async b => {
    for (const [q, way] of [[{ to, name }, [me, to, name]], [{ from: to, name: got }, [to, me, got]]]) {
      const h = await call(b, 'letter', q);
      if (h === false) return false; // no reply: a new body under the head that may lie there would break it
      try { if (!(now() - Date.parse(unseal(to, way, h.head).at) >= KEEP)) return true; } catch {}
    }
    const key = crypto.randomBytes(44), c = source && cipher(key), sent = source && await upload(b, `/v1/body?to=${to}&name=${name}`, size, () => [source(), c], limit(name, size));
    if (sent === null) silent(b);
    return (!source || sent === 200) && put(b, me, to, name, { at, route, body, ...(source && { blob: { size, key: b64(key), tag: b64(c.getAuthTag()) } }) });
  };
  return (await Promise.all(open(st).map(async b => await one(b).catch(() => false) && b.id))).filter(Boolean);
}
// Where a letter to this Mac can go: known before it is left, because the reply can get lost when the letter does not.
export const mailboxes = (st, to) => (mine().keys[to] ? open(st).map(b => b.id) : []);
// It arrived another way, or must not go out any more. True: none of these mailboxes has it now.
export const takeBack = async (st, ids, to, name) => (await Promise.all(ids.map(id => { const b = st.peers.find(p => p.id === id); return b ? call(b, 'drop', { to, name }) : !!st.self; }))).every(Boolean);

async function* read(b, { from, name }, { size, key, tag }) {
  const d = cipher(raw(key), raw(tag));
  const res = await new Promise((ok, no) => { const q = http.get({ host: b.ip, port: b.port, path: `/v1/body?from=${from}&name=${name}`, agent: false, signal: limit(name, size) }, ok); q.on('error', no).setTimeout(60e3, () => q.destroy(new Error('silent'))); });
  for await (const c of res) { if ((size -= c.length) < 0) throw new Error('too long'); yield d.update(c); }
  yield d.final(); // throws when a byte was changed or is missing
}

// What waits for this Mac. take(node, route, body, blob, at) gives the HTTP status it would get straight; receipt(node,
// name, code) hears what became of ours. What cannot be taken now (a file not accepted yet, no room) stays there.
export const look = (st, list, take, receipt) => Promise.all(open(st).filter(b => !looking.has(b.id)).map(async b => {
  looking.add(b.id);
  try {
    for (const l of (await call(b, 'letters'))?.letters ?? []) {
      const [from, name] = String(l).split('.'), node = list.find(p => p.id === from), me = st.self.id, q = { from, name }, id = `${b.id} ${l}`;
      if (!boxes.has(b.id)) break;
      if (!node || !name || performance.now() < busy.get(id)) continue;
      busy.set(id, Infinity);
      const one = (async () => {
        const h = await call(b, 'letter', q), j = h && unseal(from, [from, me, name], h.head), blob = j?.blob;
        if (!j) return;
        if (name.startsWith('got-')) receipt(node, name.slice(4), j.code);
        else if (now() - Date.parse(j.at) < KEEP) { // otherwise late, or an old one again: only thrown away
          const code = blob && !(Number.isSafeInteger(blob.size) && blob.size >= 0) ? 400 : await take(node, j.route, j.body, blob && { size: blob.size, read: () => read(b, q, blob) }, j.at);
          if ([428, 429, 507].includes(code)) return;
          if (code === 500 || !await put(b, me, from, `got-${name}`, { code })) throw new Error('not taken');
        }
        await call(b, 'drop', q);
      })().then(() => busy.delete(id), () => busy.set(id, performance.now() + 600e3)); // broken or not theirs: not every minute
      if (!name.startsWith('file-')) await one; // a file takes minutes: questions never wait for it
    }
  } catch {} finally { looking.delete(b.id); }
}));
