# Roadmap

✅ seen working on a real Steam. 🚧 built and tested, not yet seen with a real game. 📋 planned.

## Versions

**0.1.0, Lantern Alpha**, is the first version meant for the public. It is 0.5.4 renumbered, with a disk image, a website and a new README, so the
0.5.x numbers below are older than 0.1.0. macOS compares the build number (`CFBundleVersion`), which is now the number of commits. Not published yet.

## Works

- ✅ Setup of Wine and Steam, sign-in, game downloads
- ✅ Deadlock and Counter-Strike 2 start and can be played (no full Counter-Strike 2 match yet)
- ✅ Family View: Test PIN unlocks Steam (2026-12-26, 17.7 s)
- ✅ Steam's overlay (Shift+Tab) in Deadlock, with DXMT 0.81 (0.5.3, 2026-12-27): it opened and closed repeatedly. Steam's overlay sets its drawing
  state once and expects Direct3D to give it back; the engine's DXMT resets it. In a test program that draws the same way, its drawing was right on
  1 of 120 frames with the engine's DXMT and on all 120 with 0.81
- ✅ A long session on DXMT 0.81: Deadlock for 4 h 10 min on 2026-12-27, which ended normally. The average frame rate did not change and the 1% low
  was better, in different matches (`docs/performance.md`)
- ✅ Library, search, notices, settings, frame recording

## Built, not proven

- 🚧 macOS's Game Mode for every game started with Play. The game's loader lies in a small app in the games category. Proven on macOS 26.2 on 2026-12-28 with
  the real loader in a copied engine: Windows programs run in it, macOS's log names the game (`Found game`, `labelReason=infoPlist`) also when another Windows
  program starts it, and that other program, standing in for Steam, is not taken for a game. Not seen: Game Mode switching on for a real game, whether Wine's full
  screen or a borderless window counts for macOS, the name in the Dock (macOS names the same file as before, but no window was opened), macOS 14 and 15, and any
  gain in frames
- 🚧 0.1.0: the disk image. It was mounted without a window, its app and signature were checked, and the file that places the icons was read back.
  Not seen: how it looks in Finder, macOS blocking it and Open Anyway, and any of it on another Mac
- 🚧 0.5.4: DXMT 0.81 is the default, with one Graphics choice in Settings. It comes with setup, or in the background after an update; five games
  that need the engine's own get that. Tested without Steam. The download from inside Lantern worked once, through `lantern-check setup`, on
  2026-12-27. Not seen yet: a whole setup from nothing, an update of a real install, any of the five games
- 🚧 DXMT 0.81 in other games than Deadlock, in 32-bit games, and its frame rate against the engine's DXMT in the same match
- 🚧 Play from a closed Steam: open it, unlock it, then the game
- 🚧 Stop on a real game
- 🚧 Opening a store page from search
- 🚧 Clean-up of 2026-12-27: views call the model directly. Every button was checked by reading and all 46 pictures match; none was pressed in the real app
- 🚧 0.5.2: one Dock icon for Steam. Starting it with `-silent` and asking for its window later gave one icon, by hand, on 2026-12-27. That Lantern
  does it, knows when Steam is ready and notices a missing window was tested without Steam only
- 🚧 0.5.2: Test PIN and Play say so when another app stayed in front of Steam
- 🚧 0.5.2: Steam is "Steam Lantern" in the Dock and each game has its own name. The Dock taking the names was seen on a copied engine on 2026-12-27.
  The switch, the files and Stop were tested with stand-in programs; no real game was started through Lantern this way
- 🚧 0.5.2: a game's note opens by itself once, and from the info button beside Play. The rule is tested, the popover was not yet seen in a window
- 🚧 0.5.1: a saved PIN stays after an update (encrypted file instead of the Keychain). Proven between two builds with a made-up PIN
- 🚧 0.5.0: smaller kit, dependency lock, a PIN try without an answer pauses the PIN, refreshes in order, Stop asks a game that is still starting twice

## The main long-term risk: Rosetta

The engine is an Intel program. Apple's notice of 2026-09-01 (https://developer.apple.com/news/?id=w5ngl9k2) says macOS 27 is the final release to support
Rosetta. After it, Rosetta stays only for "older, unmaintained gaming titles that rely on Intel-based frameworks". We don't know whether Wine or the
games in it would count, so expect that Lantern may stop working on macOS 28. From macOS 26.4 on, macOS may show a warning when a Rosetta app starts.
Only macOS 26.2 was tested.

- 📋 Study a Wine engine for Apple silicon (arm64). The kit has code for such engines, but Lantern ships none and has tried none. By the kit's comments
  one needs FEX to run Intel games, and Highball's signed loader, which needs a restricted entitlement from Apple that this build doesn't have

## Next

- 📋 Open Steam should also notice a missing window when Steam already runs or starts normally, and offer a restart
- 📋 Not needing the keyboard and mouse to rest while the PIN is typed
- 📋 Counter-Strike 2: measure a full match with nothing else open, then tune
- 📋 Build engine parts from the frozen sources instead of trusting built files, DXMT first
- 📋 `steam-pin`: exit codes that can't be mistaken for a crash of the Go runtime (it also uses 2). Needs a new try on a real Steam
- 📋 `steam-pin.exe` rebuilt with the reproducible `build.sh`, together with the item above
- 📋 `side-button.log` has no size limit
- 📋 Before the repo is public: the owner's yes, and a GitHub release with the disk image. Until then the download, source and problem links on the website
  and in the README lead nowhere for visitors. The website also needs a place to be hosted
- 📋 Developer ID signing and notarization, so that macOS doesn't block the app

## Unknown

- Whether VAC accepts this setup. Valve doesn't support Wine on macOS. Players should know before they use their main account.
