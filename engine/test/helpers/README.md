# Test helpers

- `fake-helper.mjs` stands in for `Helper.app` (`MODULAROS_ENGINE_HELPER`). It performs one gesture chosen by `MODULAROS_FAKE_HELPER_ACTION` and logs every call (mode, id, argv) to `MODULAROS_FAKE_HELPER_LOG`. The header lists the actions and the exact gesture file formats, which are the same as `helper/Helper.swift` writes. An action that does not fit the mode does nothing.
- `two-macs.mjs` starts two installed instances, A (Ann A, `mac-a`) and B (Ben B, `mac-b`), in `<dir>/A` and `<dir>/B` on loopback. Each has a fake tailnet, the fake helper, a listener child process with a probe that logs every process it starts (`<dir>/run/spawns-*.log`), and an environment file `<dir>/run/env-a.sh` / `env-b.sh`. `start <dir> [--port n] [--action-b <action>]` prints both environments; `stop <dir>` stops the listeners by the PIDs in `<dir>/run/pids.json`. Ports must be in 48900-48999 (default 48980 and 48981).

Nothing here calls `tailscale`, `launchctl`, a real client, Terminal or the real helper.
