import Foundation

/// What a public link last showed, kept on its row (``PublishedShare/shownSnapshot``): the
/// snapshot as it was sealed, with the record behind each dose and note. The record ids stay on
/// the device; a link carries only ``snapshot``.
///
/// What is taken from a session reaches a snapshot link by being taken out of this
/// (``removing(_:)``), never by building the session again, so nothing added or changed since
/// the link was written can reach it.
nonisolated struct PublicShareShown: Codable, Equatable, Sendable {
    var snapshot: PublicSessionSnapshot
    /// One per ``PublicSessionSnapshot/doses``, in order.
    var doseIDs: [UUID]
    /// One per ``PublicSessionSnapshot/notes``, in order.
    var noteIDs: [UUID]

    init(snapshot: PublicSessionSnapshot, doseIDs: [UUID], noteIDs: [UUID]) {
        self.snapshot = snapshot
        self.doseIDs = doseIDs
        self.noteIDs = noteIDs
    }

    /// What ``stored()`` wrote, `nil` for bytes this build cannot read.
    init?(stored: Data?) {
        guard let stored, let json = RawInflate.inflate(stored, limit: PublicShareWire.inflateLimit),
              let shown = try? JSONDecoder().decode(Self.self, from: json),
              shown.snapshot.v == PublicSessionSnapshot.currentVersion, shown.snapshot.kind == PublicSessionSnapshot.kind,
              shown.doseIDs.count == shown.snapshot.doses.count, shown.noteIDs.count == shown.snapshot.notes.count
        else { return nil }
        self = shown
    }

    /// The bytes a row keeps: the JSON, deflated as a link's is.
    func stored() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try PublicShareWire.deflate(encoder.encode(self))
    }

    // MARK: Taking away

    /// What was taken from a link's session since the link was written: a dose or note deleted,
    /// or a name the owner hid (a relabel, a medication the link leaves out) that the link shows.
    struct Removal: Equatable, Sendable {
        var doses: Set<UUID> = []
        var notes: Set<UUID> = []
        /// The name each dose that showed a hidden name is shown under now.
        var renamed: [UUID: String] = [:]
        /// The hidden names the link shows, to be replaced as a fresh build would.
        var hidden = PublicShareHiddenNames([String]())

        var isEmpty: Bool {
            doses.isEmpty && notes.isEmpty && renamed.isEmpty && hidden.names.isEmpty
        }
    }

    /// This with `removal` taken out, and what was drawn from it with it, `nil` when no dose is
    /// left. Everything left is what the link showed: curves are scaled to the tallest left,
    /// times count from the first dose left, and a row that may have counted a dose taken away
    /// (a stacked curve, a clearance, an interaction naming it) is dropped, since it cannot be
    /// drawn again from what is kept. Text that names a dose no longer on the link goes too.
    /// A hidden name is replaced as the builder replaces it: a dose and its stacked curve take
    /// the name they show now, free text has the mention replaced, and a clearance or catalog
    /// sentence that names it is left out.
    func removing(_ removal: Removal) -> Self? {
        let hidden = removal.hidden
        let pairs = Array(zip(snapshot.doses, doseIDs))
        let kept = pairs.filter { !removal.doses.contains($0.1) }.map { pair in
            var dose = pair.0
            if let name = removal.renamed[pair.1] { dose.name = name }
            return (dose, pair.1)
        }
        guard let first = kept.min(by: { $0.0.tSec < $1.0.tSec }) else { return nil }
        let gone = Set(pairs.filter { removal.doses.contains($0.1) }.map(\.0.name))
        let names = kept.map(\.0.name)
        let left = Set(names)
        let unnamed = gone.subtracting(left)
        let renames = Self.renames(pairs, removal.renamed)
        // The name a row shows once hidden names are replaced, `nil` for a row that cannot keep one.
        let shown = { (name: String) -> String? in hidden.mentions(name) ? renames[name] : name }

        var next = snapshot
        // A snapshot rewritten for a removal no longer follows its session.
        next.autoUpdate = false
        next.doses = kept.map(\.0)
        next.title = Self.text(next.title, hiding: hidden, unnamed: unnamed)
        next.summary = Self.text(next.summary, hiding: hidden, unnamed: unnamed)
        var notes: [(PublicSessionSnapshot.Note, UUID)] = []
        for (note, id) in zip(snapshot.notes, noteIDs) where !removal.notes.contains(id) {
            var note = note
            note.text = Self.text(note.text, hiding: hidden, unnamed: unnamed)
            let rated = [note.shulgin, note.mood, note.energy, note.social, note.worked].contains { $0 != nil }
            guard note.text != nil || note.heartRate != nil || !note.descriptors.isEmpty || rated else { continue }
            notes.append((note, id))
        }
        next.notes = notes.map(\.0)

        let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
        let lost = !removal.doses.isEmpty
        // After a dose is taken, a row is kept only when no dose under its name was taken and
        // every dose it counts is still there.
        let counted = { (name: String, count: Int) in !lost || (!gone.contains(name) && counts[name, default: 0] >= count) }
        next.lanes = next.lanes.compactMap { lane in
            guard let name = shown(lane.name), !lost || !gone.contains(lane.name), counted(name, lane.doseCount)
            else { return nil }
            var lane = lane
            lane.name = name
            return lane
        }
        next.eliminations = next.eliminations.filter { !hidden.mentions($0.name) && counted($0.name, $0.doseCount) }
        next.classWarnings = next.classWarnings.filter {
            !hidden.mentions($0.a, $0.b, $0.detail) && (!lost || (left.contains($0.a) && left.contains($0.b)))
        }
        next.pkFindings = next.pkFindings.compactMap { finding in
            guard let subject = shown(finding.subject), let with = shown(finding.with),
                  !lost || (left.contains(subject) && left.contains(with)),
                  !hidden.mentions(finding.mechanism, finding.effect, finding.source?.label, finding.source?.url)
            else { return nil }
            var finding = finding
            finding.subject = subject
            finding.with = with
            return finding
        }
        if lost {
            next.rescale()
            next.shift(by: first.0.tSec)
        }
        return Self(snapshot: next, doseIDs: kept.map(\.1), noteIDs: notes.map(\.1))
    }

    /// Each name a dose was shown under, to the one every dose under it takes now.
    private static func renames(
        _ pairs: [(PublicSessionSnapshot.Dose, UUID)], _ renamed: [UUID: String],
    ) -> [String: String] {
        var renames: [String: String] = [:]
        var split: Set<String> = []
        for (dose, id) in pairs {
            guard let name = renamed[id] else { continue }
            if let other = renames[dose.name], other != name { split.insert(dose.name) }
            renames[dose.name] = name
        }
        return renames.filter { !split.contains($0.key) }
    }

    /// Free text of the link with each hidden name replaced, `nil` when it still names a dose no
    /// longer on the link.
    private static func text(_ text: String?, hiding hidden: PublicShareHiddenNames, unnamed: Set<String>) -> String? {
        guard let text else { return nil }
        let redacted = hidden.redacted(text)
        return unnamed.contains { !$0.isEmpty && redacted.localizedCaseInsensitiveContains($0) } ? nil : redacted
    }
}

/// The graph's y-axis, as the builder draws it.
private nonisolated enum CurveScale {
    /// The top of the axis.
    static let top = 255.0
    /// The most the tallest curve is stretched to reach the top.
    static let maxStretch = 20.0
}

private nonisolated extension PublicSessionSnapshot {
    /// Stretches every curve by one factor so the tallest left reaches the top again.
    mutating func rescale() {
        let tallest = (doses.compactMap { $0.curve?.samples.max() } + lanes.compactMap { $0.samples.max() }).max() ?? 0
        guard tallest > 0, Double(tallest) < CurveScale.top else { return }
        let factor = min(CurveScale.top / Double(tallest), CurveScale.maxStretch)
        let scaled = { (samples: [Int]) in samples.map { min(Int((Double($0) * factor).rounded()), Int(CurveScale.top)) } }
        for index in doses.indices {
            doses[index].curve?.samples = scaled(doses[index].curve?.samples ?? [])
        }
        for index in lanes.indices {
            lanes[index].samples = scaled(lanes[index].samples)
        }
    }

    /// Moves the start to `seconds` after the old one, so times count from the first dose left.
    mutating func shift(by seconds: Int) {
        guard seconds != 0 else { return }
        startEpoch = startEpoch.map { $0 + seconds }
        for index in doses.indices {
            doses[index].tSec -= seconds
            doses[index].endSec = doses[index].endSec.map { $0 - seconds }
        }
        for index in notes.indices {
            notes[index].tSec -= seconds
        }
        for index in lanes.indices {
            lanes[index].startSec -= seconds
        }
        for index in eliminations.indices {
            eliminations[index].startSec -= seconds
            eliminations[index].t50Sec = eliminations[index].t50Sec.map { $0 - seconds }
            eliminations[index].t90Sec = eliminations[index].t90Sec.map { $0 - seconds }
            eliminations[index].clearedSec = eliminations[index].clearedSec.map { $0 - seconds }
        }
    }
}

// MARK: - What the session lost

extension PublicShareShown {
    /// What `session` no longer holds of this, for a link published under `options`: a dose or
    /// note deleted or moved out of the session, and each name the owner hid since that the link
    /// shows (``PublicShareHiddenNames``). A dose under a hidden name takes the title the owner's
    /// screen gives it now; one with no title left to show (a medication the link leaves out)
    /// goes. Any other edit, a title in another language included, takes nothing away. The
    /// substance catalog must be loaded. `relabel` answers the owner's own word for a canonical
    /// name.
    func taken(
        by session: Session, options: PublicSessionSnapshotBuilder.Options,
        relabel: @MainActor (String) -> String? = { CustomSubstanceStore.shared.relabel(forCanonicalName: $0) },
    ) -> Removal {
        var removal = Removal()
        // The title the owner's screen gives a dose, as ``DoseTitle`` resolves it.
        func titled(_ entry: DoseEntry) -> String {
            relabel(SubstanceLibrary.lookup(entry.substance)?.name ?? entry.substance) ?? DoseTitle.resolve(for: entry)
        }
        let doses = Dictionary(session.orderedDoses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let isLeft = { (entry: DoseEntry) in !options.includeBackgroundMeds && entry.isBackgroundMed }
        var published: [(entry: DoseEntry, title: String)] = []
        for id in doseIDs {
            guard let entry = doses[id] else {
                removal.doses.insert(id)
                continue
            }
            if !isLeft(entry) { published.append((entry, titled(entry))) }
        }
        let hidden = PublicShareHiddenNames.of(
            published: published, left: session.orderedDoses.filter(isLeft), relabel: relabel,
        )
        for (dose, id) in zip(snapshot.doses, doseIDs) {
            guard let entry = doses[id], hidden.mentions(dose.name) else { continue }
            let title = titled(entry)
            if isLeft(entry) || hidden.mentions(title) {
                removal.doses.insert(id)
            } else {
                removal.renamed[id] = title
            }
        }
        let notes = Set(session.orderedNotes.filter { $0.kind != .summary }.map(\.id))
        removal.notes = Set(noteIDs.filter { !notes.contains($0) })
        if snapshot.mentions(hidden) { removal.hidden = hidden }
        return removal
    }

    /// Everything of `session` that ``taken(by:options:relabel:)`` reads, hashed for this run of the
    /// app: two sessions with the same fingerprint lost the same things.
    static func fingerprint(of session: Session) -> Int {
        var hasher = Hasher()
        for dose in session.orderedDoses {
            hasher.combine(dose.id)
            hasher.combine(dose.substance)
            hasher.combine(dose.isBackgroundMed)
        }
        for note in session.orderedNotes {
            hasher.combine(note.id)
            hasher.combine(note.kindRaw)
        }
        return hasher.finalize()
    }
}

private nonisolated extension PublicSessionSnapshot {
    /// Whether anything the snapshot shows names one of `hidden`.
    func mentions(_ hidden: PublicShareHiddenNames) -> Bool {
        guard !hidden.names.isEmpty else { return false }
        var texts = [title, summary].compactMap(\.self)
        texts += doses.map(\.name)
        texts += lanes.map(\.name)
        texts += eliminations.map(\.name)
        texts += classWarnings.flatMap { [$0.a, $0.b, $0.detail] }
        for finding in pkFindings {
            texts += [finding.subject, finding.with, finding.mechanism, finding.effect, finding.source?.label, finding.source?.url]
                .compactMap(\.self)
        }
        texts += notes.compactMap(\.text)
        return texts.contains { hidden.mentions($0) }
    }
}
