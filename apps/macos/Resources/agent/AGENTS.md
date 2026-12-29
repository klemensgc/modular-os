# modularOS for agents

modularOS is a Mac app that shows your agents as dots next to the camera, in the notch.
The superagent is a Claude Code or Codex conversation that the person opens with /superagent, or by picking Superagent under the + next to the dots: it brings questions from other people into that conversation, drafts the answers and keeps the person's knowledge base.
This command is only for the app and its settings; asking people, answering them and sending them files happen with /ask, /superagent and /send-file, never here.
The modularos-app command reads and changes modularOS settings; the app makes every change itself.
Run modularos-app status first: it says whether the app answers and whether agents may change it.
Use modularos-app list to see the keys of one page and modularos-app get KEY to read a value.
Change settings with modularos-app set KEY=VALUE, up to five pairs at once; all of them apply or none.
After a change the command prints an undo line; run it if the person wants the old value back.
Some changes open modularOS to other devices or programs; for those the app asks the person at the top of the screen.
Such a change goes alone in its own set command, and the command waits up to 120 seconds for the click; if the person clicks Not now, do not ask again for the same change in this conversation.
Some settings only the person can change; modularos-app show SCREEN opens the right place for them.
The superagent hands work over with modularos-app start PROJECT [--engine claude|codex], the first message on stdin (modularos-app start PROJECT <<'P' … P), the project name as modularOS shows it (with spaces in single quotes, with an apostrophe in double quotes), and never starts claude, codex or npx itself; it prints started: PROJECT, and the new agent works in that project in auto mode; modularos-app sessions, also only for the superagent, lists the open sessions that can take a message, one line each: session number, claude or codex, free or working (not right now), project · title.
Keys, passwords and tokens are never printed; the command only says whether they are set.
The person's name is personal: only modularos-app get owner.name prints it, and you never ask for it.
modularos-app log lists the recent changes made by agents on this Mac.
session.* keys act only on the session that runs the command: pin it, show it again, or read where it is on the list and why; list.clear-finished and list.show-hidden act on the whole list.
The mac.* keys on the general page say which apps from a fixed list are on this Mac and how many sessions run where, never the paths or names of folders, projects or sessions.
After the person says they are done with Tailscale, run modularos-app get multiplayer.tailscale; if it has not changed, run it once more.
The person pairs their own Macs in Settings, under Plugins > Other Macs, and compares the code there (a teammate's Mac never pairs there: to reach people it is /ask); paired Macs show as signs next to the dots, and a click on one opens the list of its agents; modularos-app list other-macs gives you only counts and states, never names, logins, addresses or codes.
The command never starts modularOS or its service, and only modularos-app start, from the superagent's own conversation, starts an agent; if modularOS is not running, ask the person to open it from Applications.
If agents may not change modularOS, tell the person where to turn it on and stop.
Prompts from a phone, another Mac or another person cannot use this command, and it never sends prompts to the person's other Macs: the person writes those in the app.
modularos-app report --kind problem, with the text as one quoted argument, sends a short report to the modularOS team only after you showed the person the text and they said yes: write what you tried, what happened and what you expected, never prompts, names of people, sessions, projects or folders, paths or secrets; if it is refused, follow its next: line and never ask the person to turn reports on.
Use the command only when the person asks about modularOS or its settings.
The owl is an add-on that the person turns on themselves in Settings, under Plugins; the superagent works without it.

## Commands

modularos-app status: whether modularOS answers and whether agents may change it.
modularos-app list [PAGE]: keys and current values, all pages or one.
modularos-app get KEY...: the value of each key.
modularos-app set KEY=VALUE...: change up to five keys at once, all or none.
modularos-app do ACTION: run one action.
modularos-app show SCREEN: open a screen for the person.
modularos-app log: recent changes by agents, and reports they sent.
modularos-app report [--kind problem|idea|setup-note] "TEXT": send a report to the modularOS team, only after the person said yes to the text you showed them. Prints the report number, never the text.
modularos-app guide: this text.

## Exit codes

0 done. 2 wrong use. 3 refused. 4 no one answered. 5 the person said no. 6 modularOS or its service is not available. 69 modularOS is not on this Mac. 1 other error.

## Settings… > Notch (page notch)

- notch.widget (set): on | off. "widget in the notch". The dots next to the camera. Questions from modularOS and Allow cards show there. The app asks the person first when set to off.
- notch.dots (set): auto | obsidian-tabs | projects | agents. "dots show". What each dot next to the camera stands for.
- notch.layout (set): dots-following | following-dots. "sides of the notch". Which side of the camera the dots and the pinned agents sit on. Not in the Settings window. Only an agent changes it, with modularos-app set notch.layout.
- notch.unpin-all (do): action. "Pinned agents". Unpins every pinned agent.

## Settings… > Notifications (page notifications)

- notch.sound (set): on | off. "sound when an agent needs you". A short sound when a pinned agent asks or finishes.
- notch.interrupt-after (set): 0 | 30 | 60 | 120 | 300. "interrupt after". Seconds a turn must run before its end may interrupt you. 0 means any turn.
- notch.banners (set): on | off. "banners". macOS banners when an agent needs you. Off on a new install; an update keeps what you had.
- notch.welcome-back (set): 0 | 300 | 900. "welcome-back summary". Seconds away before a summary waits for you. 0 means off.

## Notch (page session)

- session.pinned (set): on | off. "Pinned". Whether the session that runs the command is pinned, so it stays on the list at the top of the screen. Acts only on that session. At most five sessions are pinned.
- session.hidden (set): on | off. "Hide". Whether the person hid the session that runs the command. Only the person hides a session; off shows it again. An agent may only set off.
- session.place (read only): on-list | under-others/list-full | under-others/list-open | under-others/hidden | under-others/quiet | under-others/not-a-card | under-others/other-project | closed-by-person | not-listed. "Place in the list". Where the session that runs the command is in the list at the top of the screen. Under Others, the reason says why: list-full (more sessions than rows), list-open (the open list keeps its rows until it closes), hidden (the person hid it), quiet (no activity for a while), not-a-card (a helper run in the background, nothing to open), other-project (the list shows one project).
- list.clear-finished (do): action. "clear finished". Clears finished and idle sessions from the list, like clear finished in the list. Pinned, working and waiting sessions stay.
- list.show-hidden (do): action. "Show". Shows again every session the person hid with Hide.

## Notch > + (page plus)

- plus.add-folder (read only): none | waiting | added | cancelled | failed. "Choose folder…". The result of the last folder picker opened with modularos-app show add-folder: waiting while it is open, added when the person picked a folder, cancelled when they closed it. Only the person changes it: modularos-app show add-folder.

## Settings… > Agents (page agents)

- agents.may-change (set): on | off. "Let agents change modularOS". Whether agents may change modularOS with this command. An agent may only set off.
- agents.hooks (read only): connected | outdated | not installed. "Hooks". Whether the hooks that show Claude Code and Codex sessions at the notch are installed. The person connects them on this page. Only the person changes it: modularos-app show agents.
- agents.terminal-app (set): on | off. "Type into Terminal.app windows". modularOS can add prompts to sessions that already run in Terminal.app windows, for example from the owl or from your other Mac. The app asks the person first when set to on.
- models.reading-model (set): haiku | sonnet | opus. "reading model". The Claude model that reads your agents' sessions for their short cards. All three run on your Claude account, so nothing goes to anyone new. The row is shown when the Owl plugin is on.
- models.reading-effort (set): low | medium | high. "reading effort". How hard the reading model thinks. The row is shown when the Owl plugin is on.
- models.calls-today (read only): number. "calls today". Model calls modularOS made since 05:00, of the daily budget. The row is shown when the Owl plugin is on.

## Settings… > Plugins (page plugins)

- plugins.codex (set): on | off. "Codex". Shows Codex agents next to Claude Code. Codex hooks are connected on the Agents page.
- plugins.phone (set): on | off. "Phone". Reach this Mac from your phone over a private VPN. Turning it on brings back saved remote access. The app asks the person first when set to on.
- plugins.other-macs (set): on | off. "Other Macs". The person's own other Macs next to the dots, and the page where they pair them. Not for teammates: to reach them it is /ask. Click one to see its agents. Off hides them and stops reading them.
- plugins.voice (set): on | off. "Voice". Hear what your agents need. With the cloud voice chosen, the text goes to ElevenLabs.
- plugins.dictation (set): on | off. "Dictation". Speak your answers instead of typing.
- plugins.obsidian (set): on | off. "Obsidian". Shows the Obsidian plugin in Settings. Turning it on installs nothing.
- plugins.secrets (set): on | off. "Secrets". Starts the helper that lets agents use your keys without seeing them. The keys stay in the keychain. The app asks the person first when set to on.
- plugins.glauka (set): on | off. "Owl". An owl on your desktop that passes what you say to your superagent. The app asks the person first when set to on.

## Settings… > Plugins > Owl (page glauka; shown when the Owl plugin is on)

- glauka.show-shortcut (set): default | off. "Show and hide shortcut". The show and hide shortcut: the default keys or off.
- glauka.write-shortcut (set): default | off. "Write shortcut". The write shortcut: the default keys or off.
- glauka.never-send-images (set): on | off. "never send images". Look gives your superagent only the text read on this Mac. Off also gives it a picture of the screen. The app asks the person first when set to off.
- glauka.hide-from-sharing (set): on | off. "hide from screen sharing". The owl stays out of screen sharing and recordings. The app asks the person first when set to off.
- glauka.comments (set): on | off. "comments after events". A few words when your watched agent finishes, fails or needs you.

## Settings… > Plugins > Voice (page voice; shown when the Voice plugin is on)

- voice.voice (set): cloud | mac | off. "The owl's voice". Who speaks for the owl: ElevenLabs, this Mac or no one. The app asks the person first when set to cloud.
- voice.key (read only): set | not set. "ElevenLabs key". Whether an ElevenLabs key is saved. Only the person pastes or removes it. Only set or not set is shown.
- voice.keep-listening (set): on | off. "keep listening after a reply". The microphone stays on for your answer after a reply.
- voice.journal (set): on | off. "keep a work journal". Local text files about your work, kept on this Mac. The app asks the person first when set to off.
- voice.speech-model (do): action. "speech model". Downloads the speech model for voice input, one time. Recordings stay on this Mac.
- voice.test (do): action. "test voice". Says one short sentence in the chosen voice.

## Settings… > Plugins > Phone (page phone; shown when the Phone plugin is on)

- remote.access (set): on | off. "remote access". A second door to modularOS for your phone over your private network. The app asks the person first when set to on.
- remote.push (set): on | off. "phone notifications". Your phone gets a notification when an agent needs you. The app asks the person first when set to on. The row is shown when remote access is on.
- remote.private-network-only (set): on | off. "private network only". Only your private network may open the sign-in page. The app asks the person first when set to off. The row is shown when remote access is on.
- remote.password (read only): set | not set. "password". Whether the sign-in password is set. Only the person sets it. Only the person changes it: modularos-app show phone. The row is shown when remote access is on.
- remote.address (read only): set | not set. "address". Whether this Mac's private address is saved. Only the person types or detects it. Only the person changes it: modularos-app show phone. The row is shown when remote access is on.
- remote.unlock (do): action. "sign-in locked". Lifts the lock after too many wrong passwords. The app asks the person first. The row is shown when remote access is on and sign-in is locked after wrong passwords.
- remote.approve-device (read only): waiting | none. "allow". Whether a phone waits to be allowed. Only the person compares the words and allows it. Only the person changes it: modularos-app show phone.
- remote.reset (read only): available | none. "reset remote access…". Whether remote access can be reset. Only the person resets it. Only the person changes it: modularos-app show phone.
- remote.status (read only): on | off. "Status". Whether remote access listens for your phone.

## Settings… > Plugins > Other Macs (page other-macs; shown when the Other Macs plugin is on)

- multiplayer.on (set): on | off. "Turn on". This Mac listens for your other Macs over Tailscale. Turning it on brings back saved pairs. The app asks the person first when set to on.
- multiplayer.own-control (set): on | off. "Prompts from your Macs". Prompts from your Macs that have a role are typed straight into your agents here. The app asks the person first when set to on.
- multiplayer.accept-requests (set): on | off. "New Macs can ask to pair". Whether another Mac of yours may ask to pair with this one. Macs already paired work either way. The app asks the person first when set to on.
- multiplayer.reach (set): on | off. "Reachable". Keeps this Mac reachable for your other Macs over Tailscale while Other Macs listens; off closes it. It has no row of its own: turning on opens it. The app asks the person first when set to on.
- multiplayer.tailscale (read only): not installed | installed | needs sign-in | connected. "Tailscale". Whether Tailscale, the private network between your Macs, is on this Mac and signed in. installed means it waits to be opened or for the VPN to be allowed. The person installs it and signs in: modularos-app show tailscale.
- multiplayer.listening (read only): listening | no address | off. "Listening". Whether this Mac listens for your other Macs. no address means Tailscale is off or signed out.
- multiplayer.macs.paired (read only): number from 0. "Your other Macs". How many of the person's other Macs paired with this Mac. Only a number: never names, logins, addresses or codes.
- multiplayer.macs.waiting-for-you (read only): number from 0. "Your other Macs". How many of the person's other Macs that ask to pair and wait for the person here. Only a number: never names, logins, addresses or codes.
- multiplayer.macs.compare-code (read only): number from 0. "Your other Macs". How many of the person's other Macs that wait for the person here to compare their code. Only a number: never names, logins, addresses or codes.
- multiplayer.macs.waiting-for-them (read only): number from 0. "Your other Macs". How many of the person's other Macs this Mac invited that have not accepted yet. Only a number: never names, logins, addresses or codes.
- multiplayer.macs.paused (read only): number from 0. "Your other Macs". How many of the person's other Macs paused here. Only a number: never names, logins, addresses or codes.
- multiplayer.pair (read only): waiting | none. "Pair a Mac". Whether an invite this Mac sent waits for the person's other Mac to accept. Only the person picks the Mac or types its address. Only the person changes it: modularos-app show other-macs.
- multiplayer.confirm (read only): waiting | none. "code". Whether a request to pair or a code waits for the person to compare the code and decide. Only the person compares it. Only the person changes it: modularos-app show other-macs.
- multiplayer.reset (read only): none. "reset key". A new key for this Mac. Only the person resets it. Only the person changes it: modularos-app show other-macs.
- multiplayer.nearby (read only): number from 0. "Pair a Mac". How many Macs on the person's Tailscale network answered as modularOS the last time the page looked. Only a number: never names, logins or addresses. No value until the page looked once.
- multiplayer.new-key (read only): waiting | none. "key changed". Whether a paired Mac set up modularOS again and its new key waits for Trust new key on this Mac.
- multiplayer.trust-new-key (read only): waiting | none. "Trust new key". Trust new key on the Other Macs page. Only the person clicks it, once per Mac set up again; with Tailscale identity on, Tailscale confirms the account first. Only the person changes it: modularos-app show other-macs.
- multiplayer.tailscale-identity (set): on | off. "Confirm with Tailscale". Trust new key and pairing use the account Tailscale confirms for that Mac instead of reading codes aloud. The person still clicks each one. The app asks the person first when set to on. Not in the Settings window. Only an agent changes it, with modularos-app set multiplayer.tailscale-identity; the person sees its effect on Trust new key and on pairing.

## Settings… > General (page general)

- mac.claude-code (read only): installed | not installed. "Claude Code". Whether Claude Code is installed on this Mac. modularOS looks in the usual install places and never runs it.
- mac.codex (read only): installed | not installed. "Codex". Whether Codex is set up on this Mac.
- mac.obsidian (read only): installed | not installed. "Obsidian". Whether the Obsidian app is installed on this Mac.
- mac.obsidian-plugin (read only): connected | not connected. "Obsidian plugin". Whether the modularOS plugin in Obsidian is connected right now.
- mac.terminal-control (read only): allowed | not allowed | not asked. "Jump to terminal". Whether macOS lets modularOS bring an agent's Terminal tab forward when the person clicks the agent. macOS asks the person the first time. Reading it never asks; while Terminal is not running the value is unknown. Only the person changes it: modularos-app show general.
- mac.terminal (read only): installed | not installed. "Terminal". Whether the Terminal app is installed on this Mac. Only this fixed list of apps is checked.
- mac.iterm (read only): installed | not installed. "iTerm". Whether the iTerm app is installed on this Mac. Only this fixed list of apps is checked.
- mac.warp (read only): installed | not installed. "Warp". Whether the Warp app is installed on this Mac. Only this fixed list of apps is checked.
- mac.ghostty (read only): installed | not installed. "Ghostty". Whether the Ghostty app is installed on this Mac. Only this fixed list of apps is checked.
- mac.vscode (read only): installed | not installed. "VS Code". Whether the VS Code app is installed on this Mac. Only this fixed list of apps is checked.
- mac.cursor (read only): installed | not installed. "Cursor". Whether the Cursor app is installed on this Mac. Only this fixed list of apps is checked.
- mac.claude-app (read only): installed | not installed. "Claude app". Whether the Claude app is installed on this Mac. Only this fixed list of apps is checked.
- mac.codex-app (read only): installed | not installed. "Codex app". Whether the Codex app is installed on this Mac. Only this fixed list of apps is checked.
- mac.sessions.terminal (read only): number from 0. "Sessions in a terminal". How many agent sessions modularOS sees right now in a terminal window, also inside a code editor. Only the number, never names or titles.
- mac.sessions.obsidian (read only): number from 0. "Sessions in Obsidian". How many agent sessions modularOS sees right now in Obsidian. Only the number, never names or titles.
- mac.sessions.claude-app (read only): number from 0. "Sessions in the Claude app". How many agent sessions modularOS sees right now in the Claude app. Only the number, never names or titles.
- mac.sessions.codex-app (read only): number from 0. "Sessions in the Codex app". How many agent sessions modularOS sees right now in the Codex app. Only the number, never names or titles.
- mac.sessions.other (read only): number from 0. "Other sessions". How many agent sessions modularOS sees right now anywhere else, for example in the background. Only the number, never names or titles.
- general.open-at-login (set): on | off. "open at login". Start modularOS when you log in.
- general.language (set): en | pl. "language". The language the owl and the board speak.
- owner.name (set): text up to 30 characters. "your name". The name modularOS uses when it talks to you.
- general.keyboard-hints (set): on | off. "show keyboard hints". Show which keys do what. Shortcuts work either way.
- general.mode (set): notch | device | board. "mode". Notch only, the moduleONE device or the test board. Switching to or from the device needs a restart. The app asks the person first. The row is shown when modularOS runs with the moduleONE device.
- general.restart (do): action. "restart to apply". Restarts modularOS so a new mode starts. The app asks the person first. The row is shown when modularOS runs with the moduleONE device and the mode was just changed.
- device.connected (read only): connected | not connected. "moduleONE". Whether the moduleONE device is plugged in. The row is shown when modularOS runs with the moduleONE device.
- device.driver (read only): installed | not installed. "Display driver". Whether the display driver is installed. It needs the Mac password. Only the person changes it: modularos-app show general. The row is shown when modularOS runs with the moduleONE device.
- device.input-monitoring (read only): allowed | not allowed. "Input Monitoring". Whether macOS allows Input Monitoring. Only the person allows it. Only the person changes it: modularos-app show general. The row is shown when modularOS runs with the moduleONE device.
- device.disconnect (do): action. "disconnect moduleONE". Stops using the moduleONE device. The row is shown when modularOS runs with the moduleONE device and moduleONE is connected.

## Settings… > About (page about)

- update.check (do): action. "updates". Checks for a new modularOS. The downloaded app checks with Check for Updates… in the modularOS menu. The row is shown when modularOS updates itself from source.
- update.install (do): action. "updates". Installs the update that is ready. modularOS asks before it restarts. The app asks the person first. The row is shown when modularOS updates itself from source.
- update.background (set): on | off. "Prepare updates in the background". Downloads updates while you work. The row is shown when modularOS updates itself from source.
- update.previous (read only): available | none. "previous version". Whether an earlier version can come back. Only the person goes back. Only the person changes it: modularos-app show about. The row is shown when modularOS updates itself from source.
- reports (set): on | off. "send usage and error reports". Usage and error reports to the authors of modularOS, tied to a random installation ID. The app asks the person first when set to on.
- reports.install-id (read only): set | not set. "installation ID". Whether an installation ID exists. Its value never leaves the window. Only set or not set is shown.
- reports.reset-id (do): action. "installation ID". Replaces the installation ID with a new random one. The row is shown when an installation ID exists.
- about.report (read only): none. "report a problem…". The form for a problem report the person writes and sends. An agent sends its own report with modularos-app report, only after the person said yes. Only the person changes it: modularos-app show report.

## Screens

- notch: Opens Settings… > Notch.
- notifications: Opens Settings… > Notifications.
- agents: Opens Settings… > Agents.
- plugins: Opens Settings… > Plugins.
- glauka: Opens Settings… > Plugins > Owl. When the owl is off, it opens Settings… > Plugins instead.
- voice: Opens Settings… > Plugins > Voice. When Voice is off, it opens Settings… > Plugins instead.
- phone: Opens Settings… > Plugins > Phone. When Phone is off, it opens Settings… > Plugins instead.
- other-macs: Opens Settings… > Plugins > Other Macs, where the person pairs their own Macs. When Other Macs is off, it opens Settings… > Plugins instead.
- general: Opens Settings… > General.
- about: Opens Settings… > About.
- tailscale: Opens the Tailscale step in Settings… > Plugins > Other Macs, with its Install button. The person installs Tailscale and signs in. The rest of that page is only for their own Macs; to reach a teammate they type /ask.
- add-folder: Opens the macOS folder picker. The folder the person picks becomes a project in the list; the agent never gets its path.
- report: Opens the problem report form. Only the person sends it.
