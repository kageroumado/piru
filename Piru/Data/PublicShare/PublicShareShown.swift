import CryptoKit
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
    /// What each shown field was written from, `nil` for a copy kept by a build that recorded none.
    var fields: Fields?
    /// How far the curves are stretched past the drawn amplitude, every removal's rescaling
    /// included: never past the builder's cap. `nil` for a copy that recorded none, which is
    /// stretched no further.
    var stretch: Double?

    /// The journal value behind each field the snapshot shows, as a ``digest(_:)``: a field whose
    /// value is no longer this was cleared or rewritten.
    nonisolated struct Fields: Codable, Equatable, Sendable {
        /// The session's title, when the link shows it.
        var title: String?
        /// The session's note, when the link shows it as the summary.
        var summary: String?
        /// One per ``PublicShareShown/noteIDs``.
        var notes: [Note]
        /// One per ``PublicShareShown/doseIDs``, `nil` for a copy that recorded none.
        var doses: [Dose]?

        /// What a dose was: a dose that is another substance now is no longer the one shown.
        nonisolated struct Dose: Codable, Equatable, Sendable {
            /// The catalog substance, by its uid.
            var substance: String
            /// The product and form the title was drawn from.
            var form: String
        }

        nonisolated struct Note: Codable, Equatable, Sendable {
            var text: String?
            var heartRate: String?
            /// Shulgin, mood, energy, social and worked, in that order.
            var ratings: [String?]
            /// The id of each descriptor shown, in order.
            var descriptors: [String]
        }
    }

    init(
        snapshot: PublicSessionSnapshot, doseIDs: [UUID], noteIDs: [UUID], fields: Fields? = nil, stretch: Double? = nil,
    ) {
        self.snapshot = snapshot
        self.doseIDs = doseIDs
        self.noteIDs = noteIDs
        self.fields = fields
        self.stretch = stretch
    }

    /// A journal value as ``Fields`` keeps it: never the value, only a hash that tells it apart.
    static func digest(_ value: (some CustomStringConvertible)?) -> String {
        let tagged = value.map { "v\($0.description)" } ?? "-"
        return Data(SHA256.hash(data: Data(tagged.utf8)).prefix(16)).base64EncodedString()
    }

    /// What ``stored()`` wrote, `nil` for bytes this build cannot read.
    init?(stored: Data?) {
        guard let stored, let json = RawInflate.inflate(stored, limit: PublicShareWire.inflateLimit),
              let shown = try? JSONDecoder().decode(Self.self, from: json),
              shown.snapshot.v == PublicSessionSnapshot.currentVersion, shown.snapshot.kind == PublicSessionSnapshot.kind,
              shown.doseIDs.count == shown.snapshot.doses.count, shown.noteIDs.count == shown.snapshot.notes.count
        else { return nil }
        self = shown
        if let fields, !Self.fits(fields, snapshot) { self.fields = nil }
    }

    private static func fits(_ fields: Fields, _ snapshot: PublicSessionSnapshot) -> Bool {
        fields.notes.count == snapshot.notes.count && (fields.doses?.count ?? snapshot.doses.count) == snapshot.doses.count
            && zip(fields.notes, snapshot.notes).allSatisfy {
                $0.ratings.count == Rating.count && $0.descriptors.count == $1.descriptors.count
            }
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
        /// What was cleared or rewritten in a note that is still there.
        var noteParts: [UUID: Set<NotePart>] = [:]
        var title = false
        var summary = false
        /// The name each dose that showed a hidden name is shown under now.
        var renamed: [UUID: String] = [:]
        /// The hidden names the link shows, to be replaced as a fresh build would.
        var hidden = PublicShareHiddenNames([String]())

        var isEmpty: Bool {
            doses.isEmpty && notes.isEmpty && noteParts.isEmpty && !title && !summary && renamed.isEmpty
                && hidden.names.isEmpty
        }
    }

    /// A field of a note.
    enum NotePart: Hashable, Sendable {
        case text
        case heartRate
        /// A rating, by its place in ``Fields/Note/ratings``.
        case rating(Int)
        /// A descriptor, by its place on the note.
        case descriptor(Int)
    }

    /// The ratings of a note, in the order ``Fields/Note/ratings`` keeps them.
    nonisolated enum Rating {
        static let count = 5

        static func of(_ note: PublicSessionSnapshot.Note) -> [Int?] {
            [note.shulgin, note.mood, note.energy, note.social, note.worked]
        }

        static func clear(_ index: Int, of note: inout PublicSessionSnapshot.Note) {
            switch index {
            case 0: note.shulgin = nil
            case 1: note.mood = nil
            case 2: note.energy = nil
            case 3: note.social = nil
            default: note.worked = nil
            }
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
        var fields = self.fields
        if let doses = fields?.doses {
            fields?.doses = zip(doses, doseIDs).filter { !removal.doses.contains($0.1) }.map(\.0)
        }
        // A cleared title is published as an untitled session's is: with none.
        next.title = removal.title ? nil : Self.text(next.title, hiding: hidden, unnamed: unnamed)
        next.summary = removal.summary ? nil : Self.text(next.summary, hiding: hidden, unnamed: unnamed)
        if next.title == nil { fields?.title = nil }
        if next.summary == nil { fields?.summary = nil }
        var notes: [(note: PublicSessionSnapshot.Note, id: UUID, fields: Fields.Note?)] = []
        for (index, (note, id)) in zip(snapshot.notes, noteIDs).enumerated() where !removal.notes.contains(id) {
            var note = note
            var digests = fields?.notes[index]
            let parts = removal.noteParts[id] ?? []
            if parts.contains(.text) { note.text = nil }
            note.text = Self.text(note.text, hiding: hidden, unnamed: unnamed)
            if note.text == nil { digests?.text = nil }
            if parts.contains(.heartRate) {
                note.heartRate = nil
                digests?.heartRate = nil
            }
            for rating in 0 ..< Rating.count where parts.contains(.rating(rating)) {
                Rating.clear(rating, of: &note)
                digests?.ratings[rating] = nil
            }
            let cleared = Set(note.descriptors.indices.filter { parts.contains(.descriptor($0)) })
            note.descriptors = note.descriptors.enumerated().filter { !cleared.contains($0.offset) }.map(\.element)
            let keptDescriptors = (digests?.descriptors ?? []).enumerated().filter { !cleared.contains($0.offset) }.map(\.element)
            digests?.descriptors = keptDescriptors
            let rated = Rating.of(note).contains { $0 != nil }
            guard note.text != nil || note.heartRate != nil || !note.descriptors.isEmpty || rated else { continue }
            notes.append((note, id, digests))
        }
        next.notes = notes.map(\.note)
        fields?.notes = notes.compactMap(\.fields)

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
        var stretch = stretch
        if lost {
            stretch = next.rescale(from: stretch ?? CurveScale.maxStretch)
            next.shift(by: first.0.tSec)
        }
        return Self(snapshot: next, doseIDs: kept.map(\.1), noteIDs: notes.map(\.id), fields: fields, stretch: stretch)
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
    /// Stretches every curve by one factor so the tallest left reaches the top again, as far as
    /// the builder would have stretched it.
    /// Answers the stretch after it, from `stretch` before it: the product stays within
    /// ``CurveScale/maxStretch``.
    mutating func rescale(from stretch: Double) -> Double {
        let tallest = (doses.compactMap { $0.curve?.samples.max() } + lanes.compactMap { $0.samples.max() }).max() ?? 0
        guard tallest > 0, Double(tallest) < CurveScale.top, stretch > 0, stretch < CurveScale.maxStretch else { return stretch }
        let factor = min(CurveScale.top / Double(tallest), CurveScale.maxStretch / stretch)
        guard factor > 1 else { return stretch }
        let scaled = { (samples: [Int]) in samples.map { min(Int((Double($0) * factor).rounded()), Int(CurveScale.top)) } }
        for index in doses.indices {
            if let samples = doses[index].curve?.samples {
                doses[index].curve?.samples = scaled(samples)
            }
        }
        for index in lanes.indices {
            lanes[index].samples = scaled(lanes[index].samples)
        }
        return stretch * factor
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
        let identities = fields?.doses
        var published: [(entry: DoseEntry, title: String)] = []
        // The doses that are still the substance shown, and whether their product and form are too.
        var same: [UUID: (entry: DoseEntry, formKept: Bool)] = [:]
        for (index, id) in doseIDs.enumerated() {
            guard let entry = doses[id] else {
                removal.doses.insert(id)
                continue
            }
            let now = Self.identity(of: entry)
            if let was = identities?[index], was.substance != now.substance {
                // Changed to another substance: the dose the link showed is gone.
                removal.doses.insert(id)
                continue
            }
            // Unknown without the identities: a dose that would need a new title goes.
            same[id] = (entry, identities.map { $0[index].form == now.form } ?? false)
            if !isLeft(entry) { published.append((entry, titled(entry))) }
        }
        let catalog = PublicShareHiddenNames.of(
            published: published, left: session.orderedDoses.filter(isLeft), relabel: relabel,
        )
        // A title the link showed for a dose since relabeled is hidden too, whatever form it
        // took: a product, an ester, another language.
        var renamedTitles: [String] = []
        for (dose, id) in zip(snapshot.doses, doseIDs) {
            guard let entry = same[id]?.entry, !isLeft(entry),
                  let word = relabel(SubstanceLibrary.lookup(entry.substance)?.name ?? entry.substance),
                  dose.name.caseInsensitiveCompare(word) != .orderedSame
            else { continue }
            renamedTitles.append(dose.name)
        }
        let hidden = PublicShareHiddenNames(catalog.names + renamedTitles)
        for (dose, id) in zip(snapshot.doses, doseIDs) {
            guard let match = same[id], hidden.mentions(dose.name) else { continue }
            let entry = match.entry
            let title = titled(entry)
            // A title drawn from another product or form would publish the edit: the dose goes.
            if isLeft(entry) || !match.formKept || hidden.mentions(title) {
                removal.doses.insert(id)
            } else {
                removal.renamed[id] = title
            }
        }
        let notes = Dictionary(
            session.orderedNotes.filter { $0.kind != .summary }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first },
        )
        for (index, id) in noteIDs.enumerated() {
            guard let note = notes[id] else {
                removal.notes.insert(id)
                continue
            }
            guard let shown = fields?.notes[index] else { continue }
            let parts = Self.changed(shown, from: note)
            if !parts.isEmpty { removal.noteParts[id] = parts }
        }
        if let title = fields?.title, Self.digest(session.title) != title { removal.title = true }
        if let summary = fields?.summary, Self.digest(session.note) != summary { removal.summary = true }
        if snapshot.mentions(hidden) { removal.hidden = hidden }
        return removal
    }

    /// What `entry` is, as ``Fields/Dose`` keeps it.
    static func identity(of entry: DoseEntry) -> Fields.Dose {
        let substance = SubstanceLibrary.lookup(entry.substance)
        let uid = substance?.substanceUID ?? (substance?.name ?? entry.substance).lowercased()
        let form = [entry.productName, entry.isomer, entry.releaseForm, entry.saltForm].map { $0 ?? "" }
            .joined(separator: "\u{1F}")
        return Fields.Dose(substance: digest(uid), form: digest(form))
    }

    /// The digests a note's shown fields are written from (``Fields``): each field `shown` holds,
    /// from the journal's `note`. A field the snapshot does not show has none.
    static func fields(of shown: PublicSessionSnapshot.Note, from note: SessionNote, descriptors: [String]) -> Fields.Note {
        let ratings = [note.shulgin, note.mood, note.energy, note.social, note.worked]
        return Fields.Note(
            text: shown.text == nil ? nil : digest(note.text),
            heartRate: shown.heartRate == nil ? nil : digest(note.heartRate),
            ratings: zip(Rating.of(shown), ratings).map { $0 == nil ? nil : digest($1) },
            descriptors: descriptors.map { digest($0) },
        )
    }

    /// The fields of `shown` whose journal value `note` no longer holds.
    private static func changed(_ shown: Fields.Note, from note: SessionNote) -> Set<NotePart> {
        var parts: Set<NotePart> = []
        if let text = shown.text, digest(note.text) != text { parts.insert(.text) }
        if let heartRate = shown.heartRate, digest(note.heartRate) != heartRate { parts.insert(.heartRate) }
        let ratings = [note.shulgin, note.mood, note.energy, note.social, note.worked]
        for (index, (was, now)) in zip(shown.ratings, ratings).enumerated() {
            if let was, digest(now) != was { parts.insert(.rating(index)) }
        }
        let present = Set(note.descriptors.map { digest($0) })
        for (index, descriptor) in shown.descriptors.enumerated() where !present.contains(descriptor) {
            parts.insert(.descriptor(index))
        }
        return parts
    }

    /// Everything of `session` that ``taken(by:options:relabel:)`` reads, hashed for this run of the
    /// app: two sessions with the same fingerprint lost the same things.
    static func fingerprint(of session: Session) -> Int {
        var hasher = Hasher()
        hasher.combine(session.title)
        hasher.combine(session.note)
        for dose in session.orderedDoses {
            hasher.combine(dose.id)
            hasher.combine(dose.substance)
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
