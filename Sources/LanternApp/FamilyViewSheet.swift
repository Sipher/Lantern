import LanternCore
import SwiftUI

/// Saves the Family View PIN, and shows, changes or removes a saved one. The digits stay hidden until asked for.
struct FamilyViewSheet: View {
    static let length = 4
    let isSaved: Bool
    let reveal: () async -> (pin: String?, problem: String?)
    var test: () async -> PINTestResult = { .works }
    let save: (String?) async -> String?
    /// For renders and checks: starts out as if the player had pressed Show.
    var startsWith: String?

    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    /// The saved PIN, only while it is on screen.
    @State private var shown: String?
    @State private var isEditing = false
    @State private var showsTyped = false
    @State private var problem: String?
    @State private var isWorking = false
    @State private var isTesting = false
    @State private var works = false

    private var isTyping: Bool { !isSaved || isEditing }
    private var visible: String? { shown ?? startsWith }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(!isSaved ? "Add your Family View PIN" : isEditing ? "Change your Family View PIN" : "Family View PIN")
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
            Text("Lantern enters it when Steam starts locked, so your games open without asking. It's saved encrypted, on this Mac only.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 8)

            HStack(spacing: 14) {
                if isTyping {
                    PINField(digits: $typed, isHidden: !showsTyped) { store(typed) }
                    Button(showsTyped ? "Hide" : "Show") { showsTyped.toggle() }.disabled(typed.isEmpty)
                } else {
                    PINBoxes(digits: visible ?? String(repeating: "0", count: Self.length), isHidden: visible == nil, active: nil)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Saved PIN")
                        .accessibilityValue(visible.map { $0.map(String.init).joined(separator: " ") } ?? "Hidden")
                    Button(visible == nil ? "Show" : "Hide") { toggleShown() }.disabled(isWorking)
                    Button("Edit") { shown = nil; problem = nil; isEditing = true }.disabled(isWorking)
                }
            }
            .padding(.top, 20)

            if !isTyping {
                HStack(spacing: 10) {
                    Button("Test PIN") { runTest() }.disabled(isWorking)
                    if isTesting { ProgressView().controlSize(.small) }
                    Group {
                        if isTesting { Text("Testing. Don't touch the mouse or keyboard.") }
                        else if works { Label("It works. Steam is unlocked.", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.ember) }
                        else { Text("Restarts Steam locked, then unlocks it. Takes about a minute.") }
                    }
                    .font(.system(size: 12.5)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 18)
            }
            if let problem { Text(problem).font(.system(size: 12.5)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true).padding(.top, 10) }

            HStack(spacing: 10) {
                if isSaved, !isEditing { Button("Remove PIN", role: .destructive) { store(nil) }.disabled(isWorking) }
                Spacer()
                if isTyping {
                    Button("Cancel") { if isEditing { (isEditing, typed, showsTyped, problem) = (false, "", false, nil) } else { dismiss() } }.keyboardShortcut(.cancelAction)
                    Button("Save") { store(typed) }.keyboardShortcut(.defaultAction).disabled(typed.count != Self.length || isWorking)
                } else {
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(isTesting)
                }
            }
            .padding(.top, 24)
        }
        .padding(24)
        .frame(width: 400)
        .interactiveDismissDisabled(isTesting)
        .onDisappear { (typed, shown) = ("", nil) }
    }

    private func runTest() {
        (isWorking, isTesting, works, problem, shown) = (true, true, false, nil, nil)
        Task {
            switch await test() {
            case .works: works = true
            case .stayedLocked: problem = "Steam stayed locked. Press Show to check the PIN. It stays saved, but Play won't use it until a test works."
            case .couldNot(let why): problem = why
            }
            (isWorking, isTesting) = (false, false)
        }
    }

    private func toggleShown() {
        if shown != nil { shown = nil; return }
        isWorking = true
        Task { (shown, problem) = await reveal(); isWorking = false }
    }

    private func store(_ value: String?) {
        guard !isWorking, value == nil || value?.count == Self.length else { return }
        isWorking = true
        Task {
            problem = await save(value)
            isWorking = false
            typed = ""
            if problem == nil { dismiss() }
        }
    }
}

/// Four boxes. Typing goes to one unseen field on top of them, so paste, delete and VoiceOver work as usual.
struct PINField: View {
    @Binding var digits: String
    let isHidden: Bool
    let submit: () -> Void
    @FocusState private var isFocused: Bool

    /// Digits only, and never more than four.
    static func clean(_ text: String) -> String { String(text.filter { $0.isASCII && $0.isNumber }.prefix(FamilyViewSheet.length)) }

    var body: some View {
        PINBoxes(digits: digits, isHidden: isHidden, active: isFocused ? min(digits.count, FamilyViewSheet.length - 1) : nil)
            .accessibilityHidden(true)
            .overlay {
                SecureField(text: $digits, prompt: Text("")) { Text("Family View PIN, four digits") }
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .focused($isFocused)
                    .foregroundStyle(.clear).opacity(0.02)
                    .onSubmit(submit)
                    .onChange(of: digits) { _, now in if Self.clean(now) != now { digits = Self.clean(now) } }
            }
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
            .onAppear { isFocused = true }
    }
}

struct PINBoxes: View {
    let digits: String
    let isHidden: Bool
    /// The box the next digit goes to.
    let active: Int?

    var body: some View {
        let each = Array(digits)
        HStack(spacing: 10) {
            ForEach(0..<FamilyViewSheet.length, id: \.self) { place in
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Theme.ground.opacity(0.6))
                    RoundedRectangle(cornerRadius: 8).strokeBorder(active == place ? Theme.ember : Theme.text.opacity(0.28), lineWidth: active == place ? 2 : 1)
                    if place < each.count {
                        if isHidden { Circle().fill(Theme.text).frame(width: 10, height: 10) }
                        else { Text(String(each[place])).font(.system(size: 22, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text) }
                    }
                }
                .frame(width: 42, height: 50)
            }
        }
    }
}
