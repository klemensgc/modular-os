/** „Customize full view” (WP-OKNO-2.md, punkt 3): ten sam panel i sposób działania co „Customize your notch”, osobne ustawienia.
 *  `data-to` mówi, co podświetlić w liście po najechaniu; same podświetlenia są w stylach i niczego nie przesuwają. */
import { button, cross, h, type El } from "./dom";
import type { Settings } from "./order";
import type { Does, State } from "./view";

type Choice<K extends keyof Settings> = [key: K, question: string, options: [value: Settings[K], label: string, about: string][]];
const FOUND = "Older ones are still found by search.";
const ASK = [
  ["agents", "Which agents?", [["claude", "Claude Code", "Claude Code sessions, and any other that needs you."], ["codex", "Codex", "Codex sessions, and any other that needs you."], ["both", "Both", "Both in one list. The small logo tells them apart."]]],
  ["by", "How is the list arranged?", [["time", "By time", "One list, split by day."], ["folder", "By folder", "Grouped by project. Quiet folders fold."]]],
  ["newest", "What counts as newest?", [["wrote", "Your last message", "A session moves up only when you write to it."], ["moved", "Any activity", "A session moves up whenever its agent does something."]]],
  ["first", "What comes first?", [["needs", "Needs you", "Sessions waiting for your answer go first."], ["newest", "Newest", "They stay in their place in time, still open."]]],
  ["back", "How far back?", [[1, "Today", FOUND], [7, "7 days", FOUND], [30, "30 days", "That's as far as the list and search go."]]],
] as [Choice<"agents">, Choice<"by">, Choice<"newest">, Choice<"first">, Choice<"back">];
const PARTS = [["logo", "Logo"], ["project", "Project"], ["time", "Time"]] as const;

export function customize(st: State, does: Does): El {
  const option = (label: string, on: boolean, onclick: () => void, at = {}) => h("button", { key: label, class: on ? "op on" : "op", "aria-pressed": String(on), onclick, ...at }, label);
  const question = (key: string, n: number, title: string, options: El[], about: string) => h("section", { key, class: "qu", "data-to": key }, h("h3", {}, h("i", {}, String(n)), title), h("div", {}, options), h("p", {}, about));
  return h("aside", { key: "customize", class: "cz", "aria-label": "Customize full view" },
    h("header", {}, h("b", {}, "Customize full view"), option("People", st.set.people, () => does.set({ people: !st.set.people }), { "data-to": "people" }),
      h("button", { key: "x", class: "icon", "aria-label": "Close", onclick: () => does.customize(false) }, cross())),
    ASK.map(([key, title, options], i) => question(key, i + 1, title, options.map(([value, label]) => option(label, st.set[key] === value, () => does.set({ [key]: value }))), options.find(([value]) => value === st.set[key])![2])),
    question("part", 6, "What does a row show?", PARTS.map(([key, label]) => option(label, st.set[key], () => does.set({ [key]: !st.set[key] }), { "data-to": key })), "Click a part to show or hide it."),
    h("footer", {}, h("span", {}, st.said.get("cz") ?? "Changes apply right away."), button("Reset", does.reset, "quiet"), button("Done", () => does.customize(false))));
}
