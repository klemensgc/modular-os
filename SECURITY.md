# Security policy

## Reporting a vulnerability

Please report security issues privately, with the form of this repository:
<https://github.com/klemensgc/modular-os/security/advisories/new>. Don't open a public issue for a security problem.
Describe the problem, how to reproduce it, and the version (`modularos doctor`, or **Settings › About** in the app). We
will reply in the advisory.

Only the latest release, and the latest commit on `main` for builds from source, get fixes.

## The commands: questions, answers and files between people

**Who can reach your Mac.** A background program listens only on this Mac's Tailscale address, port 48231, and asks
Tailscale who is calling. Only people in your Tailscale network can ask, with at most 20 open questions each. Somebody in
another network with whom you shared this Mac in Tailscale is refused. There is no server of ours.

**A question starts your superagent.** While the app shows cards, a question from somebody you are connected with, wrote to,
trust or let in starts Claude Code in the background, on your account. It always runs in the mode that asks first. What it
reads to prepare an answer goes to Anthropic, as in any conversation of yours. Somebody new waits on a card until you let
them in; “Build my knowledge base” connects you with everybody in your network who has modularOS. To stop it, turn the notch
off: questions come as notifications again, and nothing starts by itself.

**What they can get.** Nothing by themselves. A question is text in your superagent. An answer or a file leaves only when:

- you clicked **Allow** on the card at the top of the screen, which shows the whole answer and names its files, or
- Claude Code or Codex showed you the whole command and you said yes, or
- you typed or corrected the answer in the app and clicked **Send**, or
- the person is on your list of trusted people. Then text answers go out without your yes, and each one is shown to you.
  Files, attachments, long texts, their very first question, and anything after 30 answers to one person in a day still
  ask.

**Another conversation gets something only from you.** Your superagent can propose to pass a task to a conversation you have
open. The card shows the whole text and which conversation it is; nothing is typed there before you click **Allow**.

**Where the line is.** What others send is data, and the skills say so, but a model can be talked into things. So sending
is guarded by the permission prompt of Claude Code or Codex and by checks in the program, not by the text of the skill.
Both are weaker than a separate window. What to know:

- A conversation that has seen somebody's question sends nothing to another person without your yes, until half an hour
  after the question is answered or closed. The one exception is a question you sent from that person's thread in the app:
  that **Send** was the yes, and the agent cannot change whom it goes to.
- Keys and passwords, app data and your excluded folders are refused by the program itself. From a folder you send, files
  such as `.env` and private keys are left out, and you are told which. They are known by name, so a password written in
  an ordinary note is not noticed.
- Another program running as you could call the same commands.
- In a mode that skips prompts, or in Codex with an automatic approvals reviewer, somebody other than you may say yes.
  `modularos doctor` warns about the Codex setting.
- For a trusted person nobody reads the answer first, also when no superagent was open and you are away, so a cleverly worded question could draw out something from your
  knowledge base or files. Trust only people you would let look over your shoulder, and exclude folders they must not see.
- `modularos app say` hands your superagent words from the app as if you had typed them, and `modularos app answer` sends an
  answer in your name. Both refuse when Claude Code or Codex runs them; another program running as you can still call them.
  Words from the app are a yes to one question to the person you picked, never to an answer, a file or a trusted person.

**Work from your other computer (private beta, off until you set it up).** `/delegate` runs work for another computer
here. Your Mac takes work only from a device you allowed on it yourself, by its Tailscale number, never by a name or an account; nobody is
allowed until you do it. The agent then works in the sandbox of Claude Code, without the network, your files or your
sign-ins, and modularOS tries to get out of that sandbox before every piece of work: when it can, nothing runs. Its makers
do not call that sandbox a security boundary. The project's keys go only to your own Mac and are deleted at the end of the
work. An address you open (`--net`) can also be written to. A result may hold a program that does harm once you run it.

**A shared computer, not a person.** A Linux computer in your network writes under its own name, because anyone who uses it
could be writing. Nothing it sends reaches you before you accept that one computer, once, by its Tailscale number; until
then you see only its name and whose account it is on. You can take that back in its thread. It can never be on your
trusted list.

**What is stored.** Your prompts, knowledge base and questions stay in your home folder, readable only by your account:
`~/modularos-superagent` and `~/Library/Application Support/modularos-engine`. The file `app.json` there holds the text
of waiting and recent questions, so the app can show them. The log of what was sent holds ids, names and sizes, never
text. Excluded folders are not collected, read or attached, and only you can remove an exclusion.

**Updates** are installed only with a valid checksum and a signature made with the same key as the app's. The key is not
in the repository or in a release. An older version is never installed.

## The app

**Its service** (`dockd`) listens on `127.0.0.1:47823` only. The phone page and your other Macs reach it over Tailscale,
and only after you turn each of them on.

**The full view** (a window on Linux) is a page of that service. It can do something only after the modularOS app, or its
window on Linux, lets it in with a code that works once. The same address in a browser shows the list of agents without the people and
without any button that acts. Searching while you type stays on this computer. After Enter your superagent gets your
question with titles and your own messages from up to 60 conversations, through the Claude Code or Codex you already use.
Once a day the same Claude Code or Codex gets the last words of conversations you began or opened again there, and of
`/delegate` work done on this computer, to write one line about each. Excluded folders are left out, and you can turn it off.

**Permission requests at the notch.** A click on **Allow** there answers Claude Code or Codex exactly like the prompt in
the terminal. The card shows the whole command.

**Your own Macs.** You pair two Macs that use the same Tailscale login and compare a code on both. A paired Mac sees your
agents. It can send them prompts only after you allow it on this Mac.

**Agents may change settings** with the app's command, `modularos-app`. Claude Code asks you before it runs it, as for any
command. Changes that open your Mac to others (remote access, Phone, other Macs, Secrets, the owl, sending pictures or
text to a cloud service, usage reports, turning the notch off) also need your click on a question at the top of the
screen, in every permission mode. Without a click within 120 seconds nothing changes. The command never prints a key, a
password or a token. A prompt that came from your phone, another Mac or another person cannot use it. **Settings › Agents ›
Let agents change modularOS** turns every change off, and `modularos-app log` lists what was changed.

That click protects the command, not your Mac: an agent you let run any shell command can edit the app's settings files
the way you could by hand. Who is asking is judged from the processes around the command, which is a rule of thumb, not a
wall. Text from another Mac or a phone also stays in the agent's conversation, and a later turn that you type can act on
it.

**Reports by agents.** `modularos-app report` sends a short text to the modularOS team. The agent is told to show it to
you and wait for your yes, but the app cannot check that it did. It works only while reports are on, at most 20 times an
hour, the text is masked against secrets, paths and names the app knows, and every report leaves a line at the notch and
in **Changes by agents**.

## We especially want to hear about

- an answer or a file that left without your yes, or without the person being on your trusted list,
- the background program answering anyone outside your Tailscale network, or the app's service answering anything outside
  this Mac without your consent,
- a change that opens your Mac to others without your click,
- a key, a password or a token printed by a command or written to a log,
- an agent of `/delegate` that reached the network or your other files, or work taken from a device you did not allow,
- the installer or an update running something that was not in the list you agreed to.

Never attach session files, prompts or keys to a report.
