# Roadmap

✅ seen working on a real Steam. 🚧 built and tested, not yet seen with a real game. 📋 planned.

## Works

- ✅ Setup of Wine and Steam, sign-in, game downloads
- ✅ Deadlock and Counter-Strike 2 start and can be played (no full Counter-Strike 2 match yet)
- ✅ Family View: Test PIN unlocks Steam (2026-12-26, 17.7 s)
- ✅ Steam's overlay (Shift+Tab) in Deadlock, with DXMT 0.81 (0.5.3, 2026-12-27): it opened and closed repeatedly. Steam's overlay sets its drawing
  state once and expects Direct3D to give it back; the engine's DXMT resets it. In a test program that draws the same way, its drawing was right on
  1 of 120 frames with the engine's DXMT and on all 120 with 0.81
- ✅ Library, search, notices, settings, frame recording

## Built, not proven

- 🚧 0.5.4: DXMT 0.81 is the default, with one Graphics choice in Settings. It comes with setup, or in the background after an update; five games
  that need the engine's own get that. Tested without Steam. The download from inside Lantern worked once, through `lantern-check setup`, on
  2026-12-27. Not seen yet: a whole setup from nothing, an update of a real install, any of the five games
- 🚧 DXMT 0.81 in other games than Deadlock, in long sessions, in 32-bit games, and its frame rate against the engine's DXMT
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

## Next

- 📋 Open Steam should also notice a missing window when Steam already runs or starts normally, and offer a restart
- 📋 Not needing the keyboard and mouse to rest while the PIN is typed
- 📋 Counter-Strike 2: measure a full match with nothing else open, then tune
- 📋 Build engine parts from the frozen sources instead of trusting built files, DXMT first
- 📋 `steam-pin`: exit codes that can't be mistaken for a crash of the Go runtime (it also uses 2). Needs a new try on a real Steam
- 📋 `steam-pin.exe` rebuilt with the reproducible `build.sh`, together with the item above
- 📋 `side-button.log` has no size limit
- 📋 Before the repo is public: the owner's yes, screenshots without game covers, Developer ID signing

## Unknown

- Whether VAC accepts this setup. Valve doesn't support Wine on macOS. Players should know before they use their main account.
