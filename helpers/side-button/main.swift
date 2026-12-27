// Lantern Side Button: the mouse's Back button opens Mission Control, except while a game is in front.
// It never looks at the keyboard or mouse. It watches which app is in front and turns macOS's own
// "Mission Control: Mouse Button 4" shortcut on or off for this login session.
import AppKit

// The window server's own switch, the one System Settings uses. Private, so check() proves it works.
@_silgen_name("CGSSetSymbolicHotKeyEnabled") func CGSSetSymbolicHotKeyEnabled(_ key: Int32, _ on: Bool) -> Int32
@_silgen_name("CGSIsSymbolicHotKeyEnabled") func CGSIsSymbolicHotKeyEnabled(_ key: Int32) -> Bool
let missionControlMouse: [Int32] = [38, 40]   // plain, and with Shift

/// Marked as games by their makers, but only launchers.
let launchers: Set<String> = ["local.lantern.app", "com.riotgames.leagueoflegends"]

func isGame(bundleID: String?, category: String?, arguments: [String]) -> Bool {
    // A Windows game, through Lantern or CrossOver: Wine shows the program's Windows path.
    let line = (arguments.first ?? "").replacingOccurrences(of: "\\", with: "/").lowercased()
    if line.contains("/steamapps/common/"), !line.contains("/steamworks shared/") { return true }
    if let bundleID, launchers.contains(bundleID) { return false }
    return category?.lowercased().hasSuffix("games") ?? false
}

func arguments(of pid: pid_t) -> [String] {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
    // Executable path, padding, then the program's own name. The rest is not needed.
    let parts = buf[4..<size].split(separator: 0, maxSplits: 2, omittingEmptySubsequences: true)
    return parts.dropFirst().prefix(1).map { String(decoding: $0, as: UTF8.self) }
}

/// What each app's maker calls it, "" for nothing. Read once per app: the front app is looked at every few seconds, during a game too.
var categories: [String: String] = [:]
func category(of bundle: URL) -> String? {
    if let known = categories[bundle.path] { return known }
    guard let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) else { return nil }
    let found = info["LSApplicationCategoryType"] as? String ?? ""
    categories[bundle.path] = found
    return found
}

func isGame(_ app: NSRunningApplication?) -> Bool {
    guard let app else { return false }
    let bundle = app.bundleURL.flatMap { $0.pathExtension == "app" ? $0 : nil }
    return isGame(bundleID: app.bundleIdentifier, category: bundle.flatMap(category(of:)), arguments: arguments(of: app.processIdentifier))
}

@discardableResult func set(_ on: Bool) -> Bool {
    for key in missionControlMouse where CGSIsSymbolicHotKeyEnabled(key) != on { _ = CGSSetSymbolicHotKeyEnabled(key, on) }
    return missionControlMouse.allSatisfy { CGSIsSymbolicHotKeyEnabled($0) == on }
}

func check() -> Int32 {
    var failed: Int32 = 0
    func expect(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { failed = 1 } }
    let wine = #"C:\Program Files (x86)\Steam\steamapps\common\Deadlock\game\bin\win64\deadlock.exe"#
    expect(isGame(bundleID: nil, category: nil, arguments: [wine]), "Deadlock is a game")
    expect(!isGame(bundleID: nil, category: nil, arguments: [#"C:\Program Files (x86)\Steam\steam.exe"#]), "Windows Steam is not")
    expect(isGame(bundleID: "com.riotgames.LeagueofLegends.GameClient", category: "public.app-category.games", arguments: []), "a League match is a game")
    expect(!isGame(bundleID: "com.riotgames.LeagueofLegends.LeagueClientUx", category: nil, arguments: []), "League's client is not")
    expect(!isGame(bundleID: "com.riotgames.leagueoflegends", category: "public.app-category.games", arguments: []), "League's launcher is not")
    expect(!isGame(bundleID: "local.lantern.app", category: "public.app-category.games", arguments: []), "Lantern is not")
    expect(isGame(bundleID: "x", category: "public.app-category.action-games", arguments: []), "any Mac game marked as one is")
    expect(!isGame(bundleID: "com.google.Chrome", category: "public.app-category.productivity", arguments: []), "Chrome is not")
    let before = missionControlMouse.map(CGSIsSymbolicHotKeyEnabled)
    let on = set(true), off = set(false)
    expect(on && off, "the shortcut switches on and off")
    for (key, was) in zip(missionControlMouse, before) { _ = CGSSetSymbolicHotKeyEnabled(key, was) }
    expect(missionControlMouse.map(CGSIsSymbolicHotKeyEnabled) == before, "and goes back to how it was")
    return failed
}

setvbuf(stdout, nil, _IOLBF, 0)
if CommandLine.arguments.contains("--check") { exit(check()) }

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let stamp = ISO8601DateFormatter()
var last: Bool?
func update(_ front: NSRunningApplication?) {
    let game = isGame(front), ok = set(!game)
    if last != game || !ok { print(stamp.string(from: Date()), game ? "game in front: button goes to the game" : "no game: button opens Mission Control", ok ? "" : "FAILED") }
    last = game
}
let center = NSWorkspace.shared.notificationCenter
let watch = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
    update($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
}
// System Settings and a wake can reset the shortcut, so look again now and then.
let timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in update(NSWorkspace.shared.frontmostApplication) }
timer.tolerance = 5
// Stopped or removed: leave the button to the games.
signal(SIGTERM, SIG_IGN)
let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
term.setEventHandler { set(false); exit(0) }
term.resume()
update(NSWorkspace.shared.frontmostApplication)
app.run()
