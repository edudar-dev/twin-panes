import Foundation

/// Creates the temporary home used by automated app runs.
public enum VerificationHome {
    /// Creates a home beneath `root` and its standard folders.
    public static func create(in root: URL) throws -> URL {
        let home = root.appendingPathComponent("Home", isDirectory: true)
        for name in ["Desktop", "Documents", "Downloads"] {
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: true)
        }
        return home
    }
}
