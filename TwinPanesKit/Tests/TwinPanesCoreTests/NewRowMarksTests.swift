import Testing

@testable import TwinPanesCore

private let fade = NewRowMarks.fadeDuration
private let gap = NewRowMarks.quietGap
/// Shorter than the quiet gap and longer than the time batches are merged within.
private let soon = 1.0
private let start = 100.0

@Suite struct NewRowMarksTests {
    private func separatorRows(_ marks: NewRowMarks, at now: Double) -> [UInt64] {
        marks.separators(at: now, reducingMotion: false).map(\.rows.lowerBound)
    }

    private func tintRows(_ marks: NewRowMarks, at now: Double) -> [Range<UInt64>] {
        marks.tints(at: now, reducingMotion: false).map(\.rows)
    }

    @Test func unseenRowsStayAtFullStrength() {
        var marks = NewRowMarks()
        marks.append(10..<20, at: start, isAttended: false)
        let later = start + 10 * fade
        marks.prune(at: later)
        #expect(
            marks.tints(at: later, reducingMotion: false) == [.init(rows: 10..<20, strength: 1)])
        #expect(separatorRows(marks, at: later) == [10])
    }

    @Test func seenRowsFadeAndGo() {
        var marks = NewRowMarks()
        marks.append(10..<20, at: start, isAttended: true)
        marks.see(0..<20, at: start)
        #expect(marks.tints(at: start + fade / 2, reducingMotion: false).map(\.strength) == [0.5])
        marks.prune(at: start + fade)
        #expect(marks.isEmpty)
    }

    @Test func reducedMotionKeepsFullStrengthThenDrops() {
        var marks = NewRowMarks()
        marks.append(10..<20, at: start, isAttended: true)
        marks.see(0..<20, at: start)
        #expect(marks.tints(at: start + fade / 2, reducingMotion: true).map(\.strength) == [1])
        #expect(marks.tints(at: start + fade, reducingMotion: true).isEmpty)
    }

    @Test func rowsOutOfViewWaitToBeSeen() {
        var marks = NewRowMarks()
        marks.append(10..<20, at: start, isAttended: true)
        marks.see(0..<10, at: start)
        marks.prune(at: start + fade)
        #expect(tintRows(marks, at: start + fade) == [10..<20])
        marks.see(15..<30, at: start + fade)
        // The tint has been seen and fades; the line above row 10 has not.
        marks.prune(at: start + 2 * fade)
        #expect(tintRows(marks, at: start + 2 * fade).isEmpty)
        #expect(separatorRows(marks, at: start + 2 * fade) == [10])
    }

    @Test func aSeparatorNeedsAQuietGap() {
        var marks = NewRowMarks()
        marks.append(10..<20, at: start, isAttended: true)
        marks.see(0..<40, at: start)
        marks.append(20..<30, at: start + soon, isAttended: true)
        marks.see(0..<40, at: start + soon)
        #expect(separatorRows(marks, at: start + soon) == [10])
        #expect(tintRows(marks, at: start + soon) == [10..<20, 20..<30])
        marks.append(30..<40, at: start + soon + gap, isAttended: true)
        // The first line has faded by now; the new one marks where writing took up again.
        #expect(separatorRows(marks, at: start + soon + gap) == [30])
    }

    @Test func continuousWritesKeepOneSeparatorAndDropEarlierTints() {
        var marks = NewRowMarks()
        var now = start
        let writes = 100
        for row in 0..<writes {
            now = start + Double(row) * 0.1
            marks.append(UInt64(row)..<UInt64(row + 1), at: now, isAttended: true)
            marks.see(0..<UInt64(row + 1), at: now)
            marks.prune(at: now)
        }
        #expect(separatorRows(marks, at: now).isEmpty)
        let oldest = tintRows(marks, at: now).first?.lowerBound ?? 0
        #expect(oldest >= UInt64(writes) - UInt64(fade / 0.1) - 5)
    }

    @Test func theFirstRowsMissedGetASeparator() {
        var marks = NewRowMarks()
        marks.append(0..<10, at: start, isAttended: true)
        marks.see(0..<10, at: start)
        marks.prune(at: start + fade)
        // Writing went on without a quiet gap, and then the window was left.
        marks.append(10..<20, at: start + soon, isAttended: true)
        marks.see(0..<20, at: start + soon)
        marks.append(20..<30, at: start + soon + soon, isAttended: false)
        marks.append(30..<40, at: start + soon + soon + soon, isAttended: false)
        #expect(separatorRows(marks, at: start + 3 * soon).contains(20))
        #expect(!separatorRows(marks, at: start + 3 * soon).contains(30))
    }

    @Test func unseenWritesDoNotPileUp() {
        var marks = NewRowMarks()
        for row in 0..<10_000 {
            marks.append(
                UInt64(row)..<UInt64(row + 1), at: start + Double(row), isAttended: false)
        }
        #expect(marks.tints(at: start + 10_000, reducingMotion: false).count <= 64)
        #expect(separatorRows(marks, at: start + 10_000).count <= 64)
    }

    @Test func aSeparatorNeverInViewLeavesNothingFading() {
        var marks = NewRowMarks()
        marks.append(0..<100, at: start, isAttended: true)
        marks.see(50..<100, at: start)
        #expect(marks.isFading(at: start))
        marks.prune(at: start + fade)
        #expect(!marks.isFading(at: start + fade) && !marks.isEmpty)
    }

    @Test func rowsUnseenWhenTheWindowIsLeftGetASeparator() {
        var marks = NewRowMarks()
        marks.append(0..<10, at: start, isAttended: true)
        marks.see(0..<10, at: start)
        // Below the view, and soon enough after for no separator of their own.
        marks.append(10..<20, at: start + soon, isAttended: true)
        marks.append(20..<30, at: start + soon + soon, isAttended: false)
        #expect(separatorRows(marks, at: start + soon + soon).contains(10))
    }

    @Test func theCapKeepsRowsNeverSeenMarked() {
        var marks = NewRowMarks()
        marks.append(0..<10, at: start, isAttended: true)
        // Its tint is seen and its separator never is.
        marks.see(5..<10, at: start)
        marks.prune(at: start + fade)
        let writes = 70
        for row in 0..<writes {
            marks.append(
                UInt64(10 + row)..<UInt64(11 + row), at: start + fade + Double(row) * gap,
                isAttended: false)
        }
        let now = start + fade + Double(writes) * gap
        #expect(tintRows(marks, at: now).first?.lowerBound == 10)
    }

    @Test func droppedTextMovesTheMarksUp() {
        var marks = NewRowMarks()
        marks.append(10..<20, at: start, isAttended: false)
        marks.dropFirst(15)
        #expect(tintRows(marks, at: start) == [0..<5])
        #expect(separatorRows(marks, at: start).isEmpty)
        marks.dropFirst(10)
        #expect(marks.isEmpty)
    }

    @Test func resetForgetsEverything() {
        var marks = NewRowMarks()
        marks.append(10..<20, at: start, isAttended: false)
        marks.reset()
        #expect(marks.isEmpty)
    }
}
