# modularOS engine

A small macOS library for Claude Code and Codex. Your agent asks a teammate on the same Tailscale network and gets an answer that teammate approved, and it builds a knowledge base from your own prompts, on your Mac. No telemetry, no dependencies beyond Node 22+.

Names: command `modularos`, skills `/ask`, `/superagent` and `/send-file` (with `$` in Codex), home `~/modularos-superagent/`.

## Install

Paste this to Claude Code or Codex:

> Install https://github.com/klemensgc/modular-os

The agent checks the Mac, installs the commands and the app, repairs what it can and says what was added ([AGENT.md](AGENT.md)). Or only the commands, in Terminal, where it lists every change and asks once:

```sh
curl -fsSL https://raw.githubusercontent.com/klemensgc/modular-os/main/engine/install.sh | sh
```

It needs macOS 14 and no password. It adds the program, the three skills for both clients, a marked block in `~/.claude/CLAUDE.md` and `~/.codex/AGENTS.md`, permission rules in `~/.claude/settings.json` and `~/.codex/rules/`, the home, a background process that starts at login, and a helper that shows notifications. Every change is recorded; `modularos uninstall` takes it back (see Uninstall). An installation from before 3.0 is moved over with its data.

Options: `--plan` (only the list), `--yes` (no question), `--open` (opens the superagent at the end), `--client claude|codex`, `--no-allow` (see Permissions), `--from <folder>` (a local copy).

## First conversation

The agent says what it found (people on your network, conversations with Claude and Codex, projects) and asks for one "yes". Then it connects you with the people, builds the base from the 10 most active projects, and offers one ready question to a teammate. Name anything to leave out in the same reply.

With the app there is no conversation to begin with: the last card of its short tour has "Build my knowledge base". After that click the background process connects you with the people and collects your prompts. It then gives your own Claude (`claude -p`, model Sonnet) or Codex (`codex exec`) one batch at a time and writes down what comes back.

- **Nothing starts without the click,** and nothing tries again by itself. When it needs you (sign in, a used-up limit), the app says so and the next click goes on where it stopped.
- **It uses your subscription's limit:** at most three batches for each of the 10 most active projects, so up to 30 calls; an answer that cannot be saved is asked for once more. The rest waits until you ask your superagent for more. API keys in your environment are not passed on.
- **The client only reads and answers.** It gets the text on its input. Claude has no tools at all; Codex has no shell, web or connectors, runs read-only and without your own rules, but may still keep a few built-in helpers. Old prompts can hold somebody else's text, so the program checks every answer: it removes no note, changes none you confirmed or that the client was not shown, and marks all it writes as a hypothesis.
- **Stop** ends it after the current batch (up to 5 minutes). What is written stays.

A new superagent opens in the Claude app or in Terminal: `modularos app where claude` or `modularos app where terminal`, or the app's Settings › Setup. Without a choice it is the Claude app when you have it.

## Asking and answering

- **Ask:** `/ask Ann who signs off the results?` goes out at once, because you typed it. When the agent wants to ask somebody on its own, it asks you first. The answer lands in the conversation that asked.
- **Answer:** the question lands in the conversation where `/superagent` runs. The agent writes the answer from the base and your files, and Claude Code or Codex shows the whole text and asks you. That is the only confirmation. With no such conversation it is a notification, and a click opens one.
- **No answer:** tell the agent to close the question. The asker sees "closed without an answer" and nothing else, never why. The agent never closes one on its own. A file you do not accept is not reported.
- **Trusted people:** "answer Ann without asking me" lets text answers to Ann go out on their own; you see each of them. Files, attachments, their very first question, long texts, and anything after 30 answers to one person in a day still ask. "Stop" takes it back.
- **Somebody is away:** a question, answer or file goes out by itself when their Mac is back within 3 days. After that it waits 30 days for your word: "Tom is back · Send again". If your team has a [mailbox](#mailbox), it arrives also while your Mac is off.
- **Files:** `/send-file Ann report.pdf` sends a file or folder of any size straight to that Mac, into `~/modularos-received/`, never over an existing file. The first file from another account waits for a click there. Keys and passwords inside a folder (`.env`, `*.pem` and the like) stay here, and you are told which.
- **Exclusions:** excluded folders are never collected, read or attached. An agent may add one; only you remove one (`modularos exclude remove`).

`modularos help` lists every command, `modularos doctor` says in plain words what is wrong.

## Mailbox

Optional. Everything goes straight from Mac to Mac, so both have to be on. A mailbox is one computer on your Tailscale network that is always on. When the other Mac doesn't answer, yours leaves a sealed letter there: a question, an answer, "opened", "closed" or a file. The other Mac takes it when it is back. A letter nobody took in 3 days is thrown away.

It is one file, `scripts/box.mjs`, for Linux or macOS with Node 20 or newer and Tailscale. On that computer:

```sh
node box.mjs        # letters go to ~/modularos-mailbox
```

The Macs find it by themselves within a few minutes. To keep it running on Linux, save this as `~/.config/systemd/user/modularos-mailbox.service`, then run `systemctl --user enable --now modularos-mailbox` and `loginctl enable-linger`:

```ini
[Service]
ExecStart=/usr/bin/node %h/box.mjs
Restart=always
RestartSec=10

[Install]
WantedBy=default.target
```

- **What it sees:** which Mac left what kind of letter for which Mac, when, and how big it is. It cannot read or change a letter, or pretend that one arrived: only the two Macs have the key.
- **Two Macs have to meet once.** Each pair learns each other's key when both are on the network at the same time, and again after modularOS was removed and installed anew. Until then, and with a version that doesn't know the mailbox, things wait as they do without one.
- **Which computer:** one that belongs to your network, not a shared or tagged one, and not a Mac that runs modularOS itself, because both use port 48231. Turn key expiry off for it in the Tailscale console, or the mailbox goes quiet when the key ends.
- **Room:** 200 letters from one Mac to another, 1000 from one Mac in all, and at most half of the free space there for the files of one Mac.
- **More than one:** a letter is left in every mailbox on the network. Any computer on it can say that it is one: such a computer sees what a mailbox sees, and no more.

## Permissions

Claude Code and Codex use `modularos` without asking each time. They always ask before:

- an answer is sent (`answer send`),
- a file is sent after somebody's question (`file send --re`), or a question to a third person while somebody else's is open and for half an hour after (`ask send --confirm`),
- somebody becomes trusted (`trust add`), or a person gets another Mac (`people link --confirm`),
- modularOS is installed again (`install --yes`),
- modularOS is removed from a conversation (`uninstall --yes`).

`--no-allow` installs only the rules that ask, also when it is installed again; `modularos permissions`, typed in Terminal, adds the rest later.

## Updates

People update on different days. Every version works with every released one since 3.0.2: questions, answers and files arrive either way, and what an older one doesn't know yet waits or is left out, never lost. `test/released.test.mjs` tries each of them, and a release that breaks it is not packed.

Once a day the background process looks at the latest release. A newer engine is downloaded, its checksum and signature are checked, it is tried out, and then it replaces the program folder. If it does not start within 30 seconds, the version before it comes back; when the Mac was switched off in the middle, `modularos update` or `modularos doctor` brings it back. An older version never goes in, and your base, people and questions are not touched. By hand: `modularos update`. Off: `modularos update off`.

## The app

The agent that sets modularOS up installs the app too; the command in Terminal above does not. `modularos app-install` adds the modularOS app (your agents and waiting questions as dots at the top of the screen) after checking its checksum, Developer ID and notarisation. The engine works without it.

## Uninstall

In Terminal, `modularos uninstall` asks once whether to delete your data too; `modularos uninstall --delete-data` also deletes the base, questions and exclusions.

From a conversation the agent runs `modularos uninstall --yes`, your client asks, and your data stays. Files nobody changed since the install return to their exact previous bytes; in others, and in Claude Code's `settings.json`, only our part is cut out. Your base, received files and the list of excluded folders stay unless you delete them, so that a later install does not collect what you excluded.

## Security

What leaves this Mac: the questions, answers and files you send, and the fact that you opened or closed somebody's question, over Tailscale, straight to the other Mac, or sealed in your team's mailbox when that Mac doesn't answer and there is a mailbox; and requests to github.com for updates and the app (nodejs.org once, when Node is missing). Analysing your past prompts sends them once more to Claude or Codex, under your own account, as when you typed them. To find the others, it also says hello to every computer on your tailnet, once an hour and more often to a silent one: which program this is, and its public key for the mailbox. Nothing else.

- **Who can reach it.** The background process listens only on this Mac's Tailscale address, port 48231, and asks Tailscale who is calling. Only people in your tailnet can ask, only from a Mac, with at most 20 open questions each. A server on somebody's account cannot speak for them.
- **What others send is data.** The skills say so, but a model can be talked into things. That is why sending is guarded by your client's permission prompt and by checks in the program, not by the skill's text. Both are weaker than a separate window: another program running as you could call the same commands.
- **Your yes must be yours.** In a mode that skips prompts, or in Codex with an automatic approvals reviewer, somebody other than you may say yes. `modularos doctor` warns about the Codex setting.
- **Trusted people carry a risk.** For them nobody reads an answer before it leaves, so a cleverly worded question could draw out something from your base or your files. Trust only people you would let look over your shoulder; exclude folders they must not see.
- **Words from the app.** `modularos app say` hands your agent text as if you had said it. Agents are denied that command and `modularos app build`, but a program running as you is not. Such text is never a yes to an answer, a file or a trusted person.
- **Updates** need a signature made with the same key as the app's. The key is not in the repository or in the release.
- **What is stored.** Your prompts, base and questions sit in your home folder, readable only by you. `app.json` holds the text of waiting and recent questions for the app; `sent.log` holds ids, recipients and sizes, never text.

## Development

```sh
node --test test/             # temporary HOME only: no network, windows, sounds or real clients
node scripts/loc.mjs          # at most 3 000 lines in src/, helper/ and install.sh
scripts/build-helper.sh       # the notification helper, for this Mac only
scripts/build-helper.sh --sign "<Developer ID>" <dir>   # for a release; then notarise and staple it
node scripts/pack.mjs --out <dir> --helper <dir>/Helper.app --sign-update <Sparkle's sign_update>
```

`pack.mjs` writes `modularos-engine-<version>.tar.gz` and `modularos-engine.json`. **Every release of the app must carry both**, because the address of the latest release is shared.

Tests use loopback, a made-up Tailscale list and a stand-in for the helper. Not covered by them: two real Macs, a mailbox on a real Linux computer, a sleeping Mac, real notifications, `launchctl`, and a real Claude Code or Codex following the skills.
