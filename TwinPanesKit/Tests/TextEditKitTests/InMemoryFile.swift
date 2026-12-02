import Foundation
import TwinPanesCore

/// A file's bytes held in memory, for loading a text view without a disk.
struct InMemoryFile: ByteReading {
    let data: Data
    var length: UInt64 { UInt64(data.count) }
    func read(_ range: Range<UInt64>) throws -> Data {
        data[Int(range.lowerBound)..<Int(range.upperBound)]
    }
}
