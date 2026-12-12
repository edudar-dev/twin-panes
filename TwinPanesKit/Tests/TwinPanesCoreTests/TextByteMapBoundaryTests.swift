import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct TextByteMapBoundaryTests {
    /// Small, so that the pairs and placeholders below lie across checkpoints.
    private static let checkpointStride = 3

    private func offsets(of bytes: [UInt8], as encoding: TextEncoding) -> [Int] {
        let decoded = TextDecoder.decode(Data(bytes), as: encoding)
        let map = TextByteMap(
            decoded, encoding: encoding, checkpointStride: Self.checkpointStride)
        return map.boundaryByteOffsets(in: decoded.text as NSString)
    }

    @Test func emptyTextHasOneBoundary() {
        #expect(offsets(of: [], as: .utf8) == [0])
    }

    @Test func utf8CountsEachCharacterAndInvalidByte() {
        // a, é, €, an invalid byte, 😀 (two units), b.
        let bytes: [UInt8] = [
            0x61, 0xC3, 0xA9, 0xE2, 0x82, 0xAC, 0xFF, 0xF0, 0x9F, 0x98, 0x80, 0x62,
        ]
        #expect(offsets(of: bytes, as: .utf8) == [0, 1, 3, 6, 7, 7, 11, 12])
    }

    @Test func utf16PairHoldsItsStartInside() {
        // a, 😀, a lone surrogate and an odd trailing byte.
        let bytes: [UInt8] = [0x61, 0, 0x3D, 0xD8, 0x00, 0xDE, 0x00, 0xD8, 0x62]
        #expect(offsets(of: bytes, as: .utf16LittleEndian) == [0, 2, 2, 6, 8, 9])
    }
}
