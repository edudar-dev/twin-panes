/// How an editor tab shows its file (docs/plans/M9a.md, D-f): as decoded text, or as
/// bytes in the hex view.
public enum EditorMode: Sendable {
    case text
    case hex
}
