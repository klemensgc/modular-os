// A stand-in for claude and codex, for tests: an executable text that writes down how it was started (~/calls.jsonl).
// Answers by plan.json, one entry per call; the last one stays. ok: a node named after the batch, with its first prompt as the source.
export const CLIENT = `#!${process.execPath}
const fs = require('node:fs'), path = require('node:path'), H = process.env.HOME;
const args = process.argv.slice(2), prompt = fs.readFileSync(0, 'utf8'), file = path.join(H, 'calls.jsonl');
fs.appendFileSync(file, JSON.stringify({ client: path.basename(process.argv[1]), args, prompt, cwd: process.cwd(), env: process.env }) + '\\n');
const plan = JSON.parse(fs.readFileSync(path.join(H, 'plan.json'), 'utf8')), i = fs.readFileSync(file, 'utf8').trim().split('\\n').length;
const p = plan[Math.min(i, plan.length) - 1], batch = /^batch: (\\w+)$/m.exec(prompt)[1], src = /<<<PROMPTS\\n\\[(\\w{8})\\]/.exec(prompt)[1];
const nodes = p.nodes ?? [{ path: 'projects/n' + batch + '.md', type: 'project', status: 'confirmed', sources: [src], state: 'A project.' }];
const say = p.text ?? 'Here it is:\\n' + JSON.stringify({ nodes, ...p.more });
setTimeout(() => {
  if (p.touch) fs.appendFileSync(path.join(H, p.touch), '- one more\\n');
  if (p.err || p.out) { process.stderr.write(p.err ?? ''); process.stdout.write(p.out ?? ''); process.exitCode = 1; return; }
  const o = args.indexOf('-o');
  if (o >= 0) fs.writeFileSync(args[o + 1], say); else process.stdout.write(JSON.stringify({ is_error: false, result: say }));
}, p.ms ?? 0);
`;
