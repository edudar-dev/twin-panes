import Foundation
import Testing

@testable import TwinPanesCore

struct BuildInfoTests {
    private static let runtime = RuntimeEnvironment(
        architecture: "arm64", macOSVersion: "15.4.1", isSandboxed: true)

    private static var stamped: [String: Any] {
        [
            "CFBundleDisplayName": "Twin Panes",
            "CFBundleShortVersionString": "0.0.1",
            "CFBundleVersion": "7",
            BuildInfoKey.gitCommit: "a9104efe",
            BuildInfoKey.gitRef: "v0.0.1",
            BuildInfoKey.gitDirty: "0",
            BuildInfoKey.buildDate: "2026-12-15T10:30:00Z",
            BuildInfoKey.buildConfiguration: "Release",
            BuildInfoKey.toolchain: "Xcode 27.0, Swift 6.3",
        ]
    }

    private func value(_ info: BuildInfo, _ label: String) -> String? {
        info.rows.first { $0.label == label }?.value
    }

    @Test func headlineCombinesNameVersionAndBuildNumber() {
        let info = BuildInfo(infoDictionary: Self.stamped, runtime: Self.runtime)
        #expect(info.headline == "Twin Panes 0.0.1 (7)")
    }

    @Test func versionLineNamesVersionAndBuildNumber() {
        let info = BuildInfo(infoDictionary: Self.stamped, runtime: Self.runtime)
        #expect(info.versionLine == "Version 0.0.1 (7)")
        #expect(BuildInfo(infoDictionary: [:], runtime: Self.runtime).versionLine == nil)
    }

    @Test func rowsReportEveryStampedFact() {
        let info = BuildInfo(infoDictionary: Self.stamped, runtime: Self.runtime)
        #expect(value(info, "Commit") == "a9104efe")
        #expect(value(info, "Ref") == "v0.0.1")
        #expect(value(info, "Built") == "2026-12-15 10:30 UTC")
        #expect(value(info, "Configuration") == "Release")
        #expect(value(info, "Toolchain") == "Xcode 27.0, Swift 6.3")
        #expect(value(info, "Architecture") == "arm64")
        #expect(value(info, "macOS") == "15.4.1")
        #expect(value(info, "Sandbox") == "Yes")
        #expect(value(info, "Source") == BuildInfo.sourceURL)
        #expect(value(info, "License") == BuildInfo.licenseName)
    }

    @Test func dirtyTreeMarksTheCommit() {
        var dictionary = Self.stamped
        dictionary[BuildInfoKey.gitDirty] = "1"
        let info = BuildInfo(infoDictionary: dictionary, runtime: Self.runtime)
        #expect(value(info, "Commit") == "a9104efe (uncommitted changes)")
    }

    @Test func missingStampsAreLeftOut() {
        let info = BuildInfo(infoDictionary: [:], runtime: Self.runtime)
        #expect(info.headline == "Twin Panes")
        let labels = info.rows.map(\.label)
        #expect(labels == ["Architecture", "macOS", "Sandbox", "Source", "License"])
        #expect(!info.plainText.contains("unknown"))
    }

    @Test func unparsableBuildDateIsLeftOut() {
        var dictionary = Self.stamped
        dictionary[BuildInfoKey.buildDate] = "yesterday"
        let info = BuildInfo(infoDictionary: dictionary, runtime: Self.runtime)
        #expect(value(info, "Built") == nil)
        #expect(value(info, "Commit") == "a9104efe")
    }

    @Test func versionWithoutBuildNumberOmitsTheParentheses() {
        let info = BuildInfo(
            infoDictionary: ["CFBundleShortVersionString": "0.0.1"], runtime: Self.runtime)
        #expect(info.headline == "Twin Panes 0.0.1")
    }

    @Test func unsandboxedRuntimeSaysNo() {
        let runtime = RuntimeEnvironment(
            architecture: "x86_64", macOSVersion: "15.0", isSandboxed: false)
        let info = BuildInfo(infoDictionary: Self.stamped, runtime: runtime)
        #expect(value(info, "Sandbox") == "No")
        #expect(value(info, "Architecture") == "x86_64")
    }

    @Test func plainTextListsHeadlineThenRowsInOrder() {
        let info = BuildInfo(infoDictionary: Self.stamped, runtime: Self.runtime)
        let lines = info.plainText.split(separator: "\n").map(String.init)
        #expect(lines.first == info.headline)
        #expect(lines.dropFirst().elementsEqual(info.rows.map { "\($0.label): \($0.value)" }))
    }
}
