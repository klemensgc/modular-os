# modularOS engine

A small library for Claude Code and Codex on a Mac, early on Linux too. Your agent asks a teammate on the same Tailscale network and gets an answer that teammate approved, and it builds a knowledge base from your own prompts, on your Mac. No telemetry, no dependencies beyond Node 22+.

Names: command `modularos`, skills `/ask`, `/superagent` and `/send-file` (with `$` in Codex), and `/delegate` for those who set it up, home `~/modularos-superagent/`.

## Install

Paste this to Claude Code or Codex:

> Install https://github.com/klemensgc/modular-os

The agent checks the Mac, installs the commands and the app, repairs what it can and says what was added ([AGENT.md](AGENT.md)). Or only the commands, in Terminal, where it lists every change and asks once:

```sh
curl -fsSL https://raw.githubusercontent.com/klemensgc/modular-os/main/engine/install.sh | sh
```

It needs macOS 14 and no password. It adds the program, the four skills for both clients, a marked block in `~/.claude/CLAUDE.md` and `~/.codex/AGENTS.md`, permission rules in `~/.claude/settings.json` and `~/.codex/rules/`, the home, a background process that starts at login, and a helper that shows notifications. Every change is recorded; `modularos uninstall` takes it back (see Uninstall). An installation from before 3.0 is moved over with its data.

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
- **Answer:** the question lands in the conversation where `/superagent` runs. With the app open and no such conversation, a question from somebody you know starts one in the background (Claude Code, signed in; it uses your limit). The agent writes the answer from the base and your files. A card at the top of the screen shows all of it, and it leaves when you click **Allow**; without the app Claude Code or Codex shows the whole text and asks you. That is the only confirmation. Somebody who is new waits on a card until you let them in. With no app and no such conversation it is a notification, and a click opens one.
- **Hand it on:** when a conversation that is already open should do the work, the card shows what it would get and which one it is. This works for Claude Code and Codex in the terminals of the Obsidian plugin.
- **No answer:** tell the agent to close the question. The asker sees "closed without an answer" and nothing else, never why. The agent never closes one on its own. A file you do not accept is not reported.
- **In the app:** click a person's owl to see what passed between you in the last 30 days and where each thing is. What you write there is yours: an answer goes out as you typed it, with no agent in between. A question goes through your superagent, which adds only the context the other person needs; Send is your yes, so nothing asks again. "Draft it" lets the superagent write an answer that waits in the field until you send it. With no superagent open, one starts in the background (Claude Code, signed in, and you once said that you trust its folder); otherwise a window opens and the app says why.
- **Shown:** when an answer has really been printed in the conversation of the one who asked, the other Mac is told that one word. It does not mean that somebody read it.
- **Trusted people:** "answer Ann without asking me" lets text answers to Ann go out on their own; you see each of them. Files, attachments, their very first question, long texts, and anything after 30 answers to one person in a day still ask. "Stop" takes it back.
- **Somebody is away:** a question, answer or file goes out by itself when their Mac is back within 3 days. After that it waits 30 days for your word: "Tom is back · Send again". If your team has a [mailbox](#mailbox), it arrives also while your Mac is off.
- **Files:** `/send-file Ann report.pdf` sends a file or folder of any size straight to that Mac, into `~/modularos-received/`, never over an existing file. The first file from another account waits for a click there. Keys and passwords inside a folder (`.env`, `*.pem` and the like) stay here, and you are told which.
- **Exclusions:** excluded folders are never collected, read or attached. An agent may add one; only you remove one (`modularos exclude remove`).

`modularos help` lists every command, `modularos doctor` says in plain words what is wrong.

## Handing work over

**Private beta:** off until you connect a second computer below; the command itself comes with that step.

`/delegate finish the report` hands the work of this conversation to another computer of yours, so that you can close the laptop. The result comes back into the same conversation.

**Set it up once.** `modularos delegate` on the laptop prints the line for the other Mac, which prints the line for the laptop:

```sh
modularos delegate allow n1234CNTRL              # on the other Mac: take work from this laptop, by its Tailscale number
modularos delegate use n5678CNTRL --name mini    # on the laptop: send work there
```

The other Mac needs the same Tailscale account, modularOS 3.4.0 or newer and a Claude Code (2.1.356 or newer) that is signed in; `allow` tries it out with one short question to the model.

- **What goes along:** your order, the conversation since its last summary, the files it needs, your `CLAUDE.md` rules and skills. To your own Mac also the project's files with keys, which are deleted there when the work ends. To a shared computer files with keys only when you name them; a filter looks for the rest, and no filter sees everything.
- **When you can close the laptop.** First the agent there says what it is missing, and your laptop sends it. "You can close the laptop" comes only after the first real answer of the model at work.
- **What it can do there:** work in a folder of its own, in the sandbox of Claude Code. No network, no other files, no sign-ins of yours. Before every piece of work modularOS tries to get out of that sandbox; when it can, nothing runs. You can open one address (`--net registry.npmjs.org`); whatever is opened can also be written to.
- **Mail, posts and pushes** are prepared there and go out from your laptop.
- **What comes back** waits in a folder. After one yes (`delegate apply`) it goes into the project, file by file; a file you changed meanwhile is left alone, and so are `.git` and `.claude`.
- **When the other computer doesn't answer,** nothing is sent, and no other computer is tried. It works on after a restart once you sign in there, when Claude's limit is over, and when the internet or free space is back; your laptop says what it waits for. It has to stay awake: System Settings › Energy.
- **From Codex** the conversation itself does not go along, only the order, the files and the rules (`AGENTS.md` too), and the result does not wake the conversation: ask for it.
- **Stop:** `modularos delegate stop <id>`. Take the permission back: `delegate allow --remove <number>` there, `delegate use --remove mini` here.

A result nobody fetched is deleted after 30 days. The work stands in `~/modularos-work`, readable by that account; a folder of yours with that name stays as it is. Uninstalling moves results that are not in a project yet to `~/modularos-received`.

### A shared computer

A Linux computer on your network can take work too, from everybody on it. It needs a Claude Code that is signed in. One command, without `sudo`:

```sh
curl -fsSL https://raw.githubusercontent.com/klemensgc/modular-os/main/engine/install.sh | sh -s -- --shared
```

It starts after every sign-in; `loginctl enable-linger` keeps it on without one. A mailbox you started by hand there has to go first, its letters stay. For the sandbox it needs `bubblewrap`, `socat` and, on Ubuntu, one permission; without them it refuses, and `modularos doctor` shows the command an administrator runs once.

The installer prints the line that each laptop runs once: `modularos delegate use <number> --name shared`.

**Take over.** In the modularOS window there, press **Take over** next to the work and go on in a terminal, in the same conversation and the same sandbox. **Let it finish** gives it back to the agent, **Send back** sends it to the laptop that asked. Everybody works in one account there: whoever can sit down at it can read and take over the work while it runs.

**Questions and files.** The computer can also write to people and be asked, under its own name, never as the person on whose Tailscale account it is. The first time you are asked once: "studio-box, a shared computer on Tom's account, wants to write to you. Anyone who uses it could." Until you say yes, nothing of what it wrote is kept on your Mac, not even the name of a file. After that its questions and files arrive like a teammate's, and you can write to it. **Stop** in its thread takes the yes back. Both sides need modularOS 3.4.0; to an older Mac it sends nothing and says so. Everybody who uses that computer sees what comes to it.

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
- a shared computer may write to you (`file accept --computer`),
- somebody becomes trusted (`trust add`), or a person gets another Mac (`people link --confirm`),
- another computer may send work here or gets work from here (`delegate allow`, `delegate use`), finished work goes into your project (`delegate apply`), or work leaves with an opened address, a named file with keys, or from a conversation that saw somebody else's question (`--net`, `--secret`, `--confirm`),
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

From a conversation the agent runs `modularos uninstall --yes`, your client asks, and your data stays. Files nobody changed since the install return to their exact previous bytes; in others, and in Claude Code's `settings.json`, only our part is cut out. A superagent that works without a window is stopped; its conversation stays in Claude Code. Work you sent to another computer is stopped there, and work that another computer sent here is stopped and deleted, each with a line about it. Your base, received files and the list of excluded folders stay unless you delete them, so that a later install does not collect what you excluded.

## Security

What leaves this Mac: the questions, answers and files you send, the fact that you opened or closed somebody's question, and that an answer was shown in your conversation, over Tailscale, straight to the other Mac, or sealed in your team's mailbox when that Mac doesn't answer and there is a mailbox; the work you hand over with `/delegate`, straight to the computer you chose; and requests to github.com for updates and the app (nodejs.org once, when Node is missing). Analysing your past prompts sends them once more to Claude or Codex, under your own account, as when you typed them. So does a search in the full view once you press Enter: your words, and what you wrote in the conversations that may fit, except those in excluded folders. Daily summaries send, at most once a day and only when there is something new, the last words of conversations you began or opened again from the full view and of `/delegate` work done here; one switch in the full view turns them off. To find the others, it also says hello to every computer on your tailnet, once an hour and more often to a silent one: which program this is, and its public key for the mailbox. Nothing else.

- **Who can reach it.** The background process listens only on this Mac's Tailscale address, port 48231, and asks Tailscale who is calling. Only people in your tailnet can ask, from a Mac, with at most 20 open questions each. A computer that is not a Mac cannot speak for the person on whose account it is: it has its own name, its first question or file only asks for your yes, unread, and with that yes it may ask, send files and answer what you asked it. It can never be trusted and never send work here. What system a computer runs it says itself, through Tailscale: somebody with administrator rights on a server of your network who makes it claim to be a Mac would pass as the owner of that account.
- **What may start a program here.** A file starts nothing. A question starts your own Claude Code in the background while the app shows cards, and only from somebody you are connected with, wrote to, trust or let in. It runs in the mode that asks before anything that is not allowed, reads what it needs to answer and sends nothing without your click on the card, except a text answer to a trusted person. To stop that, turn the notch off: questions come as notifications again. Work of `/delegate` starts one too, and only from a device you allowed on this Mac by its Tailscale number, never by a name or an account. Nobody is allowed until you do it.
- **The sandbox is Claude Code's,** and its makers do not call it a security boundary. It holds back the agent, not somebody who broke into the account. What the agent reads goes to Anthropic, where the model runs, and a file it brings back can do harm once you run it: `delegate apply` names new programs.
- **What others send is data.** The skills say so, but a model can be talked into things. That is why sending is guarded by your client's permission prompt and by checks in the program, not by the skill's text. Both are weaker than a separate window: another program running as you could call the same commands.
- **Your yes must be yours.** In a mode that skips prompts, or in Codex with an automatic approvals reviewer, somebody other than you may say yes. `modularos doctor` warns about the Codex setting.
- **Trusted people carry a risk.** For them nobody reads an answer before it leaves, also when no superagent was open and you are not at this Mac, so a cleverly worded question could draw out something from your base or your files. Trust only people you would let look over your shoulder; exclude folders they must not see.
- **Words from the app.** `modularos app say` hands your agent text as if you had said it, `modularos app answer` sends an answer in your name, and `modularos app thread` shows what passed between you and a person. `modularos app file` sends a file you chose there, `app forget` takes back a yes to a shared computer, and `app find` asks your Claude or Codex which conversation you mean. Agents are denied all of them, and `modularos app build`, by the permission rules; all but `app build` also look at the processes above them and refuse when Claude Code or Codex runs them. Another program running as you can still call them. What you write in a person's thread is a yes to one question to that person, whom the agent cannot change; no other text from the app is a yes to an answer, a file or a trusted person.
- **Updates** need a signature made with the same key as the app's. The key is not in the repository or in the release.
- **What is stored.** Your prompts, base and questions sit in your home folder, readable only by you. `app.json` holds the text of waiting and recent questions for the app; a question you wrote in the app, or your words for a draft, stays in `say/` until it is sent or written; a question nobody sent stays there for 30 days, so that you can read it; `sent.log` holds ids, recipients and sizes, never text. Work you handed over and its result stay in modularOS's data folder for 30 days.

## Development

```sh
node --test test/             # temporary HOME only: no network, windows or sounds; the real claude only in lock.test.mjs and delegate-e2e.test.mjs, against a made-up model
node scripts/loc.mjs          # at most 4 300 lines in src/, helper/ and install.sh
scripts/build-helper.sh       # the notification helper, for this Mac only
scripts/build-helper.sh --sign "<Developer ID>" <dir>   # for a release; then notarise and staple it
node scripts/pack.mjs --out <dir> --helper <dir>/Helper.app --sign-update <Sparkle's sign_update>
```

A signed package is made only when `test/released.test.mjs` and `test/lock.test.mjs` are green on this Mac. The second one runs the real Claude Code against a made-up model, so nothing is paid for; without Claude Code it is skipped, and then there is no package.

`pack.mjs` writes `modularos-engine-<version>.tar.gz` and `modularos-engine.json`. **Every release of the app must carry both**, because the address of the latest release is shared.

Tests use loopback, a made-up Tailscale list and a stand-in for the helper. Not covered by them: two real Macs, a mailbox on a real Linux computer, a sleeping Mac, real notifications, `launchctl`, and a real Claude Code or Codex following the skills.
