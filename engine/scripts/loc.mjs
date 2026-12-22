// Budget lines: non-empty, non-comment lines in src/, helper/ and install.sh. Exit 1 above the limit.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const LIMIT = 2800;
const root = process.argv[2] || path.dirname(path.dirname(fileURLToPath(import.meta.url)));

function files(p) {
  if (!fs.existsSync(p)) return [];
  if (fs.statSync(p).isFile()) return [p];
  if (p === path.join(root, 'helper', 'build')) return []; // build output (scripts/build-helper.sh), not source
  return fs.readdirSync(p).sort().flatMap(n => files(path.join(p, n)));
}

function count(file) {
  const hash = /\.(sh|bash)$/.test(file) || path.basename(file) === 'install.sh';
  let n = 0, block = false;
  for (let line of fs.readFileSync(file, 'utf8').split('\n')) {
    line = line.trim();
    if (block) {
      const end = line.indexOf('*/');
      if (end < 0) continue;
      block = false;
      line = line.slice(end + 2).trim();
    }
    if (!hash && line.startsWith('/*')) {
      const end = line.indexOf('*/', 2);
      if (end < 0) { block = true; continue; }
      line = line.slice(end + 2).trim();
    }
    if (!line || (hash ? line.startsWith('#') : line.startsWith('//'))) continue;
    n++;
  }
  return n;
}

const list = ['src', 'helper', 'install.sh'].flatMap(p => files(path.join(root, p)));
let total = 0;
for (const f of list) {
  const n = count(f);
  total += n;
  console.log(`${String(n).padStart(5)}  ${path.relative(root, f)}`);
}
console.log(`${String(total).padStart(5)}  total (limit ${LIMIT})`);
if (total > LIMIT) process.exit(1);
