# CONTRACT N17 · Claude controls modularOS (1.1.0-beta.4)

Abbreviations: S = apps/macos/Sources, T = apps/macos/Tests, D = core/packages/daemon/src, R = apps/macos/Resources, A = core/packages/shared/agent.

## 1. Principle

An agent (Claude Code, Codex) or a person in Terminal runs the `modularos-app` command. The command talks only to the `/api/agent/*` routes. The service changes nothing on its own: every read and every change is carried out by the app (frames on host.sock). A setting of class `local` changes right away; the consent is the agent program's ordinary Allow card. An operation of class `exposes` runs only after a click on the app's own question at the notch, in every agent mode. The command does not start the app or the service, and starts an agent only with `start`, from the superagent's open conversation (WP-3.0 §7).

## 2. One source

Only `A/operations.json` and `A/facts.md` (up to 25 sentences) are written by hand. From them come: the service validation (`D/agent-ops/`), `S/MOCore/Agent/AgentOperations.generated.swift` (`AgentOpKey`, `AgentOpSpec`), the `modularos-app guide` text and `R/agent/AGENTS.md` (byte-for-byte equal, without the version line). After every change to the list run `gen-agent-ops-swift.mjs` and `gen-agent-guide.mjs`; both have `--check` in the service tests. New app labels: `S/MOCore/Agent/AgentCopy.swift`.

```
{ "schema": 1,
  "pages": [{ "id", "path": ["Settings…", "Notch"] }],
  "screens": [{ "id", "what" }],
  "operations": [{ "key", "kind": "set|do|status", "type": "enum|int|text", "values", "min", "max", "page", "label", "what", "class": "local|exposes|secret|person-only", "exposesWhen": [], "agentValues": [], "card", "button", "value": "plain|personal|secret", "show" }],
  "notOperations": [{ "row", "why" }] }
```

Connecting without a link: `multiplayer.nearby` (`status` `local`, `int`: how many Macs on the Tailscale network answered as modularOS the last time the page looked; no value before that; never names, logins or addresses), `multiplayer.new-key` (`status` `local`, `waiting` / `none`), `multiplayer.trust-new-key` (`person-only`, the same value, `show other-macs`) and `multiplayer.tailscale-identity` (`set` on/off, `exposes` for `on`, `noRow`: Trust new key and pairing use the account Tailscale confirms; every one still needs the person's click, and the service proves the key at the address and compares the login itself). Inviting a Mac from the list happens only on the page: the command takes no names, addresses or links.

Fields added by the `kontrakt` package (they do not change the meaning of the fields above):
- `rows`: the app rows the operation covers (`SettingsRows.<function>/<id>`, `<Type>Actions.<field>`, `AboutRow.<case>`, `AboutAction.<case>`, `MPAction.<case>`, `MultiplayerClassicView/<object>.<method>`, `SettingsPanes/<id>`, `RemotePane/<id>`, `SetupConsentID.<case>`; `*` = dynamic row). Read by the coverage test (`T/AppTests/AgentOpsCoverageTests.swift`).
- `pattern`: a regular expression (Unicode) for a `text` key; `max` on `text` is the highest number of characters.

List-to-window consistency fields (optional; an older app skips them):
- `shownWhen` (operation or page): conditions from the closed list `SHOWN_WHEN` (`D/agent-ops/wire.ts`, e.g. `plugin:voice`, `device`, `source-build`, `remote-on`) without which the window does not draw the row or the page. The `guide` printout and the paths in the command's sentences state them plainly ("shown when the Voice plugin is on").
- `noRow` (operation): the Settings window has no row for it; a sentence with the real path instead of a pointer to a place that does not exist. Excludes `shownWhen`.
- `opens` (page): a page outside the sidebar that only `modularos-app show <screen>` opens; its `path` is the page title, without "Settings…".

List rules (each with a test):
- `key` does not change after release; `label` and `path` are app literals;
- `exposes` has `card` and `button`; `exposesWhen` narrows the values that need a question (absent = every value);
- `secret`: only `status` answering `set` / `not set`, never `kind: set`;
- `person-only`: only `status` and the `show` field (the screen Claude may open);
- every `text` key has `value`; `personal` leaves only through an explicit `get KEY`;
- `agentValues` narrows the values for a caller that has an agent;
- every Settings row, also from the eight separate views, has a key or a `notOperations` entry with a reason;
- a row that the code marks with `trust`, `needsTrust`, `offByTrust`, `trustWords` or a confirmation sheet is `exposes` or `person-only`;
- every `set` and `do` operation from a Settings page has a row that the classic window draws on its page under the `shownWhen` conditions, with the same label, or `noRow`; the operation's condition is needed (without it the row is absent); a "Settings… > X" path in the list has an `X` from the sidebar (`T/AppTests/AgentOpsWindowTests.swift`);
- code texts do not type a Settings path by hand: they build it from the sidebar pages (`AgentCopy.settingsPath`) or from the list (`pagePath`, `rowPath`, `personRowPath`; guard `D/agent-ops/settings-paths.test.ts`).

## 3. Exceptions

`exposes` (app question): `remote.access=on`; `remote.private-network-only=off`; `remote.push=on`; unblocking sign-in; `plugins.phone=on`; `plugins.secrets=on` (the Vault helper: agents may ask for keys from the keychain, and leases approved earlier work again until their time runs out; the person consents to every request, not to every use); `multiplayer.on=on`, `ownControl=on`, `acceptRequests=on`; `reports=on`; `plugins.glauka=on`; sending images to the model; `cloud` voice; turning the work journal off; `glauka.hide-from-sharing=off` (the owl visible in screen sharing and recordings); the Terminal.app channel `on`; `notch.widget=off`.

Giving a role to a Mac and actions on one named Mac (pause, remove, decline, cancelInvite, giveUp) are done only by the person: they are in `notOperations`, because names do not leave the app.

`person-only` (Claude at most opens the screen with `show`): accepting an invitation, confirming a pair and a key; approving a device; the remote access address and password (`remote.address`, `remote.password`: value `secret`, answer `set` / `not set`); `plus.add-folder` (the result of the folder picker window, `show add-folder`); `mac.terminal-control` (macOS consent to control Terminal, `show general`); connecting and disconnecting hooks (`agents.hooks`, `show agents`); macOS permissions, the administrator password, Tailscale sign-in.

`secret`: the voice key, values in the Vault, tokens.

`plugins.other-macs` (`set` on/off) is `local`: it only turns on the marks of your Macs at the notch and reads of their state from your own service; it opens nothing to the outside (pairing and listening have their own keys), so no app question. The value is just `on` / `off`, without Mac names. Default `on`, also after an update (a one-time reset of a saved `false` from the version in which the add-on was unavailable).

`notOperations`: automatic consent to reads, routines, dynamic rows.

`agents.may-change`: an agent may only set `off`.

The rest of Settings is `local`.

## 4. Command

Read: `guide`, `status`, `list [PAGE]`, `get KEY…`, `log`. Change: `set KEY=VALUE…` (up to 5 pairs, all or none; an `exposes` pair always alone), `do ACTION`, `show SCREEN`. Superagent only: `start PROJECT`, `sessions` (§12). Report: `report [--kind problem|idea|setup-note] [TEXT]` (text as one argument or on stdin, at most 2000 characters; output `sent: MO-…` or `saved: MO-…` and `masked: N`, never the text).

stdout: `key: value` lines in English; `status` starts with `modularOS <version> (build <n>)`. stderr: `modularos-app: <sentence>` and `next: <step>`.

```
$ modularos-app set notch.sound=on notch.dots=projects
applied: notch.sound=on
applied: notch.dots=projects
undo: modularos-app set notch.sound=off notch.dots=auto

$ modularos-app set remote.access=on
asked: modularOS shows a question at the top of the screen. Waiting up to 120 s.
applied: remote.access=on
next: the person sets a password in Settings… > Plugins > Phone.

modularos-app: agents may not change modularOS on this Mac right now.
next: the person can turn it on in Settings… > Agents > "Let agents change modularOS".
```

Exit codes: 0 done · 2 bad usage · 3 refused · 4 nobody answered · 5 the person declined · 6 service or app unavailable · 69 no app · 1 other error.

Never in the output: a `secret` value; a `personal` value outside `get` (also in `undo:` and `log`); session names and titles, project and folder names (except the project in `start` and the project and title in `sessions`, both for the superagent only), paths, prompt content, people's names, device names, addresses.

## 5. Routes and verdict (127.0.0.1, header `X-MC-Dock: 1`)

- `GET /api/agent/state?keys=` → `{schema, version, build, switch, values, problems:[{id, fix}]}`
- `POST /api/agent/change` `{changes:[{key, value}]}` → `{id, result, results:[{key, result, undo?}]}`
- `POST /api/agent/show` `{screen}` → `{result}`
- `GET /api/agent/log` → `{entries}`
- `POST /api/agent/report` `{kind, text}` → `{result:"sent|queued", code, masked}` or `{result:"failed"}`

- `GET /api/agent/sessions` → `{sessions:[{id, engine:"claude|codex", project, title, state:"free|working"}]}` (superagent only, see §12)

`report`, `start` and `sessions` accept only an agent session on this Mac (a person in Terminal and a process without a session = `no-session`); `report` is subject to the switch like a change (R6), works only with usage reports on (on by default from the first launch, from the moment the notice is shown; turned off by the person = `reports-off`, a build without sending = `reports-inactive`, the app has not sent its state yet or the notice is not on screen yet = `reports-not-ready`) and has a limit of 20 per hour and 100 per day per Mac, stored on disk (`report-limit`). The text goes through the cleaner with an extended dictionary (the owner's name, groups, projects, session titles and the names of their folders, names and logins from Multiplayer, inflected forms of these names); before anything leaves, the app gets `app.do` with the key `about.report` and the number (without the text), checks on its side and records a trace. The service puts the seal on with the app's key. `mark` and every change leave a run event (`agent_op_finished`, `guide_step_marked`) with values only from the schema lists and only with usage reports on.

`problems` is a closed list of ids: `hooks`, `notch-widget`, `switch`; the command shows any other id as `other`. The service sends only ids, and the command holds the sentences (`fix`): `fix` text from the service never reaches the output. The service computes them from the values it read and the switch (`stateProblems` in `D/agent-ops/wire.ts`): `hooks` when `agents.hooks` = `outdated` or `not installed`, `notch-widget` when `notch.widget` = `off`, `switch` when the switch is off; a value that was not read is not a problem.

Refusal: `{ok:false, error, sentence, next}`; classes: `remote`, `unknown-caller`, `use-command`, `service-spawned`, `foreign-turn`, `switch-off`, `agent-value`, `bad-key`, `bad-value`, `one-exposes`, `cooling-down`, `busy`, `no-notch`, `no-app`, `old-app`, `no-session` (a `session.*` key, `report`, `start` or `sessions` from a caller without a recognized session), `pin-limit` (the pinned limit is full), `reports-off` (usage reports turned off on this Mac: a block file, a variable, an entry in the state file, or turned off in the app; next: “Report a problem…”), `reports-inactive` (this build sends nothing; “Report a problem…” in it only copies), `reports-not-ready` (the reports state has not arrived yet or the notice is not on screen yet; nobody turned them off, “try again in a moment”), `report-limit` (agent report limit); for `start` (2.11.0) and `sessions`: `superagent-only` (not the superagent's open conversation); for `start` only: `unknown-project`, `ambiguous-project`, `project-off`, `superagent-folder`, `bad-prompt`, `engine-unavailable`, `start-limit` (the spawn limit shared with "+"), `cannot-start`.

The verdict is a list of named rules that can be turned off, in this order, for all routes (reads too): R1 remote client; R2 caller not determined (fail-closed); R3 the client is not this package's `Helpers/node` with this package's `modularos.cjs`; R4 a process started by the service (the service pid or the recorded task tree); R5 foreign turn: an entry `remote`, `peer`, `peer-answer` or `own`, or an Allow decided from the phone or another Mac; only a local `UserPromptSubmit` clears the marker, not `Stop`; R6 switch off (applies to `change` and `show`).

## 6. Switch

`enabled` = the "Let agents change modularOS" row turned on AND the command and the note installed by a gesture (Connect in Settings › Agents). Undo closes it. After an update from beta.3 it is closed. The app reports the state with the stdin frame `{t:"agent.state", n, enabled}`; before the first frame the service refuses. The app checks the switch a second time on its side.

## 7. Service → app channel (host.sock; types in `core/packages/shared/src/dock/host-protocol.ts`)

- `app.read {keys, from?}` → `{values}`; `from` (with `sid`) only in a separate read of `session.*` keys
- `app.do {id, changes:[{key, value}], ask, from:{sid8, agent:"claude|codex|terminal", folder, sid?}, origin:"local"}` → `{result:"applied|declined|timeout|busy|no-notch|failed", results, reason?, cause?}`; limit 135 s; `sid` only with a `session.*` key
- `app.show {screen, from}` → `{result:"shown|declined|failed", reason?}`
- `app.log {}` → `{entries:[{at, agent, key, value, result, cause?}]}`

The failure cause (`cause`) stands next to every `failed` from the app and comes only from a closed list (`AGENT_CAUSES` in `agent-ops/wire.ts`, `AppOpsCause` in the app): `not-confirmed` (the change went in, the read after it showed something else, so it was reverted), `apply-error`, `keychain-waiting` (the keychain is waiting for the person; nothing reverted), `keychain-denied` (the keychain did not allow reading the entry after the switch was written; the switch stays and turning on completes after a successful read), `service-refused`, `plugin-off`, `not-available`, `no-reading`, `deadline`. The cause is just the id: no names, paths or values. The service lets through only ids from the list (anything else is dropped, `failed` without a cause from the list = `apply-error`); the command turns them into one sentence and a `next:` step with an existing path (`modularos-app show …` or a report through `modularos-app show report`); `log` and Settings › Agents show a short cause sentence. The read after a change waits for the effect of a gesture that arrives later (turning Multiplayer on, the entrance becoming "Reachable") instead of checking it right after the gesture.

The service sends `app.*` only to the host with the supervisor's pid; two `moduleone` hosts = `no-app`; `unsupported` = `old-app`. The app computes the class on its own (`ask` can only raise it), rejects an `origin` other than `local`, applies the batch whole or not at all and answers `applied` only after reading the state. `reason` is a closed list. The host's answer is not proof of safety.

## 8. App question and trace

Card: a sentence about the caller ("Claude wants…", "Codex wants…", "A command on this Mac wants…"), `card`, one `button` and a quiet "Not now" link. Folder name: up to 24 characters, a separate gray line. No keys; the button becomes active after 1000 ms; 120 s; no click is `timeout`, never consent. One card on screen, 3 in the queue, 1 per session; after "Not now" 10 minutes of refusal for that session. Widget off = `no-notch`.

After every `applied` change the app shows a gray line at the notch and adds an entry to its own journal (the only one; `log` and Settings › Agents read it). The journal is not a defense. An agent report (`app.do` with `about.report`, value = number) goes without a card: the app refuses a `terminal` caller (`no-session`), with the switch off (`switch-off`) and with usage reports turned off in the app (`apply-failed`), and an accepted one leaves the gray line "Claude sent a report: MO-…" and an entry with the number; Settings › Agents shows the masked text under it from the service's `agent-reports.json`.

## 9. Trust lines (each has a test that fails when it is turned off)

Z1 a second person, a remote client and a service process neither control nor read. Z2 a secret never in output, journal or frame. Z3 `exposes` does not run without a click in the app. Z5 the switch turned off stops every change and every `show`.

## 10. Package rules

The marker `# modularOS command for agents` stands on the second line of `A/shim.sh` and `R/agent/modularos-launcher.sh` (after `#!/bin/bash`); recognizing one's own file checks line 2.

`core/packages/daemon/scripts/test.mjs` is a shared file: a package with a new test directory adds its directory to the `dirs` array and to the header; on a merge conflict all directories stay.

`D/telemetry/lists.generated.json` is regenerated after every move of a branch onto `main`, never merged by hand. `lists.swift.json` and `TelemetrySchema.generated.swift` are refreshed only by the `domkniecie` package. `D/hooks/install.ts`, `install.parity.test.ts` and `peer-guard.test.ts` stay unchanged. Texts in English, short and true; the audience uses the cursor, and Enter is never consent.

## 11. Live state of the calling session

The `session` page (the list at the notch, not the Settings window): `session.pinned` (`set` on/off), `session.hidden` (`set`, agent only `off`: only the person hides), `session.place` (`status`, closed list: `on-list`, `under-others/<reason>` with the reason `list-full`, `list-open`, `hidden`, `quiet`, `not-a-card`, `other-project`, and `closed-by-person`, `not-listed`) and the bulk `list.clear-finished`, `list.show-hidden` (`do`, no target). All `local`.

A `session.*` key works only on the session that runs the command. The service takes the target from the verdict (`facts.sid`, R2 refuses an agent without a session), never from the request body or a header; the full session goes to the app only in frames with such a key (`from.sid`). A caller without a recognized session (a person in Terminal) gets `no-session`; the app checks this a second time (a frame without `sid` or from `terminal` = reason `no-session`). A nested `claude -p` / `codex exec` targets its own session, not the parent.

Execution in the app goes the same ways as the gestures: pinning = Follow `agent:<session>` (the limit of live items as with a click; full = `pin-limit`, nothing is pushed out), "Show" = the set of hidden sessions and muting in the service only for this session, `list.clear-finished` = `/api/tidy` without a project filter (pinned, working and waiting stay), `list.show-hidden` = "Show" for all hidden with the "Hide" gesture. `session.place` is computed by one pure function (`S/MOCore/Widget/WidgetSessionPlace.swift`) from the model that draws the list. A journal entry and a gray line as with every change; the `undo:` line only with a value this caller may set (after `session.hidden=off` there is none).

Compatibility: a read without `session.*` keys and every frame without them have the shape from before this page. An app without `session.*` rejects their frame as an argument error: the service then returns `old-app` for the session keys alone and the rest of the answer unchanged. A service without `session.*` answers `bad-key`.

## 12. Work environment, other Macs and superagent

On the `general` page: `mac.claude-code`, `mac.codex`, `mac.obsidian` (`installed` / `not installed`), `mac.obsidian-plugin` (`connected` / `not connected`), `mac.terminal-control` (`person-only`, `allowed` / `not allowed` / `not asked`, `show general`; the read is an Automation probe without a macOS prompt, and when macOS does not answer, e.g. Terminal is not running, the key has no value), one key per program from a closed list: `mac.terminal`, `mac.iterm`, `mac.warp`, `mac.ghostty`, `mac.vscode`, `mac.cursor`, `mac.claude-app`, `mac.codex-app` (`installed` / `not installed`), and counters of live sessions by client: `mac.sessions.terminal`, `mac.sessions.obsidian`, `mac.sessions.claude-app`, `mac.sessions.codex-app`, `mac.sessions.other` (`int`, from 0). All `status`, all except `mac.terminal-control` of class `local`.

Principle: a closed list of programs, no names and no paths. The app checks only whether an `.app` bundle from the list (`S/MOCore/Agent/AgentWorkplace.swift`) is in a known place; it does not give paths, versions, the full `/Applications` list or the process list, starts nothing and does not ask macOS for consent (the Automation state is the result of the last probe). The counter takes only the `client` field from the agent list; a client outside the list counts as `other`; session names, titles and folders do not leave.

Other Macs: `multiplayer.tailscale` (`not installed` / `installed` / `needs sign-in` / `connected`) and `multiplayer.listening` (`listening` / `no address` / `off`), both `status` `local`, without the address, login and Mac name. The Tailscale state comes from the memory of the last check (`TailscaleStatusCache`, `S/MOCore/Multiplayer/MultiplayerRead.swift`): a fresh result right away, an older one refreshed in the background, the read waits at most 1.5 s; in tests the check does not run `tailscale`. The `show tailscale` screen opens the Tailscale step of the Other Macs page with the Install button; the person installs and signs in.

Pairs: `multiplayer.macs.<state>` (`status` `local`, `int` from 0) with the states `paired`, `waiting-for-you` (a pair request waits here for the person), `compare-code` (comparing a code or a new key), `waiting-for-them` (an invitation from this Mac waits for the other side), `paused`. The app counts them from the service's `GET status` and `GET peers`; names, logins, addresses and codes never leave.

Superagent: `modularos-app start PROJECT [--engine claude|codex]` (prompt on stdin, `POST /api/agent/start`) works only from the superagent's open conversation on this Mac: the service reads its session from the engine's `app.json` (WP-3.0 §7), any other session is `superagent-only`, a foreign turn is `foreign-turn`. It takes the same spawn path and limit as "+", refuses `~/modularOS-guide` and projects modularOS does not start agents in, starts in auto mode and prints only `started: <project label>`. The `show add-folder` screen opens the system folder picker; a project is created only from a folder picked by the person (the same path as "Choose folder…"), the command does not accept a path (`show add-folder PATH` = bad usage), the frame does not carry one, and `get plus.add-folder` reads the result (`none` / `waiting` / `added` / `cancelled` / `failed`, `person-only`). With the window open, another `show add-folder` = `declined`.

Sessions: `modularos-app sessions` (`GET /api/agent/sessions`) has the same caller rules as `start` and prints one line per session, `<id>  claude|codex  free|working  project · title`, newest first, at most 30, or one sentence when there is none. It lists only sessions that `POST /api/terminal/send` can type into; the answer comes from the same check as the send (`InputService.status`), so a session of a kind the route refuses for good is not listed, and `working` means a refusal that passes on its own (a running turn, a question to the person, a draft in the field, a limit). Codex sessions are listed when they run in a modularOS or Obsidian terminal; the route types into them only for a person or the app, never for an agent. Left out: sessions in Terminal.app (it takes one line of 200 characters, less than a handed-over request) and other terminals, the superagent's own conversation and folders, background sessions, closed ones; sessions on other Macs are never known here. Paths in titles become "…"; nothing from the conversation is sent except the title the list already shows.

Compatibility: the keys `mac.*`, `plus.*`, `multiplayer.macs.*`, `multiplayer.tailscale`, `multiplayer.listening` (`isLateKey`) and the screens `tailscale`, `add-folder`, `other-macs` (`LATE_SCREENS`) travel in a separate frame. An app from before them rejects such a frame: these keys stay without a value (`unknown`), and such a read, change or screen alone gives `old-app`; the rest of the command, including `status` and `list`, works as before. A service from before them answers `bad-key` (key) or `bad-value` (screen).

Questions between people are not part of this command: they go through the superagent's own engine (`/ask`, `/superagent`, `/send-file`).
