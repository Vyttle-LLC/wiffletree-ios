import UIKit
import WiffletreeKit

extension AppModel.Dependencies {
    /// The real network, the Keychain and Application Support.
    @MainActor
    static func live(terminals: Terminals, controls: Controls) -> Self {
        let store = FilePairedHostStore()
        let keyStore = KeychainKeyStore()
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let deviceName = UIDevice.current.name
        return Self(
            store: store,
            preferences: Preferences(),
            connect: { host in
                RemoteHostConnection(
                    host: host, deviceKey: try keyStore.deviceKey(), store: store, appVersion: appVersion,
                    terminals: terminals.access(to: host), control: controls.access(to: host))
            },
            demo: { DemoHostConnection() },
            pair: { payload in
                try await HostPairer(store: store).pair(payload, deviceKey: try keyStore.deviceKey(), deviceName: deviceName)
            },
            deviceName: deviceName,
            drafts: DraftStore(),
            removed: { id in
                terminals.removed(id)
                controls.removed(id)
            },
            controls: controls
        )
    }
}

extension Terminals {
    /// Keys in the Secure Enclave, and terminals drawn on Ghostty's engine.
    static func live() -> Terminals {
        Terminals(deviceID: { try? KeychainKeyStore().load()?.id }, makeSurface: { EngineSurface() })
    }
}
