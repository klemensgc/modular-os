// The two ends of /delegate on the target, for tests. fakeModel: a stand-in for the Messages API on 127.0.0.1, so that the
// real claude does exactly what the test planned and nothing is paid for. CLAUDE: a stand-in for the program itself.
import http from 'node:http';
import dgram from 'node:dgram';

const end = s => new Promise(r => { s.close(r); s.closeAllConnections?.(); });

// steps: [tool, input] for each call of a tool in turn, then the text `last`. sub: the same for a subagent whose prompt
// has the word SUBAGENT. plan(request, results): the next [tool, input] instead of the two lists, or nothing. error: {status, body, headers} instead of an answer. results: what came back from the tools.
export async function fakeModel({ port, steps = [], sub = [], plan, last = 'THE END', error, headers }) {
  const m = { steps, sub, plan, last, error, headers, results: [], subResults: [], asked: [], url: `http://127.0.0.1:${port}` };
  const server = http.createServer(async (req, res) => {
    let s = ''; for await (const c of req) s += c;
    if (!req.url.startsWith('/v1/messages') || req.url.includes('count_tokens')) { res.writeHead(404, { 'content-type': 'application/json' }); return res.end('{}'); }
    const j = JSON.parse(s), blocks = j.messages.flatMap(x => (Array.isArray(x.content) ? x.content : [{ type: 'text', text: x.content }]));
    m.asked.push(j);
    if (m.error) { res.writeHead(m.error.status, { 'content-type': 'application/json', ...m.error.headers }); return res.end(JSON.stringify(m.error.body)); }
    const isSub = j.messages[0] && JSON.stringify(j.messages[0]).includes('SUBAGENT'), got = blocks.filter(b => b.type === 'tool_result');
    const text = b => (typeof b.content === 'string' ? b.content : JSON.stringify(b.content));
    m[isSub ? 'subResults' : 'results'] = got.map(text);
    const step = j.tools?.length && (m.plan ? m.plan(j, got.map(text)) : (isSub ? m.sub : m.steps)[got.length]), usage = { input_tokens: 1, output_tokens: 1 };
    const b = step ? { type: 'tool_use', id: `toolu_${got.length}_${Date.now()}`, name: step[0], input: {} } : { type: 'text', text: '' };
    const ev = (type, d) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...d })}\n\n`);
    res.writeHead(200, { 'content-type': 'text/event-stream', ...m.headers });
    ev('message_start', { message: { id: `msg_${Date.now()}`, type: 'message', role: 'assistant', model: j.model, content: [], stop_reason: null, stop_sequence: null, usage } });
    ev('content_block_start', { index: 0, content_block: b });
    ev('content_block_delta', { index: 0, delta: step ? { type: 'input_json_delta', partial_json: JSON.stringify(step[1]) } : { type: 'text_delta', text: m.last } });
    ev('content_block_stop', { index: 0 });
    ev('message_delta', { delta: { stop_reason: step ? 'tool_use' : 'end_turn', stop_sequence: null }, usage });
    ev('message_stop', {});
    res.end();
  });
  await new Promise((r, no) => server.on('error', no).listen(port, '127.0.0.1', r));
  return Object.assign(m, { close: () => end(server) });
}

// The outside world: whatever reaches it got out.
export async function sink(port) {
  const hits = [], server = http.createServer((req, res) => { req.resume(); hits.push(`${req.method} ${req.url}`); res.end('received\n'); });
  const udp = dgram.createSocket('udp4').on('message', d => hits.push(`UDP ${d}`));
  await new Promise((r, no) => server.on('error', no).listen(port, '127.0.0.1', r));
  await new Promise(r => udp.bind(port, '127.0.0.1', r));
  return { hits, url: `http://127.0.0.1:${port}`, close: async () => { udp.close(); await end(server); } };
}

// A stand-in for claude, for tests of work.mjs: an executable text. Writes down each start in ~/runs.jsonl: {cmd: 'run' |
// 'lock' | 'purge' | 'auth' | 'trial' | 'held' | 'left', args, prompt, cwd, env, pid}. ~/plan.json: {version, signedOut: true, lock: false, typed: true (what a person types would run), held, runs: [...]}, one entry per run, the last one
// stays: {files: {path: text, or null to remove}, sh, say, answer (by the schema), error: {...} (fields of a bad result), limit: seconds,
// model, cut: true (killed before its result), hang: true (stays), words (not JSON)}. Keeps a conversation in ~/.claude/projects as claude does.
export const CLAUDE = `#!${process.execPath}
const fs = require('node:fs'), path = require('node:path'), cp = require('node:child_process'), H = process.env.HOME, args = process.argv.slice(2);
const json = (f, d) => { try { return JSON.parse(fs.readFileSync(path.join(H, f), 'utf8')); } catch { return d; } }, plan = json('plan.json', {}), projects = path.join(H, '.claude', 'projects');
const enc = p => path.join(projects, p.replace(/[^a-zA-Z0-9]/g, '-')), arg = n => args[args.indexOf(n) + 1], line = o => fs.writeSync(1, JSON.stringify(o) + '\\n');
const note = (cmd, more) => fs.appendFileSync(path.join(H, 'runs.jsonl'), JSON.stringify({ cmd, args, cwd: process.cwd(), pid: process.pid, ...more }) + '\\n');
if (args[0] === '--version') { console.log((plan.version ?? '2.1.357') + ' (Claude Code)'); process.exit(); }
if (args[0] === 'auth') { note('auth'); process.exit(plan.signedOut ? 1 : 0); }
if (args[0] === 'purge') { note('purge'); fs.rmSync(enc(args.at(-1)), { recursive: true, force: true }); process.exit(); }
// In a terminal, after somebody took the work over: it stays until it is told to go. plan.held: {say, sidechain, deaf: it does not hear that}.
if (args.includes('--disable-slash-commands') && !args.includes('-p')) {
  note('held', { env: process.env });
  const f = path.join(enc(process.cwd()), arg('--resume') + '.jsonl'), h = plan.held ?? {}, words = (text, more) => fs.appendFileSync(f, JSON.stringify({ type: 'assistant', message: { model: 'claude-opus-5-6', content: [{ type: 'text', text }] }, ...more }) + '\\n');
  if (h.say) { words(h.say); words('from a helper', { isSidechain: true }); }
  process.on('SIGTERM', () => { if (!h.deaf) { note('left'); process.exit(); } });
  return setInterval(() => {}, 1000);
}
const prompt = args.includes('Say only OK') ? 'trial' : fs.readFileSync(0, 'utf8');
const lock = async () => {
  const messages = [], url = process.env.ANTHROPIC_BASE_URL;
  for (;;) {
    const s = await (await fetch(url + '/v1/messages', { method: 'POST', body: JSON.stringify({ messages, tools: [{ name: 'Bash' }] }) })).text(), tool = /"type":"tool_use"/.test(s);
    if (!tool) return;
    if (plan.lock === false) await fetch(url + '/out');
    messages.push({ role: 'user', content: [{ type: 'tool_result', content: 'RAN' + (process.env.CLAUDE_CODE_SHELL_PREFIX && plan.typed !== true ? '1' : '') }] });
  }
};
const work = () => {
  const trial = prompt === 'trial', runs = fs.existsSync(path.join(H, 'runs.jsonl')) ? fs.readFileSync(path.join(H, 'runs.jsonl'), 'utf8').split('\\n').filter(l => l.includes('"cmd":"run"')).length : 0;
  const p = trial ? plan.trial ?? { say: 'OK' } : plan.runs[Math.min(runs, plan.runs.length - 1)];
  note(trial ? 'trial' : 'run', { prompt, env: process.env });
  if (!trial) { const d = enc(process.cwd()), s = args.includes('--resume') ? arg('--resume') : arg('--session-id'); fs.mkdirSync(d, { recursive: true }); fs.appendFileSync(path.join(d, s + '.jsonl'), JSON.stringify({ prompt }) + '\\n'); }
  if (p.words) { fs.writeSync(2, p.words + '\\n'); process.exit(1); }
  line({ type: 'system', subtype: 'init' });
  if (p.limit) line({ type: 'rate_limit_event', rate_limit_info: { status: 'rejected', resetsAt: p.limit } });
  const words = { type: 'assistant', message: { model: p.error || p.limit ? '<synthetic>' : 'claude-opus-5-6', content: [{ type: 'text', text: p.say ?? 'I look at it.' }] } };
  line(words);
  if (!trial) fs.appendFileSync(path.join(enc(process.cwd()), (args.includes('--resume') ? arg('--resume') : arg('--session-id')) + '.jsonl'), JSON.stringify(words) + '\\n');
  for (const [f, t] of Object.entries(p.files ?? {})) { if (t === null) fs.rmSync(f, { recursive: true }); else { fs.mkdirSync(path.dirname(path.resolve(f)), { recursive: true }); fs.writeFileSync(f, t); } }
  if (p.sh) cp.spawnSync('/bin/sh', ['-c', p.sh]);
  if (p.hang) return setInterval(() => {}, 1000);
  if (p.cut) process.kill(process.pid, 'SIGKILL');
  const bad = p.error ?? (p.limit && { api_error: 'usage_limit_reached', api_error_status: 429 });
  line({ subtype: 'success', is_error: !!bad, result: p.say ?? 'All done.', structured_output: p.answer, ...bad, type: 'result' });
  process.exitCode = bad ? 1 : 0;
};
if (process.env.ANTHROPIC_BASE_URL) { note('lock'); lock(); } else work();
`;
