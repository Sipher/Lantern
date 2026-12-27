# Rules

Learned from real mistakes. Add a rule when something goes wrong; delete one when code enforces it.

## Dependencies

1. Nothing new from outside without a line in `dependencies.lock.json`: version, address, SHA-256. No packages.
2. We use upstream's versions, locked. An update is a decision of the owner, never a side effect (`docs/dependencies.md`).
3. `Sources/HighballKit` is upstream's code. Fix things in LanternCore. A change in the kit is the smallest possible, marked
   `Lantern patch` and listed in `docs/KIT_PATCHES.md`.
4. Never host Apple's D3DMetal or the Sikarugir Template that contains it. Never accept Apple's licence for the player.

## The Family View PIN

5. The PIN exists in the Keychain and on the helper's standard input. Never in a log, file, argument or environment variable.
6. One automatic try. Any result that isn't a clear unlock pauses the PIN until a test works: Steam locks after too many
   wrong ones. `LiveBackend.settle` is the only place that decides this.
7. "Steam unlocked" comes from Steam's `parental_log.txt`, never from the keys having been sent.
8. The Keychain gives the PIN only to the signature that saved it. Signed by an Apple team (`local/signing`) an update keeps
   it; ad hoc, the player saves it again: say so before installing. `scripts/check-pin-update.sh` tells which it is.
   A build for someone else is `scripts/build-app.sh --for-friend`: a team's certificate can name its owner's email.

## Other people's programs and data

9. Never read or log Steam's sign-in files. Whether `loginusers.vdf` exists is all Lantern may ask.
10. Lantern stops only what runs in its own Windows environment. It never closes the player's other apps.
11. A game that runs is never interrupted: no restart of Steam, no typing, no moving of windows.
12. While a game runs, Lantern looks around every 10 seconds and no more. It used 0.25% of one core on 2026-12-26; keep it there.

## Working on it

13. Test with `--home <new folder>`, never with the player's own data. Tests don't open windows or take the focus.
14. Say what was proven and what was only compiled. `docs/roadmap.md` keeps the difference.
15. A script that waits for Lantern to quit must not use `pgrep -f` with Lantern's path: it finds itself.
16. `scripts/check.sh` before every commit. A test that fails now and then is a bug to fix, not to run again.
17. A document that says something the code doesn't do is a bug. Fix both in the same commit.
18. Commits use GitHub's noreply address. Nothing about one person's Mac, account or matches goes into the repo.
    Builds for friends and signing settings go in `/local/`, which git ignores. Only
    `sign.sh` and `build-app.sh` use that folder.
