# Dependencies

`dependencies.lock.json` lists every third-party item: name, upstream version or commit, licence, address,
SHA-256, size and use. `scripts/check-sources.py` fails when the tree or a built app differs from it, in either
direction. `scripts/build-app.sh` runs it before it builds, and `scripts/check-app.sh` runs it on the app.

## What is locked

| Item | How |
|---|---|
| Engine files (Wine, libraries, DXMT, MoltenVK and the rest) | The app checks the SHA-256 before it unpacks a file, also when the file is already in its downloads folder. A file that does not match is deleted and never unpacked. |
| DXMT v0.81, the default | Fetched at setup, or in the background when an update finds it missing. Size and SHA-256 before it is unpacked, then only the 11 locked Intel files are taken out. At every start of Steam or a game each file is compared with the lock again; if one differs, the engine's own DXMT is used. |
| Steam's installer | Same check before it runs. Valve can replace the file at this address; Lantern then refuses it and says so. |
| Files in `Resources` (engine manifest, recipes, game database, `steam-pin.exe`) | Byte for byte, in the tree and in the built app. A new file is refused too. |
| HighballKit | The commit is in the lock. `scripts/check-kit.sh` compares the code and `docs/KIT_PATCHES.md` lists our changes. |
| Go, for `steam-pin.exe` | `helpers/steam-pin/build.sh` accepts only the locked version and downloads nothing. |
| Packages | There are none. A Swift package, Go module, `Package.resolved` or submodule is refused. |

Some entries say `never downloaded`. They are addresses in upstream files that we keep unedited, and no code of
Lantern reaches them. The check fails if Lantern's own code starts to use the kit's winetricks
parts, or if a recipe gains a winetricks step, because winetricks downloads files that we have not pinned.

Files from upstream are unedited, with one exception: `Resources/steam.json` has a SHA-256 for Steam's installer
where upstream has none. Files Lantern cannot use were deleted whole: 64 other engine manifests, 11 recipes,
`cabextract` and `lipo`, which only winetricks needs, and 56 files of HighballKit.
Some kept recipes are never applied by Play either: those that need another engine or a long installer are read to rate
the game as rough, and the two opt-in ones (`half-life-2`, `raceroom-racing-experience`) change nothing.
They stay because the set of recipes is locked as a whole.

## DXMT v0.81

It became the default on 2026-12-27, 19 days after its release, because Steam's Shift+Tab menu shows with it in Deadlock.
The engine's DXMT stays a choice in Settings, and Lantern falls back to it whenever these files are missing or differ. The SHA-256 is the one GitHub names for the file. Nobody has read the whole diff between
the engine's DXMT (Highball's commit `331c552`) and v0.81. The two branched apart, so v0.81 is not simply newer. Highball's seven own commits in v0.81:

| Commit | What it does | In v0.81 |
|---|---|---|
| `0f08237` | drawing into another program's window when `DXMT_ALLOW_CROSS_PROCESS_SWAPCHAIN=1`; no crash when a window has no view | lost, both parts. Lantern never sets the variable, so only the crash guard matters |
| `e607a45` | `SwapDeviceContextState` as a reset | replaced by a real one, the reason for this choice |
| `dc37450` | an include for the commit above | not needed |
| `a23da68` | textures answer `IDXGISurface`, for launchers drawn with Direct2D | has its own |
| `5c50790` | a texture meant for sharing is made as a private one when Wine 10 can't share it | lost: making one fails (measured on 2026-12-27). Some Unreal games then don't start; Highball names ContractVille and Gold Mining Simulator 2 |
| `a444716` | a start-up crash from memory that wasn't set | has its own |
| `331c552` | 8x multisampling falls back to 4x, for Steep only | lost |

Under Automatic, the games the database names for the two lost parts get the engine's DXMT: `NewerDXMT.unfit`, with a reason for each.
They are ContractVille, the Gold Mining Simulator 2 demo, F1 Manager 2024 ("likely", says the database) and Steep. The full Gold Mining
Simulator 2 has no entry; its app id is in the notes of the demo's. The Last Flame is left out: its menu video needs a texture that is really
shared, which the engine's DXMT can't make on Wine 10 either. Choosing DXMT 0.81 by name overrides the list. None of these games was tried
here with either DXMT. A game started in Steam's own window gets the DXMT Steam runs with, so the list doesn't reach it.

## The update rule

Nothing in this list updates by itself. We keep copies of the upstream repos, and they never sync automatically.
We stay on these versions until somebody decides to move.

1. Fetch the new version into our copy by hand. Choose one release or commit and write it down.
2. Read the whole upstream diff from the locked commit to the new one. For an engine file, also read its release
   notes and the build script or patch behind it. Look for new addresses, new programs and changed fingerprints.
3. Wait two weeks after the release. Then check that the file at the address still has the same SHA-256, and
   look for reports of trouble.
4. Copy the files over whole. For the kit, put our changes back (`docs/KIT_PATCHES.md`). For `steam.json`, put the SHA-256 back.
   An engine file changes only through upstream's whole new `engine-manifest.json`. DXMT v0.81 is no engine file: it has a folder of its own
   (`graphics/dxmt-0.81`), its address and fingerprints are in `NewerDXMT.swift`, and a new engine neither removes nor updates it.
5. Change the version, address, SHA-256 and size in `dependencies.lock.json`. Get the SHA-256 with
   `shasum -a 256` on a file you downloaded yourself and compare it with upstream's. For the two sets of data files, `check-sources.py`
   prints the new value; look at `git diff` before you copy it.
6. Run `python3 -I scripts/check-sources.py Resources`, `python3 -I scripts/check-sources-test.py` and the tests.
7. Test in a separate home folder, never the one you play with: `lantern-check <command> --home <new folder>`.
   Set up the engine and Steam there from nothing, and start a game.
8. Commit the files and the lock together, in a commit that does nothing else.

## Rebuilding steam-pin.exe

`helpers/steam-pin/build.sh <output.exe>` gives exactly the shipped file, from the source beside it and Go 1.24.5. Another Go version is refused.
`scripts/check.sh` rebuilds it and compares the bytes. Without that Go version it says that it skipped this.

The file was last rebuilt on 2026-12-28. The source did not change, but the one before also held the git state of the Mac that built it.
The rebuilt file has not typed a PIN in a real Steam yet; the one before had.

## What this does not cover

- **What is inside the engine files.** Highball's developer built or packed them. The SHA-256 proves that we get the
  same file every time, not that the file is good.
- **Steam and the games.** Steam updates itself and installs games, and their extra installers, from Valve. Lantern does not check these.
- **Apple's D3DMetal.** It is inside the Sikarugir Template (`runtime`). Lantern deletes it after unpacking and never uses it.
  Apple's licence does not let us host that file again, so it must stay out of our repo and its releases, and we depend on upstream's address.
- **The engine after it is unpacked.** It is not checked again. A program that can already write to your home folder can change it.
- **Lantern's own copies in the engine.** The Dock names a Windows program after the file that started it, so `engine/bin` gets copies of Wine's
  `wine` named after games. `wine` becomes a link to one of them and `wine.lantern` is the original. A copy is used only while it has the same bytes as
  the original, but the original itself is not compared with the lock. `DockNames.swift` does this. A game's copy lies in a small app and is signed again there, ad hoc (`GameBundle.swift`); with `gameNames` off `wine` is a regular file again.
  A new engine replaces the folder, and the names are made again.
- **Addresses that disappear.** A deleted upstream release breaks a new setup. It cannot change one.
- **Code that hides an address.** The check finds download addresses and fingerprints written in the Swift code.
  Reading the diff has to find the rest.
- **Apple's tools.** Swift, the macOS SDK and Rosetta come from Apple.
- **Someone who changes the lock.** The lock makes a change visible. A person still has to read it.
