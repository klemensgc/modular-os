// Preloaded into the programs of the package: they take this computer, also a Mac, for Ubuntu where nothing is there yet for
// the closed room of /delegate: neither its programs nor the permission.
import fs from 'node:fs';
import path from 'node:path';
import { syncBuiltinESMExports } from 'node:module';

Object.defineProperty(process, 'platform', { value: 'linux' });
const read = fs.readFileSync, exists = fs.existsSync;
fs.readFileSync = (f, ...a) => (f === '/proc/sys/kernel/apparmor_restrict_unprivileged_userns' ? '1\n' : read(f, ...a));
fs.existsSync = f => path.basename(String(f)) !== 'bwrap' && exists(f);
syncBuiltinESMExports();
