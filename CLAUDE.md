Before any task, read RULES.md and follow it; it holds the rules learned from past mistakes.

@RULES.md

# Lantern

A SwiftUI app for Apple silicon Macs that sets up Windows Steam under Wine and starts games in it. Free, GPL-3.0, no
packages, no server. The engine is Wine 10 (x86_64, under Rosetta) with DXMT for Direct3D 11.

## Commands

| Command | What it does |
|---|---|
| `scripts/check.sh` | the gate before every commit: private details, dependency lock and its self-test, kit against upstream, tests, the app's headless checks |
| `scripts/build-app.sh` | builds `.build-pack/app/Lantern.app`; the version is in `VERSION` |
| `scripts/check-app.sh` | checks that bundle |
| `scripts/install.sh` | copies it to /Applications; refuses while Lantern runs. Only when the owner asks |
| `.build-core/debug/Lantern --render <folder>` | draws every screen to pictures, without a window |
| `.build-core/debug/lantern-check` | the backend from a terminal; run it alone for its commands |

`check.sh` needs a clone of Highball at `../Lantern-upstream/highball.git`, or its place in `HIGHBALL_CLONE`.

## Where code lives

| Path | What it is |
|---|---|
| `Sources/LanternApp` | the interface. `Model.swift` holds its state, `LibraryView.swift` the main screen, `PreviewBackend.swift` made-up data for pictures |
| `Sources/LanternCore/Contract.swift` | everything the interface may ask of the backend. Start here |
| `Sources/LanternCore/LiveBackend*.swift` | the backend, one file per job: Setup, Steam, Play, FamilyView, PIN, Stop, Catalog, Log |
| `Sources/LanternCore/FamilyView*.swift` | reading Steam's lock state, and the one try with the PIN |
| `Sources/LanternCore/Frame*.swift` | measuring frames per second |
| `Sources/LanternCore/{RunLog,Log*,KitLogs,Health}.swift` | logs |
| `Sources/LanternCheck` | the command line tool |
| `Sources/HighballKit` | Highball v0.10.32, locked (RULES.md 3) |
| `Resources` | engine manifest, game recipes and database from upstream, unedited; `tools/steam-pin.exe` |
| `helpers/steam-pin` | Go source of that program, which types the PIN inside Windows |
| `helpers/side-button` | optional: a mouse side button opens Mission Control, except in games |

## What happens on Play

1. Steam not open: start it alone, silently. 2. Read whether Family View is locked. 3. Locked, with a saved PIN that isn't
paused: one try; otherwise the player unlocks it. 4. Apply the game's recipe and file fixes. 5. Start the game through
Steam, and watch it until it ends.

## Documents

| File | Read it for |
|---|---|
| `docs/roadmap.md` | what works, what is only compiled, what is next |
| `docs/dependencies.md` | the lock, the update rule, what it doesn't cover |
| `docs/KIT_PATCHES.md` | every difference from Highball |
| `docs/LOGS.md` | finding out what happened on a player's Mac |
| `docs/performance.md` | what was measured, and what didn't help |
| `THIRD_PARTY.md` | licences |

## Style

Short sentences, plain words. Comments say why, not what. Decisions live in small types that are tested without Steam
(`FamilyViewAttempt`, `GameRules`, `LaunchPlan`); the backend only carries them out. Files stay under 400 lines; the two
larger ones, `Model.swift` and `LibraryView.swift`, only shrink. Commits written by Claude Code end with its `Co-Authored-By` line.
