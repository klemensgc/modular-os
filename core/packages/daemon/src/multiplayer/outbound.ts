/** Multiplayer: a refusal of a local action with its status and code (the routes turn it into a response), and the hash
 *  the second consent to a masked text carries. */
import { canonicalHash } from "./request-handler";

export class OutboundError extends Error {
  /** `extra`: fields the client needs next to the code (e.g. the masked text to confirm again). */
  constructor(readonly status: number, readonly code: string, readonly extra: Record<string, unknown> = {}) { super(code); }
}

/** The value a client sends back as `confirm` after the person read a masked text again: the hash of that text. */
export const confirmHashOf = (maskedText: string): string => canonicalHash({ masked: maskedText });
