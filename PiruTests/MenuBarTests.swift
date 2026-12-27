#if os(macOS)
    import AppKit
    import Foundation
    import ServiceManagement
    import Testing
    @testable import Piru

    @Suite("Menu bar face")
    @MainActor
    struct MenuBarFaceTests {
        private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
        private let tint = P3Color(red: 0.95, green: 0.68, blue: 0.80)

        /// Onset to 15 min, come-up to 45, peak to 150, offset to 300.
        private func dose(startedMinutesAgo minutes: Double, at now: Date) -> ActiveSubstanceState {
            ActiveSubstanceState(
                substanceName: "Caffeine",
                tint: tint,
                doseTimestamp: now.addingTimeInterval(-minutes * 60),
                amount: 100,
                unit: "mg",
                route: "oral",
                onsetEndMinutes: 15,
                comeupEndMinutes: 45,
                peakEndMinutes: 150,
                offsetEndMinutes: 300,
                afterglowEndMinutes: nil,
                totalMinutes: 300,
            )
        }

        private func face(
            _ substances: [ActiveSubstanceState],
            isLocked: Bool = false,
            hidesDetails: Bool = false,
            journalReadable: Bool = true,
        ) -> MenuBarFace {
            MenuBarFace.make(
                substances: substances,
                now: base,
                isLocked: isLocked,
                hidesDetails: hidesDetails,
                journalReadable: journalReadable,
            )
        }

        @Test
        func `An active session shows its phase glyph and the time to the next phase change`() {
            // 50 minutes in: peak, which turns to offset at 150, 100 minutes on.
            let face = face([dose(startedMinutesAgo: 50, at: base)])
            #expect(face.symbol == DosePhaseGlyph.peak)
            #expect(face.phase == .peak)
            #expect(face.countdown == "1h 40m")
            // "1h 40m" reads until 99 whole minutes are left.
            #expect(face.changesAt == base.addingTimeInterval(60))
        }

        @Test
        func `Onset wears the come-up glyph`() {
            let face = face([dose(startedMinutesAgo: 5, at: base)])
            #expect(face.phase == .onset)
            #expect(face.symbol == DosePhaseGlyph.comeup)
            #expect(face.countdown == "10m")
        }

        @Test
        func `Hidden details, a lock, or an unreadable journal show only the neutral glyph`() {
            let session = [dose(startedMinutesAgo: 50, at: base)]
            #expect(face(session, hidesDetails: true) == .neutral)
            #expect(face(session, isLocked: true) == .neutral)
            #expect(face(session, journalReadable: false) == .neutral)
            #expect(MenuBarFace.neutral.countdown == nil)
            #expect(MenuBarFace.neutral.phase == nil)
        }

        @Test
        func `Nothing active shows the neutral glyph`() {
            #expect(face([]) == .neutral)
            #expect(face([dose(startedMinutesAgo: 301, at: base)]) == .neutral)
        }

        @Test
        func `The countdown counts a part minute as a whole one and never reads zero`() {
            #expect(MenuBarFace.wholeMinutes(until: base.addingTimeInterval(61), from: base) == 2)
            #expect(MenuBarFace.wholeMinutes(until: base.addingTimeInterval(60), from: base) == 1)
            #expect(MenuBarFace.wholeMinutes(until: base.addingTimeInterval(5), from: base) == 1)
            #expect(MenuBarFace.wholeMinutes(until: base, from: base) == 1)
            #expect(MenuBarFace.countdown(minutes: 100) == "1h 40m")
            #expect(MenuBarFace.countdown(minutes: 120) == "2h")
            #expect(MenuBarFace.countdown(minutes: 5) == "5m")
        }

        @Test
        func `The last minute before a phase change steps at the change itself`() {
            // 44.5 minutes in: come-up, half a minute before peak.
            let face = face([dose(startedMinutesAgo: 44.5, at: base)])
            #expect(face.countdown == "1m")
            #expect(face.changesAt == base.addingTimeInterval(30))
        }

        @Test
        func `VoiceOver hears Piru alone on the neutral face and never a substance name`() {
            #expect(MenuBarFace.neutral.accessibilityLabel == "Piru")
            let label = face([dose(startedMinutesAgo: 50, at: base)]).accessibilityLabel
            #expect(label.hasPrefix("Piru, "))
            #expect(label.contains("1h 40m"))
            #expect(!label.contains("Caffeine"))
        }
    }

    @Suite("Menu bar settings")
    @MainActor
    struct MenuBarSettingsTests {
        private final class LoginItemStub: LoginItemControl {
            var status: SMAppService.Status = .notRegistered

            func register() throws {
                status = .enabled
            }

            func unregister() throws {
                status = .notRegistered
            }
        }

        private func scratchStore() -> (DeviceOnlyDefaults, URL) {
            let folder = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("menubar-\(UUID().uuidString)")
            return (DeviceOnlyDefaults(file: DeviceOnlyDefaults.file(in: folder)), folder)
        }

        @Test
        func `The menu bar item is off until turned on, and the choice is kept on this Mac`() {
            let (store, folder) = scratchStore()
            defer { try? FileManager.default.removeItem(at: folder) }
            let settings = MenuBarSettings(store: store, login: LoginItemStub())
            #expect(!settings.isShown)

            var shown: [Bool] = []
            settings.shownChanged = { shown.append($0) }
            settings.setShown(true)
            #expect(settings.isShown)
            #expect(shown == [true])
            #expect(MenuBarSettings(store: store, login: LoginItemStub()).isShown)
            #expect(FileManager.default.fileExists(atPath: DeviceOnlyDefaults.file(in: folder).path))
        }

        @Test
        func `Open at Login follows the login item, and turning the item off unregisters it`() {
            let (store, folder) = scratchStore()
            defer { try? FileManager.default.removeItem(at: folder) }
            let login = LoginItemStub()
            let settings = MenuBarSettings(store: store, login: login)
            settings.setShown(true)
            settings.setOpensAtLogin(true)
            #expect(settings.opensAtLogin)

            // Removed in System Settings ▸ Login Items.
            login.status = .requiresApproval
            settings.refreshLoginItem()
            #expect(!settings.opensAtLogin)
            #expect(settings.loginItemNeedsApproval)

            settings.setShown(false)
            #expect(login.status == .notRegistered)
            #expect(!settings.opensAtLogin)
            #expect(!settings.loginItemNeedsApproval)
        }

        @Test
        func `Neither choice is exported, backed up or kept in UserDefaults`() {
            #expect(!ExportedSettings.all.contains { $0.key == MenuBarSettings.shownKey })
            #expect(UserDefaults.standard.object(forKey: MenuBarSettings.shownKey) == nil)
        }

        @Test
        func `Settings search finds the switch on a Mac`() {
            let entries = SettingsSearchIndex.entries(showsMenuBar: true)
            let matches = SettingsSearchIndex.matches(query: "menu bar", in: entries) { String(localized: $0) }
            #expect(matches.first?.target == .menuBar)
            let login = SettingsSearchIndex.matches(query: "login", in: entries) { String(localized: $0) }
            #expect(login.first?.target == .menuBar)
            #expect(!SettingsSearchIndex.entries().contains { $0.target == .menuBar })
        }
    }
    @Suite("Mac App Lock and sheets")
    @MainActor
    struct MacAppLockSheetTests {
        private func navigator() throws -> AppNavigator {
            let defaults = try #require(UserDefaults(suiteName: "piru.tests.mac-lock-sheets.\(UUID().uuidString)"))
            return AppNavigator(selectedTab: .journal, storage: defaults, layout: TabLayoutStore(defaults: defaults))
        }

        @Test
        func `A lock with no window open closes every sheet`() async throws {
            let fixture = try AppLockFixture()
            let lock = fixture.launch()
            try await lock.enable(passcode: "111111")
            let navigator = try navigator()
            MacAppLock.shutSheets(of: navigator, behind: lock)

            navigator.present(.settings)
            navigator.present(.skins)
            #expect(navigator.sheetStack.count == 2)
            lock.lock(manual: true)
            #expect(navigator.sheetStack.isEmpty)
        }

        @Test
        func `Nothing presents while locked, and a held opening runs at the unlock`() async throws {
            let fixture = try AppLockFixture()
            let lock = fixture.launch()
            try await lock.enable(passcode: "111111")
            let navigator = try navigator()
            MacAppLock.shutSheets(of: navigator, behind: lock)
            lock.lock(manual: true)

            navigator.present(.settings)
            #expect(navigator.sheetStack.isEmpty)
            lock.openWhenUnlocked { navigator.present(.quickLog(routine: nil)) }
            #expect(navigator.sheetStack.isEmpty)

            #expect(await lock.submit("111111") == .accepted)
            #expect(navigator.sheetStack == [.quickLog(routine: nil)])
        }

        @Test
        func `Lock After running out in the background shuts presenting before the app returns`() async throws {
            let fixture = try AppLockFixture()
            let lock = fixture.launch()
            try await lock.enable(passcode: "111111")
            lock.setLockDelay(.oneMinute)
            let navigator = try navigator()
            MacAppLock.shutSheets(of: navigator, behind: lock)

            lock.movedToBackground()
            fixture.wait(120)
            navigator.present(.settings)
            #expect(lock.isLocked)
            #expect(navigator.sheetStack.isEmpty)
        }
    }

    @Suite("Mac lock screen windows")
    @MainActor
    struct LockShieldWindowsTests {
        /// A titled window, transparent and moved off every screen once it is
        /// ordered in, so a run shows nothing.
        private func journalWindow() -> NSWindow {
            let window = NSWindow(contentRect: Self.offscreen, styleMask: [.titled, .closable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.orderBack(nil)
            window.setFrame(Self.offscreen, display: false)
            return window
        }

        /// A window hanging off `parent`, as a view's sheet or popover does.
        private func attached(to parent: NSWindow) -> NSWindow {
            let window = NSWindow(contentRect: Self.offscreen, styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            parent.addChildWindow(window, ordered: .above)
            return window
        }

        private static let offscreen = NSRect(x: -20000, y: -20000, width: 480, height: 360)

        @Test
        func `A lock covers the window above what hangs off it, and the unlock gives it back`() async throws {
            let fixture = try AppLockFixture()
            let lock = fixture.launch()
            try await lock.enable(passcode: "111111")
            let journal = journalWindow()
            let share = attached(to: journal)
            defer { journal.close() }
            let shields = LockShieldWindows(lock: lock) { [journal, share] }

            lock.lock(manual: true)
            let shield = try #require(journal.childWindows?.first { $0 !== share })
            #expect(shield.frame == journal.frame)
            #expect(share.alphaValue == 0)
            #expect(share.ignoresMouseEvents)
            #expect(shield.isVisible)
            // The shield is all that is left for VoiceOver.
            let frame = try #require(journal.contentView?.superview)
            let shareContent = try #require(share.contentView)
            #expect(journal.isAccessibilityHidden())
            #expect(frame.isHidden && frame.isAccessibilityHidden())
            #expect(share.isAccessibilityHidden())
            #expect(shareContent.isHidden && shareContent.isAccessibilityHidden())
            #expect(!shield.isAccessibilityHidden())

            #expect(await lock.submit("111111") == .accepted)
            #expect(journal.childWindows?.contains(shield) != true)
            #expect(!shield.isVisible)
            #expect(share.alphaValue == 1)
            #expect(!share.ignoresMouseEvents)
            #expect(!journal.isAccessibilityHidden())
            #expect(!frame.isHidden && !frame.isAccessibilityHidden())
            #expect(!share.isAccessibilityHidden())
            #expect(!shareContent.isHidden && !shareContent.isAccessibilityHidden())
            withExtendedLifetime(shields) {}
        }

        @Test
        func `A sheet that opens while locked is hidden, and the shield stays over it`() async throws {
            let fixture = try AppLockFixture()
            let lock = fixture.launch()
            try await lock.enable(passcode: "111111")
            let journal = journalWindow()
            defer { journal.close() }
            let windows = NSMutableArray(object: journal)
            let shields = LockShieldWindows(lock: lock) { windows.compactMap { $0 as? NSWindow } }

            lock.lock(manual: true)
            let late = attached(to: journal)
            windows.add(late)
            shields.refresh()
            #expect(late.alphaValue == 0)
            #expect(late.ignoresMouseEvents)
            #expect(late.isAccessibilityHidden())
            #expect(late.contentView?.isHidden == true)
            #expect(journal.childWindows?.count == 2)
        }

        @Test
        func `The unlock puts back what each window had, not a default`() async throws {
            let fixture = try AppLockFixture()
            let lock = fixture.launch()
            try await lock.enable(passcode: "111111")
            let journal = journalWindow()
            let share = attached(to: journal)
            defer { journal.close() }
            let shareContent = try #require(share.contentView)
            share.alphaValue = 0.5
            share.ignoresMouseEvents = true
            share.setAccessibilityHidden(true)
            shareContent.setAccessibilityHidden(true)
            let shields = LockShieldWindows(lock: lock) { [journal, share] }

            lock.lock(manual: true)
            shields.refresh()
            #expect(share.alphaValue == 0)
            #expect(await lock.submit("111111") == .accepted)
            #expect(share.alphaValue == 0.5)
            #expect(share.ignoresMouseEvents)
            #expect(share.isAccessibilityHidden())
            #expect(shareContent.isAccessibilityHidden())
            #expect(!shareContent.isHidden)
        }

        @Test
        func `Nothing is covered while Piru is unlocked`() async throws {
            let fixture = try AppLockFixture()
            let lock = fixture.launch()
            try await lock.enable(passcode: "111111")
            let journal = journalWindow()
            let share = attached(to: journal)
            defer { journal.close() }
            let shields = LockShieldWindows(lock: lock) { [journal, share] }

            shields.refresh()
            #expect(journal.childWindows?.count == 1)
            #expect(share.alphaValue == 1)
            #expect(!share.isAccessibilityHidden())
            #expect(journal.contentView?.superview?.isHidden == false)
        }
    }
#endif
