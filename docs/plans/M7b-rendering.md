# M7b follow-up: full-content structured viewer rendering

_Status: proposed; implementation requires plan review. The maintainer chose to retain
full display rather than lower the display budget (2026-11-28)._

## Context and evidence

[The M7b review](../reviews/M7b.md), issue 8, requested rendering coverage beyond the
four-byte cursor-sweep fixtures. Two real files exposed P1 main-thread stalls:

- Near-limit JSON: a payload string with `maxPrettyBytes - 4 KiB` ASCII characters.
- Token-rich JSON: 4,096 small objects in an array, followed by a unique marker.

Measured main-thread CPU gaps on the development Mac:

| Renderer configuration | Near-limit JSON | Token-rich JSON |
|---|---:|---:|
| Existing NSTextView | 4,522 ms | 451 ms |
| TextKit 2-backed NSTextView experiment | 4,392 ms | 658 ms |

The calibrated limits in those runs were 130–141 ms. Attributed-text construction took
only 0.6 ms for the near-limit file and 23.3 ms for the token-rich file. The expensive
work followed in native text layout. Noncontiguous layout, disabling background layout,
and size-based wrapping also failed the gate. These experiments are not shipped.

The pending smoke patch is retained locally at
`build/review-m7b/issue8-pending.patch`. It is a reproduction artifact, not a disabled
test committed to the suite. The fixture definitions above make the problem reproducible
without that local artifact.

## Required behavior

- Preserve D61's full-content display up to the existing 2 MiB read threshold. Do not
  shorten the displayed document to make the performance gate pass.
- Keep the 128 KiB bounded-prefix behavior for larger files and the existing JSON
  formatting/output budgets. Retain notices and exact decoded/formatted text.
- Keep Pretty and Text selectable and copyable, with horizontal scrolling for wide
  structured output and wrapping for plain text where already supported.
- Preserve semantic appearance-adaptive coloring without rereading or reparsing files.
- Keep QuickView read-only; never create an EditorSession. Preserve F3/F4, responder
  routing, format overrides, generation cancellation, and security-scope lifetimes.
- All AppKit/view state stays on the main actor. Drawing and layout never wait for
  file I/O or full-document analysis (§3). No external dependencies or entitlement changes.

## Proposed design

Use a virtualized read-only AppKit text surface for structured previews, following the
existing HexView pattern. Keep the full StructuredDocument as the source of truth; do
not attach it wholesale to NSTextStorage.

1. Build a newline/UTF-16 offset index off the main actor. Keep original text, tokens,
   logical lines and selection offsets separate from view geometry.
2. Split pathological logical lines into bounded layout fragments without inserting
   characters into the source text. Fragment boundaries must not split surrogate pairs.
   Prototype combining marks, emoji and bidirectional text before fixing the boundary
   rules; preserving copy text alone is not sufficient to establish rendering correctness.
3. Use a small fixed pool for platform text shaping of requested fragments. Prioritize
   visible fragments and discard superseded generations before expensive work.
   Resolve AppKit theme/font settings into immutable values on the main actor first.
   Validate the platform shaping API's threading and ownership requirements in the
   prototype; do not assume mutable text layout objects are Sendable.
4. Return immutable geometry/glyph snapshots or ready drawing tiles. Bound the cache by
   bytes and use synchronous lock-protected lookup where drawing cannot await. Drawing
   touches only visible fragments and never scans the full text or token array.
5. Use NSScrollView with a virtual document extent. Compute line/fragment geometry and
   horizontal extents off the main actor, including long unbroken lines. Do not require
   complete layout before the first screen can appear.
6. Represent selection in original UTF-16 offsets. Support click/drag, shift selection,
   double-click word selection, keyboard movement, Select All and Copy. Copy reads the
   full source model even when selection extends beyond cached fragments.

The prototype must establish bounded main-thread work, stable scrolling and exact
selection mapping before this design is accepted. Measure CSV/TSV alignment expansion
and dense-token documents too; do not replace the current input cap with an unsupported
claim that formatted output always has the same size.

Accessibility and localization remain outside this milestone (D19), while selection,
layout and text state remain separable for future support.

## Commit sequence

Each step is a complete logical change with passing required checks. Aim for at most
250 changed lines and never exceed 350; subdivide implementation steps further if needed.
Use interface → failing tests → implementation for each new component; never commit stubs.

1. **P1, prototype and decision:** demonstrate bounded background fragment layout on
   both failing fixtures, plus long Unicode lines. Record CPU/memory measurements and
   validate the shaping/threading contract. Update this plan before production integration.
2. **P1, indexed text and selection:** implement the immutable index and selection
   operations with pure Swift Testing cases for Unicode boundaries and offscreen ranges.
3. **P1, layout/cache coordination:** implement bounded jobs, generation cancellation,
   immutable results and byte-budgeted cache behavior with deterministic test doubles.
4. **P1, virtual surface:** implement visible-fragment drawing and scroll geometry;
   verify native real-window layout. Keep it unselected in production until complete.
5. **P1, interaction and wiring:** add copy/selection/responder behavior and switch
   StructuredTextViewController to the complete surface. Keep the compact Preview Pane
   unchanged. Remove the legacy text path only when equivalent behavior is verified.
6. **P2, smoke and docs:** land the two failing fixture gates with unique completion
   markers, plus large-file, Unicode, appearance, selection and copy checks. Update
   PLAN.md, README.md and DEVELOPMENT.md around the resulting implementation.

## Verification and acceptance

Run every required AGENTS.md check after the final edit and before every code commit.
Save Swift Testing logs and check all process summaries.

- The calibrated smoke gate includes loading, formatting, background shaping, visible
  drawing and settlement on unique content for both fixtures, without forcing view frames.
- Both fixtures display in full and pass the main-thread CPU gate. Never raise the
  threshold, hide a failure, or reduce display content to satisfy it.
- Measure before/after CPU gaps and peak memory on the same machine. Check vertical
  dense-token output and wide single-line output separately.
- A sandboxed real-file copy test selects across uncached fragments, copies through
  the responder chain and compares the full copied text to the model.
- Deterministic tests hold workers to prove cancellation, stale-result ordering, scope
  retention/release, cache eviction and error behavior without wall-clock sleeps.
- Test appearance changes while content is loaded and while jobs are pending, with no
  additional file reads. Include UTF-16, emoji, combining marks and bidirectional text.
- Preserve the 1,000-file sweep, zero sessions/FD-leak assertions, and the existing
  4 GiB bounded-reader behavior.
- CI must pass on macOS 15, 26 and 27. Local macOS 27 results do not prove the older
  platforms; no push or remote CI rerun is authorized by this plan alone.

## Current disposition

Issue 8 is planned, not fixed. The shipping viewer retains full content and the measured
near-limit layout stall remains. The display-limit alternative was rejected by the
maintainer; implementation of this larger redesign is separate from the completed
M7b review fixes and CI corrections.

