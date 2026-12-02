# Review: M9a text and session sync (steps 14 and 15)

Found by the step 15d invariant fuzz (D-e): after any sequence of text edits, hex
edits, undo, redo, mode switches and saves, the storage's string must equal the decoded
snapshot, and the byte map and `LineStarts` must match fresh ones. The fuzz ran six
encodings and found two failures. Neither is fixed when this is written; the fuzz's
default seeds leave the failing ones out until the fixes land (the fuzz commit waits for
them, since a test that passes by leaving failures out must not be committed).

## Findings

### A. A text edit leaves adjacent invalid bytes as placeholders (P2)

- **Where:** `TextModeViewController.offerSingle` and `textDidChange` update the byte map
  and `LineStarts` for the edited range only.
- **Fails:** the file `E2 82 78 82` (a truncated sequence, `x`, a stray byte); delete the
  `x` in the text view. The file's bytes become `E2 82 82`, a valid `U+2082`, but the view
  keeps three placeholders instead of showing `₂`. Seeds 4 and 24 of the
  invalid-bytes file hit it; a 33-line failing test reproduces it.
- **Why it matters:** the storage no longer equals the decoded snapshot, so later
  windows, maps and selections are computed against text that differs from a fresh decode.
- **Fix:** after an edit next to a placeholder, decode the neighbourhood again (the
  run of placeholders and the characters touching the edit) and replace that range, as the
  window path of step 15b does.

### B. UTF-16 storage differs from the decode near the end of the file (P1 until reduced)

- **Where:** unknown. Suspects are `TextTreeDiff`'s window extent and the final line
  ending append (`appendFinalLineEnding`) when the file has an odd trailing byte.
- **Fails:** UTF-16 LE and BE seeds 8, 11 and 16 in a 150-operation run: after hex or
  session edits that change byte alignment, the last characters differ from a fresh
  decode near a lone surrogate or an odd trailing byte. Seeds 8 and 11 end with a
  composition commit and seed 16 with a typed Return. Not yet reduced.
- **Why it matters:** the view and the file disagree about what is at the end of the
  file, and edits are mapped through the byte map, so a wrong map could write wrong
  bytes. Severity is provisional until the cause is known.

## Commit sequence

1. Reduce B to a minimal failing case (a pinned test), then find the cause.
2. Fix B with its failing test, one commit.
3. Fix A with its failing test (`EditorTextAdjacentInvalidBytesTests`), one commit.
4. Add the invariant fuzz with every seed, the known-failing ones included, and a
   larger run of seeds checked locally before the commit.
