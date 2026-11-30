# Security policy

## Reporting a vulnerability

Please report security issues privately through GitHub:
<https://github.com/klemensgc/modular-os/security/advisories/new> (**Report a vulnerability**, a private security
advisory). Don't open a public issue for a security problem.

Describe the problem, how to reproduce it, and which version you used (the **Version** line in the menu bar icon
menu, or the top of **Settings…**). We will reply in the advisory.

## What agents may change

Claude can read and change the settings of modularOS with the command that comes with the app, `modularos`. Claude
Code shows its usual **Allow** card before it runs the command, as it does for any command.

In a mode where Claude Code does not ask for permission, or after you told it not to ask again, ordinary settings
change without any click. The guide from **Set up with Claude** starts in Claude Code's auto mode, so its setting
changes do not go through the **Allow** card either. In every mode, the changes that open your Mac to others still
wait for the question at the top of the screen.

Changes that open your Mac to other people or devices (for example remote access, Phone, Multiplayer and its invite
links, Secrets, usage reports, turning the notch widget off) also need one click on modularOS's own question at the
top of the screen. That question comes in every agent mode, and without a click within 120 seconds nothing changes.

Some things only you can do; for those, the command can at most open the right window: reading your past prompts,
accepting an invite, approving a device, the remote access password, macOS permissions and removing what modularOS
installed.

The command never prints a key, a password, an invite link or a token. It never starts modularOS, its service or an
agent. Prompts that came from your phone, another Mac or another person in Multiplayer cannot use it until you type
on this Mac again, with the limits listed under "Where the line is". **Settings… › Agents** › **Let agents change modularOS** stops every change.

### Where the line is

The question at the top of the screen protects the command. It does not protect your Mac from an agent that can run
any command in a shell: such an agent can change modularOS the way you could by hand, without the command. The rule
"who runs the command" is a rule of thumb that looks at the processes around it. The hard line is the click in the
app, for the changes that open your Mac to others. You still see every change: a grey line at the notch and
**Changes by agents** in **Settings… › Agents**. That list records; it blocks nothing.

Known ways around the rule of thumb:

- a process left behind by an agent can look like a person in a terminal, for example with a login shell name or a
  folder named like a terminal app;
- such a process can also start a shell through `script` or a similar program that gives it a terminal, and then it
  looks like a person typing in Terminal;
- an AI assistant built into an editor or IDE that modularOS does not recognize as an agent counts as a person;
- writing the app's own settings directly (`defaults write`) can turn **Let agents change modularOS** on without your
  click;
- a background job under an agent can, after the agent's turn ends, clear the mark that a prompt came from elsewhere,
  so a prompt from your phone, another Mac or another person can then use the command;
- the folder of the **Set up with Claude** guide refuses most commands other than one plain `modularos` command
  through a hook, and that hook needs the agents service: while the service is not running, Claude Code runs the
  command without it.

None of these skips the click in the app for a change that opens your Mac to others.

A prompt from your phone, another Mac or another person cannot use the command, but its text stays in the agent's
conversation. A later turn that you type on this Mac can still act on what that text asked for.

### Multiplayer

Multiplayer is for people you trust. Its key lives in the macOS keychain, not in the Secure Enclave: a copied key
signs as you, and the other person gets no signal.

## Scope

Things we especially want to hear about:

- the agents service accepting requests from anything other than the local app and your own terminal sessions (it
  listens on `127.0.0.1` only),
- a change that opens your Mac to others happening without your click on modularOS's question,
- the `modularos` command printing a key, password, invite link or token, or working for a prompt from a phone,
  another Mac or another person,
- the hooks running commands you did not approve,
- a request from another person or another Mac acting without your approval,
- secrets, tokens or file contents ending up in logs or reports.

## Supported versions

Only the latest beta gets fixes.

Never attach session files, prompts or keys to a report.
