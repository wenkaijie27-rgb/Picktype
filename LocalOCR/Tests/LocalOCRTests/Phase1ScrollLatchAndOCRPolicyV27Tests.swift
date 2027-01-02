import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.7.0 Phase 1 · ScrollWarningLatch & Lossless Searchable PDF Basics")
struct Phase1ScrollLatchAndOCRPolicyV27Tests {
    @Test("ScrollWarningLatch enforces minimum dwell, pins while lost, and confirms recovery")
    func scrollWarningLatchLifecycle() {
        var latch = ScrollWarningLatch(minWarningDwellSeconds: 1.8, recoveryDisplaySeconds: 1.5)
        #expect(latch.banner == .stitching)
        #expect(latch.isEngineTrackingLost == false)

        // Lost tracking immediately activates warning banner
        latch.noteTrackingLost(at: 10.0)
        #expect(latch.banner == .tooFastPaused)
        #expect(latch.isEngineTrackingLost == true)

        // Immediate recovery 0.1s later MUST NOT dismiss the warning early
        latch.noteTrackingRecovered(at: 10.1)
        #expect(latch.isEngineTrackingLost == false)
        #expect(latch.banner == .tooFastPaused)
        let delay = latch.nextScheduledTransitionDelay(at: 10.1)
        #expect(delay != nil && abs(delay! - 1.7) < 0.01)

        // Before 1.8s elapses, tick keeps warning visible
        latch.tick(at: 11.5)
        #expect(latch.banner == .tooFastPaused)

        // At 1.8s elapsed, warning transitions cleanly to green recovery confirmation
        latch.tick(at: 11.8)
        #expect(latch.banner == .recovered)

        // Re-losing tracking during recovery immediately snaps back to orange warning
        latch.noteTrackingLost(at: 12.2)
        #expect(latch.banner == .tooFastPaused)
        #expect(latch.isEngineTrackingLost == true)

        // While tracking stays lost, warning stays pinned indefinitely
        latch.tick(at: 25.0)
        #expect(latch.banner == .tooFastPaused)
        #expect(latch.isEngineTrackingLost == true)

        // Recovering well after dwell switches straight to .recovered, then clears after 1.5s
        latch.noteTrackingRecovered(at: 26.0)
        #expect(latch.banner == .recovered)
        latch.tick(at: 27.4)
        #expect(latch.banner == .recovered)
        latch.tick(at: 27.5)
        #expect(latch.banner == .stitching)
        #expect(latch.nextScheduledTransitionDelay(at: 27.5) == nil)
    }

    @Test("ScrollWarningLatch.reset clears pinned state immediately")
    func scrollWarningLatchReset() {
        var latch = ScrollWarningLatch()
        latch.noteTrackingLost(at: 1.0)
        #expect(latch.banner == .tooFastPaused)
        latch.reset()
        #expect(latch.banner == .stitching)
        #expect(latch.isEngineTrackingLost == false)
        #expect(latch.nextScheduledTransitionDelay(at: 2.0) == nil)
    }
}
