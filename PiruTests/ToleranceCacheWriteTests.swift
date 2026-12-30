import Foundation
import Testing
@testable import Piru

@Suite("Tolerance cache writes")
struct ToleranceCacheWriteTests {
    @Test
    func `A write of the same layers reports no change and leaves the timestamp alone`() {
        let stamped = Date(timeIntervalSince1970: 1_000)
        let row = ToleranceState(
            target: "gaba", sAcute: 0.4, sAdaptive: 0.25, sDeep: 0.1, sSynthesis: 0,
            chronicExposure: 0.3, lastUpdated: stamped,
        )
        let changed = row.write(
            sAcute: 0.4, sAdaptive: 0.25, sDeep: 0.1, sSynthesis: 0, chronicExposure: 0.3,
            at: Date(timeIntervalSince1970: 9_000),
        )
        #expect(changed == false)
        #expect(row.lastUpdated == stamped)
    }

    @Test
    func `A write that moves one layer reports a change and stamps the row`() {
        let row = ToleranceState(
            target: "muOpioid", sAcute: 0.4, sAdaptive: 0.25, sDeep: 0.1, sSynthesis: 0,
            chronicExposure: 0.3, lastUpdated: Date(timeIntervalSince1970: 1_000),
        )
        let now = Date(timeIntervalSince1970: 9_000)
        let changed = row.write(
            sAcute: 0.4, sAdaptive: 0.25, sDeep: 0.1, sSynthesis: 0, chronicExposure: 0.31, at: now,
        )
        #expect(changed)
        #expect(row.chronicExposure == 0.31)
        #expect(row.lastUpdated == now)
    }

    @Test
    func `Resetting a class that is already naive reports no change`() {
        let row = ToleranceState(target: "nmda", lastUpdated: Date(timeIntervalSince1970: 1_000))
        let changed = row.write(
            sAcute: 0, sAdaptive: 0, sDeep: 0, sSynthesis: 0, chronicExposure: 0,
            at: Date(timeIntervalSince1970: 9_000),
        )
        #expect(changed == false)
    }
}
