import Foundation
import Testing
@testable import Piru

@Suite("Skin cadence")
struct SkinCadenceTests {
    @Test
    func `Scenes run at 30 fps, stickers at 20, and Low Power Mode halves both`() {
        #expect(SkinBackdrop.frameInterval(rate: 30, lowPower: false) == 1.0 / 30)
        #expect(SkinBackdrop.frameInterval(rate: SkinScene.stickers.frameRate, lowPower: false) == 1.0 / 20)
        #expect(SkinBackdrop.frameInterval(rate: 30, lowPower: true) == 1.0 / 15)
        #expect(SkinBackdrop.frameInterval(rate: SkinScene.stickers.frameRate, lowPower: true) == 1.0 / 10)
    }

    @Test
    func `Only a serious or critical thermal state stops the scene`() {
        #expect(!SkinPower.constrained(.nominal))
        #expect(!SkinPower.constrained(.fair))
        #expect(SkinPower.constrained(.serious))
        #expect(SkinPower.constrained(.critical))
    }
}
