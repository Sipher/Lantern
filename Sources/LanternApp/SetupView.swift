import LanternCore
import SwiftUI

struct SetupState: Equatable {
    var steps: [SetupStep: StepState]
    /// True from the moment the user presses the button, before the first step reports.
    var isWorking: Bool
    var isCancelling = false
    var freeDiskBytes: Int64?
    var problem: String?

    func state(_ step: SetupStep) -> StepState { steps[step] ?? .waiting }
    var doneCount: Int { SetupStep.allCases.filter { state($0) == .done }.count }
    var failure: String? {
        for step in SetupStep.allCases { if case .failed(let message) = state(step) { return message } }
        return nil
    }
    var isRunning: Bool {
        isWorking || SetupStep.allCases.contains { if case .running = state($0) { true } else { false } }
    }
    var showsSteps: Bool { isRunning || failure != nil }
    var light: Double { 0.66 + 0.34 * Double(doneCount) / Double(SetupStep.allCases.count) }
}

struct SetupView: View {
    let model: LanternModel
    private var state: SetupState {
        SetupState(steps: model.snapshot.steps, isWorking: model.isSettingUp, isCancelling: model.isCancellingSetUp,
                   freeDiskBytes: model.snapshot.freeDiskBytes, problem: model.snapshot.problem)
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let lampWidth = proxy.size.width * 0.38
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if state.showsSteps { progress } else { welcome }
                }
                .frame(maxWidth: 470, alignment: .leading)
                .padding(.leading, 64)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                LanternMark(light: state.light)
                    .frame(width: lampWidth * 1.62)
                    .padding(.vertical, 38)
                    .padding(.horizontal, lampWidth * -0.31)
                    .padding(.trailing, 40)
            }
            .background { LanternLight(light: state.light, center: UnitPoint(x: 1 - (lampWidth / 2 + 40) / proxy.size.width, y: 0.51)) }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: state.light)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Lantern")
                .font(Theme.display(58))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text("Runs Windows Steam and its games on this Mac. Setup downloads what it needs, then you open Steam and sign in. Allow about half an hour, most of it for Steam's first start.")
                .font(.system(size: 17))
                .lineSpacing(5)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)
            Button("Set up") { model.setUp() }
                .buttonStyle(EmberButtonStyle())
                .keyboardShortcut(.defaultAction)
                .padding(.top, 34)
            if let free = state.freeDiskBytes {
                Text(free < 80_000_000_000
                     ? "\(free.formatted(.byteCount(style: .file))) free on this Mac. Large games may not fit."
                     : "\(free.formatted(.byteCount(style: .file))) free on this Mac")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
                    .padding(.top, 16)
            }
            if let problem = state.problem {
                ProblemView(message: problem) { model.dismissProblem() }.padding(.top, 24)
            }
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(state.failure == nil ? "Setting up" : "Setup stopped")
                .font(Theme.display(34))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text(state.failure == nil ? "You can keep using your Mac while this runs." : "Finished steps are kept, so trying again picks up from here.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.secondary)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 22) {
                ForEach(SetupStep.allCases) { StepRow(step: $0, state: state.state($0)) }
            }
            .padding(.top, 34)
            Group {
                if state.failure != nil && !state.isRunning {
                    Button("Try again") { model.setUp() }
                        .buttonStyle(EmberButtonStyle())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(state.isCancelling ? "Cancelling" : "Cancel") { model.cancelSetUp() }
                        .buttonStyle(QuietButtonStyle())
                        .keyboardShortcut(.cancelAction)
                        .disabled(state.isCancelling)
                }
            }
            .padding(.top, 36)
        }
    }
}

private struct StepRow: View {
    let step: SetupStep
    let state: StepState

    private var title: String {
        switch step {
        case .rosetta: "Rosetta"
        case .engine: "Compatibility engine"
        case .windows: "Windows environment"
        case .steam: "Steam"
        }
    }

    private var purpose: String {
        switch step {
        case .rosetta: "Apple's translator for Intel software"
        case .engine: "Wine, and the graphics layers games draw through"
        case .windows: "A private folder that stands in for a PC"
        case .steam: "Valve's Windows app, where you sign in"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            marker.frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(state == .waiting ? Theme.secondary : Theme.text)
                detail
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(spoken)
    }

    @ViewBuilder private var marker: some View {
        switch state {
        case .waiting:
            Circle().strokeBorder(Theme.secondary.opacity(0.55), lineWidth: 1.5).padding(3)
        case .running:
            Circle().fill(Theme.ember).padding(5).background(Circle().fill(Theme.ember.opacity(0.28)))
        case .done:
            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.ember)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14)).foregroundStyle(Theme.warning)
        }
    }

    @ViewBuilder private var detail: some View {
        switch state {
        case .waiting:
            line(purpose)
        case .done:
            EmptyView()
        case .running(let fraction, let text):
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    line(text.isEmpty ? purpose : text)
                    if fraction == nil { ProgressView().controlSize(.mini) }
                }
                if let fraction { ProgressTrack(fraction: fraction).frame(maxWidth: 360) }
                if step == .steam {
                    line("When you open Steam next, its first start can look frozen for 15 to 25 minutes. That's normal.", Theme.text)
                }
            }
        case .failed(let message):
            line(message, Theme.text).textSelection(.enabled)
        }
    }

    private func line(_ text: String, _ color: Color = Theme.secondary) -> some View {
        Text(text)
            .font(.system(size: 13.5))
            .lineSpacing(3)
            .monospacedDigit()
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var spoken: String {
        switch state {
        case .waiting: "Waiting. \(purpose)"
        case .done: "Done"
        case .failed(let message): "Failed. \(message)"
        case .running(let fraction, let text):
            [fraction.map { "\(Int($0 * 100)) percent" }, text,
             step == .steam ? "When you open Steam next, its first start can look frozen for 15 to 25 minutes." : nil]
                .compactMap { $0 }.joined(separator: ". ")
        }
    }
}
