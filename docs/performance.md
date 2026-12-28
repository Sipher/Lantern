# Performance

Measured on one Mac (M4 Pro, macOS 26.2, 1440p at 165 Hz) from 2026-12-26 to 28, with `lantern-check fps`. One match each, except the
long session, so these are hints, not proof.

| Real play | Average fps | 1% low | Frames over 25 ms a minute |
|---|---|---|---|
| Deadlock, lowest settings, render scale 50%, another game open | 92 | not split out | 14 |
| The same, the other game closed | 95 | 37 | 11 |
| Deadlock, render scale 100%, no other game open | 83 | 26 | 37 |
| Deadlock, low settings, render scale 100%, DXMT 0.81, one session of about 4 hours (2026-12-27) | 83 | 41 | 40 |
| Counter-Strike 2, MSAA 2x, HDR quality, two other games open | 80 in the best minute | not known | not known |

The slowest 30 seconds of the long session averaged 51 fps.

## What we know

- Lantern itself takes 0.25% of one core during a game. There are no frames to win in it.
- The cost is in Wine under Rosetta and in turning Direct3D 11 into Metal. The processor side is the more likely limit in Deadlock.
- Render scale 50% gave the most in Deadlock. Closing other games helps the spikes more than the average.
- The first minutes of a game stutter while shaders are built. They are kept, so it gets better with play.
- Deadlock's Vulkan mode crashed after about half a minute; Lantern sets it to `-dx11`.
- DXMT 0.81 did not change the average in Deadlock (83 and 83). The 1% low was 41 against 26, with about as many frames over 25 ms (40 against 37
  a minute). These were different matches, so this doesn't prove that DXMT 0.81 is steadier.
- macOS's Game Mode: no difference measured, and this was not a proper test. Deadlock on 2026-12-28, borderless, one session. On, 2 minutes: 91 fps on
  average, 1% low 27, 20 frames over 25 ms a minute. Paused, 1 min 40 s: 93, 23 and 21. The scenes differed, paused is not the same as switched off, and
  other apps took two to three cores.
- Quiet places like the hideout say nothing about a match. Compare match with match.

## Not tried yet

A proper test of macOS's Game Mode: the same scene with it on and switched off, and nothing else open. `fps_max 82` for steadier frames, a mouse at 500 Hz, a newer engine in a separate home folder.

## How to measure

Turn on Settings, Speed, Record frame times (one restart of Steam), play, then `lantern-check fps read`. It is in `docs/LOGS.md`
under "Frame times". Turn it off afterwards.
