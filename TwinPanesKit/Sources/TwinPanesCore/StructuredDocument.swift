import Foundation

/// Semantic token categories emitted by structured format tokenizers (D61,
/// docs/spec/browser.md#preview-pane-and-quick-view).
public enum SyntaxTokenKind: CaseIterable, Equatable, Sendable {
    case key, string, number, keyword, comment, tag, attribute, punctuation, header, columnAlt
}

/// A syntax-highlighted range in UTF-16 code units for direct `NSAttributedString` application.
public struct SyntaxToken: Equatable, Sendable {
    public let range: NSRange
    public let kind: SyntaxTokenKind

    public init(range: NSRange, kind: SyntaxTokenKind) {
        self.range = range
        self.kind = kind
    }
}

/// Decoded and optionally formatted/tokenized content for Quick View (D61).
public struct StructuredDocument: Equatable, Sendable {
    public let text: String
    public let tokens: [SyntaxToken]
    public let isPrettified: Bool
    public let isTruncated: Bool
    public let notice: String?

    public init(
        text: String, tokens: [SyntaxToken] = [], isPrettified: Bool = false,
        isTruncated: Bool = false, notice: String? = nil
    ) {
        self.text = text
        self.tokens = tokens
        self.isPrettified = isPrettified
        self.isTruncated = isTruncated
        self.notice = notice
    }
}

/// Bounded, O(1)-size-checked loader for structured and plain-text Quick View files
/// (D61, docs/spec/browser.md#preview-pane-and-quick-view).
public enum StructuredPreviewLoader {
    public static let maxPrettyBytes = 2 * 1024 * 1024
    public static let maxPrefixBytes = 128 * 1024

    /// Loads `url` with an O(1) size check so multi-GB files only read `maxPrefixBytes`.
    /// Runs synchronously; call off `@MainActor`.
    public static func load(
        url: URL, format: StructuredFormat?, pretty: Bool,
        maxPrettyBytes: Int = maxPrettyBytes, maxPrefixBytes: Int = maxPrefixBytes
    ) throws -> StructuredDocument {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let fileSize = Int64(info.st_size)
        let isTruncated = fileSize > Int64(maxPrettyBytes)
        let rawData =
            try handle.read(upToCount: max(0, isTruncated ? maxPrefixBytes : maxPrettyBytes))
            ?? Data()

        let text: String
        let notice: String?
        if isTruncated {
            text = trimToLineBoundary(decodeText(trimIncompleteTrailingSequence(rawData)))
            let prefixStr = ByteCountFormatter.string(
                fromByteCount: Int64(rawData.count), countStyle: .file)
            let totalStr = ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
            notice =
                "Showing first \(prefixStr) of \(totalStr) — open in Hex or Editor for full file"
        } else {
            text = decodeText(rawData)
            notice = nil
        }

        if pretty && format == .json {
            let formatted = JSONFormatter.format(text, isTruncated: isTruncated)
            return StructuredDocument(
                text: formatted.text, tokens: formatted.tokens,
                isPrettified: formatted.isPrettified, isTruncated: isTruncated,
                notice: isTruncated ? notice : formatted.notice)
        }
        if let format, format == .xml || format == .plist {
            let formatted = XMLFormatter.format(
                data: rawData, text: text, format: format, pretty: pretty,
                isTruncated: isTruncated)
            return StructuredDocument(
                text: formatted.text, tokens: formatted.tokens,
                isPrettified: formatted.isPrettified, isTruncated: isTruncated,
                notice: formatted.notice ?? notice)
        }
        if pretty, format == .csv || format == .tsv {
            let delimiter: Character = format == .tsv ? "\t" : ","
            let formatted = DelimitedFormatter.format(
                text, delimiter: delimiter, isTruncated: isTruncated)
            return StructuredDocument(
                text: formatted.text, tokens: formatted.tokens,
                isPrettified: formatted.isPrettified, isTruncated: isTruncated,
                notice: isTruncated ? notice : formatted.notice)
        }
        let tokens: [SyntaxToken] =
            switch (pretty, format) {
            case (true, .properties): PropertiesTokenizer.tokenize(text)
            case (true, .yaml): YAMLTokenizer.tokenize(text)
            case (true, .toml): TOMLTokenizer.tokenize(text)
            default: []
            }
        return StructuredDocument(
            text: text, tokens: tokens, isPrettified: false, isTruncated: isTruncated,
            notice: notice)
    }

    /// The last `maxPrefixBytes` of `url`, from the start of a line, for a followed file
    /// (docs/spec/browser.md#preview-pane-and-quick-view). The same bounded read whatever
    /// the file's size. Runs synchronously; call off `@MainActor`.
    public static func loadTail(
        url: URL, maxPrefixBytes: Int = maxPrefixBytes
    ) throws -> StructuredDocument {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
        let mark = try handle.read(upToCount: utf16MarkByteCount) ?? Data()
        let isUTF16 = mark == Data([0xFE, 0xFF]) || mark == Data([0xFF, 0xFE])

        var start = fileSize - min(fileSize, UInt64(maxPrefixBytes))
        if isUTF16 { start -= start % UInt64(utf16MarkByteCount) }
        try handle.seek(toOffset: start)
        var data = try handle.read(upToCount: maxPrefixBytes + utf16MarkByteCount) ?? Data()
        guard start > 0 else {
            return StructuredDocument(text: decodeText(droppingPartialCharacter(data)))
        }
        // A UTF-16 tail needs the mark to be read as one; its first line is cut below.
        if isUTF16 {
            data = mark + data
        } else if let newline = data.dropLast().firstIndex(of: UInt8(ascii: "\n")) {
            data = Data(data[data.index(after: newline)...])
        } else {
            data = Data(data.drop { $0 & 0xC0 == 0x80 })
        }
        var text = decodeText(droppingPartialCharacter(data))
        if isUTF16, let newline = text.dropLast().firstIndex(where: \.isNewline) {
            text = String(text[text.index(after: newline)...])
        }
        let shown = ByteCountFormatter.string(
            fromByteCount: Int64(maxPrefixBytes), countStyle: .file)
        let total = ByteCountFormatter.string(
            fromByteCount: Int64(clamping: fileSize), countStyle: .file)
        return StructuredDocument(
            text: text, isTruncated: true, notice: "Following the last \(shown) of \(total)")
    }

    private static let utf16MarkByteCount = 2

    /// Without a character the writer has only partly written, which would otherwise have
    /// the whole tail read as Latin-1. Bytes that are not UTF-8 either way are left alone.
    private static func droppingPartialCharacter(_ data: Data) -> Data {
        let trimmed = trimIncompleteTrailingSequence(data)
        let isUTF16 = data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE])
        return isUTF16 || String(data: trimmed, encoding: .utf8) != nil ? trimmed : data
    }

    /// Decodes text bytes handling UTF-8 BOM, UTF-16LE/BE BOM, valid UTF-8, and Latin-1 fallback.
    public static func decodeText(_ data: Data) -> String {
        let boms: [([UInt8], String.Encoding)] = [
            ([0xEF, 0xBB, 0xBF], .utf8), ([0xFE, 0xFF], .utf16BigEndian),
            ([0xFF, 0xFE], .utf16LittleEndian),
        ]
        for (bom, enc) in boms where data.starts(with: bom) {
            if let s = String(data: data.dropFirst(bom.count), encoding: enc) { return s }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func trimIncompleteTrailingSequence(_ data: Data) -> Data {
        guard !data.isEmpty else { return data }
        let isUTF16BigEndian = data.starts(with: [0xFE, 0xFF])
        if isUTF16BigEndian || data.starts(with: [0xFF, 0xFE]) {
            let codeUnitBytes = MemoryLayout<UInt16>.size
            let aligned = data.prefix(data.count - data.count % codeUnitBytes)
            let lastUnitStart = aligned.endIndex - codeUnitBytes
            let firstByte = UInt16(aligned[lastUnitStart])
            let secondByte = UInt16(aligned[lastUnitStart + 1])
            let lastUnit =
                isUTF16BigEndian
                ? (firstByte << UInt8.bitWidth) | secondByte
                : (secondByte << UInt8.bitWidth) | firstByte
            let highSurrogates: ClosedRange<UInt16> = 0xD800...0xDBFF
            return highSurrogates.contains(lastUnit) ? aligned.dropLast(codeUnitBytes) : aligned
        }
        let start = data.startIndex
        var (end, cont) = (data.count, 0)
        while end > 0 && cont < 3 && (data[start + end - 1] & 0xC0) == 0x80 {
            end -= 1
            cont += 1
        }
        guard end > 0 else { return data }
        let lead = data[start + end - 1]
        let expected = lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : lead < 0xF8 ? 4 : 0
        return (lead >= 0xC0 && cont + 1 < expected) ? data.prefix(end - 1) : data
    }

    private static func trimToLineBoundary(_ text: String) -> String {
        guard let newline = text.lastIndex(where: { $0.isNewline }) else { return text }
        return String(text[..<newline])
    }
}
