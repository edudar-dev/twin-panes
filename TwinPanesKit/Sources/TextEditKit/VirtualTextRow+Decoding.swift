import Foundation
import TwinPanesCore

extension VirtualTextRow {
    /// Decodes one visual row: `bytes`, the file's from `start` on, with their line ending
    /// if they have one, so never the byte order mark. `text` keeps the ending,
    /// `byteOffsets` are file offsets and each placeholder (`TextDecoder`) gets its span.
    ///
    /// The `id` is made of `start` and the byte count, so rows cut differently at one byte
    /// don't share it; `start` is below 2^48, and a count of 2^16 or more is a programmer
    /// error that traps. Pure computation linear in the row: call it off the main actor.
    init(
        decoding bytes: Data, from start: UInt64, as encoding: TextEncoding,
        label: VirtualTextRowLabel
    ) {
        let decoded = TextDecoder.decode(bytes, as: encoding)
        let offsets = TextByteMap(decoded, encoding: encoding)
            .boundaryByteOffsets(in: decoded.text as NSString)
        self.init(
            id: Self.id(for: start..<(start + UInt64(bytes.count))), text: decoded.text,
            spans: decoded.placeholders.map {
                VirtualTextSpan(units: $0.unitOffset..<$0.unitOffset + 1, role: .placeholder)
            },
            label: label, byteOffsets: offsets.map { start + UInt64($0) })
    }

    static func id(for bytes: Range<UInt64>) -> UInt64 {
        precondition(bytes.count < 1 << idByteCountBits, "too long for a row's id")
        return bytes.lowerBound << idByteCountBits | UInt64(bytes.count)
    }

    /// The low bits of an `id`, holding the row's byte count.
    private static let idByteCountBits = 16
}
