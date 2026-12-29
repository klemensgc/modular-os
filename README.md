<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/readme/wordmark-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="assets/readme/wordmark-light.svg">
  <img alt="modularOS" src="assets/readme/wordmark-light.svg" width="280">
</picture></p>

<p align="center">Ask a teammate from Claude Code or Codex. Their agent drafts the answer, and it leaves after their yes.<br>See your own agents, and who is waiting for you, at the top of your Mac's screen.</p>

## Install

Paste this into Claude Code or Codex:

```
Install https://github.com/klemensgc/modular-os
```

Your agent checks your Mac, installs everything, repairs what gets in the way and tells you at the end
[what it added](#what-it-adds). No password is needed. (Agents: follow [engine/AGENT.md](engine/AGENT.md).)

You need a Mac with Apple Silicon and macOS 14 or later, and Claude Code or Codex. To ask people, both of you need
[Tailscale](https://tailscale.com) in the same network. Prefer to do it by hand? See [INSTALL.md](INSTALL.md).
There is an early version for [Linux](INSTALL.md#linux) too.

## What it adds

- **The app** in Applications, connected to Claude Code and Codex through their hooks.
- **The commands** `/ask`, `/superagent` and `/send-file`, and `modularos` in `~/.local/bin`.
- **A background program** that starts at login and receives questions from people on your Tailscale network.
- **A short note** in your global `CLAUDE.md` and `AGENTS.md`, and rules that let both agents use `modularos` without
  asking each time. An answer, or a file someone asked for, still waits for your yes.
- **A folder** `~/modularos-superagent` for your knowledge base. Before your yes your agent sees only how many
  past conversations you have, the folders they were in and who is on your network; it reads the conversations after it.
  With the app, that yes is your click on **Build my knowledge base**.
- **Small things:** a helper that shows notifications, a data folder in `~/Library/Application Support`, and a line in
  `~/.zprofile` when Terminal would not find `modularos` without it. The app adds the command `modularos-app`, the skill
  `modularos` for Claude Code and a data folder `~/.modular-context`.

Both parts update themselves. macOS asks once about notifications. `modularos uninstall` takes the commands out again: a
file you did not change since goes back to what it was, from the others only our part is removed. How to remove the app:
[INSTALL.md](INSTALL.md#uninstall).

## What you can do

In Codex, type `$` instead of `/`.

| Type | What happens |
|---|---|
| `/ask Ann who signs off the results?` | The question goes straight to Ann's Mac. Her answer comes back into your conversation. |
| `/superagent` | This conversation becomes your superagent. Questions from people land here, it drafts the answers, and you say yes. With the app you don't need to type it: a question starts it in the background. That needs Claude Code; with Codex alone you answer on the card or open a conversation. It also builds a knowledge base from your own past prompts, on your Mac. |
| `/send-file Ann report.pdf` | The file or folder goes straight to Ann's Mac, any size, without a cloud. |

- **You say yes to every answer.** With the app a card at the top of the screen shows the whole answer, and it goes out when
  you click **Allow**. Without the app Claude Code or Codex shows the text and asks. For someone you mark as trusted, text
  answers go out without asking, and you still see each one.
- **Somebody is away?** It goes out by itself when their Mac is back within 3 days. Later than that, you are asked
  first. A computer of yours that is always on can be your team's
  [mailbox](engine/README.md#mailbox): then it arrives also while your Mac is off.
- **Folders you exclude** are never collected, read or attached. Only you can take an exclusion back.

## The app

Your agent installs the app together with the commands. By hand: `modularos app-install` in
Terminal. You can also download it from [Releases](https://github.com/klemensgc/modular-os/releases/latest) and drag it
to Applications.

<p align="center"><img src="assets/readme/people.png" width="499" alt="Under the notch: Ann Lee asks which contract version is current, Tom is back with a Send again button, and two agents are listed below."></p>

- **A short tour** opens at the notch once: five pictures, and on the last one **Build my knowledge base**. To see it again:
  the menu bar icon, “See how it works”.
- **One dot per agent**, next to the camera. Point at them to see who works, who is done and who needs you.
- **People who wait** are owls on the right, and what your superagent proposes for them is a card on top. A click on an owl
  opens your thread with that person: ask or answer right there, and see whether it arrived.
- **The blue dot** is your superagent while it runs. A click opens its conversation.
- **Full view:** the two arrows under the list. The panel grows into one list of all your agents, running and finished, with
  search, your people and your superagent's files. A click on an agent opens its conversation where it lives.
- **Allow** or **Deny** a permission request without looking for the right terminal.
- **+** starts an agent in the project you pick. Superagent is in the same menu.

Installed by your agent or with `modularos app-install`, it is ready. Dragged in from Releases, it needs one click first:
**Settings › Agents › Connect**. In Codex type `/hooks` once to allow it. It shows what will change in your files, and **Undo** takes it
out again. Everything else is off until you want it, in **Settings › Plugins**: your phone, voice, dictation, the owl.
Your other Macs and Codex are on.

<p align="center"><img src="assets/readme/hero.gif" width="560" alt="Under the notch, the agent Deck needs you: Export the slides to PDF? with Allow and Deny. Allow is clicked and the card folds into three agent dots."></p>

## Update

Both parts update themselves from the releases of this repository, after checking the signature.

- **The commands:** once a day. By hand `modularos update`, off `modularos update off`.
- **The app:** in the background. Off in **Settings › About › Install updates automatically**.

## Uninstall

- **The commands:** type `modularos uninstall` in Terminal. It puts your files back and asks once whether to delete your
  knowledge base too.
- **The app:** click **Undo** in **Settings › Agents**, quit modularOS and drag `moduleONE.app` from Applications to the
  Trash.

Traces and other ways to install: [INSTALL.md](INSTALL.md#uninstall).

## What leaves your Mac

| To | What | How to stop it |
|---|---|---|
| The person you ask or answer | The question, answer or file, over your Tailscale network, straight to their Mac. There is no server of ours in between. If your team runs its own mailbox and their Mac doesn't answer, a sealed copy waits there; the mailbox cannot read it. | Don't send it |
| GitHub | Requests for updates. No data about you or your work. | `modularos update off`; for the app the check stays, the install can be turned off |
| Us, from the app only | Usage and error reports: which features are used and what failed. Never prompts, code, file names or paths. On by default, sent only after the app showed you the notice. The commands send nothing. | **Settings › About**, or `export DO_NOT_TRACK=1` in `~/.zprofile` |
| Anthropic or OpenAI | What your agents do on your own account, as always. A question from somebody you know, with what your superagent reads to answer it. In the full view also your question after Enter, with your own messages from conversations that may fit, and once a day the end of conversations you began or opened again there, and of `/delegate` work done on this computer (a private beta, off until you set it up), for a short summary. | Turn off the notch, and no question starts an agent; don't press Enter; turn off the daily summaries under the superagent's files |
| `api.anthropic.com`, from the app | A connectivity check every 30 seconds, without data. | Quit the app |

Phone, the cloud voice and the Obsidian plugin add more when you turn them on. The full list is in
[TELEMETRY.md](TELEMETRY.md) and [SECURITY.md](SECURITY.md).

## Good to know

- This is early software. Please [tell us](CONTRIBUTING.md) what breaks.
- A trusted person's question is answered without you reading the answer first. Trust only people you would let look
  over your shoulder.
- The app's file is still called `moduleONE.app`.

## Obsidian and the method

modularOS grew out of **modular context**, a way to keep notes that agents can work in: [METHODOLOGY.md](METHODOLOGY.md).
The Obsidian plugin puts Claude Code and Codex next to your notes: install
[BRAT](https://github.com/TfTHacker/obsidian42-brat), add `klemensgc/modular-os` and turn on **Modular Context**. On a Mac
with Apple Silicon it also installs the app, and a short window lets you say no. Formerly
`modular-context-obsidian-plugin`; the old address still works.

## For developers

| Part | Where |
|---|---|
| The commands, `/ask`, `/superagent`, `/send-file`, `/delegate` (Node, no dependencies) | `engine/` |
| The app (Swift) | `apps/macos/` |
| The service behind the app (Node, `127.0.0.1` only) | `core/packages/daemon/` |
| The Obsidian plugin | `core/packages/plugin/` |

Agents change the app's settings with their own command, for example `modularos-app set notch.sound=off`.
[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Testing](TESTING.md) · [Changes](CHANGELOG.md)

## License

MIT, see [LICENSE](LICENSE). The names receptionOS, modularOS and moduleONE and the logos are not covered:
[NOTICE.md](NOTICE.md). Made by [receptionOS](https://receptionos.com).
