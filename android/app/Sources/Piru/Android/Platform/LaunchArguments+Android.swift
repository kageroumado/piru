// The launch arguments upstream code reads (`-piruRelayURL`, `-piruSyncFolder`, the demo
// seeds). An Android app starts from an intent, so its process carries no command line of the
// app's own. A debug build also reads `launch-arguments` in its Application Support folder
// (the app's `files`), one argument per line, which `android/tools/droid args` writes; a release
// build reads the process's arguments alone. Needs only Foundation, so
// android/Compat/Tests/LaunchArgumentsTests checks the parsing on macOS.

import Foundation

nonisolated extension ProcessInfo {
    /// The process's arguments, then in a debug build the ones the launch-arguments file holds.
    var androidArguments: [String] {
        #if DEBUG
            arguments + AndroidLaunchArguments.fromFile
        #else
            arguments
        #endif
    }
}

nonisolated enum AndroidLaunchArguments {
    /// The file's arguments, read once per process.
    static let fromFile: [String] = {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let text = try? String(contentsOf: support.appending(path: "launch-arguments"), encoding: .utf8)
        else { return [] }
        return parse(text)
    }()

    /// One argument per line, trimmed; blank lines are skipped, so an argument may hold spaces.
    static func parse(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
