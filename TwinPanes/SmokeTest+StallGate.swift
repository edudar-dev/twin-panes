import AppKit
import BrowserKit
import TwinPanesCore

/// Checks that the main thread never works longer than the stall limit between two
/// heartbeats while `body` runs, the limit measured again for each check and scaled to
/// this machine (docs/DEVELOPMENT.md#test, #150). Gaps it spent waiting for a core are
/// printed, not counted. Used by the big-folder and file-operation checks.
@MainActor
final class StallGate {
    private let smoke: SmokeTest
    private let heart = Heartbeat()
    /// The app's timed steps while a check ran, printed for a check that fails.
    let recorder = StepRecorder()
    // The table-rows workload's window, made once: making one waits on the window server.
    private let referenceWindow = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled],
        backing: .buffered, defer: false)

    init(smoke: SmokeTest) {
        self.smoke = smoke
        referenceWindow.isReleasedWhenClosed = false
        referenceWindow.level = AppDelegate.isolatedWindowLevel
    }

    func close() {
        StepTiming.recorder = nil
        referenceWindow.close()
    }

    func check(
        _ what: String, _ check: (Bool, String) -> Void, base: Duration = SmokeTest.stallBase,
        _ body: () async -> Void
    ) async {
        let (meter, limit) = await measure(what, base: base, body)
        let (wall, busy) = (
            SmokeTest.milliseconds(meter.worstWall), SmokeTest.milliseconds(meter.worstBusy)
        )
        if busy > limit {
            smoke.printSteps(recorder, from: meter.worstBusyEnd, lasting: meter.worstBusyWall)
        } else if wall > limit {
            // Not the app's work: on a shared machine, the main thread waited for a core.
            print("       the main thread waited; its busiest gap was under the limit")
        }
        let limitText = String(format: "%.0f", limit)
        check(busy <= limit, "\(what) never keeps the main thread busy over \(limitText) ms")
    }

    /// `base` seconds on the dev Mac, scaled by how much slower this machine runs the stall
    /// gate's reference work: a render that takes longer on a slower or shared runner is
    /// judged against a proportionally longer budget.
    func scaled(seconds base: Double) -> Double {
        let stall = autoreleasepool { SmokeTest.stallLimit(rowsIn: referenceWindow) }
        return base * stall.factor
    }

    /// Prints the main thread's gaps while `body` runs, and returns them with this
    /// machine's limit in milliseconds. For work that is reported but held to no limit.
    @discardableResult
    func measure(
        _ what: String, base: Duration = SmokeTest.stallBase, _ body: () async -> Void
    ) async -> (meter: GapMeter, limit: Double) {
        // Measured again for each check: a shared runner's speed changes as it runs.
        // Its leftovers (the table's layers, autoreleased objects) are cleared before the
        // check starts, so they don't count against it.
        let stall = autoreleasepool { SmokeTest.stallLimit(rowsIn: referenceWindow, base: base) }
        await smoke.settle(milliseconds: 100)
        recorder.reset()
        StepTiming.recorder = recorder
        defer { StepTiming.recorder = nil }
        heart.start()
        await body()
        let meter = heart.stop()
        print(
            String(
                format: "  info %@: worst main-thread gap %.1f ms; busiest %.1f ms on the CPU",
                what, SmokeTest.milliseconds(meter.worstWall),
                SmokeTest.milliseconds(meter.worstBusy)))
        return (meter, SmokeTest.milliseconds(stall.limit))
    }
}
