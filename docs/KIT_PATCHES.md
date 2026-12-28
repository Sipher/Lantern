# Our copy of HighballKit

`Sources/HighballKit` is Highball v0.10.32 (commit `f08285022b8483184eee567efa4e257805096f82`), locked. It differs
from that version only as listed here: whole files that Lantern never reaches are removed, and a few kept files are
changed, each change marked `Lantern patch` in the source. Sipher made these changes on 2026-12-26 and 27. Kept files are otherwise left exactly as they are, unused
parts included, so that a newer Highball can be compared line by line.

`scripts/check-kit.sh [clone of Highball]` proves this list complete. It reads the file names below, so keep their form.

To upgrade: run `scripts/check-kit.sh <clone> <new commit>`, take the new files, do the changes below again (or drop
those Highball has made itself), delete the removed files again, then update the commit here and in the script.

## Changed files

| File | Change | Why |
|---|---|---|
| `WineRunner.swift` | The log header is written with `try? write(contentsOf:)` | `write(_:)` ends the whole app when the disk is full |
| `WineRunner.swift` | Windows programs inherit only a short list of the Mac's environment variables | An SSH agent's address or an exported token must not reach a game |
| `ProcessTable.swift` | A process without `WINEPREFIX` belongs to an environment only if its program is Wine's | Stop could end a Terminal or editor working in that folder |
| `ProcessTable.swift` | A variable that reads as a program's last argument counts as a variable | Wine shortens its arguments, so the first variable was lost; when that was `WINEPREFIX`, Lantern saw neither Steam nor the game |
| `Recipe.swift` | An installer without a SHA-256 is refused, and the code that downloaded such files is gone | Nothing may run that wasn't checked |
| `SteamLibrary.swift` | `GameDBEntry.nativeMac` is gone; the key in a row is ignored | `MacSteamBuild.swift` is removed |
| `SteamLibrary.swift` | `GameDB.entry(for: LibraryItem)` is gone | `Library.swift` is removed |

## Removed files

Epic Games, with the code that runs legendary:

- `EpicBuildSwitch.swift`
- `EpicSaves.swift`
- `EpicStore.swift`
- `EpicUpdates.swift`

GOG, with the code that runs gogdl and comet:

- `GOGAchievements.swift`
- `GOGComet.swift`
- `GOGLibrary.swift`
- `GOGMac.swift`
- `GOGSaves.swift`
- `GOGStore.swift`

Battle.net:

- `BattleNetLibrary.swift`

Discord:

- `DiscordBridge.swift`
- `DiscordGameCatalog.swift`
- `DiscordIPC.swift`
- `DiscordPresence.swift`
- `DiscordSessions.swift`

Highball's own library of games from every store, its Mac shortcuts and links:

- `DirectoryWatcher.swift`
- `GamePageCopy.swift`
- `GamePrograms.swift`
- `InstallWatchDirectories.swift`
- `Library.swift`
- `MacAppStub.swift`
- `PEIcon.swift`
- `PlayLink.swift`
- `Uninstall.swift`

Steam accounts, owned games, store pages and Mac builds (Lantern has its own `OwnedLibrary.swift`):

- `MacSteamBuild.swift`
- `SteamAccounts.swift`
- `SteamAppDetailsClient.swift`
- `SteamDownloadSize.swift`
- `SteamGameCarryOver.swift`
- `SteamGameDetails.swift`
- `SteamLaunchNotice.swift`
- `SteamOwnedLibrary.swift`

Save copies and sizes on disk (Lantern has none, and reads sizes from Steam's own records):

- `EnvironmentSaves.swift`
- `GameSizes.swift`
- `KeptSaves.swift`
- `SaveBackups.swift`

Translations and the texts of its windows:

- `ActivityText.swift`
- `EnvAssignment.swift`
- `EnvText.swift`
- `FlowWrap.swift`
- `L10n.swift`
- `L10nActivity.swift`
- `L10nChinese.swift`
- `L10nFrench.swift`
- `ProgressParser.swift`
- `Recovery.swift`

Moving the data folder, app updates, usage and self-test reports:

- `FunnelLog.swift`
- `HomeMove.swift`
- `MacRelaunch.swift`
- `UpdateChannels.swift`
- `Verifier.swift`

Other helpers of its interface:

- `DisplayModeEmulation.swift`
- `EngineSwitchPlan.swift`
- `MonitorPlacement.swift`
- `PEImports.swift`

## Kept although Lantern hardly needs it

Taking these out would mean many edits in kept files: the arm64 and D3DMetal paths (`EngineStore.swift`, `Bottle.swift`,
`Manifest.swift`, `Recipe.swift`), `WineLoaderHelper.swift`, `InstalledHighball.swift`, `WinetricksWine.swift`,
`EngineChannels.swift`, `MacDrives.swift` and `PlayReport.swift` (its `Machine` names the Mac and its macOS).
Two links that open a prefilled Highball report stay for the same reason, in `PlayReport.swift` and `Paths.swift`;
Lantern never calls them.
