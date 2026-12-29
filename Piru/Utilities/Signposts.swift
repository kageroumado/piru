#if !os(Android)
    import os
#endif

/// Marks in Instruments' Points of Interest lane: the launch stages, the screen in
/// front, and each write to the dose log. `pipeline/perf/phone.py` cuts a recording
/// of the app in use by them.
///
/// The lane's signposts are on only while a tool records, so a mark costs one check
/// the rest of the time. Android has no such lane and every call does nothing there.
nonisolated enum Signposts {
    /// A stretch of time that began with ``begin(_:_:)``.
    struct Interval {
        #if !os(Android)
            fileprivate let name: StaticString
            fileprivate let state: OSSignpostIntervalState
        #endif

        func end() {
            #if !os(Android)
                signposter.endInterval(name, state)
            #endif
        }
    }

    #if !os(Android)
        private static let signposter = OSSignposter(subsystem: "glass.kagerou.piru", category: .pointsOfInterest)
    #endif

    /// Whether a tool is recording the lane. Check it before building a detail string
    /// that costs more than a literal.
    static var isRecording: Bool {
        #if os(Android)
            false
        #else
            signposter.isEnabled
        #endif
    }

    /// Starts an interval named `name`; `detail` says which one, such as how many doses a
    /// batch holds.
    static func begin(_ name: StaticString, _ detail: String = "") -> Interval {
        #if os(Android)
            Interval()
        #else
            Interval(name: name, state: signposter.beginInterval(name, "\(detail, privacy: .public)"))
        #endif
    }

    /// Marks one moment; `detail` says which, such as the screen that came to the front.
    static func event(_ name: StaticString, _ detail: String = "") {
        #if !os(Android)
            signposter.emitEvent(name, "\(detail, privacy: .public)")
        #endif
    }

    /// `substance` for `PushRoute.substance(name: "MDMA")`, `tool.interactions` for
    /// `PushRoute.tool(.interactions)`: a route's case, and what it carries only when that
    /// is another bare case, so no substance or record is named in a trace.
    static func caseName(_ route: some Any) -> String {
        let described = String(describing: route)
        guard let open = described.firstIndex(of: "(") else { return described }
        let name = described[..<open]
        // A case prints as `Piru.Tool.interactions`. Text prints quoted, a label has a
        // colon, and an identifier or a date has digits.
        let carried = described[described.index(after: open)...].dropLast()
        guard carried.allSatisfy({ $0.isLetter || $0 == "." }),
              let inner = carried.split(separator: ".").last
        else { return String(name) }
        return "\(name).\(inner)"
    }
}
