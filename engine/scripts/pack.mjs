// Puts together the two files a release carries: modularos-engine-<version>.tar.gz and modularos-engine.json.
//
//   node scripts/pack.mjs --out <dir> --helper <Helper.app> --sign-update <Sparkle's sign_update> [-- <its options>]
//
// Helper.app comes from scripts/build-helper.sh --sign, notarised and stapled. sign_update reads the private
// key from this Mac's keychain; its options (--account, --ed-key-file) follow after --. Without --helper or
// --sign-update the package is only for trying things out here: Macs refuse an unsigned one.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { signed } from '../src/update.mjs';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const fail = m => { console.error(`pack: ${m}`); process.exit(1); };
const run = (cmd, args, env = {}) => { const r = spawnSync(cmd, args, { encoding: 'utf8', env: { ...process.env, ...env } }); return r.status === 0 ? r.stdout : fail(`${path.basename(cmd)}: ${r.stderr || r.error?.message}`); };
const argv = process.argv.slice(2), dash = argv.indexOf('--'), extra = dash < 0 ? [] : argv.splice(dash).slice(1), opt = {};
for (let i = 0; i < argv.length; i += 2) {
  if (!['--out', '--helper', '--sign-update'].includes(argv[i]) || !argv[i + 1]) fail('usage: pack.mjs --out <dir> [--helper <Helper.app>] [--sign-update <tool> [-- <options>]]');
  opt[argv[i].slice(2)] = path.resolve(argv[i + 1]);
}
if (!opt.out) fail('--out is missing');

// People update on different days: a package that cannot talk to every released version is not made.
const old = opt['sign-update'] && spawnSync(process.execPath, ['--test', path.join(ROOT, 'test', 'released.test.mjs')], { encoding: 'utf8' });
if (old && old.status !== 0) fail(`this version does not work with a released one:\n${old.stdout}`);

const { version } = JSON.parse(fs.readFileSync(path.join(ROOT, 'package.json'), 'utf8')), stage = fs.mkdtempSync(path.join(os.tmpdir(), 'modularos-pack-'));
try {
  // The same layout as the installed program folder, so that an update can replace it as a whole.
  for (const n of ['src', 'skills', 'home', 'package.json', 'LICENSE', 'scripts/app-install.sh', 'scripts/box.mjs']) {
    fs.cpSync(path.join(ROOT, n), path.join(stage, n), { recursive: true, filter: f => path.basename(f) !== '.DS_Store' });
  }
  if (opt.helper) {
    run('/usr/bin/codesign', ['--verify', '--strict', opt.helper]);
    if (opt['sign-update']) run('/usr/bin/xcrun', ['stapler', 'validate', '-q', opt.helper]); // notarised
    if (opt['sign-update'] && !/TeamIdentifier=THF3K3B48Q/.test(spawnSync('/usr/bin/codesign', ['-dv', opt.helper], { encoding: 'utf8' }).stderr)) fail('Helper.app is not signed with the Developer ID of the release');
    run('/usr/bin/ditto', [opt.helper, path.join(stage, 'Helper.app')]);
  } else if (opt['sign-update']) fail('a signed package needs --helper');
  fs.mkdirSync(opt.out, { recursive: true });
  const name = `modularos-engine-${version}.tar.gz`, file = path.join(opt.out, name);
  run('/usr/bin/tar', ['--no-xattrs', '--no-mac-metadata', '-czf', file, '-C', stage, ...fs.readdirSync(stage).sort()], { COPYFILE_DISABLE: '1' });
  const data = fs.readFileSync(file);
  let ed = '';
  if (opt['sign-update']) {
    ed = /edSignature="([A-Za-z0-9+/]{86}==)"/.exec(run(opt['sign-update'], [...extra, file]))?.[1] ?? fail('sign_update printed no signature');
    if (!signed(data, ed)) fail('the signature does not match the public key in src/update.mjs');
  }
  fs.writeFileSync(path.join(opt.out, 'modularos-engine.json'), JSON.stringify({ v: 1, version,
    url: `https://github.com/klemensgc/modular-os/releases/download/v${version}/${name}`, sha256: crypto.createHash('sha256').update(data).digest('hex'), ed, minMacOS: '14.0' }, null, 2) + '\n');
  // The next versions are tried against this one: commit it once the release is out.
  if (ed) for (const n of ['src', 'skills', 'home', 'package.json', 'scripts']) fs.cpSync(path.join(stage, n), path.join(ROOT, 'test', 'fixtures', 'released', version, n), { recursive: true });
  console.log(`${file} (${data.length} bytes)${ed ? '' : ': NOT signed, for tests only'}${opt.helper ? '' : ', without Helper.app'}`);
} finally { fs.rmSync(stage, { recursive: true, force: true }); }
