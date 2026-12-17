import Observation
import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// Using a recovery code: typed here, a new key tried with the face before anything is sent,
/// and the code called spent only once the host says which key it has.
@MainActor
@Observable
final class RecoveryFlow {
    enum Step: Equatable {
        case typing
        case working
        /// The answer was lost: the new key is kept until the host says which one it has.
        case unconfirmed(KeyID)
        /// The host has this iPhone's new key: the person is told to destroy the code.
        case recovered
    }

    private(set) var step = Step.typing
    private(set) var line: FaceIDLine?
    let control: HostControl
    @ObservationIgnored private var running: Task<Void, Never>?

    init(control: HostControl) {
        self.control = control
    }

    var hostName: String { control.hostName }

    /// "Continue with Face ID". The code goes nowhere but the request.
    func `continue`(with code: String) {
        control.recoveryShows = true
        line = nil
        step = .working
        running?.cancel()
        running = Task { await run(code) }
    }

    /// Asks the host which key it has, after a lost answer.
    func askNow() async {
        guard case .unconfirmed(let key) = step else { return }
        await control.refresh()
        if control.answer?.status.keyID == key {
            _ = control.takeRecovered()
            step = .recovered
        } else if let inForce = control.answer?.status.keyID, inForce != key {
            // The key before it is in force: the code was not spent.
            step = .typing
        }
    }

    /// The sheet goes: a key not sent yet is deleted, and nothing is sent.
    func end() {
        running?.cancel()
        running = nil
        control.recoveryShows = false
    }

    /// While the answer is unheard, a status asked for anywhere that names the key ends it here.
    /// Reads what a status already named, then watches for the next. Holds the flow weakly.
    private func watchRecovered(_ key: KeyID) {
        guard step == .unconfirmed(key) else { return }
        if control.recovered == key {
            _ = control.takeRecovered()
            step = .recovered
            return
        }
        let control = control
        withObservationTracking {
            _ = control.recovered
        } onChange: { [weak self] in
            Task { @MainActor in self?.watchRecovered(key) }
        }
    }

    private func run(_ code: String) async {
        do {
            let outcome = try await control.service.recover(typed: code)
            control.recovery(ended: outcome)
            // A sheet that went is told nothing: the host's own screen tells the person.
            guard !Task.isCancelled else { return }
            switch outcome {
            case .recovered:
                _ = control.takeRecovered()
                step = .recovered
            case .unconfirmed(let key):
                step = .unconfirmed(key)
                watchRecovered(key)
            case .refused(let words):
                line = Self.refusal(words)
                step = .typing
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            line = Self.failure(error)
            step = .typing
        }
    }

    static func refusal(_ words: String) -> FaceIDLine {
        switch words {
        case "That recovery code doesn't work":
            FaceIDLine(
                title: words,
                text: "Check what you typed. If it was used, or the key was forgotten, set Face ID up again on the Mac.", action: .scan,
                icon: .warning)
        case "Use a new key for Face ID for Control":
            FaceIDLine(title: "It didn't work", text: "\(words). This didn't use the code.", action: .makeNewKey)
        default:
            FaceIDLine(
                title: "It didn't work", text: "It could not be saved. The code is unspent, and the key before it is as it was.",
                action: .tryAgain, icon: .warning)
        }
    }

    static func failure(_ error: any Error) -> FaceIDLine {
        switch error {
        case ControlError.wrongRecoveryCode:
            refusal("That recovery code doesn't work")
        case ControlError.notARecoveryCode:
            FaceIDLine(title: "Check the code", text: "A recovery code has 26 letters and numbers, and none is a U.", icon: .warning)
        case ControlKeyError.faceIDUnavailable:
            FaceIDLine(title: "Not sent", text: "Wiffletree may not use Face ID. Turn it on in iOS Settings.", action: .settings)
        case is ControlKeyError:
            FaceIDLine(title: "Not sent", text: "Your face wasn't recognised. The code was not sent.", action: .tryFaceID)
        default:
            FaceIDLine(title: "Not sent", text: error.localizedDescription, action: .tryAgain, icon: .offline)
        }
    }
}

struct RecoveryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var flow: RecoveryFlow
    @State private var isScanning = false

    init(control: HostControl) {
        _flow = State(initialValue: RecoveryFlow(control: control))
    }

    var body: some View {
        NavigationStack {
            RecoveryContent(flow: flow, scan: { isScanning = true }, close: close)
        }
        // Once the request may be out, the sheet stays until it is answered or its 30 seconds run out.
        .interactiveDismissDisabled(flow.step == .recovered || flow.step == .working)
        // The code is on the screen while it is typed.
        .privacyCover("Recovery code")
        .onDisappear { flow.end() }
        .sheet(isPresented: $isScanning) { FaceIDSetupView(control: flow.control) }
    }

    private func close() {
        flow.end()
        dismiss()
    }
}

/// Each step, apart from the sheet, so that each can be drawn by itself.
struct RecoveryContent: View {
    let flow: RecoveryFlow
    let scan: () -> Void
    let close: () -> Void
    @State var code = ""

    private var host: String { flow.hostName }

    var body: some View {
        switch flow.step {
        case .typing, .working: typing
        case .unconfirmed: unconfirmed
        case .recovered: RecoveredView(hostName: host, destroyed: close)
        }
    }

    private var typing: some View {
        VStack(spacing: 0) {
            TidalList {
                Section {
                    TextField("", text: $code, axis: .vertical)
                        .font(.title3.monospaced())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .textContentType(nil)
                        .privacySensitive()
                        .accessibilityLabel("Recovery code")
                        .disabled(flow.step == .working)
                    if let line = flow.line {
                        FaceIDLineView(line: line) { action in
                            switch action {
                            case .scan: scan()
                            case .settings: if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                            default: flow.continue(with: code)
                            }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    Text(verbatim: "Code from \(host)")
                } footer: {
                    Text("Capitals, spaces and hyphens don't matter. It works once. Keep it until this iPhone says that it worked.")
                }
                Section("What it does") {
                    FaceIDRow(title: "Replaces this iPhone's key on \(host)")
                    FaceIDRow(
                        title: "Leaves a note in the Inbox",
                        detail: "It can be dismissed only on \(host). Whoever has Control could still have an agent erase it.")
                    FaceIDRow(title: "Doesn't restore Terminal")
                }
            }
            Button("Continue with Face ID", systemImage: "faceid") { flow.continue(with: code) }
                .buttonStyle(.tidal(.filled))
                .disabled(flow.step == .working || code.isEmpty)
                .padding(16)
        }
        .background(Tidal.base)
        .navigationTitle("Recovery code")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // While the face is asked and the request may be out, there is no Cancel.
            if flow.step != .working {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: close)
                }
            }
        }
    }

    private var unconfirmed: some View {
        VStack(spacing: 0) {
            TidalList {
                Section {
                    HStack {
                        FaceIDRow(
                            title: "It may have worked",
                            detail: "\(host)'s answer didn't come. This iPhone keeps its new key and asks which one \(host) has.", isBold: true)
                        Spacer()
                        ProgressView()
                    }
                } header: {
                    Text(verbatim: "Asking \(host)")
                } footer: {
                    Text("Keep your code until this iPhone says that it worked.")
                }
            }
            VStack(spacing: 8) {
                Button("Ask now") { Task { await flow.askNow() } }
                    .buttonStyle(.tidal(.filled))
                Button("Later", action: close)
                    .buttonStyle(.tidal(.plain))
            }
            .padding(16)
        }
        .background(Tidal.base)
        .navigationTitle("Recovery code")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 10f: the host has the new key. It stays until the person says they destroyed the code.
struct RecoveredView: View {
    let hostName: String
    let destroyed: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(Tidal.green)
                        .frame(width: 72, height: 72)
                        .background(Tidal.green.opacity(0.12), in: .rect(cornerRadius: 18))
                        .accessibilityHidden(true)
                    Text("Your recovery code worked").font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Text(verbatim: "\(hostName) has this iPhone's new key.").foregroundStyle(Tidal.subtle)
                    VStack(alignment: .leading, spacing: 14) {
                        point(
                            "trash", "Destroy this code",
                            "The one you typed. If an older copy of the Mac's data came back, it would work again for whoever has it and this iPhone's pairing key.")
                        point(
                            "lock", "This iPhone has no recovery code now",
                            "Make one on \(hostName), in Settings › Remote access, when you can. Screen Sharing works.")
                    }
                    .padding(.top, 10)
                }
                .multilineTextAlignment(.center)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button("I destroyed it", action: destroyed)
                .buttonStyle(.tidal(.filled))
                .padding(.top, 12)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
        .foregroundStyle(Tidal.text)
        .background(Tidal.base)
        .navigationTitle("Recovery code")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func point(_ systemImage: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage).font(.title2).foregroundStyle(Tidal.accent).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).fontWeight(.semibold)
                Text(verbatim: detail).foregroundStyle(Tidal.subtle)
            }
            .font(.subheadline)
            .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// 10 and 10a: a tap needed the key, and iOS no longer gives it.
struct LostKeySheet: View {
    let control: HostControl
    @Environment(\.dismiss) private var dismiss
    @State private var isRecovering = false
    @State private var isScanning = false

    private var host: String { control.hostName }
    private var hasCode: Bool { control.answer?.status.codeMade ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("This iPhone's key no longer works").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Text(verbatim: "\(FaceIDWords.keyLost) You can still read \(host). Your message is kept.")
                .font(.subheadline)
                .foregroundStyle(Tidal.subtle)
            VStack(spacing: 0) {
                if hasCode {
                    choice("Use your recovery code", "From anywhere. It works once.") { isRecovering = true }
                    Divider()
                }
                choice("Scan a new code from \(host)", "Shown in its Remote access. Screen Sharing works, on another screen.") { isScanning = true }
            }
            .background(Tidal.surface, in: .rect(cornerRadius: 12))
            if !hasCode {
                Text(verbatim: "This iPhone has no recovery code. After setting it up again, make one on \(host).")
                    .font(.subheadline)
                    .foregroundStyle(Tidal.subtle)
            }
            Button("Keep reading") { dismiss() }
                .buttonStyle(.tidal(.plain))
                .frame(maxWidth: .infinity)
        }
        .padding(20)
        .foregroundStyle(Tidal.text)
        .background(Tidal.base)
        .presentationDetents([.medium, .large])
        .task { await control.refresh() }
        .sheet(isPresented: $isRecovering) { RecoveryView(control: control) }
        .sheet(isPresented: $isScanning) { FaceIDSetupView(control: control) }
    }

    private func choice(_ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                FaceIDRow(title: title, detail: detail)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Tidal.subtle).accessibilityHidden(true)
            }
            .padding(12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
