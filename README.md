# Lantern

A small macOS app that runs Windows Steam, and Windows games, on Apple silicon Macs. It is a free
front end over Wine: it sets up a Windows environment, installs Steam into it and launches games.
The engine work comes from [Highball](https://github.com/gauthierpiarrette/highball) (HighballKit);
graphics go through DXMT and DXVK. Lantern does not use or offer Apple's D3DMetal.

Lantern is not affiliated with Highball, CodeWeavers (CrossOver), Valve or Apple.

## Requirements

- An Apple silicon Mac with macOS 14 or later, and Rosetta 2 (the engine is x86_64).
- Xcode or the Command Line Tools with Swift 5.10 or later, to build.
- Room on disk: the engine is a download of about 280 MB, and games need their full Windows size
  (Counter-Strike 2 and Deadlock are each tens of gigabytes).

## Safety of what it downloads

Every third-party file is locked to one version and one SHA-256 in `dependencies.lock.json`. Nothing updates by
itself, and a file that differs is refused before it is unpacked or run. `docs/dependencies.md` has the update rule
and says what this does not cover.

## Build

    scripts/check.sh          # every check: private details, dependencies, tests
    scripts/build-app.sh      # builds .build-pack/app/Lantern.app
    scripts/check-app.sh      # headless checks of that bundle

`CLAUDE.md` is the map of the code, for people and agents.

The icon is drawn in code; after changing it, run `swift scripts/make-icon.swift Resources`.

## Install

    scripts/install.sh        # copies .build-pack/app/Lantern.app to /Applications/Lantern.app

It refuses to replace an app at that path that is not Lantern. The app is not
notarized, so it is meant for the Mac that built it. It is signed ad hoc, and that signature changes
with every build: after an update a saved Family View PIN has to be saved again, and macOS may ask
again for microphone or network permission. To avoid that, put the SHA-1 of your own Apple Development
certificate in `local/signing`, which git ignores (`security find-identity -v -p codesigning` lists it).

## Uninstall

1. Quit Lantern.
2. Move `/Applications/Lantern.app` to the Trash.
3. To remove the Windows environment, Steam and every installed game, move
   `~/Library/Application Support/Lantern` to the Trash. This cannot be undone once the Trash is
   emptied; game saves that are not in Steam Cloud go with it.
4. Optionally delete `~/Library/Preferences/local.lantern.app.plist`.

## Data

Everything Lantern downloads or creates lives in `~/Library/Application Support/Lantern`: engines,
the Windows environment, games and logs. It is separate from CrossOver, Highball and Steam for Mac.

## Limits

- **Kernel-level anti-cheat does not work.** Games that need such a driver (for example many
  competitive shooters) will not start or will not let you play online. No setting changes that.
- **VAC games are not officially supported this way.** Counter-Strike 2 and Deadlock are Valve games
  played here through Wine, which Valve does not support on macOS. Community reports say they run,
  but Valve can change that at any time, and you play online at your own risk.
- Performance and stability depend on the Mac and the game; expect frame drops in busy scenes.
  The compatibility ratings in the app are community reports, not a guarantee.

## Licence

Lantern as a whole is GPL-3.0 (see `LICENSE`) because it includes HighballKit. Other components and
their licences are listed in `THIRD_PARTY.md`.
