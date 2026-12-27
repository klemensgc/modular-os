/** Drzewo strony jako zwykłe obiekty, nakładane na dokument bez budowania go od nowa: odświeżenie co 2 s nie gubi
 *  fokusu, wpisywanego tekstu ani przewinięcia. Cudzy tekst wchodzi wyłącznie jako węzeł tekstowy, nigdy jako HTML. */
type Value = string | number | boolean | null | undefined | ((e: any) => void);
export interface El { tag: string; key: string | null; at: Record<string, Value>; kids: (El | string)[] }
export type Kid = El | string | null | undefined | false | Kid[];

const SVG = new Set(["svg", "path"]);
const drawn = new WeakMap<Element, El>();

/** `key` w atrybutach: ten sam element przy każdym odświeżeniu, także po zmianie miejsca. `on…` to obsługa zdarzenia. */
export function h(tag: string, at: Record<string, Value> = {}, ...kids: Kid[]): El {
  const { key, ...rest } = at;
  return { tag, key: key == null ? null : String(key), at: rest, kids: kids.flat(9).filter((k): k is El | string => k !== null && k !== undefined && k !== false && k !== "") };
}

function attributes(el: Element, next: El, last: El | undefined): void {
  for (const name of Object.keys({ ...last?.at, ...next.at })) {
    const value = next.at[name];
    if (name.startsWith("on")) { (el as any)[name] = value ?? null; continue; }
    if (value === last?.at[name]) continue;
    if (name === "value") { if (!last) (el as HTMLInputElement).value = String(value); } // potem pisze człowiek
    else if (value === null || value === undefined || value === false) el.removeAttribute(name);
    else el.setAttribute(name, value === true ? "" : String(value));
  }
}

function make(kid: El | string, old: Node | undefined): Node {
  if (typeof kid === "string") {
    const text = old ?? document.createTextNode("");
    if (text.nodeValue !== kid) text.nodeValue = kid;
    return text;
  }
  const el = (old as Element | undefined) ?? (SVG.has(kid.tag) ? document.createElementNS("http://www.w3.org/2000/svg", kid.tag) : document.createElement(kid.tag));
  attributes(el, kid, drawn.get(el));
  drawn.set(el, kid);
  draw(el, kid.kids);
  return el;
}

/** Dzieci `parent` stają się tym, co w `kids`. Element z fokusem nigdy nie jest przestawiany: przestawiają się pozostałe. */
export function draw(parent: Element, kids: (El | string)[]): void {
  const keyed = new Map<string, Node>(), loose: Node[] = [];
  for (const node of Array.from(parent.childNodes)) {
    const key = node instanceof Element ? drawn.get(node)?.key : null;
    if (key != null) keyed.set(key, node); else loose.push(node);
  }
  const take = (kid: El | string): Node | undefined => {
    const tag = typeof kid === "string" ? "#text" : kid.tag;
    if (typeof kid !== "string" && kid.key !== null) {
      const node = keyed.get(kid.key);
      if (node?.nodeName.toLowerCase() !== tag) return undefined;
      keyed.delete(kid.key);
      return node;
    }
    const i = loose.findIndex((n) => n.nodeName.toLowerCase() === tag);
    return i < 0 ? undefined : loose.splice(i, 1)[0];
  };
  const next = kids.map((kid) => make(kid, take(kid)));
  for (const node of [...keyed.values(), ...loose]) parent.removeChild(node);
  if (!next.length) return;
  const pivot = Math.max(0, next.findIndex((n) => n.parentNode === parent && n.contains(document.activeElement)));
  if (next[pivot]!.parentNode !== parent) parent.appendChild(next[pivot]!);
  for (let i = pivot - 1; i >= 0; i--) if (next[i + 1]!.previousSibling !== next[i]) parent.insertBefore(next[i]!, next[i + 1]!);
  for (let i = pivot + 1; i < next.length; i++) if (next[i - 1]!.nextSibling !== next[i]) parent.insertBefore(next[i]!, next[i - 1]!.nextSibling);
}

// ── Drobne części, z których składają się wszystkie miejsca strony

export const icon = (d: string, size: number, width: number): El => h("svg", { width: size, height: size, viewBox: "0 0 16 16", fill: "none", stroke: "currentColor", "stroke-width": width, "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true" }, h("path", { d }));
export const triangle = (open: boolean): El => h("i", { class: open ? "tri open" : "tri" }, icon("M6 3l5 5-5 5", 12, 1.5));
export const cross = (): El => icon("M3.5 3.5l9 9M12.5 3.5l-9 9", 14, 1.5);
export const button = (label: string, onclick: () => void, kind = "", at = {}): El => h("button", { key: label, class: `btn ${kind}`, onclick, ...at }, label);
/** Prawdziwa sowa; `turn` = barwa osoby w stopniach. */
export const owl = (size: number, turn = 0): El => h("i", { class: "owl", style: `height:${size}px;width:${Math.round(size * 2 / 3)}px${turn ? `;--turn:${turn}deg` : ""}` });
