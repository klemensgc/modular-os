// The texts for agents (skills, home, AGENT.md) against the program: what they quote is what it prints, and the commands in
// them are the ones the permission rules ask about. Nothing here runs an agent.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { RULES } from '../src/permissions.mjs';

const read = f => fs.readFileSync(new URL(`../${f}`, import.meta.url), 'utf8');
const skill = n => read(`skills/${n}/SKILL.md`), SEND = ['ask', 'send-file', 'superagent'];
const asks = cmd => RULES.ask.some(r => new RegExp(`^${r.slice(5, -1).split('*').map(x => x.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('.*')}$`).test(cmd));
const words = s => s.trim().split(/\s+/).length;

test('the skills know every line of `modularos people`, and say to whom it went by name and computer', () => {
  const people = read('src/people.mjs');
  for (const [says, where] of [['linked: ', SEND], ['not answering now', SEND], ['No answer from modularOS now', ['ask', 'send-file']], ['asked today, files: --re', ['send-file', 'superagent']]]) {
    assert.ok(people.includes(says), says);
    for (const n of where) assert.ok(skill(n).includes(says), `${n}: ${says}`);
  }
  for (const n of ['ask', 'superagent']) assert.ok(skill(n).includes('Asked <name> on <device>.'), n);
  for (const n of ['send-file', 'superagent']) assert.ok(skill(n).includes('Sent <file> to <name> (<device>).'), n);
  assert.ok(words(skill('ask')) < 900 && words(skill('send-file')) < 650, 'the skills stay short');
});

test('a file to somebody who asked today, and another Mac of a person: one form in every skill, and the client asks', () => {
  for (const n of ['send-file', 'superagent']) {
    const file = /`(modularos file send --re <id> --to [^`]*)`/.exec(skill(n))[1];
    assert.equal(file, "modularos file send --re <id> --to '<slug or device>' '<path>'", n);
    assert.ok(asks(file) && !asks(file.replace('--re <id> ', '')));
    assert.ok(skill(n).includes('<Name> asked you something today. Send them <file>?'), n);
  }
  for (const n of SEND) {
    const link = /`(modularos people link [^`]*)`/.exec(skill(n))[1];
    assert.equal(link, "modularos people link --confirm <slug> '<device>'", n);
    assert.ok(asks(link));
    // People call their computers "Ben's Mac": without this the command breaks, or runs what the name says.
    assert.ok(skill(n).split(link)[0].split('## Sending').at(-1).includes("an apostrophe as `'\\''`"), `${n}: the apostrophe`);
    assert.ok(skill(n).includes("No `linked:` on their lines: `--to '<device>'`"), `${n}: nobody to link yet`);
  }
});

test('the first conversation says what the program says about the network', () => {
  const home = read('home/INSTRUCTIONS.md'), start = read('src/start.mjs');
  for (const field of ['networkNote', 'alone']) assert.ok(home.includes(`\`${field}\``) && start.includes(field), field);
  for (const n of ['no-tailscale', 'signed-out', 'needs-approval']) assert.ok(home.includes(`\`${n}\``) && read('src/tailnet.mjs').includes(`'${n}'`), n);
});

test('installing: hooks are named before and after, without a question; the last message stays under 120 words', () => {
  const agent = read('AGENT.md'), [before, after] = [/^> I'm adding.*$/m, /^> modularOS works.*$/m].map(re => re.exec(agent)[0].slice(2));
  assert.ok(before.includes('hooks') && before.includes('Click Allow') && !before.includes('?'), before);
  assert.match(agent, /go on without waiting for a reply/);
  assert.ok(after.includes('(it sees your agents through hooks)') && after.endsWith('Start a new conversation before you type `/ask`.'), after);
  assert.ok(words(after) <= 120, `${words(after)} words`);
  assert.match(agent, /modularos people` once/);
  assert.match(agent, /a 1\.x one does not/);
});
