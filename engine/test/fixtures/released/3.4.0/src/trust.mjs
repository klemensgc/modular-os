// Trusted people: a text question from them may be answered without the person's yes (`answer auto`).
// Adding one is the person's decision: Claude Code and Codex ask first (permissions.mjs). Files never go this way.
import { P } from './paths.mjs';
import { readJson, writeJson, out, now } from './util.mjs';
import { recipient, slugOf } from './people.mjs';
import { isShared } from './tailnet.mjs';

const read = () => readJson(P.trust, {});
// By device and login, never by a name alone.
export const trusts = n => Object.values(read()).some(t => t.node === n.node && t.login === n.login);

export async function trustCommand([sub, person, ...rest] = []) {
  const all = read(), names = Object.keys(all);
  if (sub === 'list' && !person) return out(...(names.length ? names.map(s => `${s} (${all[s].login}), since ${all[s].at.slice(0, 10)}`) : ['nobody is trusted: every answer needs your yes']));
  if (sub === 'add' && person && rest.join() === '--answers') {
    const to = await recipient(person), slug = slugOf(to);
    if (isShared(to.login)) throw new Error(`${to.name} is a shared computer: anyone could be asking, so every answer needs a yes`);
    writeJson(P.trust, { ...all, [slug]: { node: to.node, login: to.login, at: now().toISOString() } });
    return out(`trusted: ${to.name || slug} (${to.login}, ${to.device}). Text answers to them go out without a yes; files still ask. Undo: trust remove ${slug}`);
  }
  if (sub === 'remove' && person && !rest.length) {
    const slug = names.find(s => [s, all[s].login].includes(person.toLowerCase())) ?? slugOf(await recipient(person));
    if (!all[slug]) throw new Error(`${person} is not trusted (see trust list)`);
    delete all[slug];
    writeJson(P.trust, all);
    return out(`no longer trusted: ${slug}`);
  }
  throw new Error('usage: trust add <person> --answers | trust remove <person> | trust list');
}
