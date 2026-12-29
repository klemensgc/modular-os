// The first conversation. start --json: everything its one message needs, in one call, nothing saved.
// start --yes: after the person's yes, connects the people it found and collects the prompts.
import fs from 'node:fs';
import { P, TOOL } from './paths.mjs';
import { readJson, writeJson, out } from './util.mjs';
import { collect, measure } from './collect.mjs';
import { applyChanges, reindex } from './base.mjs';
import { status, trusted, isMac, alone } from './tailnet.mjs';
import { hello, linkedPeople, slugOf, plain } from './people.mjs';
import { noPeople } from './why.mjs';
import { installedClient, appPath } from './open.mjs';

async function around() {
  const st = status(), list = st.peers.filter(trusted), ok = await Promise.all(list.map(hello));
  const mine = p => p.login === st.self?.login, short = ({ name, login, device }) => ({ name: name || login, device });
  // One entry per person: of their Macs that answer the one with their first name, else the first one.
  const theirs = Map.groupBy(list.filter((p, i) => ok[i] && isMac(p) && !mine(p)), p => p.login), words = s => plain(s).split(/[^a-z0-9]+/).filter(Boolean);
  const named = p => words(p.name)[0]?.length > 1 && words(p.device).some(w => w.startsWith(words(p.name)[0]));
  const people = [...theirs.values()].map(all => all.find(named) ?? all[0]).map(p => ({ slug: slugOf({ ...p, node: p.id }), node: p.id, login: p.login, ...short(p) }));
  return { network: st.network, alone: alone(st), networkNote: noPeople(st), people, otherMacs: list.filter(p => mine(p) && isMac(p)).map(p => p.device),
    without: list.filter((p, i) => !ok[i] && !mine(p) && isMac(p) && !theirs.has(p.login)).map(short) };
}

export async function start(args = []) {
  const usage = `usage: ${TOOL} start --json | start --yes [--skip <person>]... [--include-unknown]`, skip = [], init = ['--init'];
  if (args.join() === '--json') {
    const { network, alone, networkNote, people, otherMacs, without } = await around(), { conversations, projects, excluded, unknownFolder } = measure();
    return out(JSON.stringify({ alreadyStarted: !!readJson(P.collectState, null)?.initialised, client: installedClient(), network, alone, networkNote, shared: readJson(P.listenerState, {}).shared,
      people: people.map(({ slug, name, device }) => ({ slug, name, device })), otherMacs, withoutModularOS: without,
      conversations, projects: projects.length, mostActive: projects.slice(0, 10), skippedByExclusions: excluded, withoutFolder: unknownFolder,
      app: fs.existsSync(appPath()) }, null, 2));
  }
  if (args[0] !== '--yes') throw new Error(usage);
  for (let i = 1; i < args.length; i++) {
    if (args[i] === '--include-unknown') init.push(args[i]); else if (args[i] === '--skip' && args[i + 1]) skip.push(args[++i].toLowerCase()); else throw new Error(usage);
  }
  const links = linkedPeople(), { people: found, networkNote } = await around(), people = found.filter(p => ![p.slug, p.name.toLowerCase()].some(x => skip.includes(x)));
  const added = people.filter(p => !Object.hasOwn(links, p.slug));
  // Two people under one name: the second stays reachable by the device's name.
  for (const { slug, node, login, name, device } of added) links[slug] ??= { node, login, name, device };
  applyChanges({ nodes: added.filter((p, i) => added.findIndex(x => x.slug === p.slug) === i && !fs.existsSync(`${P.base}/people/${p.slug}.md`))
    .map(p => ({ path: `people/${p.slug}.md`, type: 'person', state: `${p.name} works with the person at this Mac and can be asked through modularOS.` })) });
  writeJson(P.peopleState, links);
  reindex();
  out(people.length ? `connected: ${people.map(p => p.name).join(', ')}` : 'connected: nobody yet', ...[networkNote].filter(Boolean));
  collect(init);
}
