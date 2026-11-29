# GhosttyTerminal

Ghostty's terminal engine, [libghostty-vt](https://lib.ghostty.org/vt/1.0.2/) 1.0.2, behind a small
Swift API: a terminal, its limits, what to draw, and keys, mouse, paste and selection. It draws
nothing, starts nothing and has no UIKit, so it tests with `swift test` on the Mac. The limits and
the bytes it sends match the Mac app's `crates/ghostty-vt` in Vyttle-LLC/wiffletree.

```swift
let terminal = try Terminal(size: size)
var rest = output[...]
while !rest.isEmpty {
    let fed = try await terminal.feed(rest)
    send(fed.replies)  // Queue it. Never wait for the program to read it.
    rest = rest.dropFirst(fed.consumed)
}
let screen = try await terminal.snapshot()
```

Calls run on the terminal's own queue, off the main thread. The time budget is checked between
pieces of output, so a piece that is slow to parse can pass it. If a call throws, or does not come
back, drop the terminal and make another.

It needs Swift 6.2, as its tools version says. Use nothing newer: CI's Xcode can be older than the
one on your Mac.

## The library

`Package.swift` names one URL and one SHA-256 of Ghostty's own signed release. Swift Package
Manager and Xcode download it (16 MB) once and refuse any other bytes. There is no build script,
plugin, fallback or second version. The library has iOS device (arm64), iOS simulator (arm64) and
macOS slices. There is no Intel simulator slice, so `project.yml` leaves that architecture out.

For a build without the network, put the release's archive in Swift Package Manager's cache. Its
hash is checked all the same:

```sh
cp ghostty-vt-1.0.2.xcframework.zip \
  ~/Library/Caches/org.swift.swiftpm/artifacts/https___release_files_ghostty_org_libghostty_vt_1_0_2_ghostty_vt_1_0_2_xcframework_zip
```

## Moving to another release

Ghostty fixes memory-safety bugs in its releases, so follow
[its advisories](https://github.com/ghostty-org/ghostty/security/advisories). Move the Mac's crate
to the same release.

1. Read the release notes. Download the archive and its `.minisig` from
   `https://release.files.ghostty.org/libghostty-vt/<version>/`.
2. Check the signature by hand. Swift Package Manager does not check signatures, so this step is
   what makes the pinned hash trustworthy:

   ```sh
   minisign -V -P RWQlAjJC23149WL2sEpT/l0QKy7hMIFhYdQOFy0Z7z7PbneUgvlsnYcV -m <archive>
   ```

3. Change the URL and the checksum (`swift package compute-checksum <archive>`) in `Package.swift`,
   and the version in `ScreenTests.swift` and above.
4. Read new options in `terminal.h` for anything a program could turn on, and set it in
   `Limits.swift`. Check that the bits in `Input.swift` and `Screen.swift` still match the headers.
5. Update `Notices.swift` and `Licenses/` from the release's `deps/libghostty-vt-third-party.json`.

## Memory

Scrollback is bounded by bytes. Above `Limits.memoryCeiling` the history is dropped, to limit the
memory a program's output can hold. The visible rows stay, so it is not a hard cap.
