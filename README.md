# Lantern Alpha

Play Windows Steam games on your Mac. Lantern is a free, open source app for Macs with an Apple chip. It sets up Windows
Steam for you and starts your games from one window. You need no Windows licence. Games come from your own Steam account.

![Lantern's library with example games, Counter-Strike 2 selected and a Play button](site/img/library.jpg)

*An example library. The app shows each game's own artwork.*

Lantern chooses how a game's graphics are translated, so you don't have to configure Wine. It searches your games and the Steam store; to install or
buy a game, it takes you to Steam. Ratings and advice come from a community list of more than 1,100 games, and Lantern tells you when a game is known not to work.

## Status

This is **0.1.1, an early alpha**. Things will break. It was tested on one Mac, with an M4 Pro and macOS 26.2.

| What | How far it is |
|---|---|
| Deadlock | Played for four hours in one session. 83 frames a second on average at 1440p with low settings; the slowest 30 seconds averaged 51 |
| Counter-Strike 2 | Starts and can be played. No full match tested yet |
| Steam's Shift+Tab menu | Works in Deadlock. Not confirmed in other games |
| macOS Game Mode | Turns on by itself when a game you start with Play fills the screen. Seen in Deadlock on macOS 26.2, not yet in other games. We haven't measured a speed gain |
| Other games | Not tested by us. The ratings in the app come from community reports and are no guarantee |
| What is new in 0.1.1 | View Steam and Play were seen working with a real Steam and Deadlock. The guided first start, the Update button and Uninstall were tested with made-up data only |
| Setup on a new Mac | The parts were tested. A whole setup of this version from nothing, or on another Mac, was not |

[CHANGELOG.md](CHANGELOG.md) says what changed in each version. [docs/roadmap.md](docs/roadmap.md) has the full list of what is proven and what isn't.

## What you need

- A Mac with an Apple chip (M1 or newer) and macOS 14 to 27. Only macOS 26.2 was tested. Expect that Lantern may stop working on macOS 28
  ([why](#limits)).
- Rosetta 2, Apple's free translator for Intel programs. If it is missing, Lantern says so. Open Terminal and run
  `softwareupdate --install-rosetta`.
- Room on the disk. Setup downloads about 320 MB, plus Steam itself. Games need their full Windows size:
  Counter-Strike 2 takes more than 70 GB, Deadlock about 40 GB.
- A Steam account.

## Install

1. Get `Lantern-0.1.1-alpha.dmg` from the [releases page](https://github.com/Sipher/Lantern/releases).
2. Open it and drag Lantern onto Applications.
3. Open Lantern. macOS blocks it the first time, because the app is not registered with Apple (not notarized).
   Click **Done**, not Move to Trash.
4. Open **System Settings > Privacy & Security**, scroll down to the line about Lantern, click **Open Anyway** and confirm.
   On macOS 14, Control-click Lantern in Applications and choose **Open** instead.
5. Click **Download Steam**. Allow about half an hour, most of it for Steam's first start.
6. Click **Open Steam** and sign in, in Steam's own window. Lantern never asks for your Steam name or password.

When a newer version is out, an orange **Update** button appears at the top of the window. It opens Lantern's website and shows the steps.
Lantern 0.1.0 has no such button: get the new version by hand once, quit Lantern, drag the new one onto Applications and choose **Replace**.
Lantern never downloads or installs an update itself. After an update macOS may block the app once more, and may ask again for the microphone or the network. A saved Family
View PIN stays.

## Before you play online

- **Valve doesn't support playing Counter-Strike 2 or Deadlock this way.** We found no report of a VAC ban caused by
  Wine, but nobody can promise it won't happen. One player on a similar setup
  [reported two competitive cooldowns](https://github.com/Sikarugir-App/Sikarugir/issues/301) in Counter-Strike 2; the
  cause is unknown. You play at your own risk, so don't use an account you can't afford to lose.
- **Kernel anti-cheat does not work.** Battlefield 6, Battlefield 2042 and other games that need it won't start or won't let you play online.
  No setting changes that. Lantern does not hide from anti-cheat or get around it.
- **You sign in inside Steam's own window.** Lantern never asks for your Steam name or password and never reads Steam's sign-in files; it only
  checks whether one of them, `loginusers.vdf`, exists. If you use Family View, you can choose to save its PIN in Lantern, in an encrypted file on your Mac.

## Limits

- Speed and stability depend on the Mac and the game. Expect frame drops in busy scenes, and stutter in the first
  minutes of a game while graphics are prepared.
- Lantern is made only for Steam and its games. It doesn't set up other stores, such as Epic, GOG or Battle.net, and we haven't tested them.
  [CrossOver](https://www.codeweavers.com/crossover), from CodeWeavers, does: it is a paid app with a free trial, which also runs many other Windows
  programs and some DirectX 12 games, and comes with email and phone support.
- Lantern doesn't offer Apple's D3DMetal, so games that need Direct3D 12 may not work.
- **Lantern may stop working on macOS 28.** Its Windows engine is an Intel program and needs Rosetta.
  [Apple says](https://developer.apple.com/news/?id=w5ngl9k2) that macOS 27 is the last version with full Rosetta. After that, Apple keeps it only for older games
  that are no longer updated. We don't know whether Lantern would count. Before then, from macOS 26.4 on, macOS may show
  a warning about it.

## Uninstall, and where your data is

The engine, the Windows environment, Steam, your games, the logs and a saved PIN are in `~/Library/Application Support/Lantern`.
It is separate from CrossOver, Highball and Steam for Mac. Outside that folder Lantern keeps three small things, named below.

**With the button.** In Lantern, open **Settings > Help > Uninstall Lantern…**. It says what goes and how much space that is, closes its Steam, and moves
Lantern, its Steam, every game in it, your settings and a saved PIN to the Trash. It deletes nothing itself: you can put everything back until you empty the
Trash, and you get the space back only then. Game saves that are not in Steam Cloud go with it. Steam libraries you made on other disks stay. It waits
while a game runs, downloads or starts. What it can't move, it names.

**By hand**, for Lantern 0.1.0 or when the app no longer opens:

1. Quit your game and Steam, then Lantern.
2. Move Lantern from Applications to the Trash.
3. To remove Steam and every game too, move `~/Library/Application Support/Lantern` to the Trash. Game saves that are
   not in Steam Cloud go with it, and emptying the Trash can't be undone.
4. For the rest, move these to the Trash too. In Finder, **Go > Go to Folder** takes you to each:
   - `~/Library/Caches/Lantern` (game pictures, up to 300 MB)
   - `~/Library/HTTPStorages/local.lantern.app` (macOS's notes on the picture servers)
   - `~/Library/Preferences/local.lantern.app.plist` (the game you last selected, the messages you hid, the check for new versions)

macOS and the games also keep caches in the system's own temporary folders, which Lantern doesn't manage.

## Check it yourself

You don't have to trust us. [docs/verify.md](docs/verify.md) has the details and the commands.

**What it connects to.** Lantern has no telemetry and no account. It opens these connections and no others:

- **GitHub**, for the engine and DXMT 0.81, at setup or after an update. Every file is checked against a locked SHA-256.
- **GitHub** again, once a day at most while Lantern is open, for the list of Lantern's own releases, to tell you about a newer version. It sends nothing about you or
  your Mac; GitHub sees your IP address, like any website. Turn it off with **Settings > Help > Check for new versions**.
- **Valve**, for Steam's installer (checked the same way), for the pictures of your games, and for the store search: it sends the words you type and your
  two-letter region.

Steam, the games and links you click are not covered by this. They connect where they want.

**What may look suspicious, and why it is there:**

- `steam-pin.exe` types your Family View PIN into Steam's window, only if you save one. Its source is in `helpers/steam-pin`.
- Copies of `wine` are named after your games and signed on your Mac, so that the Dock shows the game's name and Game Mode can turn on.
- During a game Lantern reads the names and processor use of your other apps, to tell you what slows it. That stays on your Mac.
- The app is not notarized, and it is stripped: the debug symbols are out, because they name folders of the Mac that built it.
- A saved PIN is in an encrypted file, with a key that only your Mac's security chip can use. Other programs in your account could ask the chip too.

**Build it and compare.** The same source and tools give the same bytes, for the app and for `steam-pin.exe`.

## For developers

You need Xcode or the Command Line Tools with Swift 5.10 or newer.

    scripts/build-app.sh          # builds .build-pack/app/Lantern.app
    scripts/check-app.sh          # checks that bundle, without opening it
    scripts/install.sh            # copies it to /Applications; refuses while Lantern runs, and to replace another app
    scripts/build-app.sh --dmg    # builds the disk image, into local/for-friends
    scripts/check.sh              # every check before a commit: private details, dependencies, steam-pin.exe, tests

`check.sh` compares the code with upstream and needs a clone of Highball; [CLAUDE.md](CLAUDE.md) says where. That file is
also the map of the code, for people and agents. The app is signed ad hoc. The icon is drawn in code: after a change,
run `swift scripts/make-icon.swift Resources`. The website is two pages without scripts, `site/index.html` and `site/changelog.html`;
`swift scripts/make-card.swift` draws the picture that links to it show.

**Dependencies are locked.** Every third-party file has one version and one SHA-256 in `dependencies.lock.json`. Lantern
updates none of them by itself, and refuses a file that differs before it unpacks or runs it. Steam and the games
update themselves, from Valve. [docs/dependencies.md](docs/dependencies.md) has the update rule and what this does not cover.

## Credits and licence

Lantern stands on [Highball](https://github.com/gauthierpiarrette/highball), whose HighballKit does the engine work,
on [Wine](https://www.winehq.org), and on [DXMT](https://github.com/3Shain/dxmt) and
[DXVK](https://github.com/doitsujin/dxvk) for graphics. The game ratings come from
[highball-db](https://github.com/gauthierpiarrette/highball-db).

Lantern as a whole is GPL-3.0 (see [LICENSE](LICENSE)) because it includes HighballKit. [THIRD_PARTY.md](THIRD_PARTY.md)
lists the other components and their licences.

Lantern is not affiliated with or endorsed by Highball, CodeWeavers (CrossOver), Valve or Apple.
Steam, its logo, Counter-Strike and Deadlock are trademarks of Valve.
