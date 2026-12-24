import Foundation

/// Paste formats and streaming/bounded parsing (D66, docs/spec/editors.md#hex-mode).
public enum HexPasteParser {
    /// Output buffer size flushed per chunk when streaming into the add buffer.
    public static let defaultStreamChunkSize = 1 * 1024 * 1024
    /// Input-byte stride between cancellation and progress checks.
    private static let progressCheckStride = 65_536
    /// Maximum UTF-8 window decoded when isolating a single grapheme cluster.
    private static let graphemeWindowBytes = 64

    public enum Failure: Error, Equatable, LocalizedError {
        case empty
        case invalidHex
        case unencodable(Character)
        case tooLarge
        case runsPastEnd
        case invalidUTF8

        public var errorDescription: String? {
            switch self {
            case .empty: return "There are no bytes to paste"
            case .invalidHex: return "Paste requires pairs of hex digits"
            case .unencodable(let character):
                return "“\(character)” cannot be pasted in this text encoding"
            case .tooLarge: return "Paste exceeds the \(HexCopy.maxBytes)-byte limit"
            case .runsPastEnd: return "The paste would run past the end of the file"
            case .invalidUTF8: return "Clipboard text is not valid UTF-8"
            }
        }
    }

    /// Refuses the whole input on malformed hex, an unrepresentable text character,
    /// or more than `HexCopy.maxBytes` decoded bytes. Separators occur between pairs.
    public static func parse(_ input: String, as format: HexCopy.Format) throws -> Data {
        let bytes: Data
        switch format {
        case .hex: bytes = try hex(input)
        case .text(let encoding): bytes = try text(input, encoding: encoding)
        }
        guard !bytes.isEmpty else { throw Failure.empty }
        return bytes
    }

    /// Streams raw UTF-8 `input` into bounded `chunkSize` decoded byte chunks without
    /// imposing `HexCopy.maxBytes` or allocating a full decoded buffer in memory.
    /// When `maxBytes` is non-nil (overwrite mode), throws `Failure.runsPastEnd` as soon
    /// as decoded output would exceed `maxBytes`. Returns the total decoded byte count.
    @discardableResult
    public static func streamParse(
        _ input: Data, as format: HexCopy.Format, maxBytes: UInt64? = nil,
        chunkSize: Int = defaultStreamChunkSize,
        isCancelled: () -> Bool = { false },
        onProgress: (Double) -> Void = { _ in },
        onChunk: (Data) throws -> Void
    ) throws -> UInt64 {
        let effectiveChunk = max(1, chunkSize)
        let total: UInt64
        switch format {
        case .hex:
            total = try streamHex(
                input, maxBytes: maxBytes, chunkSize: effectiveChunk,
                isCancelled: isCancelled, onProgress: onProgress, onChunk: onChunk)
        case .text(let encoding):
            total = try streamText(
                input, encoding: encoding, maxBytes: maxBytes, chunkSize: effectiveChunk,
                isCancelled: isCancelled, onProgress: onProgress, onChunk: onChunk)
        }
        guard total > 0 else { throw Failure.empty }
        onProgress(1)
        return total
    }

    private static func hex(_ input: String) throws -> Data {
        var bytes = Data()
        bytes.reserveCapacity(min(input.utf8.count / 2, HexCopy.maxBytes))
        var scalars = input.unicodeScalars.makeIterator()
        while var high = scalars.next() {
            if high.properties.isWhitespace || high == "," { continue }
            var low = scalars.next()
            if high == "0", low == "x" || low == "X" {
                guard let digit = scalars.next() else { throw Failure.invalidHex }
                high = digit
                low = scalars.next()
            }
            guard let highDigit = hexDigit(high), let low, let lowDigit = hexDigit(low) else {
                throw Failure.invalidHex
            }
            guard bytes.count < HexCopy.maxBytes else { throw Failure.tooLarge }
            bytes.append(highDigit << 4 | lowDigit)
        }
        return bytes
    }

    private static func streamHex(
        _ input: Data, maxBytes: UInt64?, chunkSize: Int,
        isCancelled: () -> Bool, onProgress: (Double) -> Void, onChunk: (Data) throws -> Void
    ) throws -> UInt64 {
        try input.withUnsafeBytes { raw in
            let count = raw.count
            guard count > 0 else { return 0 }
            var index = 0
            var out = Data()
            out.reserveCapacity(min(chunkSize, max(1, count / 2)))
            var totalWritten: UInt64 = 0
            var nextCheck = progressCheckStride

            while let first = try nextScalar(in: raw, index: &index, error: .invalidHex) {
                if index >= nextCheck {
                    if isCancelled() { throw CancellationError() }
                    onProgress(Double(index) / Double(count))
                    nextCheck = index + progressCheckStride
                }
                if first == "," || isWhitespace(first) { continue }
                var high = first
                var low = try nextScalar(in: raw, index: &index, error: .invalidHex)
                if high == "0", low == "x" || low == "X" {
                    guard let digit = try nextScalar(in: raw, index: &index, error: .invalidHex)
                    else { throw Failure.invalidHex }
                    high = digit
                    low = try nextScalar(in: raw, index: &index, error: .invalidHex)
                }
                guard let highDigit = hexDigit(high), let low, let lowDigit = hexDigit(low) else {
                    throw Failure.invalidHex
                }
                if let maxBytes, totalWritten >= maxBytes { throw Failure.runsPastEnd }
                out.append(highDigit << 4 | lowDigit)
                totalWritten += 1
                if out.count >= chunkSize {
                    if isCancelled() { throw CancellationError() }
                    try onChunk(out)
                    out.removeAll(keepingCapacity: true)
                    onProgress(Double(index) / Double(count))
                }
            }
            if !out.isEmpty {
                if isCancelled() { throw CancellationError() }
                try onChunk(out)
            }
            return totalWritten
        }
    }

    private static func streamText(
        _ input: Data, encoding: HexViewOptions.TextEncoding, maxBytes: UInt64?, chunkSize: Int,
        isCancelled: () -> Bool, onProgress: (Double) -> Void, onChunk: (Data) throws -> Void
    ) throws -> UInt64 {
        try input.withUnsafeBytes { raw in
            let count = raw.count
            guard count > 0 else { return 0 }
            var index = 0
            var out = Data()
            out.reserveCapacity(min(chunkSize, count))
            var totalWritten: UInt64 = 0
            var nextCheck = progressCheckStride

            let asciiIdentity = encoding == .ascii || encoding == .latin1 || encoding == .utf8
            while index < count {
                if index >= nextCheck {
                    if isCancelled() { throw CancellationError() }
                    onProgress(Double(index) / Double(count))
                    nextCheck = index + progressCheckStride
                }
                let b0 = raw[index]
                if asciiIdentity, b0 >= 0x20, b0 <= 0x7E,
                    index + 1 == count || raw[index + 1] < 0x80
                {
                    if let maxBytes, totalWritten >= maxBytes { throw Failure.runsPastEnd }
                    out.append(b0)
                    totalWritten += 1
                    index += 1
                } else if encoding == .latin1,
                    let (byte, nextIndex) = standaloneLatin1Byte(in: raw, at: index)
                {
                    if let maxBytes, totalWritten >= maxBytes { throw Failure.runsPastEnd }
                    out.append(byte)
                    totalWritten += 1
                    index = nextIndex
                } else {
                    let (character, utf8Length) = try decodeFirstCharacter(in: raw, at: index)
                    guard let encoded = encoding.encodedBytes(for: character) else {
                        throw Failure.unencodable(character)
                    }
                    let encodedCount = UInt64(encoded.count)
                    if let maxBytes, totalWritten + encodedCount > maxBytes {
                        throw Failure.runsPastEnd
                    }
                    out.append(encoded)
                    totalWritten += encodedCount
                    index += utf8Length
                }
                if out.count >= chunkSize {
                    if isCancelled() { throw CancellationError() }
                    try onChunk(out)
                    out.removeAll(keepingCapacity: true)
                    onProgress(Double(index) / Double(count))
                }
            }
            if !out.isEmpty {
                if isCancelled() { throw CancellationError() }
                try onChunk(out)
            }
            return totalWritten
        }
    }

    /// Fast path for a 2-byte UTF-8 Latin-1 scalar (U+00A0…U+00FF) that is not followed by
    /// a combining mark (followed by EOF, an ASCII byte, or another U+00A0…U+00FF scalar).
    private static func standaloneLatin1Byte(
        in raw: UnsafeRawBufferPointer, at index: Int
    ) -> (UInt8, Int)? {
        guard let (byte, next) = latin1ScalarByte(in: raw, at: index) else { return nil }
        if next == raw.count || raw[next] < 0x80 || latin1ScalarByte(in: raw, at: next) != nil {
            return (byte, next)
        }
        return nil
    }

    private static func latin1ScalarByte(
        in raw: UnsafeRawBufferPointer, at index: Int
    ) -> (UInt8, Int)? {
        guard index + 1 < raw.count else { return nil }
        let b0 = raw[index]
        let b1 = raw[index + 1]
        if b0 == 0xC2, b1 >= 0xA0, b1 <= 0xBF { return (b1, index + 2) }
        if b0 == 0xC3, b1 >= 0x80, b1 <= 0xBF { return (b1 &+ 0x40, index + 2) }
        return nil
    }

    /// Decodes the grapheme cluster starting at `index` from a bounded UTF-8 window so
    /// combining marks and astral characters match `HexViewOptions.TextEncoding.byte(for:)`.
    private static func decodeFirstCharacter(
        in raw: UnsafeRawBufferPointer, at index: Int
    ) throws -> (Character, Int) {
        let maxWindow = min(raw.count - index, graphemeWindowBytes)
        var sliceEnd = index + maxWindow
        // Back off any trailing incomplete UTF-8 sequence at the window boundary.
        if sliceEnd < raw.count {
            while sliceEnd > index, (raw[sliceEnd] & 0xC0) == 0x80 {
                sliceEnd -= 1
            }
        }
        guard sliceEnd > index else { throw Failure.invalidUTF8 }
        let slice = UnsafeBufferPointer(
            start: raw.baseAddress!.assumingMemoryBound(to: UInt8.self) + index,
            count: sliceEnd - index)
        guard let text = String(bytes: slice, encoding: .utf8), let first = text.first else {
            throw Failure.invalidUTF8
        }
        return (first, first.utf8.count)
    }

    private static func nextScalar(
        in raw: UnsafeRawBufferPointer, index: inout Int, error: Failure
    ) throws -> Unicode.Scalar? {
        guard index < raw.count else { return nil }
        let b0 = raw[index]
        if b0 < 0x80 {
            index += 1
            return Unicode.Scalar(b0)
        }
        let codePoint: UInt32
        let length: Int
        if (b0 & 0xE0) == 0xC0 {
            guard index + 1 < raw.count else { throw error }
            let b1 = raw[index + 1]
            guard (b1 & 0xC0) == 0x80 else { throw error }
            codePoint = (UInt32(b0 & 0x1F) << 6) | UInt32(b1 & 0x3F)
            guard codePoint >= 0x80 else { throw error }
            length = 2
        } else if (b0 & 0xF0) == 0xE0 {
            guard index + 2 < raw.count else { throw error }
            let b1 = raw[index + 1], b2 = raw[index + 2]
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80 else { throw error }
            codePoint =
                (UInt32(b0 & 0x0F) << 12) | (UInt32(b1 & 0x3F) << 6) | UInt32(b2 & 0x3F)
            guard codePoint >= 0x800, !(0xD800...0xDFFF).contains(codePoint) else { throw error }
            length = 3
        } else if (b0 & 0xF8) == 0xF0 {
            guard index + 3 < raw.count else { throw error }
            let b1 = raw[index + 1], b2 = raw[index + 2], b3 = raw[index + 3]
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80, (b3 & 0xC0) == 0x80 else {
                throw error
            }
            codePoint =
                (UInt32(b0 & 0x07) << 18) | (UInt32(b1 & 0x3F) << 12) | (UInt32(b2 & 0x3F) << 6)
                | UInt32(b3 & 0x3F)
            guard codePoint >= 0x10000, codePoint <= 0x10FFFF else { throw error }
            length = 4
        } else {
            throw error
        }
        guard let scalar = Unicode.Scalar(codePoint) else { throw error }
        index += length
        return scalar
    }

    private static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value < 0x80 {
            return scalar.value == 0x20 || (scalar.value >= 0x09 && scalar.value <= 0x0D)
        }
        return scalar.properties.isWhitespace
    }

    private static func hexDigit(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar.value {
        case 0x30...0x39: return UInt8(scalar.value - 0x30)
        case 0x41...0x46: return UInt8(scalar.value - 0x41 + 10)
        case 0x61...0x66: return UInt8(scalar.value - 0x61 + 10)
        default: return nil
        }
    }

    private static func text(_ input: String, encoding: HexViewOptions.TextEncoding) throws -> Data
    {
        var bytes = Data()
        bytes.reserveCapacity(min(input.utf8.count, HexCopy.maxBytes))
        for character in input {
            guard let encoded = encoding.encodedBytes(for: character) else {
                throw Failure.unencodable(character)
            }
            guard bytes.count + encoded.count <= HexCopy.maxBytes else { throw Failure.tooLarge }
            bytes.append(encoded)
        }
        return bytes
    }
}
