import Foundation
import SwiftData

/// Turns one session into the snapshot a public link shows.
///
/// A snapshot holds what the owner chose to publish and nothing that is beside it in the
/// journal: no dose note, tag, place, injection site, time zone, record id, body weight or
/// profile. A background medication the owner left out is dropped before anything is computed,
/// so no curve, clearance or interaction can name it. Names are the titles the owner's own
/// screen shows, relabels included. A catalog sentence that would name what a relabel or the
/// left-out medication hides is left out, and the owner's own text has each such name
/// replaced (``PublicShareHiddenNames``).
///
/// The substance catalog must be loaded first (`SubstanceStore.ensureAllLoaded()`).
@MainActor
enum PublicSessionSnapshotBuilder {
    /// What the owner chose to publish.
    struct Options: Equatable, Sendable {
        /// What the link shows as the session's title.
        enum Title: Equatable, Sendable {
            /// The session's own title.
            case session
            case custom(String)
            case omitted
        }

        var timeMode: PublishedShare.TimeMode = .relative
        var includeNotes = false
        var includeBackgroundMeds = false
        var includeHeartRate = false
        /// Whether the link is replaced as the session changes. Published as `autoUpdate` only
        /// while the session is live.
        var autoUpdate = false
        var title: Title = .session
    }

    private enum Sampling {
        /// Steps across one dose's curve.
        static let dose = 48
        /// Steps across one substance's stacked curve.
        static let lane = 96
        /// The top of the graph's y-axis.
        static let top = 255.0
        /// The most the tallest curve is stretched to fill the graph, as the app's timeline
        /// stretches it.
        static let maxNormalization = 20.0
    }

    private enum Text {
        static let titleCharacters = 200
    }

    /// The snapshot of `session` under `options`, `nil` when no dose is left to publish.
    static func build(
        session: Session, options: Options, colors: [SubstanceColor], now: Date = .now,
        relabeled: (String) -> Bool = { isRelabeled($0) },
    ) -> PublicSessionSnapshot? {
        make(session: session, options: options, colors: colors, now: now, relabeled: relabeled)?.snapshot
    }

    /// A snapshot with the facts of what it shows, which a later build is compared with to tell
    /// a removal from an edit (``PublicShareShownFacts``).
    struct Built {
        let snapshot: PublicSessionSnapshot
        /// One line per thing shown that can be taken away: each dose and note by its record id,
        /// each part of a note that holds something, each name a dose is shown under, and the
        /// title and summary when there is one. Never published.
        let facts: Set<String>
    }

    /// What ``Built/facts`` names a dose and a note by.
    enum Fact {
        static func dose(_ id: UUID) -> String {
            "dose:\(id.uuidString)"
        }

        static func note(_ id: UUID) -> String {
            "note:\(id.uuidString)"
        }
    }

    /// ``build(session:options:colors:now:relabeled:)`` with what the snapshot shows. With
    /// `keeping`, only the doses and notes whose ``Fact`` it answers `true` for are published.
    static func make(
        session: Session, options: Options, colors: [SubstanceColor], now: Date = .now,
        relabeled: (String) -> Bool = { isRelabeled($0) }, keeping: ((String) -> Bool)? = nil,
    ) -> Built? {
        let left = session.orderedDoses.filter { !options.includeBackgroundMeds && $0.isBackgroundMed }
        let entries = Array(
            session.orderedDoses
                .filter { (options.includeBackgroundMeds || !$0.isBackgroundMed) && (keeping?(Fact.dose($0.id)) ?? true) }
                .prefix(PublicSessionSnapshot.Limit.doses),
        )
        guard let start = entries.first?.timestamp else { return nil }
        let isLive = SessionStateExport.isLive(entries, now: now)
        let tintMap = colors.tintMap
        let doses = entries.map { entry in
            let tint = SubstancePalette.tint(for: entry.substance, tintMap: tintMap).roundedToEncoding
            return PublishedDose(
                entry: entry, title: DoseTitle.resolve(for: entry), tint: tint,
                state: ActiveSubstanceState.from(entry: entry, tint: tint),
            )
        }
        let graph = Graph(doses: doses, start: start)
        let hidden = PublicShareHiddenNames.of(published: doses.map { (entry: $0.entry, title: $0.title) }, left: left)

        let notes = options.includeNotes
            ? notes(of: session, start: start, includeHeartRate: options.includeHeartRate, hiding: hidden, keeping: keeping) : []
        let snapshot = PublicSessionSnapshot(
            app: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            lang: AppLanguageRuntime.localization,
            timeMode: options.timeMode,
            startEpoch: options.timeMode == .clock ? Int(start.timeIntervalSince1970.rounded(.down)) : nil,
            publishedHourEpoch: publishedHour(now),
            isLive: isLive,
            autoUpdate: options.autoUpdate && isLive,
            title: title(of: session, options.title, hiding: hidden),
            summary: options.includeNotes ? cut(session.note, hiding: hidden) : nil,
            doses: doses.map { row(for: $0, graph: graph, start: start) },
            lanes: lanes(of: doses, graph: graph, start: start),
            eliminations: eliminations(of: entries, tintMap: tintMap, start: start, now: now, relabeled: relabeled),
            classWarnings: classWarnings(of: doses, hiding: hidden, now: now, relabeled: relabeled),
            pkFindings: pkFindings(of: doses, hiding: hidden),
            notes: notes.map(\.note),
        )
        var facts = Set(entries.map { Fact.dose($0.id) }).union(doses.map { "name:\($0.title)" })
        if snapshot.title != nil { facts.insert("title") }
        if snapshot.summary != nil { facts.insert("summary") }
        for (note, id) in notes {
            let fact = Fact.note(id)
            facts.insert(fact)
            if note.text != nil { facts.insert("\(fact):text") }
            if note.heartRate != nil { facts.insert("\(fact):heartRate") }
            if !note.descriptors.isEmpty { facts.insert("\(fact):descriptors") }
            if [note.shulgin, note.mood, note.energy, note.social, note.worked].contains(where: { $0 != nil }) {
                facts.insert("\(fact):ratings")
            }
        }
        return Built(snapshot: snapshot, facts: facts)
    }

    /// The start of the UTC hour `date` falls in, in seconds since 1970.
    static func publishedHour(_ date: Date) -> Int {
        let hour = 3_600
        return Int(date.timeIntervalSince1970.rounded(.down)) / hour * hour
    }

    // MARK: Doses

    /// One dose to publish, with what was resolved for it once.
    private struct PublishedDose {
        let entry: DoseEntry
        /// The title the owner's screen shows for the dose.
        let title: String
        let tint: P3Color
        /// The dose's effect curve, `nil` for a dose the app draws none for.
        let state: ActiveSubstanceState?
    }

    /// The one y-axis every curve of the snapshot is drawn on. The tallest curve, stacked or
    /// alone, reaches the top; every other keeps its proportion to it.
    private struct Graph {
        let states: [ActiveSubstanceState]
        let groups: [[ActiveSubstanceState]]
        let maxDose: [String: Double]
        let normalization: Double

        init(doses: [PublishedDose], start: Date) {
            let states = doses.compactMap(\.state)
            let groups = TimelineCurveModel.stackedGroups(of: states)
            self.states = states
            self.groups = groups
            var maxDose: [String: Double] = [:]
            for state in states {
                let key = state.substanceName.lowercased()
                maxDose[key] = max(maxDose[key] ?? 0, state.amount)
            }
            self.maxDose = maxDose
            let courses = groups.map(TimelineCurveModel.zeroOrderCourse(for:))
            let peaks = [true, false].map { stacked in
                TimelineCurveModel.peakCurveValue(
                    substances: states, stackedGroups: groups, stackedCourses: courses, earliestDose: start,
                    maxDose: maxDose, stackRedoses: stacked,
                )
            }
            normalization = min(1 / (peaks.max() ?? 1), Sampling.maxNormalization)
        }
    }

    private static func row(for dose: PublishedDose, graph: Graph, start: Date) -> PublicSessionSnapshot.Dose {
        let entry = dose.entry
        let category = SubstanceLibrary.lookup(entry.substance)?.category
        return PublicSessionSnapshot.Dose(
            name: dose.title,
            amount: entry.isUnknownDose ? nil : entry.amount,
            unit: entry.unit,
            amountText: amountText(of: entry),
            unknown: entry.isUnknownDose,
            approximate: entry.isApproximate,
            route: entry.route.rawValue,
            routeText: String(localized: entry.route.localizedName),
            tSec: seconds(from: start, to: entry.timestamp),
            endSec: entry.endTime.flatMap { $0 > entry.timestamp ? seconds(from: start, to: $0) : nil },
            color: dose.tint,
            background: entry.isBackgroundMed,
            endsInSleep: category.map { SubstanceCategory.wakePromoting.contains($0) } ?? false,
            phases: dose.state.map(phases),
            curve: dose.state.map { curve(of: $0, graph: graph) },
        )
    }

    /// The amount as the journal's timeline prints it.
    private static func amountText(of entry: DoseEntry) -> String {
        if entry.isUnknownDose { return entry.relativeAmount?.text(unit: entry.unit) ?? "? \(entry.unit)" }
        return DoseReadout.text(
            amount: entry.amount, unit: entry.unit, isApproximate: entry.isApproximate, deviation: entry.amountDeviation,
        )
    }

    private static func phases(of state: ActiveSubstanceState) -> PublicSessionSnapshot.Phases {
        let onset = seconds(minutes: state.onsetEndMinutes)
        let comeup = max(onset, seconds(minutes: state.comeupEndMinutes))
        let peak = max(comeup, seconds(minutes: state.peakEndMinutes))
        let offset = max(peak, seconds(minutes: state.offsetEndMinutes))
        let after = max(offset, seconds(minutes: max(state.afterglowEndMinutes ?? 0, state.totalMinutes)))
        return PublicSessionSnapshot.Phases(onsetEnd: onset, comeupEnd: comeup, peakEnd: peak, offsetEnd: offset, afterEnd: after)
    }

    private static func curve(of state: ActiveSubstanceState, graph: Graph) -> PublicSessionSnapshot.Curve {
        let extent = TimelineCurveModel.curveExtent(for: state)
        let amplitude = TimelineCurveModel.drawnAmplitude(
            for: state, substances: graph.states, maxDose: graph.maxDose, yNorm: graph.normalization,
        )
        let samples = (0 ... Sampling.dose).map { step in
            height(TimelineCurveModel.intensity(at: Double(step) / Double(Sampling.dose) * extent, for: state) * amplitude)
        }
        return PublicSessionSnapshot.Curve(durSec: seconds(minutes: extent), shapeOnly: state.isShapeOnly, samples: samples)
    }

    // MARK: Lanes

    private static func lanes(of doses: [PublishedDose], graph: Graph, start: Date) -> [PublicSessionSnapshot.Lane] {
        var unclaimed = doses.filter { $0.state != nil }
        var lanes: [PublicSessionSnapshot.Lane] = []
        for group in graph.groups.prefix(PublicSessionSnapshot.Limit.lanes) {
            // The doses behind the group's curves, to name the lane as the owner's screen would.
            var members: [PublishedDose] = []
            for state in group {
                guard let index = unclaimed.firstIndex(where: { $0.state == state }) else { continue }
                members.append(unclaimed.remove(at: index))
            }
            let range = TimelineCurveModel.stackedGroupRange(group, earliestDose: start)
            let span = range.end - range.start
            guard span > 0, let first = members.first else { continue }
            let factor = TimelineCurveModel.stackedAmplitudeFactor(group, earliestDose: start, yNorm: graph.normalization)
            let samples = (0 ... Sampling.lane).map { step in
                let minutes = range.start + Double(step) / Double(Sampling.lane) * span
                return height(
                    TimelineCurveModel.stackedIntensity(atGlobalMinutes: minutes, group: group, earliestDose: start)
                        * graph.normalization * factor,
                )
            }
            lanes.append(PublicSessionSnapshot.Lane(
                name: sharedName(of: members), color: first.tint, doseCount: group.count,
                startSec: seconds(minutes: range.start), durSec: seconds(minutes: span), samples: samples,
            ))
        }
        return lanes
    }

    /// One name for several doses of a substance: the title they all show, else the name the
    /// session's clearance section gives them (a relabel, a brand they share, the catalog's
    /// display title, in that order).
    private static func sharedName(of doses: [PublishedDose]) -> String {
        let titles = Set(doses.map(\.title))
        if titles.count == 1, let title = titles.first { return title }
        return SessionStateExport.eliminationPools(of: doses.map(\.entry), onBoard: nil).first?.name
            ?? doses.first?.title ?? ""
    }

    // MARK: Renamed substances

    /// Whether the owner relabeled `substance`. A relabel hides a name, so the snapshot also
    /// leaves out what would name it back: its clearance curve, whose timing gives the
    /// half-life, and a class warning, which names the class. Its effect curve and dose times
    /// still show, and the share sheet says so.
    @MainActor
    static func isRelabeled(_ substance: String) -> Bool {
        let canonical = SubstanceLibrary.lookup(substance)?.name ?? substance
        return CustomSubstanceStore.shared.relabel(forCanonicalName: canonical) != nil
    }

    // MARK: Clearance

    private static func eliminations(
        of entries: [DoseEntry], tintMap: [String: P3Color], start: Date, now: Date,
        relabeled: (String) -> Bool,
    ) -> [PublicSessionSnapshot.Elimination] {
        SessionStateExport.eliminationPools(of: entries, onBoard: nil)
            .prefix(PublicSessionSnapshot.Limit.eliminations)
            .compactMap { pool -> PublicSessionSnapshot.Elimination? in
                guard let group = SessionStateExport.eliminationGroup(for: pool, now: now),
                      let substance = pool.entries.first?.substance
                else { return nil }
                // A clearance curve gives the half-life back from its timing.
                guard !relabeled(substance) else { return nil }
                return elimination(group, tint: SubstancePalette.tint(for: substance, tintMap: tintMap).roundedToEncoding, start: start)
            }
    }

    private static func elimination(
        _ group: SessionStateExport.EliminationGroup, tint: P3Color, start: Date,
    ) -> PublicSessionSnapshot.Elimination {
        var published = PublicSessionSnapshot.Elimination(
            name: group.name, color: tint, doseCount: group.doseCount, model: .unknown, halfLifeMin: nil,
            unit: group.unit, startSec: seconds(from: start, to: group.groupStart),
            durSec: seconds(minutes: group.horizonMinutes), peakAmount: nil, t50Sec: nil, t90Sec: nil,
            clearedSec: nil, samples: nil,
        )
        guard let peak = group.curve.max(), peak.isFinite, peak > 0 else { return published }
        switch group.model {
        case let .firstOrder(halfLifeMinutes, _, _, t50, t90, cleared):
            published.model = .firstOrder
            published.halfLifeMin = (halfLifeMinutes * 10).rounded() / 10
            published.t50Sec = seconds(from: start, to: t50)
            published.t90Sec = seconds(from: start, to: t90)
            published.clearedSec = seconds(from: start, to: cleared)
        case let .zeroOrder(_, _, t50, t90, modelZero):
            published.model = .zeroOrder
            published.t50Sec = seconds(from: start, to: t50)
            published.t90Sec = seconds(from: start, to: t90)
            published.clearedSec = seconds(from: start, to: modelZero)
        case .unknown:
            return published
        }
        published.peakAmount = significant(peak)
        published.samples = group.curve.map { height($0 / peak) }
        return published
    }

    // MARK: Interactions

    /// Class and override rules between the published substances. A pharmacokinetic or enzyme
    /// result is a measurement with no severity of its own and is never placed here.
    private static func classWarnings(
        of doses: [PublishedDose], hiding hidden: PublicShareHiddenNames, now: Date, relabeled: (String) -> Bool,
    ) -> [PublicSessionSnapshot.ClassWarning] {
        let entries = doses.map(\.entry)
        var titles: [String: String] = [:]
        for dose in doses where titles[dose.entry.substance.lowercased()] == nil {
            titles[dose.entry.substance.lowercased()] = dose.title
        }
        let names = Set(entries.map(\.substance)).sorted()
        var seen: Set<String> = []
        let warnings = InteractionChecker.checkBatch(names, against: entries, policy: .explore, at: now)
            .filter { !$0.ruleKey.hasPrefix("pk:") && !$0.ruleKey.hasPrefix("enzyme:") }
            // Most severe first, then by name, so the same session lists them the same way.
            .sorted { ($1.severity, $0.substanceA, $0.substanceB) < ($0.severity, $1.substanceA, $1.substanceB) }
            .compactMap { result -> PublicSessionSnapshot.ClassWarning? in
                guard let a = titles[result.substanceA.lowercased()], let b = titles[result.substanceB.lowercased()],
                      !relabeled(result.substanceA), !relabeled(result.substanceB)
                else { return nil }
                let detail = SessionStateExport.cleanDescription(result.description)
                guard !hidden.mentions(detail), seen.insert("\(a)\u{1F}\(b)\u{1F}\(detail)").inserted else { return nil }
                return PublicSessionSnapshot.ClassWarning(severity: name(of: result.severity), a: a, b: b, detail: cut(detail) ?? "")
            }
        return Array(warnings.prefix(PublicSessionSnapshot.Limit.classWarnings))
    }

    private static func name(of severity: InteractionSeverity) -> String {
        switch severity {
        case .caution: "caution"
        case .unsafe: "unsafe"
        case .dangerous: "dangerous"
        }
    }

    /// Measured interactions whose source names another published substance. A row that names
    /// a class ("CYP3A4 inhibitors") connects nothing here: matching a class to a logged
    /// substance would be a claim the source did not make. Both sides are named by the titles
    /// the owner's screen shows, never by the source's own wording.
    private static func pkFindings(
        of doses: [PublishedDose], hiding hidden: PublicShareHiddenNames,
    ) -> [PublicSessionSnapshot.PKFinding] {
        var titles: [String: String] = [:]
        var owners: [(name: String, canonical: String)] = []
        for dose in doses {
            guard let canonical = SubstanceLibrary.lookup(dose.entry.substance)?.name.lowercased(),
                  titles[canonical] == nil
            else { continue }
            titles[canonical] = dose.title
            owners.append((dose.entry.substance, canonical))
        }
        guard owners.count > 1 else { return [] }
        var seen: Set<Int64> = []
        var findings: [PublicSessionSnapshot.PKFinding] = []
        for owner in owners {
            guard let subject = titles[owner.canonical] else { continue }
            for hit in SubstanceStore.shared.pkInteractions(forSubstanceName: owner.name) where !seen.contains(hit.id) {
                let counterpart = hit.counterpartNames
                    .compactMap { SubstanceLibrary.lookup($0)?.name.lowercased() }
                    .first { $0 != owner.canonical && titles[$0] != nil }
                // The reader's row is the measured effect; a row without one says nothing to show.
                guard let counterpartTitle = counterpart.flatMap({ titles[$0] }), let effect = cut(hit.labeledEffect),
                      seen.insert(hit.id).inserted
                else { continue }
                let source = source(of: hit)
                guard !hidden.mentions(hit.mechanism, hit.labeledEffect, source?.label, source?.url.map(Self.readable))
                else { continue }
                findings.append(PublicSessionSnapshot.PKFinding(
                    subject: subject, with: counterpartTitle, mechanism: cut(hit.mechanism), effect: effect, source: source,
                ))
            }
        }
        return Array(findings.prefix(PublicSessionSnapshot.Limit.pkFindings))
    }

    /// A link as text, its escapes undone, so a name it carries reads as the name.
    private static func readable(_ url: String) -> String {
        url.removingPercentEncoding ?? url
    }

    /// The row's citation: its identifier as the label, and a link only over https.
    private static func source(of hit: SubstanceStore.PKInteractionHit) -> PublicSessionSnapshot.PKFinding.Source? {
        guard let citation = hit.citation else { return nil }
        let label = if let pmid = citation.pmid {
            "pmid:\(pmid)"
        } else if let doi = citation.doi {
            "doi:\(doi)"
        } else {
            citation.linkName ?? citation.url ?? ""
        }
        guard !label.isEmpty else { return nil }
        let link = citation.link.flatMap { $0.scheme?.lowercased() == "https" ? $0.absoluteString : nil }
        return PublicSessionSnapshot.PKFinding.Source(label: label, url: link)
    }

    // MARK: Notes

    /// The notes to publish, each with its record's id.
    private static func notes(
        of session: Session, start: Date, includeHeartRate: Bool, hiding hidden: PublicShareHiddenNames,
        keeping: ((String) -> Bool)?,
    ) -> [(note: PublicSessionSnapshot.Note, id: UUID)] {
        let ontology = SubjectiveEffectOntology.shared
        let notes = session.orderedNotes
            .filter { $0.kind != .summary && (keeping?(Fact.note($0.id)) ?? true) }
            .compactMap { note -> (note: PublicSessionSnapshot.Note, id: UUID)? in
                let heartRate = includeHeartRate ? note.heartRate.map(\.roundedForDisplay) : nil
                let descriptors = note.descriptors.compactMap(ontology.concept(id:))
                    .prefix(PublicSessionSnapshot.Limit.descriptorsPerNote)
                    .map { PublicSessionSnapshot.Note.Descriptor(name: $0.localizedName, domain: $0.localizedDomain) }
                let text = cut(note.text, hiding: hidden)
                let ratings = [note.shulgin, note.mood, note.energy, note.social, note.worked]
                // A note that held only a heart rate has nothing left to show without it.
                guard text != nil || heartRate != nil || !descriptors.isEmpty || ratings.contains(where: { $0 != nil }) else {
                    return nil
                }
                let published = PublicSessionSnapshot.Note(
                    tSec: seconds(from: start, to: note.timestamp), kind: note.kind.rawValue, text: text,
                    shulgin: note.shulgin, mood: note.mood, energy: note.energy, social: note.social, worked: note.worked,
                    descriptors: descriptors, heartRate: heartRate,
                )
                return (published, note.id)
            }
        return Array(notes.prefix(PublicSessionSnapshot.Limit.notes))
    }

    // MARK: Text and numbers

    private static func title(of session: Session, _ title: Options.Title, hiding hidden: PublicShareHiddenNames) -> String? {
        let text: String? = switch title {
        case .session: session.title
        case let .custom(custom): custom
        case .omitted: nil
        }
        return cut(text, to: Text.titleCharacters, hiding: hidden)
    }

    /// `text` trimmed and cut to what a reader shows, `nil` when nothing is left. With `hidden`,
    /// each hidden name in it is replaced first.
    private static func cut(
        _ text: String?, to limit: Int = PublicSessionSnapshot.Limit.textCharacters, hiding hidden: PublicShareHiddenNames? = nil,
    ) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return String((hidden?.redacted(trimmed) ?? trimmed).prefix(limit))
    }

    private static func seconds(from start: Date, to date: Date) -> Int {
        whole(date.timeIntervalSince(start))
    }

    private static func seconds(minutes: Double) -> Int {
        whole(minutes * 60)
    }

    private static func whole(_ seconds: Double) -> Int {
        seconds.isFinite ? Int(seconds.rounded()) : 0
    }

    /// A height 0…1 on the graph's y-axis as 0…255.
    private static func height(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int((min(max(value, 0), 1) * Sampling.top).rounded())
    }

    /// `value` to four significant digits, so an amount reads as a measurement.
    private static func significant(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 0 }
        let scale = pow(10, 3 - floor(log10(value)))
        return (value * scale).rounded() / scale
    }
}

extension PublicSessionSnapshotBuilder.Options {
    /// The choices a link was published with.
    init(_ share: PublishedShare) {
        self.init(
            timeMode: share.timeMode, includeNotes: share.includeNotes, includeBackgroundMeds: share.includeBackgroundMeds,
            includeHeartRate: share.includeHeartRate, autoUpdate: share.autoUpdateWhileLive,
            title: {
                switch share.titleMode {
                case .session: .session
                case .custom: share.customTitle.map(Title.custom) ?? .omitted
                case .omitted: .omitted
                }
            }(),
        )
    }
}
