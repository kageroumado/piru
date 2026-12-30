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

    /// A part of a note that can be cleared while the note stays.
    enum NotePart: Hashable, Sendable {
        case text
        case heartRate
        case shulgin
        case mood
        case energy
        case social
        case worked
        /// One descriptor, by the name the link shows.
        case descriptor(String)
    }

    /// What was taken from a link's session since the link was written.
    struct Removal: Equatable, Sendable {
        var doses: Set<UUID> = []
        var notes: Set<UUID> = []
        /// What was cleared from a note that is still there.
        var noteParts: [UUID: Set<NotePart>] = [:]
        var title = false
        var summary = false

        var isEmpty: Bool {
            doses.isEmpty && notes.isEmpty && noteParts.isEmpty && !title && !summary
        }
    }

    /// This with `removal` taken out, and what was drawn from it with it, `nil` when no dose is
    /// left. Everything left is what the link showed: curves are scaled to the tallest left,
    /// times count from the first dose left, and a row that may have counted a dose taken away
    /// (a stacked curve, a clearance, an interaction naming it) is dropped, since it cannot be
    /// drawn again from what is kept. Text that names a dose no longer on the link goes too.
    func removing(_ removal: Removal) -> Self? {
        let pairs = Array(zip(snapshot.doses, doseIDs))
        let kept = pairs.filter { !removal.doses.contains($0.1) }
        guard let first = kept.min(by: { $0.0.tSec < $1.0.tSec }) else { return nil }
        let gone = Set(pairs.filter { removal.doses.contains($0.1) }.map(\.0.name))
        let names = kept.map(\.0.name)
        let left = Set(names)
        let unnamed = gone.subtracting(left)

        var next = snapshot
        // A snapshot rewritten for a removal no longer follows its session.
        next.autoUpdate = false
        next.doses = kept.map(\.0)
        if removal.title || Self.names(unnamed, in: next.title) { next.title = nil }
        if removal.summary || Self.names(unnamed, in: next.summary) { next.summary = nil }
        var notes: [(PublicSessionSnapshot.Note, UUID)] = []
        for (note, id) in zip(snapshot.notes, noteIDs) where !removal.notes.contains(id) {
            var note = note
            for part in removal.noteParts[id] ?? [] {
                Self.clear(part, of: &note)
            }
            if Self.names(unnamed, in: note.text) { note.text = nil }
            let rated = [note.shulgin, note.mood, note.energy, note.social, note.worked].contains { $0 != nil }
            guard note.text != nil || note.heartRate != nil || !note.descriptors.isEmpty || rated else { continue }
            notes.append((note, id))
        }
        next.notes = notes.map(\.0)

        if !removal.doses.isEmpty {
            let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
            // A row is kept only when no dose under its name was taken and every dose it
            // counts is still there.
            next.lanes = next.lanes.filter { !gone.contains($0.name) && counts[$0.name, default: 0] >= $0.doseCount }
            next.eliminations = next.eliminations.filter { !gone.contains($0.name) && counts[$0.name, default: 0] >= $0.doseCount }
            next.classWarnings = next.classWarnings.filter { left.contains($0.a) && left.contains($0.b) }
            next.pkFindings = next.pkFindings.filter { left.contains($0.subject) && left.contains($0.with) }
            next.rescale()
            next.shift(by: first.0.tSec)
        }
        return Self(snapshot: next, doseIDs: kept.map(\.1), noteIDs: notes.map(\.1))
    }

    /// Whether `text` names one of `names`.
    private static func names(_ names: Set<String>, in text: String?) -> Bool {
        guard let text else { return false }
        return names.contains { !$0.isEmpty && text.localizedCaseInsensitiveContains($0) }
    }

    private static func clear(_ part: NotePart, of note: inout PublicSessionSnapshot.Note) {
        switch part {
        case .text: note.text = nil
        case .heartRate: note.heartRate = nil
        case .shulgin: note.shulgin = nil
        case .mood: note.mood = nil
        case .energy: note.energy = nil
        case .social: note.social = nil
        case .worked: note.worked = nil
        case let .descriptor(name): note.descriptors.removeAll { $0.name == name }
        }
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
    /// What `session` no longer holds of this, for a link published under `options`: a dose
    /// deleted, moved out of the session, made a left-out medication or shown under another
    /// title (a relabel added, renamed or deleted, a product or form changed); a note deleted;
    /// a part of a note, the title or the summary cleared. An edit that leaves a thing there
    /// takes nothing away. The substance catalog must be loaded.
    func taken(by session: Session, options: PublicSessionSnapshotBuilder.Options) -> Removal {
        var removal = Removal()
        let doses = Dictionary(session.orderedDoses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (dose, id) in zip(snapshot.doses, doseIDs) {
            guard let entry = doses[id], options.includeBackgroundMeds || !entry.isBackgroundMed,
                  DoseTitle.resolve(for: entry) == dose.name
            else {
                removal.doses.insert(id)
                continue
            }
        }
        let notes = Dictionary(session.orderedNotes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ontology = SubjectiveEffectOntology.shared
        for (note, id) in zip(snapshot.notes, noteIDs) {
            guard let current = notes[id], current.kind != .summary else {
                removal.notes.insert(id)
                continue
            }
            var parts: Set<NotePart> = []
            if note.text != nil, Self.isBlank(current.text) { parts.insert(.text) }
            if note.heartRate != nil, current.heartRate == nil || !options.includeHeartRate { parts.insert(.heartRate) }
            let ratings: [(Int?, Int?, NotePart)] = [
                (note.shulgin, current.shulgin, .shulgin), (note.mood, current.mood, .mood),
                (note.energy, current.energy, .energy), (note.social, current.social, .social),
                (note.worked, current.worked, .worked),
            ]
            for (shown, now, part) in ratings where shown != nil && now == nil {
                parts.insert(part)
            }
            let named = Set(current.descriptors.compactMap(ontology.concept(id:)).map(\.localizedName))
            for descriptor in note.descriptors where !named.contains(descriptor.name) {
                parts.insert(.descriptor(descriptor.name))
            }
            if !parts.isEmpty { removal.noteParts[id] = parts }
        }
        if snapshot.title != nil, case .session = options.title, Self.isBlank(session.title) { removal.title = true }
        if snapshot.summary != nil, Self.isBlank(session.note) { removal.summary = true }
        return removal
    }

    /// Everything of `session` that ``taken(by:options:)`` reads, hashed for this run of the
    /// app: two sessions with the same fingerprint lost the same things.
    static func fingerprint(of session: Session) -> Int {
        var hasher = Hasher()
        hasher.combine(session.title)
        hasher.combine(session.note)
        for dose in session.orderedDoses {
            hasher.combine(dose.id)
            hasher.combine(dose.substance)
            hasher.combine(dose.productName)
            hasher.combine(dose.isomer)
            hasher.combine(dose.releaseForm)
            hasher.combine(dose.saltForm)
            hasher.combine(dose.displayNameSnapshot)
            hasher.combine(dose.isBackgroundMed)
        }
        for note in session.orderedNotes {
            hasher.combine(note.id)
            hasher.combine(note.kindRaw)
            hasher.combine(note.text)
            hasher.combine(note.heartRate)
            hasher.combine(note.descriptors)
            for rating in [note.shulgin, note.mood, note.energy, note.social, note.worked] {
                hasher.combine(rating)
            }
        }
        return hasher.finalize()
    }

    private static func isBlank(_ text: String?) -> Bool {
        text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
    }
}
