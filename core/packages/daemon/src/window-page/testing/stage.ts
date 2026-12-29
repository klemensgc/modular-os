/** Scena testów strony okna: mała podstawiona usługa z odpowiedziami w kształcie z `testing/window/` i niewidoczny Chrome
 *  (własny profil, bez sieci poza 127.0.0.1, bez dźwięku). Bez Chrome testy w przeglądarce są pominięte. */
import { spawn, type ChildProcess } from "node:child_process";
import { accessSync, constants, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { WINDOW_CSP, WINDOW_HTML } from "../index";

export const sample = (file: string): any => JSON.parse(readFileSync(join(process.env.MC_DAEMON_ROOT!, "testing/window", `${file}.json`), "utf8"));
export const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
export async function until<T>(what: () => Promise<T> | T, label: string, ms = 15_000): Promise<T> {
  for (const end = Date.now() + ms; ;) {
    const value = await what();
    if (value) return value;
    if (Date.now() > end) throw new Error(`nie doczekano się: ${label}`);
    await sleep(40);
  }
}

/** Okno drugiego etapu z podanych przykładów: rozmowy, prace i ludzie w pełnym kształcie z WP-OKNO-2.md, punkty 4.1 i 4.2. */
export const talk = (key: string, more = {}): any => ({ ...sample("sessions")[key], ...sample("more").row, ...more });
export const job = (key: string, more = {}): any => ({ ...sample("works")[key], ...sample("more").work, ...more });
export const person = (key: string, more = {}): any => ({ ...sample("people")[key], ...more });
export function win(sessions: any[], works: any[] = [], people: any[] = [], more: any = {}): any {
  const base = sample("window").window, { settings, network, tailscale, can, ...rest } = more, next = sample("more").window;
  return { ...base, sessions, works, settings: { ...next.settings, ...settings }, people: { network: network ?? "ok", tailscale: tailscale ?? false, list: people }, ...rest, can: { ...base.can, ...can } };
}

type Answer = { status: number; reply: any };
export interface Post { route: string; body: any; headers: Record<string, unknown> }
/** `data` to bieżąca odpowiedź `GET /api/window`; `reply` odpowiada na czynności, domyślnie przykładem z `posts.json`. */
export class Service {
  data: any;
  notes: Record<string, any> = {};
  /** Rozmowa z osobą, `who` → wiersze z punktu 4.3. */
  talks: Record<string, any[]> = {};
  projects = [{ id: "p-website", label: "website", canSpawn: true, lastActive: 5 }, { id: "p-booking", label: "booking", canSpawn: true, lastActive: 9 }, { id: "p-old", label: "old", canSpawn: false, lastActive: 20 }];
  posts: Post[] = [];
  asked: string[] = [];
  silent = false;
  /** O ile ms spóźnia się stan, policzony w chwili pytania. */
  lag = 0;
  /** O ile ms spóźnia się nowa strona po `/window/enter`. */
  slow = 0;
  codes = new Set<string>();
  reply: (post: Post) => Answer | undefined | Promise<Answer | undefined> = () => undefined;
  port = 0;
  private server!: Server;
  private readonly cookies = new Set<string>();
  private readonly examples: { route: string; body: any; status: number; reply: any }[] = [...Object.values(sample("posts")), ...Object.values(sample("sends")), ...Object.values(sample("find"))] as any;

  constructor(data: any) { this.data = data; }
  /** Restart usługi: ciasteczka żyją tylko w pamięci. */
  forget(): void { this.cookies.clear(); }
  code(): string { const c = `kod-${Math.random().toString(36).slice(2)}`; this.codes.add(c); return c; }
  get url(): string { return `http://127.0.0.1:${this.port}/window#${this.code()}`; }
  did(route: string): any[] { return this.posts.filter((p) => p.route === route).map((p) => p.body); }

  async start(): Promise<this> {
    this.server = createServer((req, res) => {
      const url = new URL(req.url!, "http://x"), known = this.cookies.has(/mo_window=([^;]+)/.exec(req.headers.cookie ?? "")?.[1] ?? "");
      const json = (status: number, body: any, headers = {}) => { res.writeHead(status, { "Content-Type": "application/json", ...headers }); res.end(JSON.stringify(body)); };
      this.asked.push(`${req.method} ${req.url}`);
      if (this.silent) return void req.socket.destroy();
      if (url.pathname === "/window") { res.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Content-Security-Policy": WINDOW_CSP }); return void res.end(WINDOW_HTML); }
      // Tu program okna bierze nowy kod i ładuje stronę jeszcze raz.
      if (url.pathname === "/window/enter") return void setTimeout(() => { res.writeHead(302, { Location: `/window#${this.code()}` }); res.end(); }, this.slow);
      if (req.method === "GET" && url.pathname === "/api/window") { const body = known ? this.data : sample("window").noCode; return this.lag ? void setTimeout(() => json(200, body), this.lag) : json(200, body); }
      if (req.method === "GET" && url.pathname === "/api/window/note") {
        const note = this.notes[url.searchParams.get("path")!];
        return note ? json(200, note) : json(404, { ok: false, error: "gone" });
      }
      if (req.method === "GET" && url.pathname === "/api/projects") return json(200, { ok: true, rev: "1", projects: this.projects });
      // Tu program okna pokazuje wybór folderu; strona zostaje na miejscu.
      if (url.pathname === "/window/folder") { res.writeHead(204); return void res.end(); }
      let text = "";
      req.on("data", (d) => { text += d; });
      req.on("end", async () => {
        const file = url.pathname === "/api/window/file", post = { route: `POST ${url.pathname}${file ? url.search : ""}`, body: file ? text : JSON.parse(text || "{}"), headers: req.headers };
        this.posts.push(post);
        if (url.pathname === "/api/window/enter") {
          if (!this.codes.delete(post.body.code)) return json(403, { ok: false, error: "bad-code" });
          const cookie = Math.random().toString(36).slice(2);
          this.cookies.add(cookie);
          return json(200, { ok: true, in: this.data.in }, { "Set-Cookie": `mo_window=${cookie}; HttpOnly; SameSite=Strict; Path=/` });
        }
        const said = await this.reply(post);
        if (said) return json(said.status, said.reply);
        if (url.pathname === "/api/window/settings") {
          const { fold, reset, ...change } = post.body, was = this.data.settings;
          this.data = { ...this.data, settings: reset ? { ...sample("settings").default, fold: was.fold } : { ...was, ...change, fold: { ...was.fold, ...fold } } };
          return json(200, { ok: true, settings: this.data.settings });
        }
        if (url.pathname === "/api/window/people" && post.body.do === "read") return json(200, { ok: true, person: null, items: this.talks[post.body.who] ?? [] });
        const example = this.examples.find((e) => e.route === post.route && JSON.stringify(e.body) === JSON.stringify(post.body)) ?? this.examples.find((e) => e.route === post.route);
        const out = example ?? { status: 404, reply: { ok: false, error: "not found" } };
        json(out.status, out.reply);
      });
    });
    await new Promise<void>((r) => this.server.listen(0, "127.0.0.1", r));
    this.port = (this.server.address() as AddressInfo).port;
    return this;
  }
  stop(): void { this.server.closeAllConnections(); this.server.close(); }
}

export const chromePath = [process.env.CHROME_PATH ?? "", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "/usr/bin/google-chrome", "/usr/bin/chromium"]
  .find((p) => { try { accessSync(p, constants.X_OK); return !!p; } catch { return false; } });

/** Napis ucięty bez wielokropka albo poza oknem, i kontrast poniżej 4,5. */
export const FLAWS = `(() => { const lum = (c) => { const [r, g, b] = c.map((v) => { v /= 255; return v <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4; }); return .2126 * r + .7152 * g + .0722 * b; }, rgb = (s) => s.match(/[\\d.]+/g).map(Number), out = [];
  for (const e of document.querySelectorAll("#app *")) {
    if (![...e.childNodes].some((n) => n.nodeType === 3 && n.data.trim()) || !e.offsetWidth) continue;
    const s = getComputedStyle(e), r = e.getBoundingClientRect(), say = e.innerText.slice(0, 40);
    if (r.right > innerWidth + 1 || r.left < 0 || (e.scrollWidth > e.clientWidth + 1 && s.textOverflow !== "ellipsis" && s.display !== "inline")) out.push("ucięte: " + say);
    let b = e, bg = [0, 0, 0]; for (; b; b = b.parentElement) { const c = rgb(getComputedStyle(b).backgroundColor); if (c.length < 4 || c[3] > .5) { bg = c; break; } }
    let o = 1; for (let p = e; p; p = p.parentElement) o *= getComputedStyle(p).opacity;
    const x = lum(rgb(s.color).slice(0, 3).map((v, i) => v * o + bg[i] * (1 - o))), y = lum(bg), k = (Math.max(x, y) + .05) / (Math.min(x, y) + .05);
    if (k < 4.5) out.push(k.toFixed(1) + ": " + say);
  } return out; })()`;

export class Page {
  /** Wyjątki, błędy konsoli i każde żądanie poza podstawioną usługę. */
  trouble: string[] = [];
  private seq = 0;
  private readonly waiting = new Map<number, (r: any) => void>();
  private session: string | undefined;
  private constructor(private readonly child: ChildProcess, private readonly profile: string) {}

  static async open(): Promise<Page> {
    const profile = mkdtempSync(join(tmpdir(), "mo-okno-chrome-"));
    const child = spawn(chromePath!, ["--headless=new", `--user-data-dir=${profile}`, "--remote-debugging-pipe", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain",
      "--password-store=basic", "--disable-background-networking", "--disable-component-update", "--disable-sync", "--disable-extensions", "--mute-audio", "--force-device-scale-factor=1",
      "--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1", "about:blank"], { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });
    const page = new Page(child, profile);
    let buffer = "";
    (child.stdio[3] as any).on("error", () => {});
    const out = child.stdio[4] as any;
    out.setEncoding("utf8");
    out.on("data", (chunk: string) => { const parts = (buffer + chunk).split("\0"); buffer = parts.pop()!; for (const p of parts) page.receive(JSON.parse(p)); });
    const target = await page.send("Target.createTarget", { url: "about:blank" });
    page.session = (await page.send("Target.attachToTarget", { targetId: target.targetId, flatten: true })).sessionId;
    for (const domain of ["Runtime", "Page", "Network", "Log"]) await page.send(`${domain}.enable`);
    await page.send("Emulation.setFocusEmulationEnabled", { enabled: true });
    // Pytania strony co 1, 2 i 5 s przychodzą tu dziesięć razy częściej; reszta czasów bez zmian.
    await page.send("Page.addScriptToEvaluateOnNewDocument", { source: `(() => { const once = setTimeout, each = setInterval, quick = (ms) => ([1000, 2000, 5000].includes(ms) ? ms / 10 : ms);
      window.setTimeout = (f, ms, ...a) => once(f, quick(ms), ...a); window.setInterval = (f, ms, ...a) => each(f, quick(ms), ...a); })()` });
    await page.size(760, 860);
    return page;
  }
  private receive(m: any): void {
    if (m.id) { this.waiting.get(m.id)?.(m); this.waiting.delete(m.id); return; }
    if (m.method === "Runtime.exceptionThrown") this.trouble.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    if (m.method === "Log.entryAdded" && m.params.entry.source === "security") this.trouble.push(m.params.entry.text);
    if (m.method === "Network.requestWillBeSent" && !/^(data:|http:\/\/127\.0\.0\.1:)/.test(m.params.request.url)) this.trouble.push(m.params.request.url);
  }
  async send(method: string, params: object = {}): Promise<any> {
    const id = ++this.seq;
    const m = await new Promise<any>((r) => { this.waiting.set(id, r); (this.child.stdio[3] as any).write(`${JSON.stringify({ id, method, params, sessionId: this.session })}\0`); });
    if (m.error) throw new Error(`${method}: ${m.error.message}`);
    return m.result;
  }
  size(width: number, height: number) { return this.send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: 1, mobile: false }); }
  /** Wchodzi i czeka na pierwszą listę. */
  async go(url: string): Promise<void> {
    await this.send("Page.navigate", { url: "about:blank" });
    await this.send("Page.navigate", { url });
    await until(() => this.eval("document.querySelector('.col')?.childElementCount > 0"), "pierwsza lista");
    await this.eval("document.fonts.ready.then(() => 1)");
  }
  async eval<T = any>(expression: string): Promise<T> {
    const r = await this.send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
    return r.result.value;
  }
  text(selector = "#app"): Promise<string> { return this.eval(`document.querySelector(${JSON.stringify(selector)})?.innerText ?? ""`); }
  /** Środek elementu z tym napisem (albo `aria-label`), najgłębszego, który naprawdę widać; `within` zawęża do wiersza albo folderu z tym tytułem. */
  private find(label: string, within?: string): Promise<{ x: number; y: number } | null> {
    return this.eval(`(() => {
      const root = ${within ? `[...document.querySelectorAll(".row, .group, .man")].filter((e) => e.querySelector(".nm, .name, h2").innerText.trim().split("\\n")[0] === ${JSON.stringify(within)}).pop()` : "document"};
      const e = [...(root?.querySelectorAll("button, input, textarea, .nm") ?? [])].find((x) => x.getAttribute("aria-label") === ${JSON.stringify(label)} || x.innerText?.trim().split("\\n")[0] === ${JSON.stringify(label)});
      if (!e) return null;
      e.scrollIntoView({ block: "nearest" });
      const r = e.getBoundingClientRect(), x = r.x + r.width / 2, y = r.y + r.height / 2, hit = document.elementFromPoint(x, y);
      return e === hit || e.contains(hit) ? { x, y } : null;
    })()`);
  }
  async at(x: number, y: number): Promise<void> { await this.send("Input.dispatchMouseEvent", { type: "mouseMoved", x, y, pointerType: "mouse" }); }
  async press(x: number, y: number): Promise<void> {
    for (const type of ["mousePressed", "mouseReleased"]) await this.send("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: 1, pointerType: "mouse" });
  }
  async hover(label: string, within?: string): Promise<{ x: number; y: number }> {
    const p = (await until(() => this.find(label, within), `„${label}” w „${within ?? "oknie"}”`))!;
    await this.at(p.x, p.y);
    return p;
  }
  /** Prawdziwe kliknięcie myszą. */
  async click(label: string, within?: string): Promise<void> { const p = await this.hover(label, within); await this.press(p.x, p.y); }
  /** Prawdziwe zdarzenie niesienia z innego programu. `files` = ścieżki na dysku. */
  async drag(type: "dragEnter" | "dragOver" | "drop", at: { x: number; y: number }, files: string[], items: object[] = []): Promise<void> {
    await this.send("Input.dispatchDragEvent", { type, ...at, data: { items, files, dragOperationsMask: 1 } });
  }
  async key(key: string, code = key, vk = 0, text?: string): Promise<void> {
    for (const type of ["keyDown", "keyUp"]) await this.send("Input.dispatchKeyEvent", { type, key, code, windowsVirtualKeyCode: vk, ...(text && type === "keyDown" ? { text } : {}) });
  }
  enter() { return this.key("Enter", "Enter", 13, "\r"); }
  tab() { return this.key("Tab", "Tab", 9); }
  type(text: string) { return this.send("Input.insertText", { text }); }
  /** Czeka, aż w oknie pojawi się (albo zniknie) napis. */
  sees(text: string, there = true): Promise<boolean> { return until(async () => (await this.text()).includes(text) === there, `${there ? "" : "brak "}„${text}”`); }
  async shot(): Promise<Buffer> { return Buffer.from((await this.send("Page.captureScreenshot", { format: "png" })).data, "base64"); }
  async close(): Promise<void> {
    const gone = new Promise((r) => this.child.once("close", r));
    this.child.kill("SIGTERM");
    await Promise.race([gone, sleep(4000).then(() => this.child.kill("SIGKILL"))]);
    rmSync(this.profile, { recursive: true, force: true, maxRetries: 5 });
  }
}
