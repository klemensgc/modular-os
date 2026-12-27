# Install modularOS (for the agent: Claude Code or Codex)

The person asked you to install modularOS. That is the yes for everything in "Install": do not list the changes first and do not ask again. You are the doctor here: look at this Mac, judge what could go wrong, install, repair, check, and say at the end what was added. They may not be technical, so solve what you can yourself. This page is all you need: no clone of the repository (delete one you made).

Never use `sudo`, never ask for a password, never work around a checksum or signature error, never delete or overwrite something of theirs to make room. If only that would help, leave that piece out, finish the rest and tell them.

## 1. Look

In Codex, or any client with a sandbox: run every command on this page outside the sandbox, the read-only ones too (ask your client for it). Inside it every healthy Mac looks locked, offline and not running.

```sh
sw_vers -productVersion; echo "apple silicon: $(sysctl -n hw.optional.arm64 2>/dev/null)"; df -h ~ | tail -1
for p in ~ ~/.claude ~/.claude/skills ~/.codex ~/.codex/rules ~/.agents ~/.agents/skills ~/.local ~/.local/bin ~/.local/share ~/Library/LaunchAgents ~/Library/"Application Support" /Applications; do [ ! -d "$p" ] || [ -w "$p" ] || echo "not writable: $p"; done
curl -fsSIo /dev/null https://github.com/klemensgc/modular-os && echo "github ok"
ls -d /Applications/moduleONE.app ~/.claude/skills/ask ~/.claude/skills/superagent ~/.claude/skills/send-file ~/.claude/skills/delegate 2>/dev/null
[ ! -x ~/.local/bin/modularos ] || ~/.local/bin/modularos doctor
```

| You see | Do |
|---|---|
| macOS below 14 | Stop: modularOS needs macOS 14. |
| `apple silicon:` without 1 | An Intel Mac. Install the commands, leave out the app. Notifications don't work there: say that questions show only in `/superagent`. |
| `not writable:` the home folder itself, or nearly everything | That is your sandbox, not the Mac. Look again outside it. |
| `not writable: /Applications` | No matter when the app is there already. Otherwise install the commands, and say at the end that an administrator of this Mac can add the app. |
| `not writable:` one other folder | Look with `ls -ld`. The person owns it: `chmod u+w <folder>`, and mention it at the end; but not `~/.claude`, `~/.codex` or a folder in them, which may be locked on purpose: tell them and stop. Somebody else owns it: change nothing, say which folder an administrator of this Mac has to give back to them and what waits for it, and stop. |
| no `github ok` | Find out why (offline, proxy, your sandbox). |
| less than 1 GB free | Say so and stop. |
| `doctor` prints lines with `ok:` or `problem:` | It is installed: run `~/.local/bin/modularos update` instead of the first command in "Install", then go on. |
| `doctor` says there is no such command | That is the command of the app before 3.0. Install as on a fresh Mac; it is taken over. |

## 2. Install

Give the first command five minutes: at the end macOS asks whether modularOS may show notifications, and it waits for that click. Say "Click Allow when macOS asks about notifications." before you run it (not on an Intel Mac). In Codex add ` --client codex` at its end.

```sh
f=$(mktemp) && curl -fsSL https://raw.githubusercontent.com/klemensgc/modular-os/main/engine/install.sh -o "$f" && sh "$f" --yes
```

```sh
~/.local/bin/modularos app-install
```

- The first one ends with `Installed.` It is safe to run again after a repair. If your client refuses it because it changes permission rules, run it once more with ` --no-allow` at the end.
- A line that starts with `!` names a piece that was left out and why. A folder or file that is not ours stays, for example a `/delegate` skill of their own: tell them. `not valid JSON`: when it is a plain slip like a comma too many, copy the file next to itself as `<name>.before-modularos`, fix only that and run the command again, before the second command; say at the end what you fixed and the name of the copy; otherwise tell them where it is.
- `Moved from the version before 3.0`: their knowledge base, people and questions came along. Say so at the end.
- The second one prints `not connected yet`: tell them to click Connect in the app's Settings › Agents.
- The app is part of modularOS, not an extra. Leave it out only when they said so, or for a reason from "Look". An app that is already there stays and updates itself; if it does not show their agents, they click Connect in its Settings › Agents.

## 3. Check and repair

```sh
~/.local/bin/modularos doctor; pgrep -x moduleONE >/dev/null && echo "app: running"
```

Every `problem:` line says what helps. Yourself you only repair a slip in `settings.json` (as above), run the install again, run `modularos update` or open the app; then look again. At most two rounds. The rest is theirs, so change nothing and tell them at the end: a file or folder that is not ours, `AGENTS.override.md`, `approvals_reviewer`, company settings, another program on the port, Xcode tools, Tailscale.

- `listener not running`: with Tailscale on, wait ten seconds and look again. Without Tailscale this is as it should be: everything works except asking people.
- `permission rule(s) missing`: only the person can add them, by typing `modularos permissions` in Terminal.
- `company settings`, `settings.json is not valid JSON` or `approvals_reviewer`: do not say that answers wait for a yes. Until that is solved, show every answer in the chat and send it only after the person's yes.
- `doctor` reads company settings from files only. When this Mac belongs to a company, `/status` in Claude Code shows the ones that come from elsewhere.
- `notifications not allowed`: they turn them on in System Settings › Notifications.
- No `app: running` although it was installed: `open /Applications/moduleONE.app`.

## 4. Say what was added

One short message, at most 120 words and no headings, in their language, without file names they don't need: first whether it works, then what is on this Mac now, then what is left for them (only if something is). Leave out what you did not install:

> modularOS works. I added the app at the top of your screen, `/ask`, `/superagent` and `/send-file`, and a small background program that receives questions from people on your Tailscale network. Both update themselves. Claude and Codex may now use the `modularos` command without asking each time; an answer or a file someone asked for still waits for your yes, unless you mark that person as trusted. The app sends usage and error reports after you open Settings › About, where you can turn them off. The whole list: github.com/klemensgc/modular-os#what-it-adds. To remove it: `modularos uninstall` for the commands; for the app, Undo in Settings › Agents, then the Trash.

(In Codex: `$ask`, `$superagent`, `$send-file`, and once `/hooks` to allow the connection to the app.)

## 5. The knowledge base

It is made from their own past prompts, so it needs one yes, asked in one place.

**The app is on this Mac** (you added it, or it was there): the app asks. Do not ask here, do not run `modularos guide` and do not read their prompts. End your message from part 4 with this, in their language, the names of buttons as they are:

- You added the app: `A short tour is at the top of your screen; its last card builds your knowledge base. To see it again: the menu bar icon, "See how it works".`
- The app was there before: `A short tour, which also builds your knowledge base: the menu bar icon, "See how it works". If it isn't there yet, it comes with the app's next update.`

**There is no app** (an Intel Mac, they left it out, or `app-install` did not work): have the first conversation right here, in the same message. Run `~/.local/bin/modularos guide` and follow its "First conversation". This conversation becomes the superagent: do not open another one and do not ask the person to type anything. Its one question is about their own past prompts and about other people, so that one you do ask. After a move from the version before 3.0 there is no first conversation: say that `/superagent` starts it.

`/delegate` hands work to another computer of theirs. It is a private beta and not set up here: say nothing about it unless they ask. Then `modularos delegate` says the step for each computer.

Until they start a new conversation, use the full path `~/.local/bin/modularos` when `modularos` is not found.
