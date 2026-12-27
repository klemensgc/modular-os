/** Ochrona pełnego okna (WP-OKNO.md, punkt 3.6): kod jednorazowy, ciasteczko i bramka tras.
 *
 *  Kto może kliknąć „Allow” albo otworzyć rozmowę, może uruchomić program, więc bramka jest domyślnie zamknięta: trasa
 *  spoza spisu otwartych wymaga ciasteczka okna, także ta, którą ktoś dopisze później. Trasy `/api/window/*` przechodzą
 *  przez nią zawsze, wszystkie pozostałe tylko przy `MC_DOCK_WINDOW=1` (jedynym klientem usługi jest wtedy okno). */
import { randomBytes } from "node:crypto";
import { readFile, readlink, realpath } from "node:fs/promises";
import type { IncomingMessage } from "node:http";
import { basename } from "node:path";
import type { PeerInfo } from "./peer-guard";

/** Kod żyje tyle i działa raz. */
export const WINDOW_CODE_MS = 30_000;
const COOKIE = "mo_window";
/** Kody i ciasteczka żyją tylko w pamięci; ponad limit wypada najstarsze. */
const KEEP = 64;

/** `window` = okno programu, pełne prawa; `browser` = zwykła przeglądarka, tylko do czytania. */
export type WindowIn = "window" | "browser";
export type WindowRefusal = "window-token" | "origin" | "agent-caller" | "peer-unknown";

/** Bez ciasteczka: strona bez danych, wejście z kodem, zdolności i skrócony stan. */
export const WINDOW_OPEN: ReadonlySet<string> = new Set(["GET /window", "GET /window/enter", "GET /api/health", "GET /api/capabilities",
  "GET /api/window", "POST /api/window/code", "POST /api/window/enter"]);
/** Z ciasteczkiem `browser`: dodatkowo odczyt pliku superagenta (pełne `GET /api/window` wybiera sama trasa). */
export const WINDOW_READ: ReadonlySet<string> = new Set(["GET /api/window/note"]);
/** Haki agentów mają własną ochronę (bez `Origin`, znacznik, numer prośby). Sekrety, polecenie agenta, multiplayer
 *  i telemetria mają ją także, ale serwer oddaje je do ich tras jeszcze przed bramką. */
export const WINDOW_OWN_GUARD = ["/hook/", "/api/hooks/"] as const;

export const isWindowApi = (path: string): boolean => path === "/api/window" || path.startsWith("/api/window/");

/** Człowiek przy tym komputerze: agent i nieustalony klient dostają odmowę wszędzie, gdzie trasa coś robi. */
export function humanRefusal(peer: PeerInfo): WindowRefusal | null {
  return peer.kind === "human" ? null : peer.kind === "agent" ? "agent-caller" : "peer-unknown";
}

/** Linux: o kod prosi tylko program okna z tej samej instalacji co usługa. Proces, który odciął się od agenta (`setsid`,
 *  `env -i`), nie dostaje go więc zwykłym `curl`. Kto podszyje się pod program okna, tego to nie zatrzyma (punkt 3.6). */
export async function isWindowProgram(pid: number | null, program: string, proc = "/proc"): Promise<boolean> {
  const exe = await readlink(`${proc}/${pid}/exe`).catch(() => ""), file = (await readFile(`${proc}/${pid}/cmdline`, "utf8").catch(() => "")).split("\0")[1], real = (p: string) => realpath(p).catch(() => null);
  return /^python3[\d.]*$/.test(basename(exe)) && !!file?.startsWith("/") && await real(file) !== null && await real(file) === await real(program);
}

function keep<V>(map: Map<string, V>, key: string, value: V): void {
  while (map.size >= KEEP) map.delete(map.keys().next().value!);
  map.set(key, value);
}

export class WindowAccess {
  private readonly codes = new Map<string, { in: WindowIn; until: number }>();
  private readonly cookies = new Map<string, WindowIn>();

  constructor(private readonly now: () => number = Date.now) {}

  code(kind: WindowIn): string {
    const code = randomBytes(24).toString("base64url");
    keep(this.codes, code, { in: kind, until: this.now() + WINDOW_CODE_MS });
    return code;
  }

  /** Wymiana kodu na ciasteczko; null = zużyty, wygasły albo zmyślony. */
  enter(code: unknown): { in: WindowIn; cookie: string } | null {
    const hit = typeof code === "string" ? this.codes.get(code) : undefined;
    if (!hit) return null;
    this.codes.delete(code as string);
    if (this.now() >= hit.until) return null;
    const token = randomBytes(32).toString("base64url");
    keep(this.cookies, token, hit.in);
    return { in: hit.in, cookie: `${COOKIE}=${token}; HttpOnly; SameSite=Strict; Path=/` };
  }

  /** Prawa żądania z ciasteczka; null = bez ważnego ciasteczka. */
  of(req: IncomingMessage): WindowIn | null {
    let found: WindowIn | null = null;
    for (const part of (req.headers.cookie ?? "").split(";")) {
      const eq = part.indexOf("=");
      if (eq < 0 || part.slice(0, eq).trim() !== COOKIE) continue;
      const kind = this.cookies.get(part.slice(eq + 1).trim());
      if (kind === "window") return kind;
      found ??= kind ?? null;
    }
    return found;
  }

  /** null = trasa przechodzi dalej. Odczyt wymaga samego ciasteczka (przeglądarka nie wysyła `Origin` przy GET);
   *  wszystko inne także `Origin` własnej strony i człowieka po drugiej stronie połączenia. */
  async refusal(req: IncomingMessage, path: string, identify: (req: IncomingMessage) => Promise<PeerInfo>): Promise<WindowRefusal | null> {
    const route = `${req.method} ${path}`;
    if (WINDOW_OPEN.has(route) || WINDOW_OWN_GUARD.some((p) => path.startsWith(p))) return null;
    const kind = this.of(req);
    if (kind === null || (kind === "browser" && !WINDOW_READ.has(route))) return "window-token";
    if (req.method === "GET") return null;
    if (req.headers.origin === undefined) return "origin";
    return humanRefusal(await identify(req).catch((): PeerInfo => ({ pid: null, kind: "unknown", reason: "lsof-error" })));
  }
}
