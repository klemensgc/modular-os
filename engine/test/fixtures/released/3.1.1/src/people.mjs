// people: tailnet devices that run modularOS; people link: a base person -> one device.
import fs from 'node:fs';
import path from 'node:path';
import { P, TOOL, WIRE } from './paths.mjs';
import { readJson, writeJson, out } from './util.mjs';
import { peers, httpJson, isMac } from './tailnet.mjs';
import { reachable } from './why.mjs';
import { held } from './ask.mjs';

export const linkedPeople = () => readJson(P.peopleState, {});
export const hello = async p => (await httpJson(p, 'GET', '/v1/hello', null, 1500))?.json?.program === WIRE;
// A short name for a device's person: the linked one, else made from the name.
export const slugOf = n => Object.entries(linkedPeople()).find(([, p]) => p.node === n.node)?.[0]
  ?? ((n.name || n.login).normalize('NFKD').replace(/[\u0300-\u036f]/g, '').replace(/ł/gi, 'l').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'someone');
const USAGE = 'usage: people | people link [--confirm] <slug> <device>';

export async function peopleCommand([sub, ...rest] = []) {
  if (sub === 'link') return await link(rest);
  if (sub !== undefined) throw new Error(USAGE);
  const list = peers(), ok = await Promise.all(list.map(hello)), links = linkedPeople();
  const lines = list.filter((_, i) => ok[i]).map(p => {
    const slug = Object.keys(links).find(s => links[s].node === p.id);
    return `${p.name} | ${p.login} | ${p.device}${slug ? ` | linked: ${slug}` : ''}`;
  });
  out(...(lines.length ? lines : ['nobody in your tailnet answers with modularOS right now']));
}

// A Mac set up again leaves its old entry under the same name: the one that answers is meant.
async function one(hits, what) {
  hits = hits.filter(isMac); // a server on somebody's account is not that person
  if (hits.length > 1) { const ok = await Promise.all(hits.map(hello)); hits = hits.filter((_, i) => ok[i]); }
  if (hits.length !== 1) throw new Error(hits.length ? `${hits.length} devices match ${what}: name the device` : `no device ${what} in your tailnet (see ${TOOL} people)`);
  const { id: node, login, name, device } = hits[0];
  return { node, login, name, device };
}
// --to: a linked person, or exactly one device by its name, login or person's name.
export async function recipient(to) {
  const links = linkedPeople(), k = String(to).toLowerCase();
  return Object.hasOwn(links, k) ? links[k] : one(reachable().filter(p => [p.device, p.login, p.name].some(x => x.toLowerCase() === k)), to);
}

// --confirm comes first: the permission rules match on it. A question must not decide who gets the next one.
async function link(args) {
  const confirm = args[0] === '--confirm', [slug, device, ...more] = confirm ? args.slice(1) : args;
  if (!slug || !device || more.length || !/^[a-z0-9-]+$/.test(slug) || slug === 'index') throw new Error(USAGE);
  if (!fs.existsSync(path.join(P.base, 'people', `${slug}.md`))) {
    throw new Error(`no person node people/${slug}.md: create it as a hypothesis with base apply first`);
  }
  const to = await one(reachable().filter(p => p.device.toLowerCase() === device.toLowerCase()), device);
  const old = linkedPeople()[slug], q = held();
  const why = old && old.node !== to.node ? `${slug} is linked to ${old.device}` : q && !old ? `this conversation has seen a question from ${q.from.name || q.from.login}` : null;
  if (why && !confirm) throw new Error(`${why}: use people link --confirm ${slug} '${to.device}', so that the person confirms it`);
  writeJson(P.peopleState, { ...linkedPeople(), [slug]: to });
  out(`linked: ${slug} -> ${to.name} (${to.login}, ${to.device})`);
}
