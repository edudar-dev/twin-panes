import Foundation

/// One serial worker; HexView admits at most one clipboard edit across all views.
enum ClipboardWork {
    private static let queue = DispatchQueue(label: "TwinPanes.clipboard", qos: .userInitiated)

    static func parse(_ input: String, _ format: HexCopy.Format) async throws -> Data {
        try await withCheckedThrowingContinuation { done in
            queue.async {
                done.resume(with: Result { try HexPasteParser.parse(input, as: format) })
            }
        }
    }

    static func string(_ bytes: Data, _ format: HexCopy.Format) async -> String {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: HexCopy.string(bytes, as: format)) }
        }
    }
}
