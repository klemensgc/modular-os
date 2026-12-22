// Copies of files that are on their way. The background process may not read Desktop, Documents or
// Downloads (macOS asks per program), so the conversation leaves it a copy; on APFS that takes no space.
import fs from 'node:fs';
import path from 'node:path';
import { P } from './paths.mjs';

const slot = (it, i) => path.join(P.outbox, it.id, String(i), path.basename(it.name ?? it.attachments[i]));
export function keep(it, files) {
  for (const [i, f] of files.entries()) {
    fs.mkdirSync(path.dirname(slot(it, i)), { recursive: true, mode: 0o700 });
    fs.copyFileSync(f, slot(it, i), fs.constants.COPYFILE_FICLONE);
    fs.chmodSync(slot(it, i), 0o600);
  }
}
// An item approved before 3.0 has no copy: the original then.
export const copyOf = (it, i) => (fs.existsSync(slot(it, i)) ? slot(it, i) : it.attachments[i]);
export const forget = id => fs.rmSync(path.join(P.outbox, id), { recursive: true, force: true });
