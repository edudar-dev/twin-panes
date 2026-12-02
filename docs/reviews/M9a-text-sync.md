# Review: M9a text and session sync (steps 14 and 15)

Found by the step 15d invariant fuzz (D-e): after any sequence of text edits, hex
edits, undo, redo, mode switches and saves, the storage's string must equal the decoded
snapshot, and the byte map and `LineStarts` must match fresh ones. The fuzz ran six
encodings and found two failures. Both are fixed (A: `dccf79e`, B: `dd26589`); the
fuzz was committed after the fixes with the seeds that failed before them pinned as
regression cases, so it cannot pass by leaving failures out.

## Findings

### A. A text edit leaves adjacent invalid bytes as placeholders (P2)

- **Where:** `TextModeViewController.offerSingle` and `textDidChange` update the byte map
  and `LineStarts` for the edited range only.
- **Fails:** the file `E2 82 78 82` (a truncated sequence, `x`, a stray byte); delete the
  `x` in the text view. The file's bytes become `E2 82 82`, a valid `U+2082`, but the view
  keeps three placeholders instead of showing `₂`. A failing test reproduces it (its file
  is prefixed with valid UTF-8 so the detector picks UTF-8). The fuzz seeds first reported
  (4 and 24) did not reproduce with the committed runner, whose random stream differs;
  seeds 52, 54 and 57 of the invalid-bytes file fail before the fix and are pinned.
- **Why it matters:** the storage no longer equals the decoded snapshot, so later
  windows, maps and selections are computed against text that differs from a fresh decode.
- **Fix:** after an edit next to a placeholder, decode the neighbourhood again (the
  run of placeholders and the characters touching the edit) and replace that range, as the
  window path of step 15b does.

### B. UTF-16 storage differs from the decode near the end of the file (P2)

- **Where:** the same cause as A: nothing re-decodes around an edit beside a
  placeholder (`TextEditTranslator.translate`/`updateMap`, `TextModeViewController.
  offerSingle`/`textDidChange`); `appendFinalLineEnding` appends in the right place.
- **Fails:** after hex or session edits leave an odd trailing byte, typing at the end
  of the text pairs that byte with the first typed byte and shifts everything after it
  by one byte. Reduced: the file `FF FE 61 00 62` (UTF-16 LE) with an e acute typed at
  the end holds `a`, U+E962, U+0A00 and a new odd byte, but the view showed `a`, a
  placeholder, the typed character and a line feed. The bytes written were right; only
  the view disagreed. Seeds first reported (8, 11, 16) did not reproduce with the
  committed runner; seeds 10, 17, 18, 21 and 25 of both UTF-16 files fail before the fix
  and are pinned.
- **Why it matters:** the view and the file disagree about what is at the end of the
  file, and edits are mapped through the byte map, so a wrong map could write wrong
  bytes. Severity is provisional until the cause is known.

## Commit sequence

1. Reduce B to a minimal failing case (a pinned test): done.
2. Fix A with a shared neighbourhood re-decode helper (`dccf79e`), one commit.
3. Fix B with the same helper (`dd26589`), one commit.
4. Add the invariant fuzz with the seeds that failed before the fixes pinned, after a
   scratch run of seeds 1 to 60 at 150 operations over every file passed (420 cases).

## Known gaps

A multi-range edit (a multi-selection) is not re-decoded, so one that joins invalid bytes
can leave stale text; a window over `TextTreeDiff.cheapWindowByteCount` (1 MiB) keeps
the typed text. The re-decode runs synchronously on the main actor, on about eight units
for A and the typed text plus one byte for B. Scheduled in PLAN.md section 9 with step 23.
