import Foundation
import Testing
@testable import Piru

/// Which share server a public link goes to. Piru's relay goes with Piru's share server; a relay
/// of the user's own goes with the share server the user named, and with none until then.
/// Nothing falls back to Piru's server.
@Suite("Public links: which share server")
struct PublicShareHostTests {
    private static let ownRelay = SyncServerChoice.own(RelayHost(canonicalizing: "relay.example.org")!)

    /// A device-only store of its own, in a folder that is removed with it.
    private static func scratchSettings() -> (DeviceOnlyDefaults, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share-host-\(UUID().uuidString)")
        let file = DeviceOnlyDefaults.file(in: folder)
        return (DeviceOnlyDefaults(file: file, writes: true), folder)
    }

    @Test
    func `Piru's relay publishes to Piru's share server`() {
        let (settings, folder) = Self.scratchSettings()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(PublicShareHost.resolve(choice: .piru, settings: settings, arguments: []) == .server(.piru))
        #expect(PublicShareServer.piru.base.absoluteString == "https://piruapp.com")
    }

    @Test
    func `A device that does not know its relay makes no request and publishes nowhere`() {
        let (settings, folder) = Self.scratchSettings()
        defer { try? FileManager.default.removeItem(at: folder) }
        let resolution = PublicShareHost.resolve(choice: nil, settings: settings, arguments: [])
        #expect(resolution == .unknown)
        #expect(resolution.server == nil)
        #expect(!PublicShareHost.allowsRequests(choice: nil))
        #expect(PublicShareHost.offlineViewer(for: resolution) == nil)
    }

    @Test
    func `A relay of the user's own has no share server until one is named`() throws {
        let (settings, folder) = Self.scratchSettings()
        defer { try? FileManager.default.removeItem(at: folder) }
        let unnamed = PublicShareHost.resolve(choice: Self.ownRelay, settings: settings, arguments: [])
        #expect(unnamed == .unnamed)
        #expect(unnamed.server == nil)
        #expect(unnamed.server != .piru)
        #expect(PublicShareHost.allowsRequests(choice: Self.ownRelay))

        let named = try PublicShareHost.parse("https://shares.example.org").get()
        PublicShareHost.save(named, settings: settings)
        #expect(PublicShareHost.resolve(choice: Self.ownRelay, settings: settings, arguments: []) == .server(named))
        #expect(named.base.absoluteString == "https://shares.example.org")

        PublicShareHost.save(nil, settings: settings)
        #expect(PublicShareHost.resolve(choice: Self.ownRelay, settings: settings, arguments: []) == .unnamed)
    }

    @Test
    func `A setting that does not read as a server names none`() {
        let (settings, folder) = Self.scratchSettings()
        defer { try? FileManager.default.removeItem(at: folder) }
        for stored in ["https://shares.example.org", "Shares.Example.org", "shares.example.org:443", ""] {
            settings.set(stored, forKey: PublicShareHost.settingKey)
            #expect(PublicShareHost.resolve(choice: Self.ownRelay, settings: settings, arguments: []) == .unnamed, "\(stored)")
        }
    }

    @Test
    func `Settings that cannot be read yet leave the server unknown, never Piru's`() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share-host-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        // A folder where the file belongs exists and cannot be read as one.
        let file = DeviceOnlyDefaults.file(in: folder)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let settings = DeviceOnlyDefaults(file: file)
        #expect(!settings.isReadable)
        let resolution = PublicShareHost.resolve(choice: Self.ownRelay, settings: settings, arguments: [])
        #expect(resolution == .unknown)
        #expect(PublicShareHost.offlineViewer(for: resolution) == nil)
    }

    @Test
    func `A typed share server is https with a host and an optional port`() {
        #expect((try? PublicShareHost.parse("https://shares.example.org:8443").get())?.name == "shares.example.org:8443")
        #expect((try? PublicShareHost.parse("http://shares.example.org").get()) == nil)
        #expect((try? PublicShareHost.parse("https://shares.example.org/path").get()) == nil)
    }

    @Test
    func `A stored name stands for its server only in its one spelling`() {
        #expect(PublicShareServer(stored: "piruapp.com") == .piru)
        #expect(PublicShareServer(stored: "PiruApp.com") == nil)
        #expect(PublicShareServer(stored: "https://piruapp.com") == nil)
        #expect(PublicShareServer(stored: "") == nil)
    }

    @Test
    func `The offline viewer is the share server's page, and Piru's for an unnamed one`() throws {
        let named = try PublicShareHost.parse("https://shares.example.org").get()
        #expect(PublicShareHost.offlineViewer(for: .server(named)) == named.base)
        #expect(PublicShareHost.offlineViewer(for: .unnamed) == PublicShareServer.piru.base)
    }

    #if DEBUG
        @Test
        func `A debug launch argument points at a share server on this machine or over https alone`() {
            func server(_ text: String) -> PublicShareServer? {
                PublicShareHost.launchServer(in: ["Piru", PublicShareHost.launchArgument, text])
            }
            #expect(server("http://127.0.0.1:8787")?.base.absoluteString == "http://127.0.0.1:8787")
            #expect(server("http://localhost:8787/")?.name == "http://localhost:8787")
            #expect(server("https://shares.example.org")?.name == "shares.example.org")
            #expect(server("http://shares.example.org") == nil)
            #expect(server("http://127.0.0.1") == nil)
            #expect(server("http://127.0.0.1:0") == nil)
            #expect(server("http://127.0.0.1:65536") == nil)
            #expect(server("http://127.0.0.2:8787") == nil)
            #expect(server("http://127.0.0.1:8787/path") == nil)
            #expect(PublicShareHost.launchServer(in: ["Piru", PublicShareHost.launchArgument]) == nil)

            // The argument wins over the relay, but never makes a request possible on its own.
            let local = PublicShareServer.loopback("http://127.0.0.1:8787")
            let arguments = ["Piru", PublicShareHost.launchArgument, "http://127.0.0.1:8787"]
            #expect(PublicShareHost.resolve(choice: .piru, arguments: arguments) == local.map(PublicShareHost.Resolution.server))
            #expect(PublicShareHost.resolve(choice: nil, arguments: arguments) == .unknown)
        }
    #endif
}
