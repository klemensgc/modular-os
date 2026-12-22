// people: tailnet devices that run modularOS; people link: a base person -> one device.
import fs from 'node:fs';
import path from 'node:path';
import { P, TOOL } from './paths.mjs';
import { readJson, writeJson, out } from './util.mjs';
import { peers, httpJson } from './tailnet.mjs';

export const linkedPeople = () => readJson(P.peopleState, {});
export const hello = async p => (await httpJson(p, 'GET', '/v1/hello', null, 1500))?.json?.program === TOOL;
const USAGE = 'usage: people | people link <slug> <device>';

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
  if (hits.length > 1) { const ok = await Promise.all(hits.map(hello)); hits = hits.filter((_, i) => ok[i]); }
  if (hits.length !== 1) throw new Error(hits.length ? `${hits.length} devices match ${what}: name the device` : `no device ${what} in your tailnet (see ${TOOL} people)`);
  const { id: node, login, name, device } = hits[0];
  return { node, login, name, device };
}
// --to: a linked person, or exactly one device by its name, login or person's name.
export async function recipient(to) {
  const links = linkedPeople(), k = String(to).toLowerCase();
  return Object.hasOwn(links, k) ? links[k] : one(peers().filter(p => [p.device, p.login, p.name].some(x => x.toLowerCase() === k)), to);
}

async function link([slug, device, ...more]) {
  if (!slug || !device || more.length || !/^[a-z0-9-]+$/.test(slug) || slug === 'index') throw new Error(USAGE);
  if (!fs.existsSync(path.join(P.base, 'people', `${slug}.md`))) {
    throw new Error(`no person node people/${slug}.md: create it as a hypothesis with base apply first`);
  }
  const to = await one(peers().filter(p => p.device.toLowerCase() === device.toLowerCase()), device);
  writeJson(P.peopleState, { ...linkedPeople(), [slug]: to });
  out(`linked: ${slug} -> ${to.name} (${to.login}, ${to.device})`);
}
