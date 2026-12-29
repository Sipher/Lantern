import LanternCore
import SwiftUI

/// Setup and the steps after it: the words on the left, the lantern on the right, and where the player is at the top.
struct LampScreen<Content: View>: View {
    let light: Double
    /// Nil hides the steps, for somebody who has games.
    let step: GuideStep?
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let lampWidth = proxy.size.width * 0.38
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if let step { GuideSteps(current: step) }
                    VStack(alignment: .leading, spacing: 0) { content }
                        .frame(maxHeight: .infinity)
                }
                .frame(maxWidth: 470, alignment: .leading)
                .padding(.leading, 64)
                .padding(.top, step == nil ? 0 : 92)   // below the buttons along the top, on every step
                .padding(.bottom, step == nil ? 0 : 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                LanternMark(light: light)
                    .frame(width: lampWidth * 1.62)
                    .padding(.vertical, 38)
                    .padding(.horizontal, lampWidth * -0.31)
                    .padding(.trailing, 40)
            }
            .background { LanternLight(light: light, center: UnitPoint(x: 1 - (lampWidth / 2 + 40) / proxy.size.width, y: 0.51)) }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: light)
    }
}

/// The same three steps on every screen before the first game.
struct GuideSteps: View {
    let current: GuideStep

    var body: some View {
        HStack(spacing: 8) {
            ForEach(GuideStep.allCases) { step in
                if step != .downloadSteam { Theme.hairline.frame(width: 10, height: 1) }
                HStack(spacing: 6) {
                    marker(step)
                    Text(step.title)
                        .font(.system(size: 12, weight: step == current ? .semibold : .regular))
                        .foregroundStyle(step == current ? Theme.text : Theme.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(step.rawValue) of \(GuideStep.allCases.count), \(step.title)")
                .accessibilityValue(isDone(step) ? "Done" : step == current ? "You are here" : "Later")
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func isDone(_ step: GuideStep) -> Bool { step.rawValue < current.rawValue }

    private func marker(_ step: GuideStep) -> some View {
        ZStack {
            if step == current { Circle().fill(Theme.ember) } else { Circle().strokeBorder(isDone(step) ? Theme.ember : Theme.secondary.opacity(0.55), lineWidth: 1.2) }
            if isDone(step) {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.ember)
            } else {
                Text(step.rawValue.formatted()).font(.system(size: 11, weight: .bold)).foregroundStyle(step == current ? Theme.onEmber : Theme.secondary)
            }
        }
        .frame(width: 19, height: 19)
    }
}

extension GuideStep {
    var title: String {
        switch self {
        case .downloadSteam: "Download Steam"
        case .signIn: "Sign in to Steam"
        case .firstGame: "Pick your first game"
        }
    }
}

extension LanternModel {
    /// The step whose page is on screen. Nil behind the search and on a game's page.
    var guideOnScreen: GuideStep? { selectedGame == nil && !isSearching ? snapshot.guideStep : nil }
    /// The sign-in page has its own big Steam button, and one is enough.
    var barHasSteam: Bool { guideOnScreen != .signIn }
}

/// The steps after setup. The sign-in is Steam's own: no field for a name or password belongs here, and no picture of Steam's window.
struct GuideView: View {
    let model: LanternModel
    @FocusState private var isFocused: Bool

    var body: some View {
        LampScreen(light: 1, step: model.snapshot.guideStep) {
            VStack(alignment: .leading, spacing: 0) {
                if model.snapshot.isSignedIn { firstGame } else { signIn }
            }
            // Takes the focus as the shelf does, so that the search field doesn't get it and open the search.
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .defaultFocus($isFocused, true)
        }
    }

    @ViewBuilder private var signIn: some View {
        let steam = model.steamButton
        title("Sign in to Steam")
        words("Steam is Valve's own app. It opens in its own window, and you sign in there. What you type goes to Steam, not to Lantern.")
        small("Lantern never asks for your Steam name or password.")
        HStack(spacing: 10) {
            if steam.kind == .opening {
                BusyLabel(text: steam.label, fraction: nil, isLive: false, isWaiting: true)
            } else {
                Button { model.openSteam() } label: {
                    HStack(spacing: 9) {
                        SteamMark().frame(width: 16, height: 16).accessibilityHidden(true)
                        Text(steam.label)
                    }
                }
                .buttonStyle(EmberButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!steam.isEnabled)
            }
            stop
        }
        .padding(.top, 28)
        small(steam.kind == .view
              ? "Steam is open. Once you have signed in, Lantern goes on to the next step by itself."
              : model.isSteamNew
              ? "Steam's first start can look frozen for 15 to 25 minutes. That's normal, so leave it open."
              : "Once you have signed in, Lantern goes on to the next step by itself.")
    }

    @ViewBuilder private var firstGame: some View {
        title("Pick your first game")
        words("No games here yet. Find one you own, or look in Steam's store. Steam downloads it, and then you start it from here.")
        HStack(spacing: 10) {
            Button("Find a Game") { model.isSearching = true }
                .buttonStyle(EmberButtonStyle())
                .keyboardShortcut(.defaultAction)
            Button(model.steamButton.label) { model.openSteam() }
                .buttonStyle(QuietButtonStyle())
                .disabled(!model.steamButton.isEnabled)
            stop
        }
        .padding(.top, 28)
    }

    @ViewBuilder private var stop: some View {
        if model.offersStop {
            Button("Stop") { model.requestStop() }
                .buttonStyle(QuietButtonStyle())
                .help("Stop Windows Steam and its games")
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(Theme.display(34))
            .foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
    private func words(_ text: String) -> some View {
        Text(text).font(.system(size: 17)).lineSpacing(5).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
    }
    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 14)).lineSpacing(3).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
    }
}
