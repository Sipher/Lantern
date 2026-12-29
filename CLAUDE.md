Before any task, read RULES.md and follow it; it holds the rules learned from past mistakes.

@RULES.md

# Lantern

A SwiftUI app for Apple silicon Macs that sets up Windows Steam under Wine and starts games in it. Free, GPL-3.0, no
packages, no server. The engine is Wine 10 (x86_64, under Rosetta) with DXMT for Direct3D 11.

## Commands

| Command | What it does |
|---|---|
| `scripts/check.sh` | the gate before every commit: private details, dependency lock and its self-test, `steam-pin.exe` rebuilt from its source (skipped without the locked Go), kit against upstream, tests, the app's headless checks |
| `scripts/build-app.sh` | builds `.build-pack/app/Lantern.app`; the version is in `VERSION`, the stage ("Alpha") in the script. With `--dmg`: in `.build-pack/dmg`, packed as `local/for-friends/Lantern-<version>-alpha.dmg` |
| `scripts/make-dmg.sh` | packs and checks that disk image, without a window. `dmg-layout.py` places its icons, `dmg-readme.txt` is the text inside |
| `scripts/check-app.sh` | checks that bundle, or the one you name |
| `scripts/check-pin-update.sh` | tells whether a saved PIN survives the next build, with a made-up PIN |
| `scripts/check-kit.sh` | compares `Sources/HighballKit` with Highball and `docs/KIT_PATCHES.md`; part of `check.sh` |
| `scripts/check-sources.py` | compares every third-party file with `dependencies.lock.json`; part of `check.sh`, `build-app.sh` and `check-app.sh` |
| `scripts/install.sh` | copies it to /Applications; refuses while Lantern runs. Only when the owner asks |
| `.build-core/debug/Lantern --render <folder>` | draws every screen to pictures, without a window |
| `.build-core/debug/Lantern --help` | the options of the app itself |
| `.build-core/debug/lantern-check` | the backend from a terminal; run it alone for its commands |

`check.sh` needs a clone of Highball at `../Lantern-upstream/highball.git`, or its place in `HIGHBALL_CLONE`.

## Where code lives

| Path | What it is |
|---|---|
| `Sources/LanternApp` | the interface. `Model.swift` holds its state and views call it directly, `LibraryView.swift` is the main screen, `PreviewBackend.swift` made-up data for pictures |
| `Sources/LanternApp/BarButton.swift` | the buttons along the top: one style and one label for all, placed by what is drawn, and Steam's mark |
| `Sources/LanternApp/Guide.swift` | the three steps before the first game, and the lantern screen that setup shares with them |
| `Sources/LanternCore/Guide.swift` | which of those steps the player is on, and what is on the shelf |
| `Sources/LanternCore/Contract.swift` | everything the interface may ask of the backend. Start here |
| `Sources/LanternApp/ModelMessages.swift` | the model's messages behind the bell, and game notes |
| `Sources/LanternCore/GameNote.swift` | what a player should know about a game, and when it opens by itself |
| `Sources/LanternCore/PlayStage.swift` | what is known about a start, from Play to the game's window: the stages, the rules between them, and looking for the window |
| `Sources/LanternCore/GameFront.swift` | letting the game that Play started come to the front, once, and when not to |
| `Sources/LanternCore/LiveBackend*.swift` | the backend, one file per job: Setup, Steam, Play, Stage, Names, FamilyView, PIN, Stop, Catalog, Log, and Support for what several share |
| `Sources/LanternCore/{Uninstall,LiveBackendUninstall}.swift` | the exact paths that go to the Trash, what guards them, and the order. `Uninstaller` has no defaults; only the app makes the real one |
| `Sources/LanternApp/Uninstall.swift` | the question, the wait and the last message. Ends with `_exit`, so that nothing is written again |
| `Sources/LanternCore/SteamWindow.swift` | how Steam is started for its window, and asked for it |
| `Sources/LanternCore/DockNames.swift` | the names of Steam and games in the Dock, and the files in the engine behind them |
| `Sources/LanternCore/GameBundle.swift` | the small app around a game's loader, so that macOS takes the game for one and can switch Game Mode on |
| `Sources/LanternCore/MacGameMode.swift` | reading macOS's Game Mode, for the logs and `lantern-check gamemode`. Not the "game mode" of Steam's log lines, which is msync |
| `Sources/LanternCore/{NewerDXMT,LiveBackendDXMT}.swift` | the official DXMT 0.81: fetching, checking, the games that need the engine's own instead, and which DXMT a launch gets. The default |
| `Sources/LanternCore/FamilyView*.swift` | reading Steam's lock state, and the one try with the PIN |
| `Sources/LanternCore/{UpdateCheck,UpdateChecker}.swift`, `Sources/LanternApp/Updates.swift` | the daily look for a newer Lantern: the request and what is taken from the answer, when it asks, and the Update button. It installs nothing |
| `Sources/LanternCore/Frame*.swift` | measuring frames per second |
| `Sources/LanternCore/{RunLog,Log*,KitLogs,Health}.swift` | logs |
| `Sources/LanternCheck` | the command line tool |
| `Sources/HighballKit` | Highball v0.10.32, locked (RULES.md 3) |
| `Resources` | engine manifest, game recipes and database from upstream, unedited; `tools/steam-pin.exe` |
| `site` | the website: `index.html`, and `changelog.html` with the same bullets as `CHANGELOG.md` (`check.sh` compares them and wants the version in both). No scripts, nothing from other servers. Its pictures show no game artwork. `scripts/make-card.swift` draws `img/card.png`, the preview of a link. Published by hand: https://sipher.github.io/Lantern/ shows the copy on the `gh-pages` branch |
| `helpers/steam-pin` | Go source of that program, which types the PIN inside Windows |

## Before the first game

`guideStep` gives one of three steps, read from the snapshot and never remembered: Download Steam (setup isn't done), Sign in to Steam (`isSignedIn`), Pick your
first game. With a game on the shelf there is none. Setup's four parts are the progress inside the first.

- No game is suggested. Counter-Strike 2 and Deadlock appear when they are installed or searched for; `GameRules.tried` keeps their advice and their place at the front.
- The sign-in happens in Steam's own window. Lantern shows no field for a name or password, and nothing that looks like Steam's sign-in.
  That page has the only Steam button; the one in the top bar is back everywhere else (`barHasSteam`).
- Add Family View PIN stays hidden until somebody is signed in, so no text may say that Lantern never asks for anything of Steam's.

## What happens on Play

`startGame` in `LiveBackendPlay.swift`, in this order:

1. Refuse early: not set up, blocked game, nobody signed in, not installed, another game running.
2. Repair the environment if it needs it, apply the game's recipe once, write the Retina switch.
3. Make the launch plan, with DXMT 0.81, or the engine's when 0.81 isn't here yet, the game needs it or the player chose it. Play never waits for a download. Steam and its games must get the same. A Steam that runs in another mode is restarted, never beside a game. A Wine server with
   another sync mode is replaced.
4. Correct the known settings in the game's own files that crash it here.
5. Family View, if this Steam uses it: Steam not open means start it alone, silently, and read whether it is locked.
   Locked, with a saved PIN that isn't paused: one try. Otherwise the player unlocks it, and the game then starts by itself.
   Unclear, because this Steam was unlocked and then only noted Family View again (`SteamParentalLog.Lock`): nothing is typed and the game is started.
   If Steam refuses it, that Steam counts as locked and gets the one try, or the player is asked.
   Without Family View a closed Steam also starts alone first, so that it doesn't get the game's name; after 45 seconds without a sign-in the game
   starts anyway, under Steam's name.
6. Give what starts next the game's name in the Dock (`DockNames.swift`), through a bundle that marks it as a game for macOS (`GameBundle.swift`).
   Without the bundle it gets the name alone. Trouble with either never stops the launch.
7. Start the game through Steam and wait until its process runs. The regular look goes on until its window is on screen, notes when it ends and sets the name back to "Steam Lantern".
8. As soon as macOS lists that process as an app, which is its first window, let it come to the front (`GameFront.swift`). macOS refuses a game that tries it alone while
   Lantern is in front. Only when Lantern is, or Steam because this Play put it there; never when the player went elsewhere. Each program gets one turn, and another only
   when it takes the place of one that ended, within two minutes. Stop, Stop Game, a new Play and those two minutes end it.

All the way the button says what is known (`PlayWatch` in `PlayStage.swift`, `snapshot.launch`). A request that was sent never counts as running: only a window
of the game's own processes does. A process that ends without one gets 30 seconds, because Steam may start it again. One that lives is never called a failure and
never ended. After two minutes a window that isn't on screen counts too, from 640 by 480 on: the player is elsewhere, and a full-screen game hides it then. View Steam during such a start leaves it alone; Install and every other action end the wait for a PIN.

## What happens on Open Steam and View Steam

One button (`SteamButton`) follows `SteamState`: off, opening or open, read from what runs, whoever started it. `openWindow` in `LiveBackendSteam.swift`
looks again at every click, also for Install and store pages:

1. A Steam that runs is never started again. With a window on screen it only comes to the front. Without one it is asked once, then brought to the front
   (`SteamWindowAsk`). For a page it is always asked. Beside a game it is asked and not moved.
2. One that is opening is waited for: a request sent too early could become a second Steam. Play waits for it too. One that went away gets 5 looks,
   because it may be restarting itself.
3. Otherwise Steam is started, after everything left of the last one was ended. Somebody signed in and Steam unpacked: with `-silent`, so that steam.exe gets no
   Dock icon of its own. Once it is open, it is asked for its window, again every 15 seconds, 5 times at most.
4. Nobody signed in, a first start, or Restart Steam Window: a normal start, with two icons, because those windows must appear by themselves.
5. No window or no answer: the player is told, with a Restart Steam button in the message. It asks first and does what Restart Steam Window does. Never a restart by itself.
   Steam's `console_log.txt` tells the two apart: a Steam that hangs notes no request, though the messenger ends well. Stop ends the wait without a message.

The red X only hides Steam's window, and one request brings it back. When it doesn't, Steam's own program hangs; no request helps then, only a restart.

## Documents

| File | Read it for |
|---|---|
| `docs/roadmap.md` | what works, what is only compiled, what is next |
| `docs/dependencies.md` | the lock, the update rule, what it doesn't cover |
| `docs/verify.md` | every network call and what looks suspicious, for visitors; the folder and tools for release builds |
| `docs/KIT_PATCHES.md` | every difference from Highball |
| `docs/LOGS.md` | finding out what happened on a player's Mac |
| `docs/performance.md` | what was measured, and what didn't help |
| `THIRD_PARTY.md` | licences |

## Style

Short sentences, plain words. Comments say why, not what. Decisions live in small types that are tested without Steam
(`FamilyViewAttempt`, `GameRules`, `LaunchPlan`); the backend only carries them out. Files stay under 400 lines. Commits written by Claude Code end with its `Co-Authored-By` line.
