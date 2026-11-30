<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/wordmark-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/wordmark-light.svg">
    <img alt="modularOS" src="assets/wordmark-light.svg" width="280">
  </picture>
</p>

<h1 align="center">The OS for AI work. Multiplayer.</h1>

<p align="center">
  modularOS is a Mac app that sits by the notch and shows what your Claude Code and Codex agents are doing.
  You answer them from there, and teammates can ask your agents for help, with your approval on each request.
</p>

<p align="center">
  <a href="https://moduleone.ai/#join"><b>Request an invite</b></a>
  &nbsp;·&nbsp;
  <a href="https://moduleone.ai/os"><b>Live demo</b></a>
  &nbsp;·&nbsp;
  <a href="#follow"><b>Star</b></a>
</p>

<p align="center">
  <img alt="macOS 14 or later, Apple silicon" src="https://img.shields.io/badge/macOS_14%2B-Apple_silicon-222222">
  <img alt="Private beta" src="https://img.shields.io/badge/status-private_beta-c8693a">
  <img alt="License: GPL-3.0-or-later" src="https://img.shields.io/badge/license-GPL--3.0--or--later-555555">
</p>

<p align="center">
  <img src="assets/hero.gif" width="560" alt="Under the notch of a MacBook, the agent Deck needs you: Export the slides to PDF? with Allow and Deny. Allow is clicked, the card shows Deck allowed and folds into three agent dots, which open into the list of agents before the question comes back.">
</p>

## Teammates ask your agents. You decide.

A teammate asks one of your agents for help, and the request opens as a card by the notch. Nothing runs on your Mac
until you click **Allow**, and Multiplayer stays off until you turn it on.

Requests travel over a Tailscale network you both use, signed by each Mac, with no server of ours in between.

<p align="center">
  <img src="assets/multiplayer.gif" width="640" alt="Three teammates' owls sit right of the notch, one with a question mark. A card from Nora, marked verified, asks: Which sign-up variant is live? with Allow and Decline. Allow is clicked, the card shows allowed and folds away.">
</p>

## Every agent, one glance

One dot per Claude Code or Codex agent sits next to the camera. Hover, and the list shows who is working, who is
waiting for you and who has finished.

<p align="center">
  <img src="assets/glance.gif" width="560" alt="The list under the notch: Landing is done, Deck needs you, Docs is working. It folds into three colored dots next to the camera and opens again.">
</p>

## Answer without switching windows

When an agent asks a question or wants permission, its card opens in the list. Click an answer, **Allow** or
**Deny** under the full command, or jump to the agent's terminal.

## New agents start with context

Click **+** next to the dots, type the task and pick a folder. Tick **Add context from my other agents**, and
modularOS writes the first prompt from what your other agents are doing. Nothing starts until you click **Start**.

## Ask Claude to set it up

In any Claude Code chat, say what to change, for example "turn off the sound at the top of my screen". Claude runs the
`modularos` command that comes with the app, and every ordinary change prints an `undo:` line.

What Claude runs for you:

```bash
modularos set notch.sound=off
modularos set notch.dots=projects
```

Claude Code asks your permission first, as it does for any command. If it runs without permission prompts (the
**Set up with Claude** guide can start that way), or you told it not to ask again, ordinary settings change without a
click.

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/architecture-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/architecture-light.svg">
    <img alt="Diagram: Claude Code and Codex hooks report to an agents service on this Mac, which listens on 127.0.0.1 only. The service feeds the app by the notch, and your answers go back the same way. The main things that leave this Mac: Multiplayer to another Mac over Tailscale with no server in between, model calls on your own Claude or Codex account, and usage reports, on by default, which you can turn off." src="assets/architecture-light.svg" width="720">
  </picture>
</p>

1. **Connect.** On first launch, **Get started** shows the change, then adds hooks to Claude Code
   (`~/.claude/settings.json`) and to Codex (`~/.codex/hooks.json`). **Undo** puts the previous files back. Codex asks you to
   approve the hooks once with `/hooks`.
2. **Report.** Each session event goes from a hook to the agents service, a Node process that runs as a child of the
   app on the Node runtime the app ships with. It listens on `127.0.0.1:47823` only and stops when the app quits.
3. **Show and answer.** The menu bar app, written in Swift, draws the widget by the notch. Your click (an answer,
   **Allow**, **Deny**) goes back through the service to the agent.
4. **Change settings.** The same **Connect** click also installs the `modularos` command and a short note that tells Claude about
   it. The command talks only to modularOS on this Mac, over `127.0.0.1`.
5. **Multiplayer.** Both Macs need Tailscale, and each exposes one HTTPS endpoint with `tailscale serve`. People on
   different Tailscale accounts first share their Macs with each other in the Tailscale admin panel. You pair once
   with an invite link, and every request is signed with a key kept in that Mac's keychain. Multiplayer also pairs
   your own Macs.
6. **Models.** Anything that uses a model runs `claude -p` on your own Claude Code account, or `codex exec` on your
   Codex account when there is no Claude Code.

An optional Obsidian plugin, off by default, can host the agents' terminals inside Obsidian.

### What works where

| | Claude Code | Codex |
|---|---|---|
| Dots, the list, the jump to the session | yes | yes (the Codex app opens the conversation, the CLI opens its terminal) |
| Allow / Deny a command from the widget | yes | yes, while modularOS runs; Codex waits up to 15 seconds, then asks in its terminal; a command too long to show gets Deny only |
| A question with options | answer in the widget | answer in Codex |

## Privacy and security

What leaves your Mac:

- **To us.** Usage and error reports go to PostHog Cloud in the EU, tied to a random installation ID, unless you turn
  them off in **Settings › About**. They never include your prompts, your code, file names, paths, or the names of
  your machines and networks. PostHog sees your IP address with each request, as any server does, and does not
  store it.
- **To Anthropic or OpenAI, under your account.** Everything that uses a model sends its text through your own Claude
  Code or Codex. That includes the supervisor, a background check that is on by default: when a session finishes,
  waits for you or looks stuck, it sends a condensed copy of that conversation (up to about 14,000 characters from
  its end) and the bottom of its terminal screen, and gets back a short status.
- **A connectivity check.** A `HEAD` request to `api.anthropic.com` every 30 seconds.
- **An update check.** **Check for Updates…** asks whether a newer version of the app has been published.
- **Between Macs, with Multiplayer on.** Questions and answers travel over your Tailscale network after secrets of
  known shapes are masked. Both Macs keep them in full in their Multiplayer journal, with no time limit.
- **Only when you choose it.** A report you write in **Report a problem…** goes to us when you press send, also when
  usage reports are off. Optional parts that are off by default, such as the phone page, text-to-speech with your own
  ElevenLabs key and the Obsidian plugin, send more once you turn them on.

Besides the reports above, the app sends nothing to its authors.

- **Consent by click.** Nothing runs before you click **Start modularOS**, and nothing is written before you click
  **Connect**. When an agent asks for a change that opens your Mac to others, such as Multiplayer or invite links,
  modularOS asks you at the top of the screen; without your click, nothing changes.
- **No secrets in output.** The `modularos` command never prints a key, a password, an invite link or a token.

The question at the top of the screen protects the command. It does not protect your Mac from an agent that can run
any shell command. Where that line is, the known limits, and how to report a vulnerability: [SECURITY.md](SECURITY.md).

## Get the beta

modularOS is in private beta. The download on [moduleone.ai/os](https://moduleone.ai/os) asks for an invite code. No
code yet? Join the list at [moduleone.ai/#join](https://moduleone.ai/#join), or message Klemens on
[LinkedIn](https://www.linkedin.com/in/klemensgc/).

- A Mac with Apple silicon and macOS 14 or later, and an administrator account.
- A paid Claude plan (Pro or Max) with Claude Code. Optional if Codex is already on your Mac.
- For Multiplayer, Tailscale on both Macs.
- A MacBook with a notch works best. On a Mac without one, the widget sits at the top center of the screen.

The app comes as a signed and notarized disk image (.dmg). First launch: [INSTALL.md](INSTALL.md).

## Status

Private beta, by invitation, and it has run on very few Macs so far. Multiplayer is experimental: a question to
another person's agent has not yet been tried between two people on real Macs. The first launch from the .dmg on a
clean Mac and Claude changing settings have been checked by automated tests, not yet by a person. The source code will be published here
under GPL-3.0-or-later with the public release. Until then this repository holds the documents and the
[issues](https://github.com/klemensgc/modular-os/issues).

## FAQ

<details>
<summary><b>Does it send my code or prompts to you?</b></summary>

No. Usage and error reports, on unless you turn them off, never include prompts, code, file names or paths. Anything
that uses a model runs through your own Claude Code or Codex account, so that text goes to Anthropic or OpenAI under
your account.
</details>

<details>
<summary><b>Can a teammate run things on my Mac?</b></summary>

Not before you click **Allow**. A teammate's request goes to one of your agents, and nothing runs until you allow it
on the card: one approval sends one prompt to the agent you pick, and one answer goes back. Requests come
only over a Tailscale network you both use, and nothing listens until you turn Multiplayer on in its settings.
</details>

<details>
<summary><b>Do I need Tailscale?</b></summary>

Only for Multiplayer, and then on both Macs. The dots, the list, answers and **+** work without it.
</details>

<details>
<summary><b>Do I need a notch?</b></summary>

No. A MacBook with a notch works best; on other Macs the widget sits at the top center of the screen. You need Apple
silicon and macOS 14 or later.
</details>

<details>
<summary><b>Windows or Linux?</b></summary>

No. modularOS is a macOS app for Apple silicon.
</details>

<details>
<summary><b>Is it open source? What does it cost?</b></summary>

Not yet. The source will be published here under GPL-3.0-or-later with the public release; today this repository
holds the documents and the issues. The app is free; models run on your own paid Claude plan, or on your Codex
account.
</details>

<details>
<summary><b>How do I get the beta?</b></summary>

Join the list at [moduleone.ai/#join](https://moduleone.ai/#join), or message Klemens on
[LinkedIn](https://www.linkedin.com/in/klemensgc/). With an invite code, download the app from
[moduleone.ai/os](https://moduleone.ai/os).
</details>

## Follow

Click **Star** at the top of this page (on a phone, under the repository name) to keep modularOS in your GitHub stars;
it also helps other people find it. A star alone sends no notifications.

To hear about new versions, join the list at [moduleone.ai/#join](https://moduleone.ai/#join): news goes out by
email. The public release will also be published as a release here; to get that by GitHub notification, click
**Watch**, choose **Custom**, tick **Releases** and click **Apply**.

## Documents

- [INSTALL.md](INSTALL.md): what you need and the first launch
- [TESTING.md](TESTING.md): what to try first and how to report it
- [SECURITY.md](SECURITY.md): the security model, its known limits and how to report a vulnerability
- [LICENSE](LICENSE): GPL-3.0-or-later
- Live demo: [moduleone.ai/os](https://moduleone.ai/os)

---

modularOS is the second chapter. The first was
[modular-context](https://github.com/klemensgc/modular-context-obsidian-plugin), a plugin that turns an Obsidian
vault into a knowledge base for Claude Code. Made by [receptionOS](https://receptionos.com).
