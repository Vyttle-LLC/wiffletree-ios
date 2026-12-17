import Observation
import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// Setting Face ID for Control up: what it means, the host's code read by the camera, and what
/// the host then has, said only as `ControlSetup.vouch` allows.
@MainActor
@Observable
final class FaceIDSetupFlow {
    enum Step: Equatable {
        case explainer, scanning
        /// Making the key, trying it with Face ID, and asking the host.
        case working
        /// The host answered `waiting` or `already_used`, or its reply was lost: what it has is asked every 2 seconds.
        case waiting
        /// The host has the new key in force.
        case allowed(required: Bool, key: KeyID)
        case failed(FaceIDLine)
    }

    static let askEvery = Duration.seconds(2)

    private(set) var step = Step.explainer
    /// What the phone may say of the request, as of the last tick.
    private(set) var vouch = ControlSetup.Vouch.unknown
    private(set) var setup: ControlSetup?
    /// The request's reply was lost: it may wait at the host, or never have arrived.
    private(set) var replyWasLost = false
    let control: HostControl
    /// The code just read, for a retry of the face with it; gone with the sheet.
    @ObservationIgnored private var scanned: String?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var isAsking = false
    @ObservationIgnored private let clock: @Sendable () -> ContinuousClock.Instant

    init(control: HostControl, clock: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.control = control
        self.clock = clock
    }

    var hostName: String { control.hostName }

    /// Once the host has the key in force, Done is the way out.
    var offersCancel: Bool {
        if case .allowed = step { false } else { true }
    }

    func scan() {
        scanned = nil
        step = .scanning
    }

    /// The camera read a code. Nothing is kept of it beyond this sheet.
    func scanned(_ text: String) {
        guard step == .scanning else { return }
        start(with: text)
    }

    /// The face again with the same code, or a new key for it.
    func retry() {
        guard let scanned else { return scan() }
        start(with: scanned)
    }

    /// The sheet goes: a key not sent yet is deleted, and nothing is sent.
    func end() {
        running?.cancel()
        running = nil
    }

    private func start(with text: String) {
        scanned = text
        replyWasLost = false
        step = .working
        running?.cancel()
        running = Task { await run(text) }
    }

    private func run(_ text: String) async {
        let keysBefore = control.keysHere()
        let sent = clock()
        do {
            let setup = try await control.service.setUp(scanned: text)
            self.setup = setup
            step = .waiting
            await watch()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            // The Kit keeps the key of a lost reply, since the host may allow it yet: watch for that.
            if mayHaveArrived(error), let key = control.keysHere().first(where: { !keysBefore.contains($0) }) {
                setup = ControlSetup(keyID: key, codeWasUsed: false, sentAt: sent)
                replyWasLost = true
                step = .waiting
                await watch()
                return
            }
            step = .failed(Self.failure(error, scanned: text, host: hostName))
        }
    }

    /// After a lost reply, until a status says that the host has the key: no button while the host
    /// doesn't answer, and Scan once it does.
    var lostLine: FaceIDLine? {
        replyWasLost ? Self.lostLine(vouch) : nil
    }

    static func lostLine(_ vouch: ControlSetup.Vouch) -> FaceIDLine? {
        switch vouch {
        case .unknown: return FaceIDLine(title: "Not set up", text: "The connection closed", icon: .offline)
        case .ended: return FaceIDLine(title: "Not set up", text: "The connection closed", action: .scan, icon: .offline)
        case .hasOurKey, .decline, .allowed: return nil
        }
    }

    /// Asks every 2 seconds while the request waits, and says only what the latest answer vouches
    /// for. A drop of the connection vouches for nothing at once.
    private func watch() async {
        var lastAsked: ContinuousClock.Instant?
        var drops = control.drops
        while !Task.isCancelled, step == .waiting {
            if control.drops != drops {
                drops = control.drops
                setup?.failed(at: clock())
            }
            if !isAsking, lastAsked.map({ clock() - $0 >= Self.askEvery }) ?? true {
                lastAsked = clock()
                isAsking = true
                Task {
                    await ask()
                    isAsking = false
                }
            }
            guard let setup else { return }
            vouch = setup.vouch(at: clock())
            if vouch == .allowed, let answer = control.answer, let key = answer.status.keyID {
                step = .allowed(required: answer.status.required, key: key)
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private func ask() async {
        let asked = clock()
        await control.refresh()
        if let answer = control.answer, answer.askedAt >= asked {
            setup?.told(answer)
        } else {
            setup?.failed(at: clock())
        }
    }

    /// Why setting up stopped, in the screens' words.
    static func failure(_ error: any Error, scanned: String, host: String) -> FaceIDLine {
        let title = "Not set up"
        switch error {
        case ControlError.setupCodeForAnotherHost, ControlError.setupCodeForAnotherDevice:
            return FaceIDLine(
                title: title, text: "This code isn't for this iPhone on \(host). Choose Set up Face ID on this iPhone's row there.",
                action: .scan, icon: .qr)
        case ControlError.notASetupCode where scanned.contains("\"terminal_secret\""):
            return FaceIDLine(
                title: title, text: "This is Terminal's code. Choose Set up Face ID on this iPhone's row on \(host).", action: .scan, icon: .qr)
        case ControlError.keyChangeRunning:
            return FaceIDLine(title: title, text: error.localizedDescription, icon: .warning)
        case ControlKeyError.faceIDUnavailable:
            return FaceIDLine(title: title, text: "Wiffletree may not use Face ID. Turn it on in iOS Settings.", action: .settings)
        case is ControlKeyError:
            return FaceIDLine(title: title, text: "Your face wasn't recognised, so \(host) was told nothing.", action: .tryFaceID)
        case let error as ConnectionError:
            if let words = error.refusal {
                if words == "Use a new key for Face ID for Control" { return FaceIDLine(title: title, text: words, action: .makeNewKey) }
                if words.hasPrefix("Taking access from this device was not saved") { return FaceIDLine(title: title, text: words, icon: .warning) }
                return FaceIDLine(title: title, text: words, action: .scan, icon: .qr)
            }
            return FaceIDLine(title: title, text: "The connection closed", action: .scan, icon: .offline)
        default:
            return FaceIDLine(title: title, text: error.localizedDescription, action: .scan, icon: .qr)
        }
    }
}

struct FaceIDSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var flow: FaceIDSetupFlow

    init(control: HostControl) {
        self.init(flow: FaceIDSetupFlow(control: control))
    }

    init(flow: FaceIDSetupFlow) {
        _flow = State(initialValue: flow)
    }

    var body: some View {
        NavigationStack {
            FaceIDSetupContent(flow: flow, done: close)
                .toolbar {
                    if flow.offersCancel {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel", action: close)
                        }
                    }
                }
        }
        // The host's code may be in the picture.
        .privacyCover("Face ID for \(flow.hostName)")
        .onDisappear { flow.end() }
    }

    private func close() {
        flow.end()
        dismiss()
    }
}

/// Each step, apart from the sheet, so that each can be drawn by itself.
struct FaceIDSetupContent: View {
    let flow: FaceIDSetupFlow
    let done: () -> Void

    private var host: String { flow.hostName }

    var body: some View {
        switch flow.step {
        case .explainer:
            FaceIDExplainer(hostName: host) { flow.scan() }
        case .scanning:
            FaceIDScanView(flow: flow)
        case .working:
            ProgressView("Asking \(host)…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Tidal.base)
        case .waiting:
            if let line = flow.lostLine {
                failed(line)
            } else {
                TidalList { scannedSection }
                    .navigationTitle("Face ID")
                    .navigationBarTitleDisplayMode(.inline)
            }
        case .allowed(let required, let key):
            allowed(required: required, key: key)
        case .failed(let line):
            failed(line)
        }
    }

    private func failed(_ line: FaceIDLine) -> some View {
        TidalList {
            Section {
                FaceIDLineView(line: line, act: act)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Face ID")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func act(_ action: FaceIDLine.Action) {
        switch action {
        case .tryFaceID, .makeNewKey, .tryAgain: flow.retry()
        case .settings: if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        default: flow.scan()
        }
    }

    private var scannedSection: some View {
        Section {
            if let line = waitingLine {
                FaceIDLineView(line: line, act: act)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } else {
                HStack {
                    FaceIDRow(title: "\(host) has this iPhone's key", detail: "Wait until \(host) asks, then click Allow there", isBold: true)
                    Spacer()
                    Image(systemName: "clock").font(.title2).foregroundStyle(Tidal.yellow).accessibilityHidden(true)
                }
            }
        } header: {
            Text("Scanned just now")
        } footer: {
            Text(verbatim: "If this line changes, click Decline on \(host). Nothing is set up until you click Allow there.")
        }
    }

    /// What takes the place of "has this iPhone's key", at once.
    private var waitingLine: FaceIDLine? {
        switch flow.vouch {
        case .hasOurKey, .allowed: return nil
        case .decline where flow.setup?.codeWasUsed == true:
            return FaceIDLine(
                title: "This code was already used",
                text: "Click Decline on \(host). Something else may have this iPhone's pairing key: remove this iPhone there, pair it again, and treat \(host) as possibly compromised.",
                icon: .warning)
        case .decline:
            return FaceIDLine(
                title: "Decline on \(host)", text: "What waits there isn't this iPhone's key. Then show a new code and scan it.", action: .scan,
                icon: .warning)
        case .ended:
            return FaceIDLine(title: "The request ended", text: "Show a new code on \(host) and scan it.", action: .scan, icon: .warning)
        case .unknown:
            return FaceIDLine(
                title: "Can't tell what waits on \(host)",
                text: "Asking again. Don't click Allow until this iPhone says that it has its key.", icon: .clock)
        }
    }

    private func allowed(required: Bool, key: KeyID) -> some View {
        VStack(spacing: 0) {
            TidalList {
                Section("Set up") {
                    HStack {
                        FaceIDRow(title: "Face ID is set up for this iPhone", detail: "Key \(FaceIDWords.shortKey(key))", isBold: true)
                        Spacer()
                        Image(systemName: "checkmark").font(.title2).foregroundStyle(Tidal.green).accessibilityHidden(true)
                    }
                }
                Section {
                    FaceIDRow(
                        title: "This iPhone has no recovery code",
                        detail: "Make one in \(host)'s Settings › Remote access, on this iPhone's row. It's shown once, there.")
                } header: {
                    Text("Next")
                } footer: {
                    Text(verbatim: required
                        ? "Face ID works without it. If Face ID is reset or a face is added, only Screen Sharing brings Control back."
                        : "\(host) can't turn this on before a device has one.")
                }
            }
            Button("Done", action: done)
                .buttonStyle(.tidal(.filled))
                .padding(16)
        }
        .background(Tidal.base)
        .navigationTitle("Face ID")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Screen 2: what Face ID for Control means, before the camera.
struct FaceIDExplainer: View {
    let hostName: String
    let onScan: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    Image(systemName: "faceid")
                        .font(.system(size: 44))
                        .foregroundStyle(Tidal.accent)
                        .frame(width: 72, height: 72)
                        .background(Tidal.accent.opacity(0.12), in: .rect(cornerRadius: 18))
                        .accessibilityHidden(true)
                    Text(verbatim: "Face ID for \(hostName)")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: "Once \(hostName) requires it, this iPhone needs Face ID to message agents, answer or approve.")
                        .foregroundStyle(Tidal.subtle)
                    VStack(alignment: .leading, spacing: 14) {
                        point(
                            "clock", "One look covers 5 minutes",
                            "Also when the connection drops and returns. It asks again sooner if the app or Wiffletree on \(hostName) restarts. Reading never asks.")
                        point(
                            "desktopcomputer", "Allowed once on the Mac",
                            "In \(hostName)'s Settings › Remote access, choose Set up Face ID for this iPhone. Screen Sharing works, on a screen other than this one. Then scan its code here.")
                        point(
                            "lock", "Then make a recovery code there",
                            "If you reset Face ID or add a face, then while it is required, this iPhone only reads until you use that code or set it up again on \(hostName). Your passcode doesn't do instead.")
                    }
                    .padding(.top, 10)
                }
                .multilineTextAlignment(.center)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button("Scan \(hostName)'s code", systemImage: "qrcode.viewfinder", action: onScan)
                .buttonStyle(.tidal(.filled))
                .padding(.top, 12)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
        .foregroundStyle(Tidal.text)
        .background(Tidal.base)
    }

    private func point(_ systemImage: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(Tidal.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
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

/// The camera, and no other way to give it a code.
private struct FaceIDScanView: View {
    let flow: FaceIDSetupFlow
    @State private var access: CameraAccess?

    var body: some View {
        ZStack(alignment: .bottom) {
            Tidal.deepTeal.ignoresSafeArea()
            if access == .allowed {
                QRScanner(isScanning: flow.step == .scanning) { flow.scanned($0) }
                    .ignoresSafeArea()
            }
            message
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(Tidal.deepTeal.opacity(0.85))
        }
        .foregroundStyle(Tidal.paper)
        .environment(\.colorScheme, .dark)
        .navigationTitle("Scan the code")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { access = await CameraAccess.request() }
    }

    @ViewBuilder private var message: some View {
        switch access {
        case .allowed, nil:
            Text("On \(flow.hostName), go to **Settings › Remote access** and choose **Set up Face ID** for this iPhone. If you view \(flow.hostName) from this iPhone, show the code on another screen.")
        case .denied:
            VStack(spacing: 12) {
                Text("Wiffletree needs the camera to scan the code \(flow.hostName) shows.")
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.tidal(.filled))
            }
        case .unsupported:
            Text("This device has no camera that can scan the code.")
        }
    }
}
