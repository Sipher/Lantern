# Roadmap

✅ seen working on a real Steam. 🚧 built and tested, not yet seen with a real game. 📋 planned.

**0.1.1, Lantern Alpha**, is the current release. 0.1.0 was the first. What is new in 0.1.1 is marked (0.1.1) below: built and tested, part of it not yet seen with a real Steam.
Everything here was tested on one Mac, with an M4 Pro and macOS 26.2.

## Works

- ✅ Setup of Wine and Steam, sign-in, game downloads
- ✅ Deadlock and Counter-Strike 2 start and can be played (no full Counter-Strike 2 match yet)
- ✅ Family View: Test PIN unlocked Steam, with the `steam-pin.exe` before the one shipped now
- ✅ Steam's overlay (Shift+Tab) in Deadlock, with DXMT 0.81: it opened and closed repeatedly. Steam's overlay sets its drawing
  state once and expects Direct3D to give it back; the engine's DXMT resets it. In a test program that draws the same way, its drawing was right on
  1 of 120 frames with the engine's DXMT and on all 120 with 0.81
- ✅ A session of four hours in Deadlock on DXMT 0.81, with a normal end. The average frame rate did not change and the 1% low
  was better, in different matches (`docs/performance.md`)
- ✅ macOS's Game Mode in Deadlock, started with Play. The game's loader lies in a small app in the games
  category. macOS's log named the game (`Found game`, `labelReason=infoPlist`) and switched Game Mode on two seconds later. A borderless window that covers
  the screen is enough. It pauses when another app comes in front, and came back by itself each time
- ✅ Steam's window closed with the red X comes back with View Steam's request (0.1.1), also with a store page. Seen on a Steam started minutes before, with a
  test program's close message and then by hand with the button in Lantern, about two seconds each time
- ✅ Deadlock came to the front by itself after Play (0.1.1): 7 seconds after the click, a quarter of a second after its window, on screen, and Game Mode went on.
  The stages went from asking Steam to its process to its window
- ✅ Library, search, notices, settings, frame recording

## Built, not proven

- 🚧 The three steps before the first game (0.1.1): Download Steam, Sign in to Steam, Pick your first game. They follow what is on the disk, and no game is
  suggested any more. The rules are tested, also with a made-up Steam folder, and the pictures were looked at. Not seen: a real new player going through it, the
  step moving on after a real sign-in, and that the search field stays without the focus in a real window
- 🚧 What Play says until the game is there (0.1.1): unlocking, waiting for the PIN, for Steam, opening, running once there is a window, didn't start. The rules are
  tested, with the times of a real Deadlock start; the pictures were looked at. On macOS 26.2 a running game's full-screen window was in macOS's list, on layer 26.
  Seen in real starts of Deadlock and Counter-Strike 2: asking Steam, opening, running. Not seen: the other stages, View Steam during a start, and the list on a Mac where the app that asks has no Screen Recording permission
- 🚧 The game comes to the front when it starts (0.1.1). Counter-Strike 2 stayed behind Lantern and hid its window (2026-12-29), most likely because macOS lets a program
  take the front only when the app in front agrees. Lantern now agrees and asks for the game, once, and leaves a player alone who went elsewhere. Seen with Deadlock.
  Not seen: Counter-Strike 2 again with this, other games, Steam giving up the front after a PIN, and a launcher followed by its game
- 🚧 Uninstall Lantern… in Settings (0.1.1): everything to the Trash, nothing deleted. The list of paths, the refusals, links out of the folder, failures halfway
  and that no log, setting or folder comes back are tested on a made-up home with a stand-in for the Trash; the question was looked at as a picture.
  Not seen: macOS's own Trash taking the folder and the running app, a real Steam closed for it, the windows, and whether macOS writes the settings file again
- 🚧 A Steam that was unlocked and lost its connection is no longer taken for a locked one (0.1.1): the game is started, and the PIN is needed only if Steam
  refuses it. Tested with the lines of one real day. Not seen: Lantern doing it, and a refusal after it
- 🚧 The check for new versions and the Update button (0.1.1). The rules are tested with made-up answers, and the pictures were looked at.
  Not seen: a newer release found by the real app, and the steps staying on screen while the browser opens
- 🚧 `steam-pin.exe`, rebuilt from the same source so that anyone can check it: it has not typed a PIN in a real Steam yet
- 🚧 macOS's Game Mode in other games than Deadlock: Counter-Strike 2, a game in exclusive full screen, macOS 14 and 15, the name in the Dock with the
  new bundle, and any gain in frames (a first short look showed none, `docs/performance.md`)
- 🚧 The disk image. It was mounted without a window, its app and signature were checked, and the file that places the icons was read back.
  Not seen: how it looks in Finder, macOS blocking it and Open Anyway, and any of it on another Mac
- 🚧 DXMT 0.81 as the default. It comes with setup, or in the background after an update; five games
  that need the engine's own get that. Tested without Steam. The download from inside Lantern worked once, through `lantern-check setup`.
  Not seen yet: a whole setup from nothing, an update of a real install, any of the five games
- 🚧 DXMT 0.81 in other games than Deadlock, in 32-bit games, and its frame rate against the engine's DXMT in the same match
- 🚧 Play from a closed Steam: open it, unlock it, then the game
- 🚧 Stop on a real game. A game that is still starting is asked twice
- 🚧 Opening a store page from search
- 🚧 Every button after the last clean-up of the code: checked by reading and with pictures, not pressed in the real app
- 🚧 One Dock icon for Steam. Starting it with `-silent` and asking for its window later gave one icon, by hand. That Lantern
  does it, knows when Steam is ready and notices a missing window was tested without Steam only
- 🚧 One Steam button: Open Steam, Opening Steam, View Steam (0.1.1). It never starts a second Steam: a window is brought to the front, a Steam without
  one is asked once, one that is opening is waited for. View Steam was seen in Lantern's window, with Steam's window
  open and closed. Not seen: Open Steam from off, and a click while it is opening
- 🚧 Restart Steam in the message when Steam hangs (0.1.1). A Steam that had run for 22 hours hung by itself, hours before its window was closed, and took no
  request any more, not even the one to close. Lantern now tells that from Steam's log; the check gave the right answer on the log of that hang. Why Steam hung isn't
  known. Not seen: the message and its button with a Steam that hangs, and what the restart does with one
- 🚧 Test PIN and Play say so when another app stayed in front of Steam
- 🚧 Steam is "Steam Lantern" in the Dock and each game has its own name. The Dock taking the names was seen on a copied engine.
  The switch, the files and Stop were tested with stand-in programs
- 🚧 A game's note opens by itself once, and from the info button beside Play. The rule is tested, the popover was not yet seen in a window
- 🚧 A saved PIN stays after an update. Proven between two builds with a made-up PIN
- 🚧 A PIN try without an answer pauses the PIN
- 🚧 The automatic checks on GitHub (`.github/workflows/check.yml`): written, never run to the end. The one
  time they were started, GitHub had no free Mac for them

## The main long-term risk: Rosetta

The engine is an Intel program. Apple's notice of 2026-09-01 (https://developer.apple.com/news/?id=w5ngl9k2) says macOS 27 is the final release to support
Rosetta. After it, Rosetta stays only for "older, unmaintained gaming titles that rely on Intel-based frameworks". We don't know whether Wine or the
games in it would count, so expect that Lantern may stop working on macOS 28. From macOS 26.4 on, macOS may show a warning when a Rosetta app starts.
Only macOS 26.2 was tested.

- 📋 Study a Wine engine for Apple silicon (arm64). The kit has code for such engines, but Lantern ships none and has tried none. By the kit's comments
  one needs FEX to run Intel games, and Highball's signed loader, which needs a restricted entitlement from Apple that this build doesn't have

## Next

- 📋 Not needing the keyboard and mouse to rest while the PIN is typed
- 📋 Counter-Strike 2: measure a full match with nothing else open, then tune
- 📋 Build engine parts from the frozen sources instead of trusting built files, DXMT first
- 📋 `steam-pin`: exit codes that can't be mistaken for a crash of the Go runtime (it also uses 2). Needs a new try on a real Steam
- 📋 An update that installs itself. It needs signed updates first, so that nobody else can hand one out
- 📋 Developer ID signing and notarization, so that macOS doesn't block the app

## Unknown

- Whether VAC accepts this setup. Valve doesn't support Wine on macOS. Players should know before they use their main account.
