# Performance

Measured on one Mac (M4 Pro, macOS 26.2, 1440p at 165 Hz) on 2026-12-26, with `lantern-check fps`. One match each, so
these are hints, not proof.

| Real play | Average fps | 1% low | Frames over 25 ms a minute |
|---|---|---|---|
| Deadlock, lowest settings, render scale 50%, League of Legends open | 92 | not split out | 14 |
| The same, League closed | 95 | 37 | 11 |
| Deadlock, render scale 100%, League closed | 83 | 26 | 37 |
| Counter-Strike 2, MSAA 2x, HDR quality, two other games open | 80 in the best minute | not known | not known |

## What we know

- Lantern itself takes 0.25% of one core during a game. There are no frames to win in it.
- The cost is in Wine under Rosetta and in turning Direct3D 11 into Metal. The processor side is the more likely limit in Deadlock.
- Render scale 50% gave the most in Deadlock. Closing other games helps the spikes more than the average.
- The first minutes of a game stutter while shaders are built. They are kept, so it gets better with play.
- Deadlock's Vulkan mode crashed after about half a minute; Lantern sets it to `-dx11`.
- Quiet places like the hideout say nothing about a match. Compare match with match.

## Not tried yet

Real fullscreen (macOS Game Mode), `fps_max 82` for steadier frames, a mouse at 500 Hz, a newer engine in a separate home folder.

## How to measure

Turn on Settings, Speed, Record frame times (one restart of Steam), play, then `lantern-check fps read`. It is in `docs/LOGS.md`
under "Frame times". Turn it off afterwards.
