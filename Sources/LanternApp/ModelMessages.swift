import Foundation
import LanternCore

/// What Lantern tells the player: the messages behind the bell, and the notes about a game.
extension LanternModel {
    var notices: [Notice] {
        var all: [Notice] = []
        if let problem = snapshot.problem { all.append(Notice(kind: .problem, text: problem, offersRestart: snapshot.suggestsSteamRestart && canRestartSteam)) }
        // The guide says it itself.
        if snapshot.isReady, isSteamNew, selectedGame != nil {
            all.append(Notice(kind: .steamNew, text: activity == nil && !snapshot.steamRunning
                              ? "Next, open Steam and sign in. Its first start can look frozen for 15 to 25 minutes."
                              : "Steam is starting for the first time. It can look frozen for 15 to 25 minutes, but it's still working, so leave it open."))
        }
        if snapshot.macSteamRunning {
            all.append(Notice(kind: .macSteam, text: "Steam for Mac is open and can block sign-in here. Quit it before you open Steam in Lantern."))
        }
        return all.filter { !silenced.contains($0.id) }
    }
    var unread: Int { notices.count { !read.contains($0.id) } }

    /// After every change: what is over counts as new when it comes back, and an urgent message opens the bell once.
    func updateNotices() {
        guard snapshot.isReady else { return }
        let now = notices
        read.formIntersection(now.map(\.id))
        if showingNotices { read.formUnion(now.map(\.id)); if now.isEmpty { showingNotices = false } }
        else if now.contains(where: { $0.isUrgent && !read.contains($0.id) }) { showingNotices = true }
    }

    func dismiss(_ notice: Notice) { if notice.kind == .problem { dismissProblem() } }
    /// The same question as from the Steam menu. The bell's list closes first, so that the question can appear.
    func askToRestartSteam() { (showingNotices, confirmingSteamRestart) = (false, true) }
    func silence(_ notice: Notice) {
        log.info(.app, "ui.silence_notice", ["notice": notice.kind.rawValue])
        silenced.insert(notice.id)
        saveSilenced()
    }
    /// Game notes were shown, not silenced, so they stay out of this.
    var hidesNotices: Bool { !silenced.allSatisfy(GameNoteTurn.isMark) }
    func showSilencedAgain() { log.info(.app, "ui.unsilence_notices"); silenced = silenced.filter(GameNoteTurn.isMark); saveSilenced() }
    private func saveSilenced() {
        defaults?.set(silenced.sorted(), forKey: "silencedNotices")
        updateNotices()
    }

    // MARK: Game notes

    /// Whether the selected game's note should open by itself now. Never in renders and checks, which remember nothing.
    var isNoteDue: Bool {
        let isBusy = activity != nil || isStarting || isSettingUp || isSearching || addingPIN || showingNotices || confirmingStop || confirmingStopGame || confirmingSteamRestart
        return remembers && openNote == nil && noteTurn.isDue(selectedGame, in: snapshot, isBusy: isBusy, seen: silenced)
    }

    func openNoteByItself() {
        guard isNoteDue, let game = selectedGame else { return }
        noteTurn.opened()
        openNote = game.appID
    }

    /// Called by the note once it is on screen, whoever opened it.
    func noteAppeared(appID: Int) {
        guard silenced.insert(GameNoteTurn.mark(appID: appID)).inserted else { return }
        saveSilenced()
    }
}
