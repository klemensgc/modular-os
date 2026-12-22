/** Multiplayer: the prompt another Mac of ours sent, as it is typed here. The header carries a random tag per task, by
 *  which the answer is found. A prompt longer than the terminal allows keeps its text only in a file. */
import { randomBytes } from "node:crypto";
import { PROMPT_MAX_HOST, PROMPT_MAX_TERMINAL_APP } from "./constants";

const B32 = "abcdefghijklmnopqrstuvwxyz234567";
/** 12 random base32 characters. */
export function newMarker(): string {
  const b = randomBytes(12);
  let s = "";
  for (let i = 0; i < 12; i++) s += B32[b[i] & 31];
  return s;
}

const oneLine = (s: string): string => s.replace(/[\r\n\t]+/g, " ").replace(/\s{2,}/g, " ").trim();

export interface OwnPromptInput {
  marker: string;
  /** Display name of the controlling Mac. */
  fromName: string;
  text: string;
  requestFile: string;
  terminalApp: boolean;
}

/** Stage 1c: a prompt from another Mac of the same person. It is the owner's own instruction, so it is sent as is under a header that names the Mac and carries the marker the answer is read by. */
export function ownPrompt(p: OwnPromptInput): string {
  const tag = `MP-${p.marker}`;
  if (p.terminalApp) {
    const line = oneLine(`[modularOS ${tag}] From your Mac ${p.fromName}: ${p.text}`);
    return line.length <= PROMPT_MAX_TERMINAL_APP ? line
      : oneLine(`[modularOS ${tag}] From your Mac ${p.fromName}: read ${p.requestFile} and do what it says.`).slice(0, PROMPT_MAX_TERMINAL_APP);
  }
  const inline = [`[modularOS] From your Mac ${p.fromName} (${tag})`, p.text].join("\n");
  if (inline.length <= PROMPT_MAX_HOST + 200) return inline;
  return [`[modularOS] From your Mac ${p.fromName} (${tag})`, `Read ${p.requestFile} and do what it says.`].join("\n");
}
