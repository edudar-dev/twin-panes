import Foundation

public enum StreamInsertError: Error, Equatable, CustomStringConvertible {
    /// The chosen file has zero bytes to insert.
    case emptyFile(String)

    public var description: String {
        switch self {
        case .emptyFile(let name): return "“\(name)” is empty"
        }
    }
}

extension SpanRewrite {
    /// Streams all bytes from `source` into the add buffer in bounded `chunkSize` chunks
    /// using uncached sequential reads (`readSequential`), checking `availableSpace` before
    /// writing and reporting progress. Throws `StreamInsertError.emptyFile` for empty input,
    /// `SpanRewriteError.notEnoughSpace` when the bytes don't fit, `CancellationError` on
    /// cancellation, or `ByteSourceError` / `AddBufferError` on read/write failure.
    public func writeFile(
        from source: any ByteReading, name: String = "",
        cancellation: SearchCancellation = .init(),
        progress: Progress? = nil
    ) throws -> Written {
        let total = source.length
        guard total > 0 else { throw StreamInsertError.emptyFile(name) }
        return try write(
            expectedLength: total, cancellation: cancellation, progress: progress
        ) { writer in
            var offset: UInt64 = 0
            while offset < total {
                if cancellation.isCancelled { throw CancellationError() }
                let end = min(total, offset + UInt64(chunkSize))
                try autoreleasepool {
                    let chunk = try source.readSequential(offset..<end)
                    guard UInt64(chunk.count) == end - offset else {
                        throw ByteSourceError.truncated(
                            expected: end, available: offset + UInt64(chunk.count))
                    }
                    try writer.append(chunk)
                }
                offset = end
                writer.reportProgress(Double(offset) / Double(total))
            }
        }
    }

    /// Opens `url` as a regular-file `ByteSource` and streams its bytes into the add buffer.
    public func writeFile(
        at url: URL, cancellation: SearchCancellation = .init(),
        progress: Progress? = nil
    ) throws -> Written {
        let source = try ByteSource(url: url)
        return try writeFile(
            from: source, name: url.lastPathComponent,
            cancellation: cancellation, progress: progress)
    }
}
