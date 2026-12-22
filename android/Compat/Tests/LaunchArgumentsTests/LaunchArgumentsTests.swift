import Foundation
import Testing

/// A debug Android build reads its launch arguments from a file, one per line
/// (substitutions.txt, `ProcessInfo.processInfo.androidArguments`).
@Suite("Android launch arguments")
struct LaunchArgumentsTests {
    @Test
    func `Each line is one argument, in order`() {
        let text = "-piruRelayURL\nhttp://10.0.2.2:8798\n-piruSyncFolder\n/data/sync\n"
        #expect(AndroidLaunchArguments.parse(text) == ["-piruRelayURL", "http://10.0.2.2:8798", "-piruSyncFolder", "/data/sync"])
    }

    @Test
    func `Blank lines, edge spaces and CRLF endings are dropped`() {
        #expect(AndroidLaunchArguments.parse("\r\n  -piruNow \r\n\r\n2026-12-07T09:41 \n") == ["-piruNow", "2026-12-07T09:41"])
    }

    @Test
    func `An argument keeps its inner spaces`() {
        #expect(AndroidLaunchArguments.parse("-piruName\nKiri's Phone\n") == ["-piruName", "Kiri's Phone"])
    }

    @Test
    func `An empty file adds nothing`() {
        #expect(AndroidLaunchArguments.parse("").isEmpty)
        #expect(AndroidLaunchArguments.parse("\n\n").isEmpty)
    }
}
