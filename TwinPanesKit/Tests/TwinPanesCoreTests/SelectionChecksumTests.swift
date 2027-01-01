import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct SelectionChecksumTests {
    @Test func castagnoliVectorExcludesSurroundingBytes() throws {
        let source = MemoryBytes("x123456789y")
        let checksum = try SelectionChecksum.calculate(source, range: 1..<10) { _ in true }
        #expect(checksum == 0xE306_9283)
    }

    @Test func streamsAcrossChunksAndCanStop() throws {
        let size = 2 * 1024 * 1024
        let source = MemoryBytes(Data(count: size))
        var progress: [UInt64] = []
        let checksum = try SelectionChecksum.calculate(source, range: 0..<source.length) {
            progress.append($0)
            return true
        }
        #expect(checksum == JournalFormat.crc32c(source.data))
        #expect(progress.last == source.length)
        #expect(progress.contains { $0 > 0 && $0 < source.length })
        #expect(throws: SelectionChecksum.Failure.cancelled) {
            try SelectionChecksum.calculate(source, range: 0..<source.length) { $0 == 0 }
        }
    }

    @Test func rejectsMissingBytes() {
        struct Short: ByteReading {
            let length: UInt64 = 2
            func read(_ range: Range<UInt64>) throws -> Data { Data([1]) }
        }
        #expect(throws: SelectionChecksum.Failure.shortRead) {
            try SelectionChecksum.calculate(Short(), range: 0..<2) { _ in true }
        }
        #expect(throws: SelectionChecksum.Failure.invalidRange) {
            try SelectionChecksum.calculate(Short(), range: 0..<3) { _ in true }
        }
    }
}
