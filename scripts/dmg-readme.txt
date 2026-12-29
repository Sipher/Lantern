LANTERN ALPHA

This is an early test version. Things will break. Tell us what does:
https://github.com/Sipher/Lantern/issues


INSTALL

1. Drag Lantern onto Applications.
2. Open Lantern from Applications. macOS blocks it the first time, because the
   app is not registered with Apple. Click Done, not Move to Trash.
3. Open System Settings > Privacy & Security, scroll down to the line about
   Lantern, click Open Anyway and confirm.
   On macOS 14: Control-click Lantern in Applications and choose Open.
4. Click Download Steam. Allow about half an hour. Then click Open Steam and
   sign in, in Steam's own window.
   If Lantern says Rosetta is missing, open Terminal, run
   softwareupdate --install-rosetta
   and click Try again.


YOU NEED

- A Mac with an Apple chip (M1 or newer) and macOS 14 to 27.
  Only macOS 26.2 was tested. Lantern may stop working on macOS 28, because
  Apple ends full support for Rosetta after macOS 27.
- Rosetta, Apple's free translator for Intel programs
- Room on the disk. Counter-Strike 2 alone takes more than 70 GB.


BEFORE YOU PLAY ONLINE

Valve does not support playing Counter-Strike 2 or Deadlock this way. We found
no report of a VAC ban caused by Wine, but nobody can promise it won't happen.
One player on a similar setup reported two competitive cooldowns in
Counter-Strike 2; the cause is unknown. Don't use an account you can't afford
to lose.

Games with kernel anti-cheat, such as Valorant and Fortnite, do not work.


REMOVE

In Lantern: Settings > Help > Uninstall Lantern. It moves the app, its Steam and
every game to the Trash. Empty the Trash to get the space back.
By hand: move Lantern to the Trash, and the folder
~/Library/Application Support/Lantern, which holds Steam and your games.
Saves that are not in Steam Cloud go with it.
