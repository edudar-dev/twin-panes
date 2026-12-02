import AppKit
import TextEditKit
import TwinPanesCore

/// What Text › Convert to UTF-8… does for the tab's text (docs/plans/M9a.md, D-h).
enum UTF8ConversionOffer: Equatable {
    /// The menu item is disabled: not in Text, nothing loaded, read-only or already UTF-8.
    case unavailable
    /// The command asks first; the file is read as this encoding.
    case offered(TextEncoding)
    /// The command says why it can't convert instead (the message).
    case refused(String)
}

/// Convert to UTF-8 as one undo step through the span rewrite (D-l).
extension EditorItem {
    static let utf8 = EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)

    static let utf16PlaceholderRefusal =
        "This UTF-16 file holds bytes that aren't text (a lone surrogate or an odd last byte). "
        + "In UTF-8 those bytes would read differently, so the file is not converted."

    /// Whether, and how, Convert to UTF-8 applies to the text the view shows now.
    var utf8ConversionOffer: UTF8ConversionOffer {
        guard mode == .text, canSave, utf8Conversion == nil, textRevision == contentRevision,
            case .loaded(let loaded) = controller.textController?.loadState,
            loaded.detection.encoding != .utf8
        else { return .unavailable }
        let isUTF16 = loaded.detection.encoding.singleByteTable == nil
        if isUTF16, loaded.byteMap.hasPlaceholders { return .refused(Self.utf16PlaceholderRefusal) }
        return .offered(loaded.detection.encoding)
    }

    /// Re-encodes the whole text as UTF-8 off the main actor, then swaps it in as one undo
    /// step; the status line follows the progress and says how it ended. Does nothing unless
    /// `utf8ConversionOffer` is `.offered`. The text view can't be edited meanwhile.
    func convertToUTF8() {
        guard case .offered = utf8ConversionOffer, let text = controller.textController,
            case .loaded(let loaded) = text.loadState
        else { return }
        let rewrite: SpanRewrite
        do {
            rewrite = try session.startSpanRewrite(of: 0..<session.length)
        } catch {
            return reportConversionFailure(error)
        }
        let conversion = UTF8Conversion(
            detection: loaded.detection, before: snapshot,
            selectionBefore: selectedBytesInText() ?? 0..<0)
        text.canEdit = false
        host?.showStatus(Self.convertingStatus(fraction: 0))
        utf8Conversion = Task { [weak self] in
            let progress: SpanRewrite.Progress = { fraction in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.host?.showStatus(Self.convertingStatus(fraction: fraction))
                    }
                }
            }
            let result: Result<SpanRewrite.Written, any Error>
            do {
                result = .success(
                    try await Searcher.run { token in
                        try rewrite.convertToUTF8(
                            from: conversion.detection, cancellation: token, progress: progress)
                    })
            } catch {
                result = .failure(error)
            }
            self?.finishConversion(conversion, result)
        }
    }

    private struct UTF8Conversion {
        let detection: EncodingDetection
        let before: EditSnapshot
        let selectionBefore: Range<UInt64>
    }

    private static func convertingStatus(fraction: Double) -> String {
        let percentScale = 100.0
        return "Converting to UTF-8… \(Int((fraction * percentScale).rounded()))%"
    }

    private func finishConversion(
        _ conversion: UTF8Conversion, _ result: Result<SpanRewrite.Written, any Error>
    ) {
        utf8Conversion = nil
        do {
            try session.finishSpanRewrite(
                try result.get(), selectionBefore: conversion.selectionBefore,
                selectionAfter: 0..<0)
            encodingOverride = nil
            noteConversion(
                from: conversion.before, fromEncoding: conversion.detection, to: snapshot,
                toEncoding: Self.utf8)
        } catch is CancellationError {
            host?.showStatus("Conversion to UTF-8 cancelled")
        } catch {
            reportConversionFailure(error)
        }
        controller.textController?.canEdit = canSave
        if mode == .text { syncTextWithSession() }
    }

    private func reportConversionFailure(_ error: any Error) {
        let message =
            error as? SpanRewriteError == .fileEdited
            ? "The file was edited; the conversion stopped" : "Convert to UTF-8 failed: \(error)"
        host?.showStatus(message)
        NSSound.beep()
    }
}
