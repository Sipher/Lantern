import Foundation
import HighballKit

/// An error whose text is already written for the player.
struct LanternError: Error, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
}

enum Messages {
    static let rosettaMissing = "Lantern needs Rosetta, Apple's free tool for running Intel programs. Open Terminal, run \"softwareupdate --install-rosetta\", then try again."
    static let finishSetup = "Lantern isn't set up yet. Finish setup first."
    static let steamInstallerChanged = "Steam's installer isn't the copy Lantern has checked, so Lantern did not run it. Valve may have released a new one. Update Lantern, then try again."
    static let signIn = "Sign in to Steam first. Then press Play again."
    static let filesMissing = "Lantern is missing some of its own files. Install Lantern again."
    static let anotherGame = "Another game is running. Quit it, then press Play again."

    static let newerDXMTUnusable = "DXMT 0.81 is missing or damaged, so this time the older DXMT is used, without Steam's Shift+Tab menu. Lantern downloads it again by itself."

    static let steamSilent = "Steam isn't answering. If its window is frozen, choose Restart Steam Window in the Steam menu."
    static let steamHidden = "Steam runs, but its window didn't open. Try again. If it still doesn't open, choose Restart Steam Window in the Steam menu."
    static let steamNotStarted = "Steam didn't start. Press Open Steam to try again; it carries on where it stopped."

    /// Test PIN, when Steam couldn't come to the front. `app` is for the player's eyes, never for a log.
    static func keptBehind(by app: String?) -> String {
        "\(app ?? "Another app") stayed in front of Steam, so nothing was typed. Your PIN is still saved. Leave \(app ?? "the other app, a full-screen game for example"), click Lantern, then test again."
    }

    /// Nil when nothing is being downloaded: then the restart is over before it matters.
    static func restarting(toPlay game: String, downloads: [String]) -> String? {
        guard !downloads.isEmpty else { return nil }
        return "Steam restarts now to run \(game) at full speed. The download of \(downloads.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) pauses and carries on by itself."
    }

    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// What went wrong and what to do next, in one or two short sentences. The raw error goes to the log.
    static func friendly(_ error: Error, during step: SetupStep? = nil) -> String {
        if let e = error as? LanternError { return e.message }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "The internet connection dropped. Check it, then try again. The download picks up where it stopped."
            default:
                return "The download server didn't answer. Wait a minute, then try again."
            }
        }
        let ns = error as NSError
        if (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC)) || (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError) {
            return "Your disk is full. Free up some space, then try again."
        }
        if case .checksumMismatch? = error as? HighballError {
            return "A downloaded file was damaged. Try again to download it fresh."
        }
        if case .engineDamaged? = error as? HighballError {
            return "Some Windows engine files are missing. An antivirus app may have removed them. Allow Lantern in it, then start setup again."
        }
        switch step {
        case .rosetta: return rosettaMissing
        case .engine: return "The Windows engine could not be installed. Check your internet connection and free space, then try again."
        case .windows: return "Windows could not be prepared. Try again. If it fails twice, open the logs folder for details."
        case .steam: return "Steam could not be installed. Check your internet connection, then try again."
        case nil: return "Something went wrong. Press Stop, then try again. The logs folder has the details."
        }
    }
}
