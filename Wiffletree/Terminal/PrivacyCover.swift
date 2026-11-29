import SwiftUI
import UIKit
import WiffletreeDesignSystem

extension View {
    /// Covers the whole app while it is not active, before iOS takes its picture for the app
    /// switcher, for as long as this view shows.
    func privacyCover(_ title: String) -> some View {
        background(CoverAnchor(title: title))
    }
}

/// Covers a scene with a window above every other, sheets and alerts included.
@MainActor
final class PrivacyCover {
    private let window: UIWindow
    private let notifications: NotificationCenter
    private var observers: [any NSObjectProtocol] = []

    init(title: String, scene: UIWindowScene, notifications: NotificationCenter = .default) {
        self.notifications = notifications
        window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: PrivacyCoverView(title: title))
        // Ready beforehand, so it only has to be shown.
        window.layoutIfNeeded()
        // Delivered at once, on the main thread the scene posts from, so it is in place when the
        // scene's own handling returns.
        for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification] {
            observe(name, scene, notifications) { $0.isCovering = true }
        }
        observe(UIScene.didActivateNotification, scene, notifications) { cover in
            cover.isCovering = false
            Self.retired.removeAll { $0 === cover }
        }
        isCovering = scene.activationState == .background || scene.activationState == .foregroundInactive
    }

    isolated deinit {
        observers.forEach { notifications.removeObserver($0) }
        window.isHidden = true
    }

    /// Covers whose view is gone, held until the scene they cover is active.
    private static var retired: [PrivacyCover] = []

    /// Its view is gone. What it covers stays covered until the scene is next active: iOS may have
    /// yet to take its picture.
    func retire() {
        if isCovering { Self.retired.append(self) }
    }

    private(set) var isCovering: Bool {
        get { !window.isHidden }
        set {
            window.isHidden = !newValue
            if newValue { window.layoutIfNeeded() }
        }
    }

    private func observe(
        _ name: Notification.Name, _ scene: UIWindowScene, _ notifications: NotificationCenter,
        _ apply: @escaping @MainActor (PrivacyCover) -> Void
    ) {
        observers.append(notifications.addObserver(forName: name, object: scene, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { apply(self) }
            }
        })
    }
}

private struct PrivacyCoverView: View {
    let title: String

    var body: some View {
        VStack(spacing: 14) {
            WiffletreeSymbol()
                .frame(width: 96)
                .foregroundStyle(Tidal.paper)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Tidal.subtle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tidal.deepTeal)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

/// Keeps a cover for its scene while it is in a window.
private struct CoverAnchor: UIViewRepresentable {
    let title: String

    func makeUIView(context: Context) -> AnchorView { AnchorView(title: title) }
    func updateUIView(_ view: AnchorView, context: Context) {}

    final class AnchorView: UIView {
        private let title: String
        private var cover: PrivacyCover?

        init(title: String) {
            self.title = title
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene else {
                cover?.retire()
                return cover = nil
            }
            if cover == nil { cover = PrivacyCover(title: title, scene: scene) }
        }
    }
}
