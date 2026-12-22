import Foundation

/// Cursor and selection over a file of `length` bytes. The cursor is a byte offset (0
/// for an empty file), or `length` itself when `includesEndPosition`. In overwrite mode
/// the cursor is a box on a byte and the selection runs from `anchor` to `cursor`, both
/// inclusive; in insert mode it is a bar before its byte and the selection excludes it,
/// as in a text editor (docs/spec/editors.md#hex-mode).
public struct HexSelection: Equatable, Sendable {
    public let length: UInt64
    public private(set) var anchor: UInt64 = 0
    public private(set) var cursor: UInt64 = 0
    /// Insert mode (D63, docs/spec/editors.md#hex-mode): the cursor is a bar that may also sit after
    /// the last byte, at `length`, and is not part of the selection. Switching keeps the
    /// selected bytes selected, and a lone cursor on its offset (clamped to the last byte
    /// when turned off).
    public var includesEndPosition: Bool {
        didSet {
            guard includesEndPosition != oldValue else { return }
            guard !isCursorOnly else {
                anchor = min(anchor, lastOffset)
                cursor = min(cursor, lastOffset)
                return
            }
            let isBackward = cursor < anchor
            select(Self.selectedBytes(anchor, cursor, length: length, cursorIsBar: oldValue))
            if isBackward { swap(&anchor, &cursor) }
        }
    }

    public init(length: UInt64, includesEndPosition: Bool = false) {
        self.length = length
        self.includesEndPosition = includesEndPosition
    }

    private var lastByte: UInt64 { length > 0 ? length - 1 : 0 }
    private var lastOffset: UInt64 { includesEndPosition ? length : lastByte }

    /// Anchor and cursor coincide: no selection beyond the cursor itself, so the edit
    /// commands act on the bytes around it (D62, docs/spec/editors.md#hex-mode).
    public var isCursorOnly: Bool { anchor == cursor }

    /// Selected bytes; empty only for an empty file or, in insert mode, a lone cursor.
    public var range: Range<UInt64> {
        Self.selectedBytes(anchor, cursor, length: length, cursorIsBar: includesEndPosition)
    }

    private static func selectedBytes(
        _ anchor: UInt64, _ cursor: UInt64, length: UInt64, cursorIsBar: Bool
    ) -> Range<UInt64> {
        let first = min(anchor, cursor), last = max(anchor, cursor)
        return cursorIsBar ? first..<last : first..<max(first, min(last + 1, length))
    }

    /// Moves the cursor to `offset`; `extending` keeps the anchor (shift-click,
    /// shift-arrow), otherwise the selection collapses to the cursor.
    public mutating func move(to offset: UInt64, extending: Bool = false) {
        cursor = min(offset, lastOffset)
        if !extending { anchor = cursor }
    }

    /// Moves the cursor by `delta` bytes, stopping at the ends of the file.
    public mutating func move(by delta: Int64, extending: Bool = false) {
        let target: UInt64
        if delta < 0 {
            target = cursor >= delta.magnitude ? cursor - delta.magnitude : 0
        } else {
            target = cursor &+ UInt64(delta) < cursor ? lastOffset : cursor + UInt64(delta)
        }
        move(to: target, extending: extending)
    }

    /// Selects `range` (clamped to the file), with the cursor on its last byte, or in
    /// insert mode just after it.
    public mutating func select(_ range: Range<UInt64>) {
        guard !range.isEmpty else { return move(to: range.lowerBound) }
        anchor = min(range.lowerBound, lastOffset)
        cursor = min(includesEndPosition ? range.upperBound : range.upperBound - 1, lastOffset)
    }

    public mutating func selectAll() {
        anchor = 0
        cursor = lastOffset
    }
}

/// Text for the pasteboard from a byte selection (docs/spec/editors.md#hex-mode).
public enum HexCopy {
    /// Copying more than this many bytes asks the user to save to a file instead:
    /// as hex it would be ~3 bytes of text per byte, about 48 MB here.
    public static let maxBytes = 16 * 1024 * 1024

    /// Raw pasteboard UTF-8 payloads larger than this stream off the main actor into the
    /// add buffer via `SpanRewrite` instead of decoding into an in-memory buffer.
    public static let streamPasteThreshold = 256 * 1024

    public enum Format: Sendable {
        /// "4F 2A 9C" — space-separated pairs.
        case hex
        /// The bytes as text in the view's encoding; undrawable bytes become ".".
        case text(HexViewOptions.TextEncoding)
    }

    public static func string(_ bytes: Data, as format: Format) -> String {
        switch format {
        case .hex:
            let digits = Array("0123456789ABCDEF".utf8)
            var out = [UInt8]()
            out.reserveCapacity(bytes.count * 3)
            for (index, byte) in bytes.enumerated() {
                if index > 0 { out.append(0x20) }
                out.append(digits[Int(byte >> 4)])
                out.append(digits[Int(byte & 0x0F)])
            }
            return String(decoding: out, as: UTF8.self)
        case .text(let encoding):
            return String(bytes.map { encoding.character(for: $0) ?? "." })
        }
    }
}
