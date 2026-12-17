import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// The Face ID section of a host's Settings (screen 1, and the row that leads to the Face ID screen).
struct FaceIDSection: View {
    let control: HostControl
    /// Terminal's state, "On" or "Off", where this host has terminals.
    var terminal: String?
    @State private var isSettingUp = false

    var body: some View {
        let page = control.page
        Group {
            if case .notSetUp(required: false, let canSetUp) = page {
                Section {
                    FaceIDRow(
                        title: "Not set up", detail: "\(control.hostName) doesn't require it", systemImage: "faceid", isTiled: true)
                    if canSetUp {
                        Button("Set up Face ID…") { isSettingUp = true }
                    }
                } header: {
                    Text("Face ID")
                } footer: {
                    Text(verbatim: "Once required on \(control.hostName), sending, answering and approving from this iPhone need a Face ID check. One check covers 5 minutes. Someone with this iPhone can still read.")
                }
            } else {
                Section("Face ID") {
                    NavigationLink {
                        FaceIDScreen(control: control, terminal: terminal)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Face ID")
                            Text(verbatim: page.summary(host: control.hostName)).font(.subheadline).foregroundStyle(Tidal.subtle)
                            if case .setUp(_, hasCode: false, _) = page {
                                Text("No recovery code").font(.subheadline).foregroundStyle(Tidal.yellow)
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $isSettingUp) { FaceIDSetupView(control: control) }
    }
}

/// One host's Face ID for Control (13 to 13f), with Forget (F1, F2).
struct FaceIDScreen: View {
    let control: HostControl
    var terminal: String?
    @State private var isSettingUp = false
    @State private var isRecovering = false
    @State private var isAskingToForget = false

    var body: some View {
        TidalList {
            SwitchWarningsView(control: control)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            FaceIDPageSections(
                control: control, page: control.page, terminal: terminal,
                setUp: { isSettingUp = true }, recover: { isRecovering = true }, forget: { isAskingToForget = true })
        }
        .navigationTitle("Face ID")
        .navigationBarTitleDisplayMode(.inline)
        .task { await control.refresh() }
        .sheet(isPresented: $isSettingUp) { FaceIDSetupView(control: control) }
        .sheet(isPresented: $isRecovering) { RecoveryView(control: control) }
        .confirmationDialog(
            "Forget this key on \(control.hostName)?", isPresented: $isAskingToForget, titleVisibility: .visible
        ) {
            Button("Forget key with Face ID", role: .destructive) { Task { await control.forget() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The recovery code goes with the key. Screen Sharing is then the only way back.")
        }
    }
}

/// The sections of one page, apart from their screen so that each can be drawn by itself.
struct FaceIDPageSections: View {
    let control: HostControl
    let page: FaceIDPage
    var terminal: String?
    var now = ContinuousClock.now
    let setUp: () -> Void
    let recover: () -> Void
    let forget: () -> Void

    private var host: String { control.hostName }

    var body: some View {
        switch page {
        case .noAnswer:
            Section("Control") {
                FaceIDRow(title: "\(host) didn't answer about Face ID", detail: "So this iPhone can't say what is so there.")
                Button("Ask again") { Task { await control.refresh() } }
                    .disabled(control.isAsking)
            }
        case .notSetUp(let required, let canSetUp):
            Section {
                if required {
                    FaceIDRow(
                        title: "This iPhone only reads", detail: "\(host) requires Face ID, and this iPhone has no key there",
                        systemImage: "eye", tint: Tidal.subtle)
                } else {
                    FaceIDRow(title: "Not set up", detail: "\(host) doesn't require it", systemImage: "faceid", isTiled: true)
                }
                if canSetUp {
                    Button("Set up Face ID…", action: setUp)
                } else if !control.hasFaceID {
                    Text("This iPhone has no Face ID. Reply from another device.").foregroundStyle(Tidal.subtle)
                }
            } header: {
                Text("Control")
            } footer: {
                Text(verbatim: "You allow it on \(host), in Settings › Remote access. Screen Sharing works.")
            }
        case .keyLost(let hasCode):
            Section("Control") {
                FaceIDRow(
                    title: "This iPhone's key no longer works", detail: FaceIDWords.keyLost, isBold: true,
                    systemImage: "exclamationmark.triangle", tint: Tidal.yellow)
                if hasCode {
                    Button("Use your recovery code…", action: recover)
                } else {
                    Text("This iPhone has no recovery code").foregroundStyle(Tidal.subtle)
                }
                Button("Scan a new code from \(host)…", action: setUp)
            }
        case .exempt(let key, let hasCode):
            Section("Control") {
                FaceIDRow(title: "Not required for this iPhone", detail: "Set on \(host). Change it there, in Remote access.")
                if let key {
                    LabeledContent("Key") {
                        Text(verbatim: FaceIDWords.shortKey(key)).monospaced()
                    }
                }
            }
            if key != nil {
                recoverySection(required: false, hasCode: hasCode)
                forgetSection(required: false, hasCode: hasCode)
            }
        case .setUp(let required, let hasCode, let key):
            controlSection(required: required, key: key)
            if required, let terminal {
                Section("Terminal") {
                    LabeledContent {
                        Text(verbatim: terminal)
                    } label: {
                        FaceIDRow(title: "Terminal", detail: "Has its own key, and asks when it opens")
                    }
                }
            }
            recoverySection(required: required, hasCode: hasCode)
            forgetSection(required: required, hasCode: hasCode)
        }
    }

    @ViewBuilder private func controlSection(required: Bool, key: KeyID) -> some View {
        Section {
            if required {
                LabeledContent {
                    Label("On", systemImage: "checkmark").foregroundStyle(Tidal.green)
                } label: {
                    FaceIDRow(title: "Face ID is required", detail: "Required by \(host)")
                }
                LabeledContent("Asks again", value: asksAgain)
            } else {
                FaceIDRow(title: "Set up", detail: "\(host) doesn't require it, so messages, answers and approvals don't ask for your face")
            }
            LabeledContent("Key") {
                Text(verbatim: FaceIDWords.shortKey(key)).monospaced()
            }
        } header: {
            Text("Control")
        } footer: {
            if required {
                Text(verbatim: "Face ID protects sending, answering and approving from this iPhone, by what \(host) says. Reading doesn't ask. Someone holding this unlocked iPhone can act until the 5 minutes end, and can read at any time. A program on \(host) isn't stopped by this.")
            } else {
                Text(verbatim: "To require it, open Remote access on \(host). Screen Sharing works.")
            }
        }
    }

    private var asksAgain: String {
        guard let answer = control.answer else { return "at the next change" }
        return FaceIDWords.asksAgain(endsIn: answer.status.endsIn, askedAt: answer.askedAt, now: now)
    }

    @ViewBuilder private func recoverySection(required: Bool, hasCode: Bool) -> some View {
        if hasCode {
            Section("If Face ID changes") {
                FaceIDRow(title: "Recovery code", detail: required ? "Made on \(host). Without it you need Screen Sharing." : "Made on \(host).")
            }
        } else {
            Section {
                FaceIDRow(
                    title: "This iPhone has no recovery code",
                    detail: "If Face ID is reset or a face is added, \(required ? "only Screen Sharing brings Control back." : "set it up again on \(host). Screen Sharing works.")",
                    isBold: true, systemImage: "exclamationmark.triangle", tint: Tidal.yellow)
                FaceIDRow(
                    title: "Make one on the Mac",
                    detail: "\(host) › Settings › Remote access › this iPhone's row › Make a recovery code. Screen Sharing works.")
            } header: {
                Text("If Face ID changes")
            } footer: {
                Text("It is shown once, there, and not here.")
            }
        }
    }

    private func forgetSection(required: Bool, hasCode: Bool) -> some View {
        Section {
            Button("Forget this key", role: .destructive, action: forget)
                .disabled(control.isForgetting)
            if let line = control.forgetLine {
                FaceIDLineView(line: line) { action in
                    switch action.forgetStep {
                    case .askAgain: Task { await control.refresh() }
                    case .settings: if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    case .setUp: setUp()
                    case .forgetAgain: forget()
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        } footer: {
            Text(forgetFooter(required: required, hasCode: hasCode))
        }
    }

    private func forgetFooter(required: Bool, hasCode: Bool) -> String {
        let needs = required ? "Needs Face ID." : "Needs Face ID, also while it isn't required."
        return hasCode ? "\(needs) Its recovery code goes with it." : needs
    }
}

/// A row's title, the line under it, and an optional symbol before them.
struct FaceIDRow: View {
    let title: String
    var detail: String?
    var isBold = false
    var systemImage: String?
    var tint: Color = Tidal.accent
    var isTiled = false

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(isTiled ? tint.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).fontWeight(isBold ? .semibold : .regular)
                if let detail {
                    Text(verbatim: detail).font(.subheadline).foregroundStyle(Tidal.subtle)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension FaceIDLine.Action {
    /// What a button of a forgetting's line does: only a retry asks to forget again.
    enum ForgetStep: Equatable { case askAgain, settings, setUp, forgetAgain }

    var forgetStep: ForgetStep {
        switch self {
        case .askNow: .askAgain
        case .settings: .settings
        case .setUp: .setUp
        default: .forgetAgain
        }
    }
}
