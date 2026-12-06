# Multi-server: saved-server directory, switching, and the connect sheet

Normative invariants moved out of `CLAUDE.md` (2026-12-05 restructure). The short rules live in
`CLAUDE.md` → "Multi-server"; this doc is the full contract. Design history:
`docs/plans/completed/`.

## Storage model

The directory is device-local and lives entirely in `PreferencesClient`; credentials live in
the Keychain. The legacy single-server pref stays the ACTIVE server's URL mirror — the launch
probe and the push/intent stash guards keep reading it unchanged.

```
UserDefaults (PreferencesClient)                iOS Keychain
┌────────────────────────────────────┐   ┌──────────────────────────────────────┐
│ hermes.saved-servers-v1            │   │ service dev.honcharenko.HermesMobile │
│   [SavedServer{id,name,            │   │                                      │
│    baseURLString,colorIndex}]      │   │ account "session-token"        ← THE │
│ hermes.active-server-id            │   │   (legacy slot = ACTIVE server's     │
│ hermes.server-url  ← URL mirror,   │   │    live session; unchanged code)     │
│   read by launch probe + guards    │   │ account "session-token-<id>"  ← per- │
└────────────────────────────────────┘   │   server BACKUP, written on switch   │
                                         │   away / activation, read on switch  │
                                         │   to / delete on remove              │
                                         └──────────────────────────────────────┘
```

**The slot invariant:** the Keychain slot (`session-token`) ALWAYS holds the ACTIVE server's
live session. Every existing session write site is unchanged. Per-server backups live in
`session-token-<id>` accounts, keyed by `SavedServer.keychainAccount`.

**Ordering trap (memorize this):** sign-in overwrites the Keychain slot. So the *previous*
server's backup must be refreshed **before** any sign-in sheet can replace the slot — done at
switcher presentation and at `beginSwitch` step 1. The *new* server's backup is refreshed
**after** its sign-in succeeds (the slot holds its validated session). Never copy slot→old
account after a sign-in.

## Switching

Switching is sequential, never parallel: exactly one server is active at a time. The flow is
backup → mirror-pref write → teardown (the same idioms as logout, minus the clears) → slot
swap → `validateConnection` with the LAUNCH routing reused verbatim:

- retryable failure (`.unreachable`, `.offline`, `.timedOut`) → the retry screen naming the
  server (`.autoConnectFailed`);
- verdict failure (`.unauthorized`, `.notHermes`, …) → prefilled onboarding
  (`.fallBackToOnboarding`), so the user signs in again;
- success → `.switchProbeSucceeded` lands on the target's session list.

A server whose backup is missing (`sessionlessIDs`) signs in instead of switching: the
switcher emits `.signInRequested`, which presents the connect sheet in reconnect mode.

**Sign-in activates any server.** Any successful sign-in — onboarding, reconnect, or add —
runs `activateServerForConnection`: a URL match updates the existing entry in place (keeping
its name/color/id), otherwise a new entry is created from the form's name/color. Activation is
side-effects only (prefs + Keychain writes), so every landing handler's state assertions are
unchanged.

## Sign-out and removal

- The retry screen's "Log Out" with 2+ saved servers removes ONLY the failed server and
  switches to the first remaining one — a dead VPN or a downed agent must not nuke the whole
  directory. With one server (or a URL matching no entry) it keeps the full-wipe semantics.
- The full sign-out paths (Settings disconnect, reauth quit, retry logout with ≤1 server,
  removing the last server) run `clearServerDirectory()`: every backup account and the
  directory die with the identity.
- Removing the ACTIVE server clears the active id and runs the switch flow to the first
  remaining server; removing an inactive one keeps the sheet open with the updated list.
- Renaming is inert: directory + open sheet update, no teardown.

## Upgrade path

`seedServerRegistryIfNeeded` runs in `AppFeature.task` before the launch probe: a
post-upgrade launch with a legacy `hermes.server-url` pref seeds a one-entry directory and
marks it active. The Keychain slot is never moved. A fresh install seeds through its first
sign-in instead.

## UI

- The nav bar's leading group carries a neutral `server.rack` button (SessionListView) that
  opens the `ServerSwitcherFeature` sheet: one row per saved server — palette avatar, name,
  host, a checkmark on the active one — plus Add server, and a trailing menu with Rename… /
  Remove… (the remove confirmation uses the app's `bottomActionSheet` idiom).
- The `ServerConnectFeature` sheet reuses the onboarding stack unchanged: the form (add:
  name/address/icon color; reconnect: prefilled address) pushes the shared `ServerStep`
  (probe, `:9119` fallback) → `SignInStep`. Cancel / swipe-down dismisses without touching
  the running app.
- Avatars: `ServerAvatarPalette` (app target) indexed by `SavedServer.colorIndex` (mod 6).

## Known limitations

- Pins, seen counts, and the profile namespace are shared across servers (they are keyed by
  session/profile id, not by server). A session id that exists on both servers collides.
- The chat snapshot cache is global, not per-server: switching servers wipes it on teardown,
  so the first fetch after a switch is cold.
- Connections are sequential only: switching tears the current server down before probing the
  next; there is no parallel dual connection.
