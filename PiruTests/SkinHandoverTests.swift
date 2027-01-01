import Foundation
import Testing
@testable import Piru

@Suite("Skin handover")
struct SkinHandoverTests {
    private let tsuki = Skin.tsuki.productID!
    private let hebi = Skin.hebi.productID!
    private let everything = SkinProducts.everything

    private func resolve(
        channel: SkinHandover.Channel = .appStore,
        lastOwned: Set<String> = [],
        storedChoice: Skin? = nil,
        owned: Set<String> = [],
        everHeld: Set<String> = [],
    ) -> SkinHandover {
        SkinHandover.resolve(channel: channel, lastOwned: lastOwned, storedChoice: storedChoice, owned: owned, everHeld: everHeld)
    }

    @Test
    func `A TestFlight skin the App Store account lacks is stranded, and named when worn`() {
        let handover = resolve(lastOwned: [tsuki], storedChoice: .tsuki)
        #expect(handover.stranded == [.tsuki])
        #expect(handover.strandedWorn == .tsuki)
    }

    @Test
    func `TestFlight's Everything strands every paid skin`() {
        let handover = resolve(lastOwned: [everything], storedChoice: .hebi)
        #expect(Set(handover.stranded) == Set(Skin.allCases.filter { $0.tier != .free && !Skin.shelved.contains($0) }))
        #expect(handover.strandedWorn == .hebi)
    }

    @Test
    func `A worn skin is found from the stored choice after an older App Store build already refreshed the mirror`() {
        let handover = resolve(lastOwned: [], storedChoice: .tsuki)
        #expect(handover.stranded == [.tsuki])
        #expect(handover.strandedWorn == .tsuki)
    }

    @Test
    func `A skin bought on the App Store is never stranded`() {
        let handover = resolve(lastOwned: [tsuki, hebi], storedChoice: .tsuki, owned: [tsuki], everHeld: [tsuki])
        #expect(handover.stranded == [.hebi])
        #expect(handover.strandedWorn == nil)
    }

    @Test
    func `Everything on the App Store covers every TestFlight skin`() {
        let handover = resolve(lastOwned: [tsuki], storedChoice: .tsuki, owned: [everything], everHeld: [everything])
        #expect(handover.stranded.isEmpty)
    }

    @Test
    func `A refund is not a TestFlight loss`() {
        #expect(resolve(lastOwned: [tsuki], storedChoice: .tsuki, everHeld: [tsuki]).stranded.isEmpty)
        #expect(resolve(lastOwned: [everything], storedChoice: .tsuki, everHeld: [everything]).stranded.isEmpty)
    }

    @Test
    func `A free skin is never stranded`() {
        #expect(resolve(storedChoice: .elyPink).stranded.isEmpty)
    }

    @Test
    func `A TestFlight build strands every paid skin the last run could wear`() {
        let handover = resolve(channel: .testFlight, lastOwned: [hebi], storedChoice: .tsuki)
        #expect(Set(handover.stranded) == [.hebi, .tsuki])
        #expect(handover.strandedWorn == .tsuki)
    }

    @Test
    func `Only a store build strands anything`() {
        for channel in [SkinHandover.Channel.development, .direct, .unknown] {
            let handover = resolve(channel: channel, lastOwned: [tsuki], storedChoice: .tsuki)
            #expect(handover.channel == channel)
            #expect(handover.stranded.isEmpty)
        }
    }

    @Test
    func `Codes redeem only where the App Store sees them`() {
        #expect(SkinHandover.Channel.appStore.redeemsCodes)
        #expect(SkinHandover.Channel.development.redeemsCodes)
        #expect(!SkinHandover.Channel.testFlight.redeemsCodes)
        #expect(!SkinHandover.Channel.direct.redeemsCodes)
        #expect(!SkinHandover.Channel.unknown.redeemsCodes)
    }
}
