// Wszystkie zdania polecenia `modularos-app` (jedyne miejsce tekstów, na wzór src/mo/messages.ts). Pisane do agenta:
// każde zdanie na stderr to `modularos-app: <zdanie>` i `next: <krok>`. Zdania niosą wyłącznie klucze, ekrany i ścieżki
// Settings z listy operacji; nigdy wartości, nazw projektów, imion ani argumentów spoza listy.
import { findOp, OPS } from "../agent-ops/ops";
import { pagePath as listPagePath, rowPath } from "../agent-ops/render";
import { AGENT_REPORTS_PER_DAY, AGENT_REPORTS_PER_HOUR, type AgentCause, type AgentOp, type AgentOpsList, type AgentRefusal } from "../agent-ops/wire";

export interface Say { sentence: string; next: string }

/** Dwie linie stderr. */
export function said(s: Say): string {
  return `modularos-app: ${s.sentence}\nnext: ${s.next}\n`;
}

const SAFE_ARG_RE = /^[a-z][a-z0-9.-]{0,63}$/;
/** Argument wołającego w zdaniu: tylko gdy wygląda jak klucz z listy, inaczej opis. */
export function arg(s: string | undefined, fallback = "that key"): string {
  return s !== undefined && SAFE_ARG_RE.test(s) ? s : fallback;
}

/** Drogi do stron i wierszy z listy operacji (agent-ops/render.ts): jedyne źródło dróg w zdaniach polecenia. */
export const pagePath = (id: string, list: AgentOpsList = OPS): string => listPagePath(list, id);
export const where = (list: AgentOpsList, op: AgentOp): string => rowPath(list, op);

/** Krok dla człowieka: wiersz w aplikacji albo, gdy okno go nie ma (`noRow`), prawdziwa droga z listy. */
function personChanges(list: AgentOpsList, op: AgentOp): string {
  return op.noRow ? `there is no row for ${op.key} in the Settings window. ${op.noRow}` : `the person changes it in ${where(list, op)}.`;
}

/** Droga wiersza operacji z listy (zdania stałe poniżej). */
function rowOf(key: string): string {
  const op = findOp(key);
  return op ? where(OPS, op) : pagePath("agents");
}

function allowed(op: AgentOp): string {
  if (op.type === "enum") return `use one of: ${(op.values ?? []).join(", ")}.`;
  if (op.type === "int") {
    const from = op.min !== undefined ? ` from ${op.min}` : "";
    const to = op.max !== undefined ? ` to ${op.max}` : "";
    return `use a whole number${from}${to}.`;
  }
  return `use plain text of up to ${op.max ?? 200} characters, without line breaks.`;
}

const ASK_SECONDS = 120;

export const M = {
  // ── stdout ──
  asked: () => `asked: modularOS shows a question at the top of the screen. Waiting up to ${ASK_SECONDS} s.`,

  // ── użycie (kod 2) ──
  usage: (): Say => ({ sentence: "this is not a modularos-app command.", next: "run modularos-app guide." }),
  unknownCommand: (cmd: string): Say => ({ sentence: `there is no command named ${arg(cmd, "like that")}.`, next: "run modularos-app guide." }),
  needKeys: (): Say => ({ sentence: "name at least one key.", next: "run modularos-app list to see the keys." }),
  tooManyKeys: (n: number): Say => ({ sentence: `get reads up to ${n} keys at once.`, next: "split the keys into several get commands." }),
  unknownPage: (page: string): Say => ({ sentence: `there is no page named ${arg(page, "like that")}.`, next: "run modularos-app guide to see the pages." }),
  unknownKey: (key?: string): Say => ({ sentence: `there is no setting named ${arg(key)}.`, next: "run modularos-app list to see the keys." }),
  unknownAction: (key: string): Say => ({ sentence: `there is no action named ${arg(key, "like that")}.`, next: "run modularos-app guide to see the actions." }),
  unknownScreen: (screen: string): Say => ({ sentence: `there is no screen named ${arg(screen, "like that")}.`, next: "run modularos-app guide to see the screens." }),
  /** `show add-folder` z czymkolwiek po nazwie ekranu: folder wybiera człowiek w oknie, ścieżki polecenie nie przyjmuje. */
  addFolderTakesNoPath: (): Say => ({
    sentence: "the person picks the folder in the macOS window, so show add-folder takes no path.",
    next: "run modularos-app show add-folder.",
  }),
  badPairs: (): Say => ({ sentence: "set takes KEY=VALUE pairs.", next: "run modularos-app set KEY=VALUE, for example modularos-app set notch.sound=off." }),
  pairCount: (max: number): Say => ({ sentence: `set takes one to ${max} KEY=VALUE pairs, each key once.`, next: "split the changes into several set commands." }),
  isAction: (key: string): Say => ({ sentence: `${key} is an action, not a setting.`, next: `run modularos-app do ${key}.` }),
  notAction: (key: string): Say => ({ sentence: `${key} is a setting, not an action.`, next: `run modularos-app set ${key}=VALUE.` }),
  personOnly: (key: string, screen: string): Say => ({
    sentence: `only the person can change ${key}.`, next: `run modularos-app show ${screen} and tell the person what to change.`,
  }),
  secret: (list: AgentOpsList, op: AgentOp): Say => ({
    sentence: `${op.key} is secret, so the command only says whether it is set.`, next: personChanges(list, op),
  }),
  readOnly: (list: AgentOpsList, op: AgentOp): Say => ({ sentence: `${op.key} can only be read.`, next: personChanges(list, op) }),
  badValue: (op: AgentOp): Say => ({ sentence: `${op.key} cannot be set to that value.`, next: allowed(op) }),
  agentValue: (list: AgentOpsList, op?: AgentOp): Say => op
    ? { sentence: `an agent may only set ${op.key} to ${(op.agentValues ?? []).join(" or ")}.`, next: personChanges(list, op) }
    : { sentence: "an agent may not set that value.", next: "tell the person which setting to change in modularOS." },
  oneExposes: (key?: string, value?: string): Say => ({
    sentence: `${arg(key, "one of these changes")} needs the person's click in modularOS, so it goes alone.`,
    next: `run modularos-app set ${arg(key, "KEY")}=${value !== undefined ? arg(value, "VALUE") : "VALUE"} by itself, then set the rest.`,
  }),

  // ── odmowy usługi (kod 3, 2 albo 6) ──
  refusal: (r: AgentRefusal): Say => REFUSALS[r],

  // ── wyniki zmiany ──
  timeout: (): Say => ({
    sentence: "no one clicked the question in modularOS. Nothing changed. Ask the person before trying again.",
    next: "ask the person in this conversation whether they want this change.",
  }),
  declined: (): Say => ({
    sentence: "the person clicked Not now. Do not ask again for 10 minutes.",
    next: "carry on without this change.",
  }),
  busy: (): Say => ({ sentence: "modularOS is already asking the person something.", next: "wait until the person answers, then run the command once more." }),
  noNotch: (list: AgentOpsList, op?: AgentOp): Say => ({
    sentence: "the widget at the top of the screen is off, so modularOS cannot ask the person.",
    next: op ? `the person turns on ${where(list, op)}.` : `the person turns on the widget in ${pagePath("notch", list)}.`,
  }),
  failed: (): Say => ({ sentence: "modularOS could not make the change.", next: "tell the person what you tried." }),
  /** `failed` z przyczyną z zamkniętej listy: jedno prawdziwe zdanie i krok z istniejącą drogą (ekran `show`). */
  failedBecause: (cause: AgentCause, list: AgentOpsList, op?: AgentOp): Say => CAUSES[cause](list, op),
  showDeclined: (): Say => ({ sentence: "modularOS did not open the screen.", next: "tell the person where to find it in modularOS." }),
  /** Linia `next:` pod wartością z wcześniejszego sprawdzenia (`checked: earlier`). */
  checkAgain: (key: string): string => `wait a few seconds, then run modularos-app get ${key} again.`,
  /** `show` ponad limit usługi (trzy ekrany na minutę, wszyscy wołający razem). */
  showPerMinute: (): Say => ({
    sentence: "agents asked modularOS to open three screens in the last minute, so it did not open another one.",
    next: "wait a minute, then run the command once more.",
  }),
  noReply: (): Say => ({
    sentence: "modularOS did not answer in time.",
    next: "run modularos-app log to see whether anything changed, and ask the person before trying again.",
  }),

  // ── `report` ──
  reportUsage: (): Say => ({
    sentence: "report takes --kind problem, idea or setup-note and the text on stdin or as one quoted argument.",
    next: "run modularos-app report --kind problem \"what you tried, what happened, what you expected\".",
  }),
  reportEmpty: (): Say => ({ sentence: "the report has no text.", next: "write what you tried, what happened and what you expected, then run it again." }),
  reportTooLong: (max: number): Say => ({ sentence: `a report has at most ${max} characters.`, next: "shorten it to the steps and the result, then run it again." }),
  startUsage: (): Say => ({ sentence: "start takes a project name and an optional --engine claude or codex.", next: "write the first message on stdin: modularos-app start PROJECT <<'P' … P." }),
  startEmpty: (): Say => ({ sentence: "the first message is empty.", next: "write the first message on stdin: modularos-app start PROJECT <<'P' … P." }),
  reportNotSent: (): Say => ({ sentence: "modularOS did not send the report.", next: "tell the person; they can send it themselves with \"Report a problem…\" in modularOS." }),

  // ── usługa albo aplikacja niedostępna (kod 6) ──
  notRunning: (): Say => ({ sentence: "modularOS is not running.", next: "ask the person to open modularOS from Applications." }),
  starting: (): Say => ({ sentence: "modularOS is starting or does not answer.", next: "wait a few seconds, then run modularos-app status once." }),
  foreign: (): Say => ({
    sentence: "the modularOS service on this Mac does not belong to this modularOS.",
    next: "ask the person to click Quit in the modularOS menu, then open modularOS from Applications.",
  }),
  // Usługa bez tras `/api/agent/*` (starsza od polecenia) albo z odmową spoza listy klas: inna wersja niż polecenie.
  needsRestart: (): Say => ({
    sentence: "modularOS needs a restart or an update for the modularos-app command.",
    next: "ask the person to click Quit in the modularOS menu, then open modularOS from Applications.",
  }),
  sandboxed: (): Say => ({
    sentence: "Codex's sandbox blocked the connection to modularOS.",
    next: "ask the person to approve running modularos-app outside the sandbox, then run the same command again.",
  }),

  // ── inne (kod 1) ──
  unexpected: (): Say => ({ sentence: "modularOS gave an answer this command does not understand.", next: "tell the person what you tried." }),

  // ── stderr `status` ──
  /** Polecenie szuka usługi poza domyślnym miejscem (MC_DOCK_DIR / MC_DOCK_PORT); bez ścieżki i portu. */
  otherLocation: () => "note: using a non-default modularOS service location.",
} as const;

const REFUSALS: Record<AgentRefusal, Say> = {
  "remote": { sentence: "this request did not come from this Mac, so modularOS did not change anything.", next: "ask the person to type the request on this Mac." },
  "unknown-caller": { sentence: "modularOS could not tell who is asking.", next: "open the Terminal app and run it there, or ask your agent to run it." },
  "use-command": { sentence: "modularOS accepts this only from the modularos-app command that came with it.", next: "run modularos-app by its name, as modularos-app guide says." },
  "service-spawned": { sentence: "agents that modularOS started itself cannot use this command.", next: "tell the person to ask in their own Claude or Codex session." },
  "foreign-turn": {
    sentence: "this request came from a phone, another Mac or another person's message, so modularOS did not change anything.",
    next: "ask the person to type the request on this Mac.",
  },
  "switch-off": {
    sentence: "agents may not change modularOS on this Mac right now.",
    next: `the person can turn it on in ${rowOf("agents.may-change")}.`,
  },
  "agent-value": { sentence: "an agent may not set that value.", next: "tell the person which setting to change in modularOS." },
  "bad-key": { sentence: "modularOS does not know that key.", next: "run modularos-app list to see the keys." },
  "bad-value": { sentence: "modularOS does not accept that value.", next: "run modularos-app guide to see the allowed values." },
  "one-exposes": { sentence: "a change that needs the person's click goes alone.", next: "run that change in its own set command, then set the rest." },
  "cooling-down": { sentence: "the person clicked Not now a few minutes ago. Do not ask again for 10 minutes.", next: "carry on without this change." },
  "busy": { sentence: "modularOS is already asking the person something.", next: "wait until the person answers, then run the command once more." },
  "no-notch": {
    sentence: "the widget at the top of the screen is off, so modularOS cannot ask the person.",
    next: `the person turns on the widget in ${pagePath("notch")}.`,
  },
  "no-app": { sentence: "modularOS is not open, so nothing can be read or changed.", next: "ask the person to open modularOS from Applications." },
  "old-app": { sentence: "this modularOS is too old for the modularos-app command.", next: `ask the person to update modularOS in ${pagePath("about")}.` },
  "no-session": {
    sentence: "session keys act only on the agent session that runs the command, and modularOS found none here.",
    next: "run the command from your Claude or Codex session; the person changes the list in modularOS.",
  },
  "pin-limit": { sentence: "the pinned list is full, so this session was not pinned.", next: "carry on, or ask the person to unpin a session in modularOS." },
  "reports-off": {
    sentence: "usage reports are off on this Mac, so an agent may not send a report from it.",
    next: `the person can send it themselves: right-click the dots at the top of the screen and choose "Report a problem…", or ${rowOf("about.report")}.`,
  },
  "reports-inactive": {
    sentence: "this build of modularOS sends nothing, so no report can be sent from it.",
    next: "tell the person the report was not sent; \"Report a problem…\" in this build does not send either, it only copies the text and the diagnostics to the clipboard.",
  },
  "reports-not-ready": {
    sentence: "modularOS is not ready to send reports yet, so nothing was sent.",
    next: "try again in a moment. If it is refused again, the person can send it themselves: right-click the dots at the top of the screen and choose \"Report a problem…\".",
  },
  "report-limit": {
    sentence: `agents already sent ${AGENT_REPORTS_PER_HOUR} reports this hour or ${AGENT_REPORTS_PER_DAY} today from this Mac.`,
    next: "do not send it now; the person can send it themselves with \"Report a problem…\" in modularOS.",
  },
  // WP-SUPERAGENT-CC §21: `modularos-app start`.
  "superagent-only": { sentence: "only the Superagent can start an agent in another project or list the person's sessions.", next: "tell the person to ask the superagent for it (/superagent), or to start an agent with + at the top of the screen." },
  "unknown-project": { sentence: "modularOS has no project with that name.", next: "ask the person for the project name exactly as modularOS shows it." },
  "ambiguous-project": { sentence: "more than one project has that name, so nothing was started.", next: "ask the person which project they mean." },
  "project-off": { sentence: "modularOS does not start agents in that project.", next: "tell the person to start it there by hand." },
  "superagent-folder": { sentence: "your own folder is not a project to start an agent in.", next: "pick one of the person's other projects." },
  "bad-prompt": { sentence: "the first message is empty, longer than 2000 characters, starts with a dash or has control characters.", next: "write it on stdin as plain text of up to 2000 characters that does not start with a dash, then run it again." },
  "engine-unavailable": { sentence: "that agent cannot be started on this Mac right now.", next: "try the other engine, or tell the person to start it with +." },
  "start-limit": { sentence: "agents were started too often in the last minute, so nothing was started.", next: "wait a minute, then run it once more." },
  "cannot-start": { sentence: "modularOS could not start the agent.", next: "tell the person to start it with + at the top of the screen." },
};

/** Ręczna droga dla człowieka: ekran operacji, gdy ma wiersz w aplikacji; inaczej zgłoszenie problemu. */
function byHand(list: AgentOpsList, op?: AgentOp): string {
  if (op && !op.noRow && (op.rows ?? []).length && list.screens.some((s) => s.id === op.page)) {
    return `run modularos-app show ${op.page} so the person can change "${op.label}" by hand, and offer to report the problem with modularos-app show report.`;
  }
  return "tell the person what you tried and offer to report the problem with modularos-app show report.";
}

/** Zdanie i krok dla każdej przyczyny `failed` (`AGENT_CAUSES`). Bez wartości, nazw i ścieżek spoza listy operacji. */
const CAUSES: Readonly<Record<AgentCause, (list: AgentOpsList, op?: AgentOp) => Say>> = Object.freeze({
  "not-confirmed": (l: AgentOpsList, op?: AgentOp) => ({
    sentence: "modularOS made the change but could not confirm it, so it undid it. This is a modularOS problem, not the person's mistake.",
    next: byHand(l, op),
  }),
  "apply-error": (l: AgentOpsList, op?: AgentOp) => ({ sentence: "modularOS hit an error while making the change, so nothing changed.", next: byHand(l, op) }),
  "keychain-waiting": (_l: AgentOpsList, op?: AgentOp) => ({
    sentence: "macOS is still waiting for the person to answer a keychain window. The change finishes after they allow it; nothing was undone.",
    next: `ask the person to answer the macOS keychain window, then run modularos-app get ${op?.key ?? "multiplayer.on"}.`,
  }),
  "keychain-denied": (l: AgentOpsList, op?: AgentOp) => ({
    sentence: "macOS did not let modularOS read the keychain, so this is not on yet; it turns on once modularOS can read it.",
    next: byHand(l, op),
  }),
  "service-refused": (l: AgentOpsList, op?: AgentOp) => ({
    sentence: "the modularOS background service did not accept the change, so nothing changed.", next: byHand(l, op),
  }),
  "plugin-off": () => ({
    sentence: "the plugin this belongs to is off, so nothing changed.",
    next: "run modularos-app show plugins and ask the person whether they want to turn the plugin on.",
  }),
  "not-available": (_l: AgentOpsList, op?: AgentOp) => ({
    sentence: "this is not available on this Mac right now, so nothing changed.",
    // Własne Maki: człowiek włącza je i ustawia na ich stronie (Tailscale, przełącznik), więc „carry on” byłoby złą
    // wskazówką.
    next: op && op.key.startsWith("multiplayer.")
      ? `run modularos-app show other-macs so the person can turn on what this needs in ${pagePath("other-macs")} (${rowOf("multiplayer.on")} and Tailscale); ask them to tell you when it is on, then run modularos-app get multiplayer.on.`
      : op && op.kind === "set" ? `carry on without it; modularos-app get ${op.key} shows the current state.` : "carry on without it.",
  }),
  "no-reading": () => ({
    sentence: "modularOS could not read the current settings first, so nothing changed.",
    next: "run the same command once more; if it fails again, tell the person what you tried.",
  }),
  "deadline": () => ({
    sentence: "the change did not finish in time, so nothing changed.",
    next: "run modularos-app log to see what happened, and ask the person before trying again.",
  }),
});

/** Krok po otwartym ekranie, na którym decyduje człowiek (stderr, linia `next:`): agent czeka na jego słowo, potem czyta
 *  wynik. Wyłącznie klucze z listy operacji. */
export const AFTER_SHOWN: Readonly<Record<string, Say["next"]>> = Object.freeze({
  "tailscale": "the person installs Tailscale and signs in. Ask them to tell you when they are done, then run modularos-app get multiplayer.tailscale.",
  "add-folder": "the person clicks Choose folder… at the top of the screen and picks a folder in the macOS window. Ask them to tell you when they are done, then run modularos-app get plus.add-folder.",
});

/** Krok po zastosowanej zmianie, gdy człowiek musi jeszcze coś zrobić sam (stderr, linia `next:`). */
export const AFTER_APPLIED: Record<string, Say["next"]> = {
  "remote.access=on": `the person sets a password in ${pagePath("phone")}.`,
};

/** Krok przy odczycie `waiting` (stderr, linia `next:`): co człowiek robi teraz. Kod i imiona zostają w oknie. */
export const AFTER_WAITING: Readonly<Record<string, Say["next"]>> = Object.freeze({
  "multiplayer.pair": `the other Mac has not accepted yet. The person opens modularOS there and accepts in ${pagePath("other-macs")}. Then run modularos-app get multiplayer.confirm.`,
  "multiplayer.confirm": `a request to pair waits for the person at the top of ${pagePath("other-macs")}: they compare the whole code with the code on the other Mac and pair only if every word and digit matches. Run modularos-app show other-macs to open the page; you never see the code.`,
  "multiplayer.new-key": `a paired Mac set up modularOS again; its new key waits for the person at the top of ${pagePath("other-macs")}, where they click Trust new key (or Compare code first, when Tailscale can't confirm the account). Run modularos-app show other-macs to open the page.`,
  "multiplayer.trust-new-key": `the person clicks Trust new key at the top of ${pagePath("other-macs")}. Run modularos-app show other-macs to open the page.`,
});

/** Zamknięta lista problemów `status`: id → zdanie polecenia. Polecenie nie drukuje tekstu `fix` ani id od usługi:
 *  drukuje tylko id z tej listy i zawsze własne zdanie; każde inne id staje się jedną pozycją `other`. */
export const PROBLEMS: Readonly<Record<string, string>> = Object.freeze({
  "hooks": `the person connects them in ${rowOf("agents.hooks")}.`,
  "notch-widget": `the person turns on ${rowOf("notch.widget")}.`,
  "switch": `the person can turn it on in ${rowOf("agents.may-change")}.`,
});
export const PROBLEM_OTHER = { id: "other", fix: "ask the person to open modularOS and look at this." } as const;
