# Lantern's logs

For agents and people. Everything is under `~/Library/Application Support/Lantern/logs`.

    logs/latest/          link to the newest run of the app
    logs/runs/<run>/      one folder per run, named by local date and time; `-check` runs come from lantern-check
    logs/fps/             measured frame rates, one small JSON file each (`lantern-check fps`); never deleted by Lantern
    logs/<UTC>-Games-<program>.log   Wine's own output, one file per Windows program Lantern starts
    logs/lantern.log      from older versions, no longer written

## Start here

    lantern-check logs                      # summary, problems, last 60 lines
    lantern-check logs --problems
    lantern-check logs --act 7              # one click, across all files
    lantern-check logs --area game-730 --lines 200
    lantern-check logs runs                 # then: --run <name>
    lantern-check gamemode --minutes 60     # macOS's Game Mode now, and macOS's own notes about games

It only reads. By hand, read `summary.json`, then `problems.log`, then one area.

## Which file answers what

| Question | File |
|---|---|
| Versions, Mac, engine, setup steps, last actions, counts | `summary.json` |
| What went wrong? | `problems.log`; `at=steam.log:123` is where the line came from |
| What did the player click? Did the last run crash? | `app.log` |
| Why did setup stop? How fast was the download? | `setup.log` |
| Why did Steam start, restart or stop? Which processes ran? | `steam.log` |
| How was a game started, and how did it end? | `game-<appid>.log` |
| Was the Mac out of memory, hot or busy? | `health.log` |
| Did another app take the processor? | `other_top` and `mac_idle_pct` in `health.log`, `other_apps.heavy` |
| How many frames a second? | `lantern-check fps list`, `fps report`, `fps compare` |
| What did Wine or DXMT print? | the file named by `wine.log` |

A file over 5 MB moves to `<name>.1.log`, once. If a pointer into `steam.log` doesn't fit, look at the
same line of `steam.1.log`. The newest 15 runs are kept, 150 MB at most.

## A line

    14:03:22.145 INFO  steam  open.start  act=7 first_start=true

Local time, level (DEBUG, INFO, WARN, ERROR), area, event, then `key=value`. Values with spaces are quoted.
`act` is one click or command. The date is in `log.open` and `log.day`, with the distance to UTC, because
Wine's files are named in UTC. `x.start` has an `x.end` with `result` and `dur`.

## Events

- **app**: `run.start`, `run.previous`, `run.previous_ended_early` (crash or kill), `run.previous_still_open`, `ui.*`, `guide.step` (the step before the first game: `downloadSteam`, `signIn`, `firstGame`, or `over`), `settings.change`, `window.*`,
  `app.ready`, `app.front`, `app.back`, `mac.sleep`, `mac.wake`, `ui.quit_asked`, `app.quit_by_system`, `app.quit`, `engine`, `database.loaded`, `art.load`, `refresh.slow`, `log.lines_lost`, `log.close`,
  `family_view.pin_saved`, `family_view.pin_removed`, `family_view.pin_shown` (never the PIN), `family_view.pause_failed`,
  `settings.not_saved`, `problem.cleared`, `search.done`, `search.failed`, `folders.separated`, `folders.separate_failed`, `wine_logs.pruned`,
  `uninstall.start`, `uninstall.refused`, `uninstall.failed` (nothing was moved; both with the reason), `uninstall.move` (the last line of a run that was uninstalled: the log went to the Trash),
  `update.check` (the newest published version, `newer` than this one or not, `by` itself or the player), `update.check_failed` (with the reason; the player only reads it after Check Now)
- **setup**: `setup.*`, `cancel.*`, `steps.checked` (what the first look found done), `step.check`, `step.state`, `step.failed`, `engine.*`, `download.*`, `unpack.*`, `dxmt.present`, `dxmt.installed`, `dxmt.failed` (DXMT 0.81, and when it is tried again), `windows.choice`, `windows.*`, `recipe`
- **steam**: `open.start`, `open.found`, `open.choice` (with the reason), `open.mode` (game mode or not, which DXMT, and why), `open.how` (silent or not, and why), `open.ask` (a running Steam is asked for its window or a page), `open.front` (its window was brought to the front), `open.heard` (no window came: whether Steam noted the request; `false` means Steam hangs), `steam.opening` (it runs and can't show its window yet), `open.end`, `restart.*`, `stop.*`, `env.stop`, `env.stopped`,
  `env.stop_skipped`, `env.stop_failed`, `env.found_running`, `steam.state`, `mac_steam.state`, `family_view.test.*` (Test PIN), `family_view.front`, `family_view.typed`, `proc.start`, `proc.end`, `request.*`, `launch.*`, `library.loaded` (once per run, also with 0 games, and whether somebody is signed in), `library.game`, `library.removed`, `first_start.hung`
- **game**: `play.start`, `play.found`, `recipe`, `recipe.*` (`skipped` says why), `retina.write`, `play.plan` (graphics and why, also why a game gets the engine's DXMT; `dxmt` is `engine` or `0.81`), `steam.restart`, `steam.restarted`, `steam.reused`, `steam.none`,
  `steam.kept`, `steam.refused`, `steam.asks` (Steam waits for an answer in its own window),
  `before_play.skipped`, `before_play.open_steam`, `before_play.steam` (Steam before the game: its sign-in, or its Family View lock, `locked`, `open` or `unclear`), `play.ask_again` (Steam wasn't ready and never mentioned the game),
  `family_view.wait`, `family_view.unlocked`, `family_view.wait_over` (with the reason), `family_view.not_started`,
  `play.stage` (what the player reads during a start, once per change: `stage`, `was`, `after` the click, and `reason` when it didn't work out; `on_screen=false` when its window is there but hidden),
  `play.front` (the game's one turn to come to the front, see below),
  `family_view.pin.*` (the one try with the saved PIN, and why it was not typed), `stop_game.*` (`closed` when asked, `ended` when it had to be ended),
  `fps.record.*`, `fps.block`, `fps.source` (only in the `-check` run of `lantern-check fps record`),
  `server.replace`, `game_file.*`, `launch.start`, `launch.end`, `play.wait`, `play.end`, `game.state`, `game.ended`, `game.crash_line`, `download.*`
- **health**: `sample`, `thermal.change`, `memory_pressure.change`, `disk.low`, `mac_game_mode` (macOS's Game Mode, when a look finds it changed),
  `other_apps.heavy` (which apps, and their share of the whole Mac), `other_apps.calm`
- **any**: `wine.log` (a Wine file of this run), `wine.exit` (its exit code), `kit.note`, `problem.shown` (what the player read), `action.refused`,
  `dxmt.fallback` (DXMT 0.81 was wanted and couldn't be used, with the reason; the engine's own was),
  `dock_name` (the name that programs started from now on have in the Dock), `dock_name.failed` (why not, once per cause, and what `bin/wine` is now).
  `as_game=true` in `dock_name`: macOS is told that it is a game. `mac_game_mode.no_bundle`: that failed, with the reason, and the game got its name alone

`sample` comes about every 15 seconds while Steam is open, and every 20 to 25 while a game runs, because Lantern then looks less often.
In `sample`, processor use is in percent of one core. `win_*` is everything in the Windows environment.
While a game runs, `other_cpu_pct` and `other_top` are the player's other apps, helpers counted with their app, and `mac_idle_pct` is the
whole Mac. Parts of macOS are left out: some can't be read (the window server), and none can be quit.

## macOS's Game Mode

`mac_game_mode` and, in `sample`, `mac_game_mode=` and `full_screen_game=` are macOS's own Game Mode. `game_mode` in `open.mode` is something else: msync.
Lantern reads what macOS announces to every program, whenever it looks around anyway, so a change of a few seconds can be missed.

| Value | Meaning |
|---|---|
| `off` (0) | macOS knows no open game |
| `on` (1) | Game Mode is on: a game is in front and covers the screen, borderless is enough |
| `paused` (2) | a game is open, but not in front in full screen. Lantern itself counts as a game, so this is the usual value while it is open |
| another number | not known; logged as it came |

1 and 2 were read on macOS 26.2 while macOS's log said "on" and "paused" (2026-12-28). 0 comes from the order of the words in macOS's gamepolicyd, which
posts the same value it logs, and was not read live yet. `full_screen_game` is true while macOS has a full screen gaming session, whichever game it is.

`lantern-check gamemode` also shows the lines of gamepolicyd: `Found game GameProcess(Optional("<name>"), ... labelReason=infoPlist)` means that macOS took a game
started by Lantern for one. It takes an administrator's account, and it names games outside Lantern too.

## Frame times

With **Record frame times** on, `MTL_HUD_LOG_ENABLED=1` and `MTL_HUD_LOG_SHADER_ENABLED=1` go to Steam and the game, and at least twice a
second the game writes `metal-HUD: <frame number>,<graphics MB>,<process MB>,<interval ms>,<GPU ms>,...` to Wine's file (about 12 MB an
hour at 150 fps; the kit stops a file at 256 MB). `lantern-check fps record` reads them there. macOS 26.2 writes every pair twice when the
overlay is on, and the reader counts each once. An interval runs from one frame shown to the next, so frames the display never showed are
not counted, and at a fixed refresh rate the times come in steps of it. The system log has the same lines, but macOS 26.2 replaces the pairs
with `<private>`, so `log stream` alone only gives an average, from the frame number. Shader compilations are signposts: `log show --signpost`
has them, `log stream` doesn't.

## Ready searches

    cd ~/Library/Application\ Support/Lantern/logs/latest
    rg -N 'act=7( |$)' -g '*.log' | sort -t: -k2          # follow one click
    rg 'choice|restart|refused|plan' steam.log game-*.log # decisions and reasons
    rg '\.end ' --no-filename | rg -v 'result=ok'         # what did not end well
    rg 'game\.(ended|crash_line)' game-*.log
    rg 'proc\.(start|end)' steam.log | rg -v webhelper
    rg 'download\.' setup.log game-*.log
    rg -o 'win_cpu_pct=\d+|thermal=\w+' health.log | tail

## The stages of a start

`play.stage` follows a start from the click to the game's window. `play.end result="its process runs"` only means that a process was seen; `stage="its window is there"`
is the proof that it opened, unless `on_screen=false` stands there. Lantern asks macOS who owns the windows on screen, on which layer and how large they are, and never for a title.

| `stage` | What was seen |
|---|---|
| `unlocking Steam`, `waiting for the player's PIN` | Family View is locked; Lantern types, or the player has to |
| `Steam starts`, `Steam restarts`, `Steam waits for an answer` | as it says |
| `Steam was asked to start it`, `Steam updates the game` | no process of the game yet |
| `its process runs`, `its process runs, no window for long` | no window yet; the second after 2 minutes. Nothing is ended |
| `it closed, no window was seen` | Steam may start it again. Deadlock's first start does that: 10 seconds, a gap of 6, then the one that stays |
| `didn't start` | that lasted 30 seconds, Steam closed, or Lantern gave up; `reason` says which |
| `not seen yet` | 6 minutes without a process and without an update. It may still come, and Lantern goes on looking |

A window on another desktop (Space), or one that the game hid because the player is in another app, isn't on screen. It counts once the player goes there, or
after 2 minutes, from 640 by 480 on; the line then says `on_screen=false`.

`play.front` comes once for each program of the game that got a window, up to 2 minutes after its process was seen. `took` is from Lantern noticing that until the result, `after`
from the click, and `on_screen` says whether its window could be seen a moment later.

| `result` | Meaning |
|---|---|
| `ok` | the game is in front, brought by Lantern or by itself |
| `macOS kept Lantern in front`, `macOS kept Steam in front` | 3 seconds of trying didn't help. The player has to click the game in the Dock |
| `the player was elsewhere` | another app was in front, or Steam that Play hadn't put there. Nothing was moved, and the log doesn't say which app |
| `it ended first` | that program was over before it came |

## Troubleshooting

- **`steam.refused code=AppError_45`**: Steam would not start the game, most likely because Family View is locked. The meaning is inferred
  from what Steam did on 2026-12-26. Every new Steam client locks it again. Lantern keeps the client, shows its window and, when Steam's
  `parental_log.txt` says it was unlocked, starts the game once (`family_view.unlocked`, then `play.start by_itself=true` with the same `act`).
  `family_view.wait_over reason=...` says why it did not: Stop, another action, Steam exited, a game already runs, started in Steam, or five minutes.
  With a saved PIN, Lantern enters it once by itself (`family_view.pin.*`). It never logs the PIN or any text from that file.
- **`before_play.steam family_view=unclear`**: since this Steam started, its `parental_log.txt` notes an unlock and after it only `Enabling parental settings` again. Steam wrote
  that each time its connection came back (2026-12-28, twice). It was still open: a game started in it hours later without another unlock and without `AppError_45`.
  Observed once, not proven. So Lantern types nothing and starts the game; a refusal is handled as above. Lantern up to the first 0.1.1 builds took it for a lock, found no
  sign of a PIN box and asked the player for the PIN.
- **`family_view.pin.end reason="no sign of Steam's PIN box in its log"`**: Steam's `webhelper_js.txt` got no line about a password field within 45 seconds. Nothing was typed.
- **Steam's window is frozen**: with somebody signed in, Lantern starts Steam in game mode (`open.mode game_mode=true`), so Play needs no restart. The kit
  warns that the window can hang that way. Steam > Restart Steam Window starts it with sync off. View Steam keeps such a client; the next Play replaces it.
- **`open.end result="no window"`**: Steam was asked for its window (`open.ask`) and none came. `signed_in=false` there means Steam's
  `connection_log.txt` never said it signed in, for example without internet, and it was asked after a minute anyway. Restart Steam Window starts it normally.
- **`family_view.front result="macOS kept another app in front"`**: nothing was typed. Test PIN names the app to the player; the log never does.
- **A wrong name in the Dock**: `dock_name` says from when a name held. "Steam Lantern" on a game means that it was started in Steam's own window, that
  Steam wasn't ready in time (`before_play.steam signed_in=false`), or that it took more than six minutes to start. `"gameNames": false` in `settings.json` turns names off.
- **The game runs and doesn't appear**: read `play.front`. No such line: the game had no window within 2 minutes, or Stop ended the wait. On 2026-12-29, before that line existed,
  Counter-Strike 2 opened in full screen while Lantern was in front, stayed behind and was hidden seconds later. A click on it in the Dock brings such a game back.
- **Game Mode stays `paused` in a game**: look for `as_game=true` in `dock_name`, then for `Found game` in `lantern-check gamemode`. Both there: the game doesn't cover the
  screen or isn't in front. Borderless at the screen's full size was enough for Deadlock; else try its Fullscreen setting. A game started in Steam's own window is not marked. `"macGameMode": false` in `settings.json` turns the marking off, and so does
  `"gameNames": false`, because the marking hangs on the file with the name.
- **`dxmt.fallback`**: the files in `graphics/dxmt-0.81` are missing or differ from the lock, or are still downloading, and this start used the engine's DXMT.
  Lantern fetches them by itself while no game runs: after a start, an hour after a failed download (`dxmt.failed again=...`), and at once when Graphics in Settings changes to
  a choice that wants 0.81. Once they are here, the next Play restarts Steam. In Wine's file the line `# WINEDLLPATH_PREPEND=` shows the folder a program really got.
- **A game started from Steam's own window** skips Lantern's preparation: no `play.*` lines, no move to game mode (msync), and no check of the
  game's files (`game_file.*`). If Deadlock dies after about half a minute with `vkQueueSubmit` in `game.crash_line`, its file says `-vulkan`.
  Quit it and press Play in Lantern, which sets it back to `-dx11`.
- **`run.previous_ended_early`**: Lantern did not quit properly. Windows programs outlive it, so `env.found_running` follows if they still run.
- **Wine's file stops in the middle**: Lantern quit while the program ran. The program went on; its output had nowhere to go. A crash after that
  leaves no `game.crash_line`.
- **Short-lived processes** can be missing from `proc.*`. The environment is looked at about every 3 seconds, every 5 while a game opens, but only every 10 (up to 13) while a
  game runs and Lantern has nothing else to do, so what lives shorter than that may never be seen.

## Privacy

Every value goes through `LogRedactor`: home folders, Steam ids, account names, tokens, cookies, e-mail addresses, address queries and long keys
are replaced. Environments are logged from a short allow-list, processes by program name only; that includes the names of other busy Mac apps while a game runs. This holds for Lantern's own files. Wine's files are
the kit's and are not filtered the same way, so read one before sharing it.
