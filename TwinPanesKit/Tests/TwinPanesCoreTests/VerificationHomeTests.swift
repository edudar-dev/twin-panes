import Foundation
import Testing

@testable import TwinPanesCore

struct VerificationHomeTests {
    @Test func createsStandardFoldersInsideHome() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = try VerificationHome.create(in: root)
        #expect(home != root)
        for name in ["Desktop", "Documents", "Downloads"] {
            var directory: ObjCBool = false
            #expect(
                FileManager.default.fileExists(
                    atPath: home.appendingPathComponent(name).path, isDirectory: &directory))
            #expect(directory.boolValue)
        }
    }
}
