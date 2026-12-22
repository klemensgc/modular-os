// The first conversation. start --json: everything its one message needs, in one call, nothing saved.
// start --yes: after the person's yes, connects the people it found and collects the prompts.
import fs from 'node:fs';
import { P, TOOL } from './paths.mjs';
import { readJson, writeJson, out, testEnv } from './util.mjs';
import { collect, measure } from './collect.mjs';
import { applyChanges, reindex } from './base.mjs';
import { status, trusted } from './tailnet.mjs';
import { hello, linkedPeople, slugOf } from './people.mjs';
import { installedClient } from './open.mjs';

const isMac = p => !p.os || /mac/i.test(p.os);
async function around() {
  const st = status(), list = st.peers.filter(trusted), ok = await Promise.all(list.map(hello));
  const mine = p => p.login === st.self?.login, seen = new Set(), short = ({ name, login, device }) => ({ name: name || login, device });
  // One entry per person: their first Mac that answers.
  const people = list.filter((p, i) => ok[i] && !mine(p) && !seen.has(p.login) && seen.add(p.login)).map(p => ({ slug: slugOf({ ...p, node: p.id }), node: p.id, login: p.login, ...short(p) }));
  return { network: st.network, people, otherMacs: list.filter(p => mine(p) && isMac(p)).map(p => p.device),
    without: list.filter((p, i) => !ok[i] && !mine(p) && isMac(p) && !seen.has(p.login)).map(short) };
}

export async function start(args = []) {
  const usage = `usage: ${TOOL} start --json | start --yes [--skip <person>]... [--include-unknown]`, skip = [], init = ['--init'];
  if (args.join() === '--json') {
    const { network, people, otherMacs, without } = await around(), { conversations, projects, excluded, unknownFolder } = measure();
    return out(JSON.stringify({ alreadyStarted: !!readJson(P.collectState, null)?.initialised, client: installedClient(), network,
      people: people.map(({ slug, name, device }) => ({ slug, name, device })), otherMacs, withoutModularOS: without,
      conversations, projects: projects.length, mostActive: projects.slice(0, 10).map(p => p.folder), skippedByExclusions: excluded, withoutFolder: unknownFolder,
      app: fs.existsSync(testEnv('MODULAROS_ENGINE_APP') ?? '/Applications/moduleONE.app') }, null, 2));
  }
  if (args[0] !== '--yes') throw new Error(usage);
  for (let i = 1; i < args.length; i++) {
    if (args[i] === '--include-unknown') init.push(args[i]); else if (args[i] === '--skip' && args[i + 1]) skip.push(args[++i].toLowerCase()); else throw new Error(usage);
  }
  const links = linkedPeople(), people = (await around()).people.filter(p => ![p.slug, p.name.toLowerCase()].some(x => skip.includes(x)));
  const added = people.filter(p => !Object.hasOwn(links, p.slug));
  // Two people under one name: the second stays reachable by the device's name.
  for (const { slug, node, login, name, device } of added) links[slug] ??= { node, login, name, device };
  applyChanges({ nodes: added.filter((p, i) => added.findIndex(x => x.slug === p.slug) === i && !fs.existsSync(`${P.base}/people/${p.slug}.md`))
    .map(p => ({ path: `people/${p.slug}.md`, type: 'person', state: `${p.name} works with the person at this Mac and can be asked through modularOS (${p.device}).` })) });
  writeJson(P.peopleState, links);
  reindex();
  out(people.length ? `connected: ${people.map(p => p.name).join(', ')}` : 'connected: nobody yet');
  collect(init);
}
