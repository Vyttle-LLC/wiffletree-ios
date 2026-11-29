import Observation
import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// Setting Terminal up: what it is, then the host's one-time code, read by the camera only.
@MainActor
@Observable
final class TerminalSetupFlow {
    enum Step: Equatable {
        case explainer, scanning
        /// Making the key, trying it with Face ID, and asking the host.
        case working
        case failed(String)
        /// The host answered; the host's settings say what.
        case done
    }

    private(set) var step = Step.explainer
    /// Why the code just read is not the one to scan.
    private(set) var scanError: String?
    /// A code is being checked, while the camera stays: started again, it would read the same one.
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored let attempt = TerminalSetupAttempt()
    @ObservationIgnored private let terminal: HostTerminal

    init(terminal: HostTerminal) {
        self.terminal = terminal
    }

    var hostName: String { terminal.hostName }
    var hasEnded: Bool { attempt.hasEnded }

    /// The sheet shows, in an app that is active or not.
    func setActive(_ isActive: Bool) {
        guard !hasEnded else { return }
        if isActive { attempt.gate.open() } else { attempt.gate.pause() }
    }

    /// The sheet goes, whichever way: setting up stops where it is, for good.
    func end() {
        attempt.end()
    }

    func scan() {
        guard !hasEnded else { return }
        terminal.shows(attempt)
        scanError = nil
        step = .scanning
    }

    /// A code the camera read. One for something else says so and keeps scanning, before any key
    /// is made. The code is kept nowhere.
    func scanned(_ text: String) async {
        guard step == .scanning, !isChecking, !hasEnded else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            try await terminal.check(scanned: text)
        } catch let error as TerminalError {
            scanError = error.localizedDescription
            return
        } catch {
            step = .failed(error.localizedDescription)
            return
        }
        guard !hasEnded else { return }
        step = .working
        switch await terminal.setUp(scanned: text, attempt: attempt) {
        case .asked, .alreadyUsed: step = .done
        case .failed(let words): step = .failed(words)
        case .ended: break
        }
    }
}

struct TerminalSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var flow: TerminalSetupFlow

    init(terminal: HostTerminal) {
        self.init(flow: TerminalSetupFlow(terminal: terminal))
    }

    init(flow: TerminalSetupFlow) {
        _flow = State(initialValue: flow)
    }

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            // Now, not once the sheet has slid away.
                            flow.end()
                            dismiss()
                        }
                        .disabled(flow.step == .working)
                    }
                }
        }
        .interactiveDismissDisabled(flow.step == .working)
        // The host's code may be in the picture.
        .privacyCover("Terminal on \(flow.hostName)")
        .onAppear { flow.setActive(scenePhase == .active) }
        .onDisappear { flow.end() }
        .onChange(of: scenePhase) { _, phase in
            flow.setActive(phase == .active)
            // Face ID's own sheet makes the app inactive; only leaving it ends the setup.
            if phase == .background { flow.end() }
        }
        .onChange(of: flow.step) { _, step in
            if step == .done { dismiss() }
        }
        .onChange(of: flow.hasEnded) { _, hasEnded in
            if hasEnded { dismiss() }
        }
    }

    @ViewBuilder private var content: some View {
        switch flow.step {
        case .explainer: TerminalExplainer(hostName: flow.hostName) { flow.scan() }
        case .scanning: TerminalScanView(flow: flow)
        case .working, .done:
            ProgressView("Asking \(flow.hostName)…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Tidal.base)
        case .failed(let words):
            ContentUnavailableView {
                Label("Terminal isn’t set up", systemImage: "exclamationmark.triangle")
            } description: {
                Text(words)
            } actions: {
                Button("Scan again") { flow.scan() }
                    .buttonStyle(.tidal(.filled))
                    .frame(width: 240)
            }
            .background(Tidal.base)
        }
    }
}

struct TerminalExplainer: View {
    let hostName: String
    let onScan: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    TerminalTile(size: 60)
                    Text("Use \(hostName)’s terminal")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("A shell on \(hostName) as you, in your home folder. Anything you could type at the Mac, you can type here.")
                        .foregroundStyle(Tidal.subtle)
                    VStack(alignment: .leading, spacing: 14) {
                        point("faceid", "Face ID to open", "There’s no passcode fallback. Coming back to an open terminal within 5 minutes doesn’t ask again.")
                        point("desktopcomputer", "Only from networks you choose", "You choose them on \(hostName). When a terminal opens, your other connected devices get an Inbox note, and those with Control can stop it.")
                        point("lock", "Wiffletree keeps no transcript", "Your shell still keeps its history, and programs running as you on the Mac, agents included, could read what you type.")
                    }
                    .padding(.top, 10)
                }
                .multilineTextAlignment(.center)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button("Scan \(hostName)’s code", systemImage: "qrcode.viewfinder", action: onScan)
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
                Text(title).fontWeight(.semibold)
                Text(detail).foregroundStyle(Tidal.subtle)
            }
            .font(.subheadline)
            .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The camera, and no other way to give it a code.
private struct TerminalScanView: View {
    let flow: TerminalSetupFlow
    @State private var access: CameraAccess?

    var body: some View {
        ZStack(alignment: .bottom) {
            Tidal.deepTeal.ignoresSafeArea()
            if access == .allowed {
                QRScanner(isScanning: flow.step == .scanning) { text in
                    Task { await flow.scanned(text) }
                }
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
            VStack(spacing: 8) {
                if let error = flow.scanError {
                    Label(error, systemImage: "exclamationmark.triangle").fontWeight(.medium)
                }
                Text("On \(flow.hostName), go to **Settings › Remote access** and choose **Set up Terminal** for this iPhone. If you view \(flow.hostName) from this iPhone, show the code on another screen.")
            }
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
