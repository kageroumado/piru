#if DEBUG
    import Foundation
    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif

    /// One tour's captures: the main screens in the `piru` skin, then the skin
    /// screens again in every other skin, each staged, settled and handed to
    /// the host for its capture.
    @MainActor
    struct ScreenshotPass {
        /// What the tour reports when it closes the run.
        struct Report: Codable {
            var captured: [String] = []
            var skipped: [String] = []
            var failed: [String] = []
            var seconds: Double = 0
            /// What the persona seeded, as counts and dates.
            var data: [String: String] = [:]
        }

        private let mainScreens: [ScreenshotCatalog.Screen]
        private let skinScreens: [ScreenshotCatalog.Screen]
        private let skins: [Skin]
        private let settle: Double
        private let persona: String?
        private let wallpapers: Bool
        private let link: ScreenshotHostLink
        private let skinStore = SkinStore.shared
        private var report = Report()
        private var index = 0

        init(
            mainScreens: [ScreenshotCatalog.Screen], skinScreens: [ScreenshotCatalog.Screen], skins: [Skin],
            settle: Double, persona: String?, wallpapers: Bool, link: ScreenshotHostLink,
        ) {
            self.mainScreens = mainScreens
            self.skinScreens = skinScreens
            self.skins = skins
            self.settle = settle
            self.persona = persona
            self.wallpapers = wallpapers
            self.link = link
        }

        private var total: Int {
            mainScreens.count + skins.count * skinScreens.count
        }

        /// Captures every screen of the pass and puts the skin it found back.
        mutating func run(on stage: ScreenshotTour.Stage) async -> Report {
            let originalSkin = skinStore.chosen
            await wear(.piru)
            for screen in mainScreens {
                await capture(screen, skin: .piru, on: stage)
            }
            for skin in skins {
                await wear(skin)
                guard skinStore.chosen == skin else {
                    report.skipped.append(contentsOf: skinScreens.map { "skins/\(skin.rawValue)/\($0.name)" })
                    print("ScreenshotTour: cannot wear \(skin.rawValue) — not owned; pass -piruOwnEverything")
                    continue
                }
                for screen in skinScreens {
                    await capture(screen, skin: skin, on: stage)
                }
            }
            await wear(originalSkin)
            return report
        }

        private mutating func capture(_ screen: ScreenshotCatalog.Screen, skin: Skin, on stage: ScreenshotTour.Stage) async {
            index += 1
            let file = fileName(of: screen, skin: skin)
            if let needed = screen.persona, needed != persona {
                report.skipped.append(file)
                print("ScreenshotTour: [\(index)/\(total)] \(file) skipped — needs -piruPersona \(needed)")
                return
            }
            await stage.reset()
            await screen.stage(stage)
            try? await Task.sleep(for: .seconds(settle))
            let request = ScreenshotHostLink.Request(
                file: file, screen: screen.name, state: screen.state, skin: skin.rawValue, index: index, total: total,
            )
            print("ScreenshotTour: [\(index)/\(total)] \(file), waiting for the host's capture")
            switch await link.capture(request) {
            case .captured: report.captured.append(file)
            case .timedOut: report.failed.append(file)
            }
        }

        /// The file a capture lands in, numbered by the screen's place in the catalog.
        private func fileName(of screen: ScreenshotCatalog.Screen, skin: Skin) -> String {
            let number = ScreenshotCatalog.catalog.firstIndex { $0.name == screen.name }.map { $0 + 1 } ?? 0
            let stem = String(format: "%02d-%@", number, screen.name)
            return if wallpapers {
                "\(skin.rawValue).png"
            } else if skin == .piru {
                "\(stem).png"
            } else {
                "skins/\(skin.rawValue)/\(stem)-\(skin.rawValue).png"
            }
        }

        private func wear(_ skin: Skin) async {
            guard skinStore.chosen != skin else { return }
            skinStore.setSkin(skin)
            // The root re-creates itself on a skin change.
            try? await Task.sleep(for: .seconds(max(settle, 1.5)))
        }
    }

    /// The tour's channel to the host that takes each capture: HTTP when the
    /// host serves one (`-piruScreenshotHost`), else `request.json`/`ack` files
    /// in the tour directory.
    struct ScreenshotHostLink {
        /// What the tour writes for one capture.
        struct Request: Codable {
            let file: String
            let screen: String
            let state: String?
            let skin: String
            let index: Int
            let total: Int
        }

        enum Outcome { case captured, timedOut }

        private let host: URL?
        private let directory: URL

        init(host: URL?, directory: URL) {
            self.host = host
            self.directory = directory
        }

        /// Asks the host for one capture and waits for its ack (30 s).
        func capture(_ request: Request) async -> Outcome {
            if let host {
                return await post(request, to: host.appending(path: "request")) ? .captured : .timedOut
            }
            return await fileHandshake(request)
        }

        /// Hands the host the run's report, which closes the run.
        func finish(_ report: ScreenshotPass.Report) async {
            if let host {
                await post(report, to: host.appending(path: "done"))
            } else {
                write(report, to: directory.appending(path: "done.json"))
            }
        }

        /// Writes the request, waits for the host's ack (30 s), then clears both.
        private func fileHandshake(_ request: Request) async -> Outcome {
            let requestURL = directory.appending(path: "request.json")
            let ackURL = directory.appending(path: "ack")
            write(request, to: requestURL)
            defer {
                try? FileManager.default.removeItem(at: ackURL)
                try? FileManager.default.removeItem(at: requestURL)
            }
            for _ in 0 ..< 600 {
                if FileManager.default.fileExists(atPath: ackURL.path) { return .captured }
                try? await Task.sleep(for: .milliseconds(50))
            }
            print("ScreenshotTour: no ack for \(request.file) — is pipeline/screenshots.py running?")
            return .timedOut
        }

        /// POSTs `value` as JSON; the host answers once it has acted on it.
        @discardableResult
        private func post(_ value: some Encodable, to url: URL) async -> Bool {
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(value)
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                return (response as? HTTPURLResponse)?.statusCode == 200
            } catch {
                print("ScreenshotTour: \(url.lastPathComponent) failed — \(error.localizedDescription)")
                return false
            }
        }

        private func write(_ value: some Encodable, to url: URL) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(value) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
#endif
