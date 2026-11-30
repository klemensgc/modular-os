# Installing modularOS

modularOS is in private beta. The download on [moduleone.ai/os](https://moduleone.ai/os) asks for an invite code.
No code yet? Join the list at [moduleone.ai/#join](https://moduleone.ai/#join), or message Klemens on
[LinkedIn](https://www.linkedin.com/in/klemensgc/).

## What you need

- A Mac with Apple silicon and macOS 14 or later, and an administrator account.
- A paid Claude plan (Pro or Max) with Claude Code. It is optional if Codex is already on your Mac; without Claude
  Code, the parts that use a model think with Codex.
- For Multiplayer, Tailscale on both Macs. People on different Tailscale accounts first share their Macs with each
  other in the Tailscale admin panel.
- A MacBook with a notch is the best fit. On a Mac without a notch modularOS works the same; the widget sits at the
  top center of the screen.

## Install

The app is a signed and notarized disk image (.dmg). Open it, drag modularOS to Applications and open it.

The downloaded app does not update itself yet. For a newer version, download it again from
[moduleone.ai/os](https://moduleone.ai/os).

## First launch

modularOS opens **Get started** by itself. On a new install it first plays **How modularOS works**, a one-minute
show of the notch (**Skip** goes straight on). Then three steps, in order:

1. **Start modularOS** runs a small helper on this Mac so the notch can show your agents. Nothing runs before you
   click it.
2. **Connect your agents** adds the hooks for Claude Code, and Codex if it is on your Mac, after **Show changes**,
   plus the `modularos` command and a short note that tells Claude about it. The widget turns on by itself.
   **Undo** puts the previous files back. If you connected Codex, approve the modularOS hooks once in Codex by
   typing `/hooks`.
3. **Start your first agent** › **Set up with Claude**: **+** opens at the notch with Claude's first message, and
   nothing starts until you click **Start**. Claude then runs in your own Claude Code, in a new Terminal window,
   shows you around and helps you set modularOS up. With Codex and no Claude Code, this step says **Show me**.

**Get started…** in the menu bar opens the window again. Optional parts (Multiplayer, Phone, Voice, Obsidian and
others) are in **Settings › Plugins**; a plugin that is off starts nothing and shows nothing.

## Next

What to try first and how to report it: [TESTING.md](TESTING.md). What leaves your Mac and the security model:
[README.md](README.md#privacy-and-security) and [SECURITY.md](SECURITY.md).
