# Testing modularOS

Thank you for trying it. modularOS has run on few Macs, so what happens on yours is news to us. Do as many checks as you
like, in any order after the first two, and [tell us](#reporting) what you saw.

Use invented questions and a scratch folder, nothing you would not want to show. If you can, use a separate macOS user
account.

## The commands

1. **Install.** Paste the text from the [README](README.md#install) into Claude Code or Codex.
   You should see: it installs the commands and the app without a plan to approve (Claude Code or Codex may ask whether it
   may run a command: say yes), one question from macOS about notifications, then a
   short message with what was added and what it found on this Mac.
2. **Look around.** In Terminal: `modularos doctor`.
   You should see: plain sentences, and what to do if something is wrong.
3. **Ask.** With a teammate who also has modularOS: `/ask Ann which day is the demo?`
   You should see: the question goes out at once. On Ann's Mac a card opens at the top of the screen with
   the question and the proposed answer (the first time it asks whether she lets you in). After **Allow** the answer is in
   your conversation.
4. **Away.** Ask while Ann's Mac sleeps, then wake it.
   You should see: the question goes out by itself within about two minutes.
5. **A file.** `/send-file Ann` with any file.
   You should see: it arrives in `~/modularos-received` on Ann's Mac. The first one from another account waits for her
   click.
6. **Trusted.** Tell your superagent "answer Ann without asking me", confirm, and let Ann ask something simple, then ask
   for a file.
   You should see: the text answer goes out by itself and is shown to you; the file still asks. "Stop" takes it back.

## The app

7. **Open.** Your agent installed it with the commands: it is connected already (in Codex type `/hooks` once), go on with 9. Or drag it in from Releases
   and open it.
   You should see: a short tour at the notch, once. Dragged in, also a row at the top of the screen, “Connect Claude Code
   and Codex”.
8. **Connect.** Click it, or open **Settings › Agents**: “Connect so every agent shows up in the notch and its questions
   reach you.” Click **Connect**.
   You should see: every file that will change, and “Connect adds this to your Mac. A copy of each file is kept, and Undo
   takes it out.” After the second click: “Connected. Restart running sessions to see them live.”
9. **Undo.** Click **Undo**.
   You should see: “Removed. Your own hooks stay as they were.” Connect again: “Every new session reports to the notch.”
   In Codex type `/hooks` and allow the connection once.
10. **Dots.** Start two agents. Let one work and one ask for permission.
    You should see: one dot each. Point at them for the list. **Allow** and **Deny** at the notch work. A click on an
    agent opens its terminal.
11. **People.** Let Ann ask something while your superagent is closed.
    You should see: your superagent starts by itself, and within a few minutes a card shows its answer with **Allow**,
    **Edit** and **Not now**. The owl with `?` stays at the notch until you answer; a click opens your thread with her. Type an answer and
    click **Send**: it goes out as you wrote it, and the line under it says when her conversation showed it. If Ann was away for more than 3 days, her row says “Send again”.
    - **Draft it** next to **Send**: your superagent writes an answer into the field. Nothing goes out until you send it.
    - **Ask from there.** Quit your superagent, point at the notch, click Ann's owl and send a question. You should see:
      your words with “Sending…”, a blue dot on the left and no new window; then the question as it went out. If a window
      opens, a sentence under your words says why.
    - **The blue dot.** Click it. You should see: your superagent's conversation, not a second one.
    - **Full view.** Click the two arrows under the list. You should see: the same panel, larger, with running and finished
      agents from Claude Code and Codex. Type a word from an old conversation, then click the row: that conversation opens.
      Click outside the panel and it closes; open it again and what you had typed is still there.
12. **The + button.** Click **+**, pick **Superagent** and type into “Ask your superagent…”.
    You should see: your open superagent answers, or a new one opens.
13. **Superagent in Settings.** Open **Settings › General**. On a Mac without the commands the row reads “Ask people on
    your team and answer them from Claude Code or Codex.” and **Install…** opens Claude with the text, or says “Copied.
    Paste it into Claude Code or Codex.” When the background program stops: “Questions from people wait until it runs
    again.”
14. **Your other Mac.** On both, open **Settings › Plugins › Other Macs**, turn the page's switch on and click “Look for
    my Macs”.
    You should see: the same code on both. After pairing: “For your own Macs only.” under the switch. It can send
    prompts here only after you turn on “Let this Mac send prompts here”.
15. **Reports.** Open **Settings › About** and turn usage and error reports off and on.
    You should see: nothing is sent before the notice “Usage and error reports” was on your screen. A build from a fork says
    “This build sends nothing.”

### The tour and the knowledge base

- **The tour.** The menu bar icon, “See how it works”.
  You should see: five cards with pictures (two while the commands are not installed). “Not now” on the first turns the
  dots off, and “Turn on” brings them back. Closed halfway, it does not come back by itself.
- **Open a film in full screen** while the tour that opened by itself is on.
  You should see: it goes away and is back afterwards. We could not try every program, so tell us which one
  you used.
- **Build my knowledge base,** on the last card. It uses some of your Claude or Codex limit.
  You should see: “Building your knowledge base” with the number of projects, also in **Settings › General**. “Stop” ends it
  after the current part, and “Continue” goes on. Then `/superagent` knows your projects.
- **Where it opens.** Click a teammate's question for the first time, with both Terminal and the Claude app on this Mac.
  You should see: “Where should it open?” once. Later it opens there; change it in **Settings › General**, “Opens in”.

## Linux

This part is early and has run on very few computers. You need Ubuntu 24.04 or later, or another Linux with systemd.

- **Install** with the command from [INSTALL.md](INSTALL.md#linux) and open **modularOS** in the menu of your programs.
  You should see: one window with the agents of that computer. A click opens the conversation in a terminal.
- **Send work there.** Set it up as under [Handing work over](#handing-work-over), then press **Take over** next to the work.
  You should see: the same conversation in a terminal, and later the result back on your laptop.

## An agent changes a setting

Ask an agent to run these. Claude Code asks you before each one, as for any command.

16. `modularos-app status`, then `modularos-app list notch` and `modularos-app get notch.sound`.
    You should see: values, never a key or a password. `modularos-app get voice.key` says only whether it is set.
17. `modularos-app set notch.sound=off`, then `modularos-app log`.
    You should see: the sound is off, an undo line, and the change in **Settings › Agents › Changes by agents**.
    `modularos-app set notch.sound=on` brings it back.
18. `modularos-app set session.pinned=on`, `modularos-app get session.place`, `modularos-app do list.clear-finished` and
    `modularos-app do list.show-hidden`.
    You should see: only this conversation is pinned; finished ones leave the list; hidden ones come back.
19. `modularos-app set remote.access=on`, and click **Not now** at the top of the screen.
    You should see: nothing changes, and the command says “the person clicked Not now. Do not ask again for 10 minutes.”
    The same question comes for `modularos-app set plugins.glauka=on` and `modularos-app set plugins.phone=on`.
20. `modularos-app set notch.sound=on remote.access=on`.
    You should see: refused, “a change that needs the person's click goes alone.”
21. Turn off **Settings › Agents › Let agents change modularOS** and try `modularos-app set notch.banners=on`.
    You should see: “agents may not change modularOS on this Mac right now.” `modularos-app show agents` is refused too.
    Only you can turn it on again; `modularos-app set agents.may-change=on` is refused.
22. Quit modularOS and try `modularos-app status`.
    You should see: “modularOS is not running.”

## Update and uninstall

23. `modularos update` in Terminal, and **Check for Updates…** in the app's menu.
    You should see: what version you have, and no lost settings, people or knowledge base after an update.
24. `modularos uninstall` in Terminal. For the app: **Undo** in **Settings › Agents**, quit, drag it to the Trash.
    You should see: `/ask`, `/superagent` and `/send-file` gone, your own settings files as they were, and your knowledge
    base still in `~/modularos-superagent` unless you chose to delete it.

## Reporting

Open an issue with the **Bug report** template: one problem per issue, with the number of the check. Add your macOS
version, your Mac model and the version from **Settings › About**. **Report a problem…** there has “Copy details for
support”; for the commands, add what `modularos doctor` says. Read both before you send them.

Please leave out session files, prompts, keys, and screenshots with other apps in them. A security problem goes to a
private advisory instead: [SECURITY.md](SECURITY.md).
