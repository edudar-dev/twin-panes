import Foundation
import Testing

@testable import TwinPanesCore

/// `EncodingDetector.detect(_:as:)`: Text › Encoding reads bytes as the encoding the user
/// picked (D70, docs/spec/editors.md#editable-text-mode).
@Suite struct EncodingDetectorForcedTests {
    private static let utf8Mark: [UInt8] = [0xEF, 0xBB, 0xBF]
    private static let utf16LittleEndianMark: [UInt8] = [0xFF, 0xFE]

    private func detect(_ bytes: [UInt8], as encoding: TextEncoding) throws -> EncodingDetection {
        try EncodingDetector.detect(MemoryBytes(Data(bytes)), as: encoding)
    }

    @Test(arguments: TextEncoding.allCases)
    func bytesWithoutAMarkAreReadAsThePickedEncoding(encoding: TextEncoding) throws {
        let detection = try detect([0x61, 0xE9, 0x62], as: encoding)
        #expect(detection == EncodingDetection(encoding: encoding, byteOrderMarkLength: 0))
    }

    @Test func theMarkOfThePickedEncodingStaysOutsideTheText() throws {
        let detection = try detect(Self.utf8Mark + [0x61], as: .utf8)
        #expect(detection == EncodingDetection(encoding: .utf8, byteOrderMarkLength: 3))
    }

    @Test func theMarkOfAnotherEncodingIsText() throws {
        let detection = try detect(Self.utf16LittleEndianMark + [0x61, 0x00], as: .windowsLatin1)
        #expect(detection == EncodingDetection(encoding: .windowsLatin1, byteOrderMarkLength: 0))
    }

    @Test func anEmptyFileHasNoMark() throws {
        #expect(try detect([], as: .utf8).byteOrderMarkLength == 0)
    }
}
