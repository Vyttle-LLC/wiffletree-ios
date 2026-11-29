import Foundation

/// A third-party project in the linked engine, for the app's acknowledgements.
public struct Notice: Sendable, Equatable {
    public let project: String
    /// Empty where the project has none of its own.
    public let version: String
    public let license: String
    let file: String

    /// The license's text, as the project gives it.
    public var text: String {
        get throws {
            guard
                let url = Bundle.module.url(
                    forResource: file, withExtension: nil, subdirectory: "Licenses")
            else { throw CocoaError(.fileNoSuchFile) }
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    /// The list follows `deps/libghostty-vt-third-party.json` in Ghostty's release, with Zig's
    /// runtime, which is in the library but not in that file. Where a project offers a choice, the
    /// license named is the one this app uses it under.
    public static let all = [
        Notice(project: "Ghostty (libghostty-vt)", version: "1.0.2", license: "MIT", file: "ghostty"),
        Notice(project: "Highway", version: "1.2.0", license: "BSD-3-Clause", file: "highway"),
        Notice(project: "simdutf", version: "9.0.0", license: "MIT", file: "simdutf"),
        Notice(project: "uucode", version: "0.2.0", license: "MIT", file: "uucode"),
        Notice(
            project: "Unicode data in uucode", version: "", license: "Unicode-3.0",
            file: "uucode-unicode"),
        Notice(
            project: "UTF-8 decoder by Bjoern Hoehrmann, in uucode", version: "", license: "MIT",
            file: "uucode-bjoern-hoehrmann"),
        Notice(project: "Wuffs", version: "0.4.0-alpha.10", license: "MIT", file: "wuffs"),
        Notice(
            project: "Zig: translate_c, the standard library and compiler_rt", version: "0.17",
            license: "MIT", file: "zig"),
    ]
}
