import Foundation
@testable import Piru

extension SyncJoinHoldings {
    /// A journal with nothing in it and no owner named.
    static let empty = SyncJoinHoldings(owner: "", entries: 0, sessions: 0, medications: 0, hasRecords: false)
}

extension SyncJoinOpenedHoldings {
    /// ``SyncJoinHoldings/empty`` under a fixed seed, for an exchange whose holdings a test does not read.
    static let empty = SyncJoinOpenedHoldings(holdings: .empty, seed: Data(repeating: 7, count: 32))
}
