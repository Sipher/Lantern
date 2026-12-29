# Check Lantern yourself

What Lantern connects to, what may look suspicious in it, and how to rebuild it and compare.

## Network

Lantern's own code opens these connections and no others. `grep -rn "URLSession(" Sources` finds the four places.

| When | Where | What is sent | Code |
|---|---|---|---|
| Setup | `github.com/gauthierpiarrette`, the addresses in `Resources/engine-manifest.json` | a plain download | `EngineInstaller.swift`, `EngineStore.swift` |
| Setup; or in the background after an update, or when Graphics in Settings asks for it | `github.com/3Shain/dxmt`, DXMT 0.81 | a plain download | `NewerDXMT.swift` |
| Setup | `cdn.akamai.steamstatic.com`, Steam's installer | a plain download | `Resources/steam.json`, `Recipe.swift` |
| You type two letters or more in search | `store.steampowered.com` | the words, and the two-letter region of your Mac, for prices. No cookies, and a browser's name instead of Lantern's | `StoreSearch.swift` |
| A game is on screen | `cdn.akamai.steamstatic.com`, `shared.fastly.steamstatic.com` | the game's number in the address. macOS adds Lantern's name and version | `Art.swift`, `GameRules.swift`, `Activity.swift` |
| Once a day at most, while Lantern is open and no game runs or starts; or you press Check Now in Settings | `api.github.com/repos/Sipher/Lantern/releases` | a plain question with the name `Lantern`, without its version, macOS's version, your languages or cookies | `UpdateCheck.swift`, `UpdateChecker.swift` |

GitHub passes a download on to its own file servers. The first three are checked against the SHA-256 in `dependencies.lock.json`
before anything is unpacked or run; a file that differs is deleted. Some addresses in the engine manifest are never used; the lock marks them.
There is no telemetry and no crash report.

The check for new versions came with 0.1.1. **Settings > Help > Check for new versions** turns it off; then only Check Now asks. GitHub sees your IP address, like any
website. Lantern takes nothing but version numbers from the answer and downloads nothing: the Update button opens `https://sipher.github.io/Lantern/` in your browser, an
address written in the code. A redirect to another host is refused, and so is an answer over 1 MB. The time of the last question and the newest version are kept
in Lantern's preferences on your Mac.

Not covered: Windows Steam and the games, which connect where they want, and links that open in your browser. macOS may ask for the microphone
or the local network in Lantern's name, because Steam and the games run under it.

## What may look suspicious

- **The Steam sign-in.** It happens in Steam's own window. Lantern has no field for a Steam name or password. It asks only whether Steam's `config/loginusers.vdf`
  exists, and never opens it (`isSignedIn` in `LiveBackendSteam.swift`).
- **A program that types a PIN.** `Resources/tools/steam-pin.exe` types a saved Family View PIN into Steam's window, inside Lantern's Windows environment. It
  gets the PIN on standard input, checks before every key that Steam is in front, and has no network code. The source is one file, `helpers/steam-pin/main.go`.
- **Copies of `wine` named after games.** The Dock shows the name of the file that started a program, and Game Mode wants a small app around it. So Lantern copies
  Wine's loader inside its own engine folder, adds an `Info.plist` and signs it again, ad hoc (`DockNames.swift`, `GameBundle.swift`).
- **Reading other running apps.** During a game Lantern notes the names and processor use of your other apps, for the message about what slows your game and for its log
  (`BackgroundLoad.swift`). It also looks through your own processes, with their folders and environment, to find the ones that belong to its Windows (`ProcessTable.swift`). None of it is sent.
- **Not notarized, and stripped.** The app has only an ad-hoc signature, which proves nothing about who built it. `strip` takes out the debug symbols, because they name
  folders of the Mac that built it.
- **The PIN file.** `family-view-pin` in Lantern's folder is encrypted. Its key is made in your Mac's security chip and never leaves it, so the file is useless on another
  Mac. A program in your own account could still ask the chip the way Lantern does. Good enough for this PIN, not for a password (`FamilyViewPIN.swift`).

## Rebuild steam-pin.exe

You need Go 1.24.5. Nothing is downloaded.

    helpers/steam-pin/build.sh /tmp/steam-pin.exe
    cmp /tmp/steam-pin.exe Resources/tools/steam-pin.exe

No output from `cmp` means that the files are the same.

## Rebuild the app

Releases are built in `/Users/Shared/lantern-release`, with Xcode 16.3 (16E140, Swift 6.1) on an Apple chip. Use the same: another Xcode gives other bytes, and so
does a folder whose path has another length. Clone the whole history, because the build number counts the commits.

    git clone https://github.com/Sipher/Lantern.git /Users/Shared/lantern-release
    cd /Users/Shared/lantern-release
    git checkout <the release's tag or commit>
    scripts/build-app.sh

Then compare it with the app in the disk image:

    mkdir /tmp/lantern-dmg
    hdiutil attach -readonly -nobrowse -mountpoint /tmp/lantern-dmg ~/Downloads/Lantern-0.1.1-alpha.dmg
    diff -r .build-pack/app/Lantern.app /tmp/lantern-dmg/Lantern.app
    hdiutil detach /tmp/lantern-dmg

No output from `diff` means that every file is the same, the signature included. The disk image itself differs each time, because it holds dates.
This was tried with two fresh clones on one Mac. Nobody has done it on another Mac yet.

## Everything else

`scripts/check.sh` runs every check: the lock and proof that it refuses changes, `steam-pin.exe`, HighballKit against upstream, the tests.
[dependencies.md](dependencies.md) says what the lock does not cover. Above all: Highball's developer built the engine files, and a SHA-256 only proves that
everybody gets the same ones.
