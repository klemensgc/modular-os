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
