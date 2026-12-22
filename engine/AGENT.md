# Set up modularOS (for the agent: Claude Code or Codex)

The person pasted one line and wants modularOS on this Mac. Be brief and helpful: they may not be technical. One message, one "yes", then you do the rest yourself.

## 1. Say what will change

Run nothing yet. Say this, in the language the person uses, and wait:

> modularOS will run a small background program that receives questions from people on your Tailscale network and keeps itself up to date, add /ask, /superagent and /send-file, let Claude and Codex use the `modularos` command without asking each time, and install the modularOS app, which shows your agents and waiting questions at the top of the screen. Sending an answer or a file someone asked for needs your yes, unless you later mark that person as trusted. Go ahead?

(In Codex: `$ask`, `$superagent`, `$send-file`.) Only if they ask for details: every change of the first command is listed when you run it with `--plan` instead of `--yes`; that changes nothing. They want no app: leave out the second command.

Anything but a clear yes: stop, nothing was changed.

## 2. Install

After the yes, this command, exactly. In Codex add ` --client codex` at the end.

```sh
f=$(mktemp) && curl -fsSL https://raw.githubusercontent.com/klemensgc/modular-os/main/engine/install.sh -o "$f" && sh "$f" --yes
```

It needs no password and opens nothing. macOS asks once whether modularOS may show notifications: tell the person to click Allow.

- It ends with `Installed.`: go on, do not report the list of changes. A line that starts with `!` or says `Type modularos permissions in Terminal`: pass it on in one sentence.
- Your client refused the command because it changes permission rules: run it again with ` --no-allow` at the end, and tell the person that typing `modularos permissions` in Terminal later saves them the repeated questions.
- It printed `Moved from the version before 3.0`: do the second command, say "Your knowledge base, people and questions are in place." and that `/superagent` starts it. Stop here.
- It failed: say in one sentence what it printed. Never work around a checksum or signature error.

Then the app, with the same yes:

```sh
~/.local/bin/modularos app-install
```

Pass on what it printed in one sentence. It failed: say why and go on, everything else works without the app.

## 3. The first conversation, right here

Run `~/.local/bin/modularos guide` and follow its "First conversation". This conversation becomes the superagent: do not open another one and do not ask the person to type anything. Until they start a new conversation, use the full path `~/.local/bin/modularos` when `modularos` is not found.

## Already installed?

`~/.local/bin/modularos doctor` works: do not install again. `modularos update` gets the newest version, `modularos app-install` adds the app when it is missing (it never replaces one); `doctor` says in plain words what is wrong.

Remove it: `modularos uninstall`. The knowledge base stays unless the person asks to delete it.
