# AGENTS.md

Guidance for coding agents working in this repository. `CLAUDE.md` points here.

## What this is

`wiffletree-ios` is the iPhone client of Wiffletree, Vyttle's agent workspace for the Mac. It drives the user's own Wiffletree host over the LAN or the user's VPN (Tailscale); there is no account and no hosted server. The host lives in Vyttle-LLC/wiffletree (locally `~/dev/vyttle/wiffletree`); its `docs/remote-protocol.md` and `docs/host-protocol.md` are the contract this app implements, and `crates/workspace-core/src/pairing.rs` is the reference for the pairing cryptography.

SwiftUI, Swift 6 strict concurrency, iOS 26+. One XcodeGen project; the app target `Wiffletree` is a thin composition root over local packages in `Packages/`.

## Layout

- **`WiffletreeKit`** — protocol, cryptography and storage. No UIKit or SwiftUI; keep it that way so it tests with `swift test` on the Mac.
  - `DeviceKey`, `KeyID` — the device's P-256 key and key ids (SHA-256 of the SEC1 uncompressed key, lowercase hex, 16-character short id).
  - `Pairing` — device-name normalisation, the transcript, HMAC confirmations (checked in constant time) and the `/v1` challenge message.
  - `QRPayload`, `QRPairing` — parsing the pairing QR code and the device's side of the `qr` method. The iPhone does not implement the `code` (SPAKE2) method.
  - `KeyStore` — `KeychainKeyStore` for the app, `InMemoryKeyStore` for tests.
  - `Connection/` — the network client. `NetworkDialer` opens TLS 1.3 pinned to the host's key and a WebSocket (Network.framework); `AddressRace` tries a host's addresses at once with the key-change rules; `HostPairer` pairs by `qr` on `/pair` and keeps the host in a `PairedHostStore`; `RemoteHostConnection` answers the `/v1` challenge, says `Hello`, sends typed `HostCommand`s, streams events and reconnects with the last cursor. `HostConnection` is the protocol a demo host can implement too. `HostModels` and `HostCommands` hold only what the first screens need; unknown fields, states and event kinds are tolerated.
  - `Terminal/` — the device's side of the terminal protocol. `TerminalAccess` is the only way in: a `HostConnection` refuses terminal commands, so code that holds one, such as for files or web content, cannot reach a shell. Keep it, the sessions and the signer out of `LiveHost`, the environment, storage and URL handlers. `TerminalSession` drives one shell across reconnects; `TerminalSignature` builds the bytes a `TerminalSigner` signs. Anything typed, shown or secret is a `TerminalBytes`, which never prints its contents.
  - `Control/` — the device's side of Face ID for Control (the host's `openspec/changes/control-face-id/contract.md`). `ControlAccess` is the only way in: it checks a connection for a `ChangeCommand`, or a forgetting, that came with a `ControlTap`, sends it once more, and keeps the resume token, in memory only. The app gives it a `ControlKeyring`, which holds the keys and prompts, and a `SwitchRecordStore`. Without a `ControlAccess` nothing prompts or is said of Face ID. Without `control-check` in `welcome` nothing prompts, and only warning 3 is said. `SwitchRecord.judged` and `ControlSetup.vouch` decide by themselves what may be said. `KeyChanges` lets one setup, recovery or forgetting of a host run at a time, and says which keys a deletion may take: ask it before the request goes. `PromptTurn` lets one prompt show at a time, over connections and hosts. Nothing here writes a file or a log.
  - `Drafts/` — what the person wrote and has not sent, as files per paired host (`DraftFiles`). A message is written down before anything of it goes out; a retry reuses its id, and nothing is sent without a tap, except the same message sent again once, with its id, when its answer was lost and no Face ID is needed. Nothing of a terminal goes there.
  - `Demo/` — `DemoHostConnection`, the built-in "Demo Mac" (App Review's demo mode): `DemoSeed`'s workspace in memory, no network, canned replies after an injectable delay, events with the real cursor rules. Commands it cannot simulate fail with "Not available in the demo." Keep the seed telling the story of `design/mockups/`.
- **`WiffletreeDesignSystem`** — the Tidal tokens (`Tidal`, light and dark, from `design/mockups/styles.css`) and the shared components: buttons, chips, badges, the demo tag, status labels, icon tiles, the symbol. SwiftUI, iOS only.
- **`GhosttyTerminal`** — Ghostty's terminal engine, libghostty-vt, behind a Swift API: `Terminal` (an actor, off the main thread), its `Limits`, `Snapshot` to draw, keys, mouse, paste, selection and `Notice`s. No UIKit, and no C type leaves it. The limits match `crates/ghostty-vt` in the host's repository; change both together. `README.md` there says how to bump the pinned release.
- **`Wiffletree/`** — the app. `Info.plist` and the entitlements are generated from `project.yml`; edit them there.
  - `Model/` — `AppModel` (paired hosts, the demo host, the selection), `LiveHost` (one host's connection, state and snapshot, kept current from its events on the main actor) and `DraftStore` (the drafts in memory, saved shortly after they change). `LiveHost.ready` is the one place every list, badge and mark takes ready pull requests from. `HumanMerges` fetches the snapshot again while the Inbox's pull requests, Home, the tickets sheet or a ticket's page shows; nothing reads the host's archive, which is too large for a phone's link. Views stay thin over these.
  - `Terminal/` — Terminal's setup, settings and screen. `Terminals` is passed by hand to the screens that lead to a terminal, never put in the environment or given to a file viewer, a web view or a URL handler. The key is `EnclaveKey`, the only `TerminalKey` in the app; `SoftwareKey` is in the tests. The Simulator refuses Enclave keys bound to Face ID, so setting up there always fails and needs a real iPhone. `Terminal/Engine/` is the terminal itself: a `TerminalWorker` owns one Ghostty engine and makes every call on it, an `EngineSurface` takes the frames it publishes, and the UIKit `TerminalView` draws them and takes typing. Nothing on the main thread calls the engine or waits for it; what is typed carries the era it was typed in, so none of it is sent after typing was cut off. The terminal's own answers go only through `TerminalSession.answer`.
  - `Control/` — Face ID for Control's screens. `Controls` keeps one `ControlAccess` per paired host, never the demo, over every connection; `EnclaveControlKeyring` holds the keys, `FileSwitchRecords` the switch's record and warnings (out of backups, gone with the host). `HostControl` is what a host's screens show, `FaceIDWords` their sentences. A tap makes one `ControlTap` for every request it leads to. `mayHaveArrived(_:)` is the one rule for "may have arrived": no error but a `ConnectionError` can say so. `FaceIDPictures` in the tests draws every screen when `FACEID_PICTURES` names a folder.
  - `Pairing/`, `Hosts/`, `Shell/` (the tab bar and the host header with its menu), and one folder per tab: `Projects/`, `Inbox/`, `Usage/`, `Settings/`. Keep the tab folders independent of each other.
- **`WiffletreeTests/`** — tests that need the app as host (the Keychain needs a signed app's entitlements).
- **`design/`** — HTML mockups; not part of the build.

## Checks

```bash
cd Packages/WiffletreeKit && swift test
cd Packages/GhosttyTerminal && swift test
./scripts/generate.sh   # after adding, moving or deleting files; never bare `xcodegen generate`
xcodebuild build -scheme Wiffletree -destination 'generic/platform=iOS Simulator'
xcodebuild test -scheme Wiffletree -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5'
```

With several simulator runtimes installed, a destination by name alone matches nothing; name the `OS`, or pick a device by `id=` from `xcrun simctl list devices available`.

The package tests reach no network as they run. Before the first run, building `GhosttyTerminal` downloads its pinned engine library, unless Swift Package Manager has it cached. For `WiffletreeKit`, `Tests/WiffletreeKitTests/Support/` has an in-process fake host. `scripts/e2e/host-e2e.sh [wiffletree checkout]` is the local end-to-end check against a real headless host (pair by QR code, list projects, run `echo` in a terminal); it needs a host branch that offers pairing by `qr` and terminals, and port 47821 free.

CI (GitHub-hosted macOS) runs `swift test`, regenerates the project with XcodeGen 2.44.1 and fails on drift in `Wiffletree.xcodeproj`, then runs `xcodebuild build-for-testing`. Tests use Swift Testing (`@Test`, `#expect`).

## Simulators

Simulators use the Mac's resources until they are shut down, so never leave yours running when you finish.

- Use one existing iOS Simulator device, picked by id (for example an iPhone 17 Pro on the newest installed iOS). Don't create a new device for each run. If you do create one, delete it when you're done (`xcrun simctl delete <id>`).
- Boot it headless with `xcrun simctl boot <id>`, or let `xcodebuild test` boot it. Don't open Simulator.app unless you need screenshots.
- When your work is done, shut down the simulator you booted, by id (`xcrun simctl shutdown <id>`), including one `xcodebuild test` booted for you. Leave other simulators alone, and never run `xcrun simctl shutdown all`: other agents may be using theirs.
- Stop test runs cleanly. Don't `kill -9` xcodebuild, the test host or simulator services; that floods the Mac with "quit unexpectedly" reports.
- Before reporting, check that nothing you started is still running (`xcrun simctl list devices booted`, `pgrep -fl xcodebuild`).

## Conventions

- `pairing_vectors.json`, `terminal_vectors.json` and `control_vectors.json` in `Packages/WiffletreeKit/Tests/WiffletreeKitTests/Fixtures/` are byte-for-byte copies of the host's fixtures; never edit them. If the host's vectors change, copy them again and update the source commit noted in `PairingVectorTests.swift`, `TerminalVectorTests.swift` or `ControlVectorTests.swift`.
- Binary values in protocol JSON are standard base64 unless the protocol says hex.
- No secrets in the repository; the repository is public. The device key lives only in the Keychain, this device only.
- Commits: no `Co-Authored-By` trailers.
