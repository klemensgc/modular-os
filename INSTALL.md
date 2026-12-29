# Installing modularOS

modularOS has two parts. Most people need only the first line of this page.

- **The commands** `/ask`, `/superagent`, `/send-file` and `/delegate` in Claude Code and Codex. They come first and work alone.
- **The app** at the top of the screen: your agents and the people who wait for you.

You need a Mac with Apple Silicon, macOS 14 or later, and Claude Code or Codex. [Linux](#linux) has the commands and a window of its own. To ask other people, install
[Tailscale](https://tailscale.com/download) and join the same network (tailnet) as they. You can do that later.

## With your agent

Paste this into Claude Code or Codex:

```
Install https://github.com/klemensgc/modular-os
```

It installs both parts: it looks at your Mac first, repairs what gets in the way, checks the result and tells you what it
added ([the list](README.md#what-it-adds)). There is no plan to approve first; Claude Code or Codex may still ask
whether it may run a command: say yes. To see every change first, use the way by hand.
(Agents: follow [engine/AGENT.md](engine/AGENT.md).)

## The commands by hand

In Terminal. It lists every change and asks once:

```bash
curl -fsSL https://raw.githubusercontent.com/klemensgc/modular-os/main/engine/install.sh | sh
```

It needs no password. What it adds, how questions and trusted people work, and all options:
[engine/README.md](engine/README.md). `modularos doctor` says in plain words what is wrong.

## Linux

This is an early version: it has run on very few computers, so [tell us](CONTRIBUTING.md) what breaks. You need Ubuntu
24.04 or later, or another Linux with systemd. In a terminal, in your own account, without `sudo`:

```bash
curl -fsSL https://raw.githubusercontent.com/klemensgc/modular-os/main/engine/install.sh | sh
```

A fresh Ubuntu may lack `curl`: `sudo apt install curl`. Then open **modularOS** in the menu of your programs: all your
agents in one list. To answer them there, the window needs `gir1.2-webkit2-4.1`, which Ubuntu Desktop usually has; without
it the list opens in your browser, to read only.

**A computer that the whole team uses:** end the line with `| sh -s -- --shared`. It then takes work of `/delegate` from
everybody on your network and is their [mailbox](engine/README.md#mailbox).

**Work from laptops needs one permission on Ubuntu.** That work runs in a closed room, and Ubuntu blocks such rooms. The
installer, `modularos doctor` and the window show the command an administrator runs once. Until then laptops hear a clear
no, and everything else works.

## The app

Three ways lead to the same app:

- Your agent installs it together with the commands. By hand: `modularos app-install` in Terminal.
- `modularOS-X.Y.Z.dmg` from [Releases](https://github.com/klemensgc/modular-os/releases/latest). It is signed and
  notarized. Open it, drag modularOS to Applications and open it.
- The [Obsidian plugin](#obsidian), which installs it for you.

Then open **Settings › Agents** and click **Connect**. You see every file that will change before anything is written, and
**Undo** takes it out again. Your own hooks stay. Running sessions show up after a restart. In Codex, type `/hooks` once
and allow the connection. After `modularos app-install` this is already done.

Without the commands on this Mac, **Settings › General** has **Superagent › Install…**.

Off until you turn them on in **Settings › Plugins**: Phone, Voice, Dictation, Secrets and the owl. **Obsidian** there
only says whether its plugin is connected. Codex is on when it is on your Mac. **Other Macs** is on, but nothing
listens until you turn on the switch on its page.

## Obsidian

With [BRAT](https://github.com/TfTHacker/obsidian42-brat) from Community plugins: run **BRAT: Add a beta plugin**, enter
`klemensgc/modular-os` and turn on **Modular Context**. On a Mac with Apple Silicon and macOS 14 the plugin then installs
the app of the same version. A short window says so first, and **Don't install** stops it.

A new vault built for [the method](METHODOLOGY.md) comes with the [source code](#from-source). In Terminal, with the
folder you want:

```bash
S=~/modularos/enabler/bin/modularos-setup
$S consent set t.obsidian on
$S config set vault.path "$HOME/Documents/Vault"
$S fix obsidian
$S fix vault
$S fix plugin
$S fix claude-perms
```

They install Obsidian, create the vault, put the plugin in it, and give Claude Code careful permissions in that folder.

### Connect Google (deprecated)

The bundled Google Workspace MCP server is deprecated and will leave a later release; use your own MCP server
for Google instead. Until then it works as described here.

Gmail, Calendar, Drive, Docs, Sheets and Slides tools for Claude Code come with the Obsidian plugin. modularOS ships
without a shared Google OAuth client: you create your own once in Google Cloud Console (a project, the six APIs, a
consent screen with yourself as a test user, an OAuth client of type **Desktop app**) and paste its Client ID and
Client secret into the window that **Google Workspace: Connect (or add account)** opens from Obsidian's command
palette. Step by step:
[Connect Google with your own OAuth client](core/packages/mcp-google/README.md#connect-google-with-your-own-oauth-client).

## From source

This builds the app on your Mac and signs it with a certificate made there. It does not install the commands; for those
use the text above.

It needs an administrator account, 20 GB of free disk and 20 to 40 minutes. In Terminal:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/klemensgc/modular-os/main/start.sh)"
```

### Read the code first

If you would rather look at the code before running anything:

```bash
git clone https://github.com/klemensgc/modular-os.git ~/modularos
bash ~/modularos/start.sh
```

Clone into `~/modularos` exactly. The installer looks for the code there; a clone somewhere else still works, but
the installer then downloads a second copy into `~/modularos`. On a Mac without Apple's developer tools, `git` asks
to install them first; the downloaded `start.sh` does not need them to start.

Want to see the plan before anything changes? Run `bash ~/Downloads/start.sh --dry-run` (or
`bash ~/modularos/start.sh --dry-run`).

### What the installer does

`start.sh` checks your Mac, shows the plan, and after you press Return installs, in this order:

1. Apple's command line developer tools.
2. Homebrew, and the line in `~/.zprofile` that puts it on your PATH.
3. Homebrew packages: python3, node, ripgrep, gh, jq, uv and wget, plus git when Apple's tools do not bring it.
4. Claude Code and the Claude sign-in. Optional when Codex is on your Mac.
5. The source code into `~/modularos`. It is public, so there is no GitHub sign-in.
6. The app: `scripts/zbuduj.sh --instaluj` builds it, signs it and copies it to `/Applications`.
7. It opens modularOS. Then click **Connect** in **Settings › Agents**, as above.

Every command is shown before it runs, and steps that are already done are skipped.

- **Always Allow.** The first build makes a signing identity called **modularOS Local Signing** in your login keychain, and
  macOS asks whether the build tools may use it. Click **Always Allow** and type your Mac password. Keeping one identity
  means macOS keeps the permissions you give the app.
- **Command Line Tools 27 or newer** compile the app only with the full Xcode, or with an older macOS 26 SDK when one is
  installed. The installer checks this and says what to do before it builds anything.
- **Usage and error reports.** `--no-telemetry`, or the `t` key on the plan, turns them off.

### Plan B: build by hand

If you prefer to install the tools yourself:

- Xcode command line tools (`xcode-select --install`); the full Xcode is usually not needed (see "What you need":
  with Command Line Tools 27 or newer `scripts/zbuduj.sh` builds with an installed macOS 26 SDK, and without one it
  stops with exit code 4 and says what to install). Your own `SDKROOT` is used as is.
- Node.js 22 or later with npm, and git.
- Claude Code installed and signed in (`claude` works in Terminal).
- Optional: `gpg`, to verify the Node download signature. Without it the script skips that check; the checksum
  pinned in `apps/macos/scripts/vendor.lock` is still verified.

Then, in `~/modularos`:

```bash
scripts/zbuduj.sh --sprawdz
scripts/zbuduj.sh --instaluj
```

The first checks the tools and shows the plan without changing anything; the second builds, signs and copies the app to
`/Applications`. Without an option the app lands in `apps/macos/dist/`. `--testy` also runs the full unit tests.

A build runs the smoke tests on the built app; the unit tests run only with `--testy`.

`--cel ~/Applications` installs into your home Applications folder instead. If an app signed with a different
certificate is already installed, the script refuses to replace it, because macOS would drop its permissions.
Pass that identity with `--tozsamosc "<name>"`, or add `--zmien-podpis` to replace it on purpose.

## Script names

Some script names are Polish, because the project started in Polish and the installer calls them by name:
`zbuduj.sh` = build, `aktualizuj.sh` = update, `odinstaluj.sh` = uninstall, `zainstaluj-wtyczke.sh` = install
the Obsidian plugin. Their flags are Polish too: `--instaluj` = install, `--sprawdz` = check only, `--tak` = yes
(skip the confirmation question), `--cel` = target folder, `--tozsamosc` = signing identity, `--zmien-podpis` =
allow a different signature, `--sterownik` = display driver, `--bez-sterownika` = build without the display driver ("Notch only").
Each script explains itself with `--help`.

## The moduleONE display (optional)

modularOS runs on its own: the widget at the top of the screen is the whole app. moduleONE is an optional 720 × 720 USB touch
display for the same board. It needs the display vendor's macOS driver, which is not part of this repository.
If you have the display and the driver package, build with:

```bash
scripts/zbuduj.sh --instaluj --sterownik <path to the driver .pkg>
```

## A mailbox for your team

Optional. With one computer on your Tailscale network that is always on, questions, answers and files arrive also when
the two Macs are never on at the same time: `node engine/scripts/box.mjs` there. It cannot read them. How to keep it
running and what it sees: [engine/README.md](engine/README.md#mailbox).

## Update

- **The commands** look for a new release once a day and check its signature. By hand `modularos update`, off
  `modularos update off`.
- **The app** from Releases or from the plugin updates itself. **Check for Updates…** in its menu checks at once;
  **Install updates automatically** in **Settings › About** turns the install off. A 1.1 beta asks first: click its icon in
  the menu bar, then **Install Update**.
- **The app from source** checks `main` a minute after it starts and every 6 hours, builds in the background and shows
  **Restart to update** in the menu bar. **Settings › About › Go Back…** returns to the previous version. By hand:
  `bash ~/modularos/start.sh` again. `bash ~/modularos/start.sh channel` shows where updates come from.

Coming from modularOS 2: the app updates as usual and keeps your settings. The commands are new, so paste the text above
once. Multiplayer between people is gone; `/ask` replaces it. Macs of your own that you paired stay paired.

## Source builds signed with your Developer ID

Why: a build signed with the local certificate has no Team ID, so macOS ties every **Always Allow** in the keychain
(and the system permissions) to that one build, and after each update it asks again for every key. A build signed
with your own Developer ID keeps those answers across updates. Off unless you turn it on; it needs a
"Developer ID Application" identity in your keychain. It is still a local build: not notarized, Sparkle off. The
downloadable app from the .dmg is never replaced this way (it updates itself).

Turn it on (once):

1. `security find-identity -v -p codesigning` shows the exact name, `Developer ID Application: <name> (<TEAMID>)`.
2. `bash ~/modularos/scripts/aktualizuj.sh --developer-id "Developer ID Application: <name> (<TEAMID>)"` allows
   updates of a copy signed with exactly this identity. It writes that setting and notes the local identity of the
   installed copy (the only one a way back with `--przywroc` accepts); it builds and replaces nothing.
3. Quit modularOS, then `cd ~/modularos && scripts/zbuduj.sh --tozsamosc "Developer ID Application: <name> (<TEAMID>)" --instaluj --zmien-podpis`.
   The old app goes to `~/modularOS-kopie/` first. Before signing with the Developer ID the script builds and tests
   the app signed with the local identity your Mac already uses (the installed copy's), so no new key is involved.
   This step records that local identity too (in the updater's `developer-id-poprzednia`), and refuses to install
   when it can't. Later background builds sign their intermediate build with it, whichever Applications folder the
   app is in; without a record they use "modularOS Local Signing".

The switch, once: the first copy signed with the Developer ID is new to macOS, so it asks one last time.

- The keychain: one window per key the app reads (the key for your other Macs, the phone access record, voice API keys), each
  asking for your Mac login password. Type it and click **Always Allow**, not **Allow**. **Always Allow** now holds
  for every later build signed with the same Developer ID.
- The system permissions (microphone, accessibility, screen recording, automation) may ask again once.
- A keychain window for the Developer ID key itself only if `codesign` was never allowed to use it (signing a public
  release already allows it).

From then on there are no more windows. Updates build in the background, sign with the same identity and refuse a
new version whose identity, Team ID or designated requirement differs (macOS also checks that the new version meets
the running app's requirement). `scripts/zbuduj.sh --instaluj` without `--tozsamosc` follows the installed copy's
identity, so it keeps the Developer ID too (only a valid one, and never one taken from the downloadable app). If
step 2 was skipped, `scripts/zbuduj.sh` reminds you: without that setting background updates of this copy stay off.

Sparkle stays off in these copies: they have a Team ID and the release feed address, but no Sparkle key (only a
release gets one), and the app starts Sparkle only with all three. A build that somehow carries a real key is refused
before it is installed.

What this trusts: background updates now sign with your Developer ID without you. `codesign` already has access to
that key (that is how releases are signed); the updater uses it only for the build of your own copy, from the
channel's branch, checked like any other update. Anything running as your macOS user could already ask `codesign` to
sign with it, with or without this setting. The key never leaves the keychain and nothing is notarized or published.

Go back right after the switch, before any update: `bash ~/modularos/scripts/aktualizuj.sh --przywroc` puts back
the backup signed with the local identity noted at the switch (a backup signed with any other local identity is
refused), then `bash ~/modularos/scripts/aktualizuj.sh --developer-id off`. After updates with the Developer ID,
`--przywroc` puts back the newest backup, which is the previous Developer ID version. Then go back by rebuilding:
quit modularOS, `cd ~/modularos && scripts/zbuduj.sh --tozsamosc "<your local identity>" --instaluj --zmien-podpis`
(name it: without `--tozsamosc` the script follows the installed copy, which now has the Developer ID), then
`bash ~/modularos/scripts/aktualizuj.sh --developer-id off`.

## Uninstall

**The commands.** In Terminal:

```bash
modularos uninstall
```

It asks once whether to delete your knowledge base too (`modularos uninstall --delete-data` deletes it with your questions
and exclusions). Files nobody changed since the install go back to their exact previous content; from others, and from Claude Code's
`settings.json`, only our part is cut out.
Received files in `~/modularos-received` stay.

**The app from Releases or the plugin.** Click **Undo** in **Settings › Agents**, quit modularOS and drag `moduleONE.app`
from Applications to the Trash. In Obsidian, remove **Modular Context** too, or it installs the app again.

**The app from source**, or if you want the traces out as well. Quit modularOS, then:

```bash
~/modularos/scripts/odinstaluj.sh --wszystko
```

It shows every change and asks first. It takes the hooks out, moves the app and its service data
(`~/.modular-context/dock/`) to `~/modularOS-kopie/`, and deletes the report files in `~/.modular-context/telemetry/` for
good. Without `--wszystko` the service data stays. `~/modularos/enabler/bin/modularos-setup ledger` lists what the
installer added and how to undo each item.

### What stays

`odinstaluj.sh` prints this list at the end with the exact commands. It removes none of it on purpose, because a
reinstall can use it again.

- **Pairs with your other Macs.** On each of them: **Settings › Plugins › Other Macs**, remove this Mac.
- **Tailscale serve.** Look with `tailscale serve status`, then `tailscale serve --https=8443 off` (other Macs) and
  `tailscale serve --https=443 off` (phone page). With the Tailscale app only, the command is
  `/Applications/Tailscale.app/Contents/MacOS/Tailscale`.
- **Keychain entries.** `security delete-generic-password -s <service>` removes one entry per call. Services:
  `com.receptionos.moduleone.multiplayer` (the key for your other Macs), `com.receptionos.moduleone.remote` (phone access),
  `com.receptionos.modularos.keys` (API keys), `com.receptionos.moduleone.secrets` (secrets),
  `com.receptionos.moduleone.telemetry` (the reports switch). The signing identity:
  `security delete-identity -c "modularOS Local Signing"`.
- **Files:** `~/.modular-context/` (settings and service data, unless the script moved them), `~/.claude/mc-dock-sessions.json`, `~/.claude/mc-dock-judge/`, `~/Library/Logs/modular-context/`,
  `~/Library/Application Support/moduleONE/`, the app's preferences, and your notes in your vault.
- **macOS permissions** and the login item, in System Settings.

## Known limitations

- This is early software. Expect rough edges.
- Not yet tried by people outside the automated tests: a Mac without a notch, the source install from the one-line
  command in a real Terminal, and iTerm.
- A click on an agent opens its exact tab in Terminal.app and iTerm, its terminal in Obsidian, or its conversation in the
  Codex app. Other terminal apps are only brought to the front.
- A build from source is not notarized: it is signed on your Mac with a local certificate.
