import Foundation

/// Layout of a Markdown editor tab (D-e, docs/spec/editors.md).
public enum MarkdownLayout: String, Codable, Equatable, Sendable, CaseIterable {
    case source
    case split
    case preview
}

/// Computes minimal DOM patch plans for `MarkdownPreviewView`.
enum MarkdownPreviewPatch {
    enum Plan: Equatable, Sendable {
        case none
        case patchBlocks([(id: String, html: String)])
        case replaceAll(String)

        static func == (lhs: Plan, rhs: Plan) -> Bool {
            switch (lhs, rhs) {
            case (.none, .none): true
            case (.replaceAll(let a), .replaceAll(let b)): a == b
            case (.patchBlocks(let a), .patchBlocks(let b)):
                a.count == b.count && zip(a, b).allSatisfy { $0.id == $1.id && $0.html == $1.html }
            default: false
            }
        }
    }

    static let maxPatchedBlocks = 64

    static func plan(from old: [MarkdownHTML.Block], to new: [MarkdownHTML.Block]) -> Plan {
        if old == new { return .none }
        guard old.count == new.count else {
            return .replaceAll(new.map(\.html).joined(separator: "\n"))
        }
        var changed: [(id: String, html: String)] = []
        for (oldBlock, newBlock) in zip(old, new) where oldBlock != newBlock {
            changed.append((id: newBlock.id, html: newBlock.html))
            if changed.count > maxPatchedBlocks {
                return .replaceAll(new.map(\.html).joined(separator: "\n"))
            }
        }
        return changed.isEmpty ? .none : .patchBlocks(changed)
    }
}
