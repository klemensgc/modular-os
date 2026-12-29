// Why something has not arrived yet: item.hold, and the one place with the sentences about it. Only
// `offline` may say that a computer is away or could not be reached.
import { status, trusted, isShared, account, alone } from './tailnet.mjs';

// code: what the other Mac answered, null when nothing did. No value: it answered something else (it does
// not know this Mac, or has no such question), and no sentence here would be true.
export function holdOf(code, kind, peer, self) {
  if (code !== null) return code === 'old' ? code : code === 428 ? 'accept' : code === 429 && kind === 'question' ? 'busy' : code === 404 && kind === 'question' ? 'silent' : undefined;
  return self?.online === false ? 'self' : peer.online ? 'silent' : 'offline';
}

const here = `this ${process.platform === 'linux' ? 'computer' : 'Mac'}`;
// [now, when it goes out, after three days, what then]
function texts(it) {
  const n = it.to?.name || it.to?.device, box = isShared(it.to?.login), mac = box ? n : `${n}'s Mac`, dev = box ? n : `${mac} (${it.to?.device})`, again = 'It can be sent again';
  return {
    offline: [`${dev} isn't on the network`, 'as soon as it is back', `${dev} could not be reached for 3 days`, 'You will hear when it is back'], // the computer: its person may sit at another one
    box: [`${mac} doesn't answer. It waits in your team's mailbox and arrives when that Mac is back, also while this Mac is off`, '', `it waited in your team's mailbox for 3 days, but ${mac} has not said that it took it`, again],
    pull: [`it must not go out any more, but your team's mailbox doesn't answer, so the copy there is still to be taken back. ${mac} may get it before that`, ''],
    silent: [`${mac} is on the network, but modularOS doesn't answer there`, 'as soon as it does', `modularOS did not answer on ${dev} for 3 days`, 'It may be turned off there, or an older version. You will hear when it answers'],
    accept: [`${n} has to accept ${it.kind === 'file' ? 'your files' : 'this computer'} first`, 'by itself then', `${n} did not accept ${it.name ?? 'this computer'} within 3 days`, again],
    old: [`${n} needs modularOS 3.4.0 to get this`, 'as soon as it is there', `${n} did not get modularOS 3.4.0 within 3 days`, again],
    busy: [`${n} has too many open questions from you`, `as soon as ${n} closes some`, `${n} had too many open questions from you for 3 days`, again],
    self: [`${here} isn't on the network`, 'as soon as it is', `3 days passed while ${here} was asleep or not on the network`, again],
  }[it.pull && it.hold === 'box' ? 'pull' : it.hold] ?? [`it has not got through to ${mac} yet`, 'as soon as it can', `it did not get through to ${mac} in 3 days`, again];
}
export const why = it => { const [now, next] = texts(it); return next ? `${now}. It goes out ${next}` : now; };
// The last sentence stays in item.note: hold goes on changing with what stops it now.
export const lateNote = it => { const [, , end, then] = texts(it); return `Not delivered: ${end}. ${then}.`; };

// For the app, beside the thing itself: why it is not there. Without what happens then: a button says that.
export const whyNot = it => (it.state === 'approved' ? (it.hold || it.lastTry ? why(it) : undefined) : it.state === 'undelivered' ? (it.note || lateNote(it)).replace(/ (It can be sent again|You will hear when .*|It may be turned off there.*)\.$/, '')
  : it.state === 'withdrawn' ? it.note : undefined);

// The Macs a thing can go to; with this Mac off the network nobody "left" it.
export function reachable() {
  const s = status();
  if (s.self) return s.peers.filter(trusted);
  throw new Error(noPeople(s));
}

// Why nobody can be asked from here and what helps, or nothing. The one place with these sentences.
export function noPeople(st) {
  const Here = here.replace('t', 'T');
  if (st.network === 'needs-approval') return `${Here} is waiting for approval in Tailscale. Ask whoever runs your team's Tailscale to approve you and ${here}.`;
  if (!st.self) return st.network === 'no-tailscale' ? `Tailscale is not on ${here}. You and your teammates need it, in the same network: https://tailscale.com/download` : `Tailscale is off or signed out on ${here}. Open Tailscale and turn it on.`;
  return alone(st) && `You see no teammate's Mac in Tailscale. ${Here} is ${st.self.device}, signed in as ${account(st.self)}${st.tailnet ? `, network ${st.tailnet}` : ''}. Ask whoever runs your team's Tailscale if this is the right network and if you are approved.`;
}
