import Foundation
import Testing

@testable import TwinPanesCore

/// 4 GiB of ASCII that fails any read past the sample.
private struct HugeASCII: ByteReading {
    struct ReadPastSample: Error {}
    let length: UInt64 = 4 << 30

    func read(_ range: Range<UInt64>) throws -> Data {
        guard range.upperBound <= EncodingDetector.sampleByteCount else { throw ReadPastSample() }
        return Data(repeating: UInt8(ascii: "a"), count: range.count)
    }
}

@Suite struct EncodingDetectorSampleTests {
    private static let utf16: [TextEncoding] = [.utf16LittleEndian, .utf16BigEndian]

    private func detect(_ data: Data) throws -> EncodingDetection {
        try EncodingDetector.detectFromSample(MemoryBytes(data))
    }

    @Test func readsOnlyTheSample() throws {
        #expect(try EncodingDetector.detectFromSample(HugeASCII()).encoding == .utf8)
    }

    @Test(arguments: [TextEncoding.utf8] + utf16)
    func byteOrderMarkDecides(encoding: TextEncoding) throws {
        let mark = try #require("\u{FEFF}".data(using: encoding.foundationEncoding))
        let detection = try detect(mark + Data(count: EncodingDetector.sampleByteCount))
        #expect(detection == .init(encoding: encoding, byteOrderMarkLength: mark.count))
    }

    @Test(arguments: ["\u{E9}", "\u{20AC}", "\u{1F600}"])
    func utf8SequenceSplitByTheSampleStaysUTF8(character: String) throws {
        for bytesInSample in 1..<character.utf8.count {
            let padding = String(
                repeating: "a", count: EncodingDetector.sampleByteCount - bytesInSample)
            #expect(try detect(Data((padding + character + " tail").utf8)).encoding == .utf8)
        }
    }

    /// The sample ends between the pair's halves; the `é` keeps it from passing for UTF-8.
    @Test(arguments: utf16)
    func utf16SurrogatePairSplitByTheSampleStaysUTF16(encoding: TextEncoding) throws {
        let head = "\u{E9} "
        let unitsBeforePair = EncodingDetector.sampleByteCount / 2 - 1
        let padding = String(repeating: "a", count: unitsBeforePair - head.utf16.count)
        let text = head + padding + "\u{1F600} tail"
        let data = try #require(text.data(using: encoding.foundationEncoding))
        #expect(try detect(data).encoding == encoding)
    }

    /// Mac Roman is detected as CP1252, as it is for a whole file.
    private static let singleByteSentences: [(String, TextEncoding, TextEncoding)] = [
        ("\u{201C}caf\u{E9}\u{201D} na\u{EF}ve. ", .windowsLatin1, .windowsLatin1),
        ("Gr\u{FC}\u{DF}e aus M\u{FC}nchen \u{A9} ", .isoLatin1, .isoLatin1),
        ("Cr\u{E8}me br\u{FB}l\u{E9}e \u{2022} \u{2122} ", .macRoman, .windowsLatin1),
    ]

    @Test(arguments: singleByteSentences)
    func singleByteTextLongerThanTheSample(
        sentence: String, encoding: TextEncoding, detected: TextEncoding
    ) throws {
        let repeats = EncodingDetector.sampleByteCount / sentence.utf16.count + 1
        let text = String(repeating: sentence, count: repeats)
        let data = try #require(text.data(using: encoding.foundationEncoding))
        #expect(try detect(data).encoding == detected)
    }
}
