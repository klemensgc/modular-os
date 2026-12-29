// people: tailnet devices that run modularOS; people link: a base person -> one device.
import fs from 'node:fs';
import path from 'node:path';
import { P, TOOL, WIRE } from './paths.mjs';
import { readJson, writeJson, out, now } from './util.mjs';
import { status, trusted, theirMacs, httpJson, isMac, isShared, questions, listItems } from './tailnet.mjs';
import { reachable, noPeople } from './why.mjs';
import { held } from './ask.mjs';
import { q } from './open.mjs';

export const linkedPeople = () => readJson(P.peopleState, {});
// people: a shared computer, which otherwise says that it is the mailbox.
export const hello = async p => { const j = (await httpJson(p, 'GET', '/v1/hello', null, 1500))?.json; return j?.program === WIRE || j?.people === true; };
// A shared computer counts once the person said yes to it (files.mjs accept).
export const letIn = login => !isShared(login) || readJson(P.accepted, []).includes(login);
// Small letters without accents, for names.
export const plain = s => s.normalize('NFKD').replace(/[\u0300-\u036f]/g, '').replace(/ł/gi, 'l').toLowerCase();
// A short name for a device's person: the linked one, else made from the name.
export const slugOf = n => Object.entries(linkedPeople()).find(([, p]) => p.node === n.node)?.[0]
  ?? (plain(n.name || n.login).replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'someone');
const USAGE = 'usage: people | people link [--confirm] <slug> <device>';

export async function peopleCommand([sub, ...rest] = []) {
  if (sub === 'link') return await link(rest);
  if (sub !== undefined) throw new Error(USAGE);
  const st = status(), list = st.peers.filter(p => trusted(p) && letIn(p.login)), ok = new Set((await Promise.all(list.map(hello))).map((yes, i) => yes && list[i]));
  const links = linkedPeople(), slug = p => Object.keys(links).find(s => links[s].node === p.id), asked = p => p.login !== st.self?.login && recentQuestion(p.login);
  // Who answers, and the Mac somebody is linked to, whatever it does now. Of everybody else one Mac, the one seen last.
  const shown = list.filter(p => ok.has(p) || slug(p)), seen = p => (p.online ? '~' : p.seen ?? '');
  const others = [...Map.groupBy(theirMacs(st).filter(p => !shown.some(s => s.login === p.login)), p => p.login).values()].map(all => all.reduce((a, b) => (seen(b) > seen(a) ? b : a)));
  const lines = [...shown, ...others.filter(asked)].map(p => `${p.name} | ${p.login} | ${p.device}${slug(p) ? ` | linked: ${slug(p)}` : ''}${ok.has(p) ? '' : ' | not answering now, waits up to 3 days'}${asked(p) ? ` | asked today, files: --re ${asked(p).id}` : ''}`);
  const silent = others.filter(p => !asked(p)).map(p => `${p.name || p.login} (${p.device}${p.online ? '' : ', offline'})`), more = silent.length - 5;
  if (silent.length) lines.push(`No answer from modularOS now, but a question waits for them up to 3 days: ${silent.slice(0, 5).join(', ')}${more > 0 ? ` and ${more} more` : ''}`);
  out(...lines, ...[noPeople(st)].filter(Boolean));
}
// A question from them in the last day: until then a file to them waits for the person's yes (files.mjs).
export const recentQuestion = login => questions().find(m => m.from.login === login && now() - Date.parse(m.receivedAt) < 86400e3);

// A Mac set up again leaves its old entry under the same name: the one that answers is meant.
async function one(hits, what) {
  if (hits.length > 1) { const ok = await Promise.all(hits.map(hello)); hits = hits.filter((_, i) => ok[i]); }
  if (hits.length !== 1) throw new Error(hits.length ? `${hits.length} devices match ${what}: name the device` : `no device ${what} in your tailnet${(s => (s ? `. ${s}` : ` (see ${TOOL} people)`))(noPeople(status()))}`);
  const { id: node, login, name, device } = hits[0];
  return { node, login, name, device };
}
// --to: a linked person, or exactly one device by its name, login or person's name. By the last two it is the Mac the person chose for them.
export async function recipient(to) {
  const links = linkedPeople(), k = String(to).toLowerCase(), l = Object.hasOwn(links, k) && links[k], { peers } = status();
  if (l && peers.length && !peers.some(p => p.id === l.node)) throw new Error(`${l.name || k}'s device (${l.device}) is not in your tailnet any more. Find the one they use now in ${TOOL} people, then: ${TOOL} people link --confirm ${k} '<device>'`);
  if (l) return l;
  const hits = reachable().filter(p => letIn(p.login) && [p.device, p.login, p.name].some(x => x.toLowerCase() === k)), named = hits.some(p => p.device.toLowerCase() === k);
  const chosen = hits.filter(p => Object.values(links).some(x => x.chosen && x.node === p.id && x.login === p.login));
  return one(!named && chosen.length === 1 && hits.every(p => p.login === chosen[0].login) ? chosen : hits, to);
}

// --confirm comes first: the permission rules match on it. A question must not decide who gets the next one.
async function link(args) {
  const confirm = args[0] === '--confirm', [slug, device, ...more] = confirm ? args.slice(1) : args;
  if (!slug || !device || more.length || !/^[a-z0-9-]+$/.test(slug) || slug === 'index') throw new Error(USAGE);
  if (!fs.existsSync(path.join(P.base, 'people', `${slug}.md`))) {
    throw new Error(`no person node people/${slug}.md: create it as a hypothesis with base apply first`);
  }
  const to = await one(reachable().filter(p => isMac(p) && p.device.toLowerCase() === device.toLowerCase()), device); // a computer never gets a person's name
  const old = linkedPeople()[slug], seen = held();
  // Somebody else has this name already: what the person writes to them must not begin to go to another one.
  const other = !old && [...questions().map(m => m.from), ...listItems().map(i => i.to ?? i.from)].find(n => n && n.login !== to.login && slugOf(n) === slug);
  const why = old && old.node !== to.node ? `${slug} is linked to ${old.device}` : other ? `${slug} is ${other.name || other.login} (${other.login}, ${other.device}) until now` : seen && !old ? `this conversation has seen a question from ${seen.from.name || seen.from.login}` : null;
  if (why && !confirm) throw new Error(`${why}: use people link --confirm ${slug} ${q(device)}, so that the person confirms it`);
  writeJson(P.peopleState, { ...linkedPeople(), [slug]: { ...to, chosen: true } }); // chosen: the person said so, unlike in start.mjs
  out(`linked: ${slug} -> ${to.name} (${to.login}, ${to.device})`);
}
