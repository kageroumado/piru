import Foundation
#if os(iOS)
    import WidgetKit
#endif

// MARK: - The file

nonisolated extension TimelineWidgetCache {
    /// Writes the cache whole into `container`'s device-only folder, with the
    /// protection the journal's files have. A sealed write on a locked phone
    /// throws.
    func write(to container: URL = ProfileRegistry.containerURL, sealed: Bool = PrivacySettings.sealsWhenLocked()) throws {
        let url = Self.file(in: container)
        try ProfileRegistry.prepareDeviceOnlyFolder(for: url)
        try JSONEncoder().encode(self).write(to: url, options: StoreSeal.writingOptions(sealed: sealed))
    }

    /// Deletes the file in `container`, and answers whether there was one.
    @discardableResult
    static func clear(in container: URL = ProfileRegistry.containerURL) throws -> Bool {
        let url = file(in: container)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        try FileManager.default.removeItem(at: url)
        return true
    }
}

// MARK: - The writer

#if os(iOS)
    /// Keeps the Live Timeline widget's file (``TimelineWidgetCache``) equal to
    /// the active session of the journal that shows, and reloads the widget
    /// each time the file changes.
    ///
    /// ``ActiveSessionManager`` reports every change of its tracked doses and
    /// colors through ``sessionChanged()``, which covers a logged, edited or
    /// deleted dose, session recovery at launch and after a sync merge, and a
    /// dose running out. The steps that change which journal shows call
    /// ``profileSwitched()`` or ``rewrite()`` themselves, so the file is right
    /// before they reload the widgets.
    @MainActor
    final class TimelineWidgetCacheWriter {
        static let shared = TimelineWidgetCacheWriter()

        /// What this process knows the file to hold.
        private enum Disk {
            /// Whatever an earlier launch left, or a write that failed.
            case unknown
            case noFile
            case cache(TimelineWidgetCache)
        }

        private var disk = Disk.unknown
        private var isStale = false
        private var isDraining = false

        private init() {}

        /// The tracked doses or their colors changed. Writes once for every
        /// change made in the same turn of the main actor, after the catalog
        /// the states are built from has loaded.
        func sessionChanged() {
            isStale = true
            guard !isDraining else { return }
            isDraining = true
            Task(name: "Write the timeline widget cache") {
                while self.isStale {
                    self.isStale = false
                    await SubstanceStore.shared.ensureAllLoaded()
                    if self.update() { self.reload() }
                }
                self.isDraining = false
            }
        }

        /// Brings the file up to the session tracked now. A no-op when it
        /// already holds it.
        func sync() {
            guard canBuildStates else {
                sessionChanged()
                return
            }
            if update() { reload() }
        }

        /// The app opened another profile's journal: a file written for any
        /// other profile goes. One written for this profile stays, as when a
        /// linked profile is left for the owner's, whose session ran on behind it.
        func profileSwitched() {
            let directory = ProfileDirectory.shared
            guard !directory.showsLinkedProfile else { return }
            if case .session = TimelineWidgetCache.read(for: directory.activeProfileID) { return }
            if remove() { reload() }
        }

        /// Deletes the file and writes it again from the journal on screen:
        /// the step a change of journal takes, so the file holds nothing of
        /// the journal that left.
        func rewrite() {
            let removed = try? TimelineWidgetCache.clear()
            disk = removed == nil ? .unknown : .noFile
            guard canBuildStates else {
                if removed == true { reload() }
                sessionChanged()
                return
            }
            let written = update()
            if removed == true || written { reload() }
        }

        /// Deletes the file: Delete Everything's step.
        func clear() throws {
            disk = .unknown
            let removed = try TimelineWidgetCache.clear()
            disk = .noFile
            if removed { reload() }
        }

        /// Building a state resolves its substance, which a cold catalog
        /// cannot answer on the main actor.
        private var canBuildStates: Bool {
            ActiveSessionManager.shared.activeEntries.isEmpty || SubstanceStore.shared.isBatchCacheWarm
        }

        /// Makes the file what the widget should read now, and answers whether
        /// it changed.
        private func update() -> Bool {
            // A stand-in store holds none of the journal: the file a real
            // launch wrote stays as it is.
            guard !StoreLaunchState.shared.sealedUntilUnlock, !StoreLaunchState.shared.storeUnavailable else { return false }
            let directory = ProfileDirectory.shared
            // A linked profile is another person's journal on this screen, with
            // no session tracked; the widget keeps showing the owner's.
            guard !directory.showsLinkedProfile else { return false }

            let profileID = directory.activeProfileID
            // Between the lens turning and the profile switch that follows it,
            // the doses still tracked belong to the journal leaving the screen.
            let isShowing = directory.profiles.contains { $0.id == profileID }
            let session = ActiveSessionManager.shared
            let states = isShowing ? session.buildSubstanceStates(colorMap: session.cachedColorMap) : []
            guard !states.isEmpty else { return remove() }

            let cache = TimelineWidgetCache(
                profileID: profileID,
                generatedAt: .now,
                states: states,
                stackRedoses: ProfileRegistry.groupDefaults.object(forKey: Keys.stackRedoses) as? Bool ?? true,
            )
            if case let .cache(current) = disk, current.showsSame(as: cache) { return false }
            do {
                try cache.write()
            } catch {
                // Sealed, on a locked phone. The next change or the next move
                // to the background tries again.
                disk = .unknown
                return false
            }
            disk = .cache(cache)
            return true
        }

        private func remove() -> Bool {
            if case .noFile = disk { return false }
            guard let removed = try? TimelineWidgetCache.clear() else {
                disk = .unknown
                return false
            }
            disk = .noFile
            return removed
        }

        private func reload() {
            WidgetCenter.shared.reloadTimelines(ofKind: TimelineWidgetCache.widgetKind)
        }

        private enum Keys {
            /// Settings ▸ Journal ▸ Combine Repeated Entries, in the App Group
            /// defaults; on until the user turns it off.
            static let stackRedoses = "stackRedoses"
        }
    }
#else
    /// The Live Timeline widget is an iPhone widget: no other platform writes
    /// its file.
    @MainActor
    final class TimelineWidgetCacheWriter {
        static let shared = TimelineWidgetCacheWriter()

        private init() {}

        func sessionChanged() {}
        func sync() {}
        func profileSwitched() {}
        func rewrite() {}
        func clear() throws {}
    }
#endif
