// Why something has not arrived yet: item.hold, and the one place with the sentences about it. Only
// `offline` may say that somebody is away or could not be reached.
import { status, trusted } from './tailnet.mjs';

// code: what the other Mac answered, null when nothing did. No value: it answered something else (it does
// not know this Mac, or has no such question), and no sentence here would be true.
export function holdOf(code, kind, peer, self) {
  if (code !== null) return code === 428 ? 'accept' : code === 429 && kind === 'question' ? 'busy' : code === 404 && kind === 'question' ? 'silent' : undefined;
  return self?.online === false ? 'self' : peer.online ? 'silent' : 'offline';
}

// [now, when it goes out, after a day, what then]
function texts(it) {
  const n = it.to?.name || it.to?.device, mac = `${n}'s Mac`, dev = `${mac} (${it.to?.device})`, again = 'It can be sent again';
  return {
    offline: [`${n} isn't on the network`, `as soon as ${n} is back`, `${dev} could not be reached for 24 hours`, `You will hear when ${n} is back`],
    silent: [`${mac} is on the network, but modularOS doesn't answer there`, 'as soon as it does', `modularOS did not answer on ${dev} for 24 hours`, 'It may be turned off there, or an older version. You will hear when it answers'],
    accept: [`${n} has to accept your files first`, 'by itself then', `${n} did not accept ${it.name} within 24 hours`, again],
    busy: [`${n} has too many open questions from you`, `as soon as ${n} closes some`, `${n} had too many open questions from you for 24 hours`, again],
    self: ["this Mac isn't on the network", 'as soon as it is', '24 hours passed while this Mac was asleep or not on the network', again],
  }[it.hold] ?? [`it has not got through to ${mac} yet`, 'as soon as it can', `it did not get through to ${mac} in 24 hours`, again];
}
export const why = it => { const [now, next] = texts(it); return `${now}. It goes out ${next}`; };
// The day's sentence stays in item.note: hold goes on changing with what stops it now.
export const lateNote = it => { const [, , day, then] = texts(it); return `Not delivered: ${day}. ${then}.`; };

// The Macs a thing can go to; with this Mac off the network nobody "left" it.
export function reachable() {
  const s = status();
  if (s.self) return s.peers.filter(trusted);
  throw new Error("this Mac isn't on the network: turn Tailscale on, then try again");
}
