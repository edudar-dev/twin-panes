import Foundation

/// Info.plist keys written by `scripts/stamp-build-info.sh` at build time.
public enum BuildInfoKey {
    public static let gitCommit = "TPGitCommit"
    public static let gitRef = "TPGitRef"
    public static let gitDirty = "TPGitDirty"
    public static let buildDate = "TPBuildDate"
    public static let buildConfiguration = "TPBuildConfiguration"
    public static let toolchain = "TPToolchain"
}

/// What the running process knows about itself, supplied by the caller so `BuildInfo` stays
/// testable without a window or the OS.
public struct RuntimeEnvironment: Equatable, Sendable {
    public var architecture: String
    public var macOSVersion: String
    public var isSandboxed: Bool

    public init(architecture: String, macOSVersion: String, isSandboxed: Bool) {
        self.architecture = architecture
        self.macOSVersion = macOSVersion
        self.isSandboxed = isSandboxed
    }
}

/// Provenance of the running binary, read from its bundle's Info.plist and shown in the
/// About window and in bug reports. The build stamps it all at build time; the app never asks
/// git at runtime. A fact the build did not stamp is left out rather than shown as a
/// placeholder, so a build from a source archive still launches and shows what it knows.
public struct BuildInfo: Equatable, Sendable {
    public static let sourceURL = "https://github.com/edudar-dev/twin-panes"
    public static let licenseName = "Apache-2.0"

    /// The bundle display name, such as `Twin Panes Dev` for a Debug build.
    public let displayName: String
    private let marketingVersion: String?
    private let buildNumber: String?
    private let gitCommit: String?
    private let hasUncommittedChanges: Bool
    private let gitRef: String?
    private let buildDate: String?
    private let buildConfiguration: String?
    private let toolchain: String?
    private let runtime: RuntimeEnvironment

    public init(infoDictionary: [String: Any], runtime: RuntimeEnvironment) {
        func text(_ key: String) -> String? {
            guard let value = infoDictionary[key] as? String, !value.isEmpty else { return nil }
            return value
        }
        displayName = text("CFBundleDisplayName") ?? "Twin Panes"
        marketingVersion = text("CFBundleShortVersionString")
        buildNumber = text("CFBundleVersion")
        gitCommit = text(BuildInfoKey.gitCommit)
        hasUncommittedChanges = text(BuildInfoKey.gitDirty) == "1"
        gitRef = text(BuildInfoKey.gitRef)
        buildDate = Self.displayDate(text(BuildInfoKey.buildDate))
        buildConfiguration = text(BuildInfoKey.buildConfiguration)
        toolchain = text(BuildInfoKey.toolchain)
        self.runtime = runtime
    }

    /// `Twin Panes 0.0.1 (1)`: display name, marketing version and build number, each
    /// present only when the bundle has it.
    public var headline: String {
        var line = displayName
        if let marketingVersion { line += " \(marketingVersion)" }
        if let buildNumber { line += " (\(buildNumber))" }
        return line
    }

    /// `Version 0.0.1 (1)`, or `nil` when the bundle has no marketing version.
    public var versionLine: String? {
        guard let marketingVersion else { return nil }
        return "Version \(marketingVersion)" + (buildNumber.map { " (\($0))" } ?? "")
    }

    /// Labelled rows in display order, one per known fact, for the About window and the
    /// clipboard.
    public var rows: [(label: String, value: String)] {
        let commit = gitCommit.map { hasUncommittedChanges ? "\($0) (uncommitted changes)" : $0 }
        let stamped: [(String, String?)] = [
            ("Commit", commit),
            ("Ref", gitRef),
            ("Built", buildDate),
            ("Configuration", buildConfiguration),
            ("Toolchain", toolchain),
        ]
        let known = stamped.compactMap { label, value in value.map { (label, $0) } }
        return known + [
            ("Architecture", runtime.architecture),
            ("macOS", runtime.macOSVersion),
            ("Sandbox", runtime.isSandboxed ? "Yes" : "No"),
            ("Source", Self.sourceURL),
            ("License", Self.licenseName),
        ]
    }

    /// The headline and every row as plain text, for pasting into a bug report.
    public var plainText: String {
        ([headline] + rows.map { "\($0.label): \($0.value)" }).joined(separator: "\n")
    }

    /// Renders the build script's ISO 8601 stamp as minutes in UTC, the same on every Mac.
    private static func displayDate(_ stamp: String?) -> String? {
        guard let stamp, let date = try? Date(stamp, strategy: .iso8601) else { return nil }
        return date.formatted(
            Date.VerbatimFormatStyle(
                format: """
                    \(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \
                    \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\
                    \(minute: .twoDigits) UTC
                    """,
                timeZone: .gmt, calendar: Calendar(identifier: .gregorian)))
    }
}
