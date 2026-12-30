import ActivityKit
import SwiftData
import SwiftUI
import TipKit

struct SessionDetailView: View {
    @Environment(\.sessionEditingService) private var editing
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory
    let session: Session
    @Query private var substanceColors: [SubstanceColor]

    /// Async-loaded data (color map, vitals, mechanistic simulation) — see
    /// ``SessionDetailModel``. Filled from the `.task`s below so a load lands only
    /// on the sections that read it, and this view's own `@State` stays limited to
    /// edit/UI concerns.
    @State private var model = SessionDetailModel()

    /// The session's doses in time order — the view's working set.
    private var entries: [DoseEntry] {
        session.orderedDoses
    }

    /// The session's start, which the day-derived title and recency helpers read.
    private var date: Date {
        session.startDate
    }

    @AppStorage(.stackRedoses) private var stackRedoses
    @AppStorage(.timelineHiddenSubstances) private var hiddenTimelineRaw

    @State private var showRename = false
    @State private var titleDraft = ""
    /// Grows the inline timeline in place: the graph's frame steps up to a taller
    /// height and the List reflows the entries below it — no separate fullscreen
    /// sheet, no overlay. Every gesture stays the same; the curves just get room.
    ///
    /// Persisted so a user who prefers the enlarged graph keeps it across every
    /// session and app launch. Mirrored by the "Expand Session Graph" toggle in
    /// Journal settings.
    @AppStorage(.sessionGraphEnlarged) private var timelineEnlarged
    /// Session menu ▸ Show Everyone on Graph: the other people in a shared
    /// session draw on this graph beside the owner, each under their name.
    @AppStorage(.sessionGraphEveryone) private var graphShowsEveryone
    /// The people switched off on the graph while it shows everyone.
    @State private var hiddenLanes: Set<SharedTimelineMix.Lane> = []
    /// Presents the consolidated "Share Session" sheet (image / PDF / Markdown).
    @State private var showShareSession = false
    /// The graph as it stood when Session options ▸ Full Screen opened it.
    @State private var fullScreenTimeline: SessionTimelineContent?
    /// The share sheet's Share With was tapped: the people picker opens once that sheet is gone.
    @State private var sendsToPeopleAfterShare = false
    #if DEBUG
        @State private var tourOpenEffectEstimates = false
    #endif

    /// Opt-in: overlay Apple Health heart rate / blood pressure on the session.
    /// Stored in the app-group suite so it's consistent app-wide. Drives the vitals
    /// task and the discovery-banner gate.
    @AppStorage(.showSessionVitals) private var showSessionVitals
    /// One-time discovery: whether the vitals overlay has already been offered
    /// (turned on or dismissed). Gates the discovery banner.
    @AppStorage(.didOfferSessionVitals) private var didOfferSessionVitals

    private var colorSignature: Int {
        var hasher = Hasher()
        for color in substanceColors {
            hasher.combine(color.substance)
            hasher.combine(color.tint)
        }
        return hasher.finalize()
    }

    /// Everything the sections read, resolved once per content change — see
    /// ``SessionResolveModel``.
    private var resolvedDay: ResolvedDay {
        SessionResolveModel.resolvedDay(
            entries: entries,
            colors: Array(substanceColors),
            startDate: session.startDate,
            signature: SessionResolveModel.timelineSignature(
                entries: entries, colorSignature: colorSignature, startDate: session.startDate,
            ),
        )
    }

    // MARK: - Mechanistic effect model

    /// Hours from session start to now, for the "now" indicator.
    private var nowHours: Double {
        max(0, DebugClock.now.timeIntervalSince(session.startDate) / 3_600)
    }

    /// What restarts the simulation task: the session, the journal's commits (every dose edit
    /// here and every dose or check-in before it), the custom substances the doses resolve
    /// through, and the profile values the model takes. A pass that starts again with the inputs
    /// the model last built from returns at once.
    private static func mechanisticTaskKey(
        session: Session,
        profile: UserProfileStore,
        readsHealth: Bool,
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(session.persistentModelID)
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(CustomSubstanceStore.shared.revision)
        hasher.combine(profile.weightKg)
        hasher.combine(profile.effectiveWakeMinutes)
        hasher.combine(profile.effectiveBedtimeMinutes)
        hasher.combine(readsHealth)
        return hasher.finalize()
    }

    /// Dose ticks for the mechanistic charts: every logged dose — the curve-backed
    /// ones (one per dose) plus the duration-less markers. Built at the render site
    /// so a recolor updates the tick colors without invalidating the simulation cache.
    private func mechanisticDoseMarks(_ day: ResolvedDay) -> [MechanisticSessionModel.DoseMark] {
        func title(_ name: String, _ amount: Double, _ unit: String) -> String {
            amount > 0 ? "\(name) \(amount.doseFormatted) \(unit)" : name
        }
        let curveDoses = day.states.map { (timestamp: $0.doseTimestamp, tint: $0.tint, title: title($0.substanceName, $0.amount, $0.unit)) }
        let markerDoses = day.markers.map { (timestamp: $0.timestamp, tint: $0.tint, title: title($0.substanceName, $0.amount, $0.unit)) }
        return (curveDoses + markerDoses).map {
            MechanisticSessionModel.DoseMark(
                hours: $0.timestamp.timeIntervalSince(session.startDate) / 3_600,
                tint: $0.tint,
                title: $0.title,
            )
        }
    }

    /// The substance→color map for child sections: the warm cached map, or a
    /// direct build on the first frame before `.task(id: colorSignature)` lands
    /// (same warm-up story as ``resolvedColor``).
    private var activeColorMap: [String: Color] {
        model.colorMapReady || !model.colorMap.isEmpty ? model.colorMap : Array(substanceColors).colorMap
    }

    private var isToday: Bool {
        Calendar.current.isDate(date, inSameDayAs: DebugClock.now)
    }

    // MARK: - Apple Health vitals

    /// Re-runs the vitals fetch when the session changes, the setting is toggled,
    /// or the app comes back to the foreground.
    ///
    /// The scene phase is part of the key rather than a separate `onChange`
    /// because a `.task(id:)` already owns this fetch: returning to the app is
    /// just another reason the answer went stale. There is no HealthKit observer
    /// query anywhere in the app, so a reading taken on the Watch while Piru was
    /// backgrounded has no other way in. A linked profile's session is the sharer's, so the
    /// device owner's Health is read for none of it.
    private var vitalsTaskKey: String {
        "\(session.id.uuidString)-\(showSessionVitals)-\(scenePhase == .active)-\(directory.showsLinkedProfile)"
    }

    /// End of the window to read vitals over: the latest effect end, extended to
    /// now for a session still in progress today.
    private func vitalsWindowEnd(_ states: [ActiveSubstanceState]) -> Date {
        let effectEnd = states
            .map { $0.doseTimestamp.addingTimeInterval($0.totalMinutes * 60) }
            .max() ?? session.startDate.addingTimeInterval(6 * 3_600)
        return isToday ? max(effectEnd, DebugClock.now) : effectEnd
    }

    /// Show the one-time Apple Health offer only when it can pay off: the device has
    /// Health, Health is off, the graph draws no heart rate, there's a timeline to lay
    /// vitals over, and it hasn't been offered before (turned on or dismissed).
    private func shouldOfferVitals(_ states: [ActiveSubstanceState]) -> Bool {
        HealthKitVitals.shared.isAvailable
            && !HealthKitVitals.shared.isOn(overlay: showSessionVitals)
            && model.sessionVitals?.heartRate.isEmpty != false
            && !didOfferSessionVitals
            && !states.isEmpty
    }

    /// Today or yesterday — recent enough that an elapsed-time line ("13h ago",
    /// "1d ago") is meaningful on every row. Older days show clock time alone so
    /// the column stays symmetric.
    private var isRecentDay: Bool {
        let now = DebugClock.now
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return true }
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now) else { return false }
        return calendar.isDate(date, inSameDayAs: yesterday)
    }

    /// Any dose on this day whose effect window still includes now. Gates the
    /// "Live Activity" action so it only appears while a session is actually
    /// live, not once every dose has fully worn off.
    private func hasOngoingDose(_ states: [ActiveSubstanceState]) -> Bool {
        let now = DebugClock.now
        return states.contains { now < $0.doseTimestamp.addingTimeInterval($0.totalMinutes * 60) }
    }

    var body: some View {
        @Bindable var editing = editing
        let day = resolvedDay
        let hiddenCurves = TimelineVisibility.decode(hiddenTimelineRaw)
        let (visibleStates, visibleMarkers) = Self.visibleTimeline(day, hidden: hiddenCurves)
        let ongoing = hasOngoingDose(visibleStates)
        let readsHealth = !directory.showsLinkedProfile && HealthKitVitals.shared.isOn(overlay: showSessionVitals)
        let mechanisticTaskKey = Self.mechanisticTaskKey(
            session: session,
            profile: UserProfileStore.shared,
            readsHealth: readsHealth,
        )
        return List {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView(
                        "No Entries",
                        systemImage: "pill",
                        description: Text("No substances logged in this session."),
                    )
                } else {
                    let orderedNotes = session.orderedNotes
                    if let summary = orderedNotes.first(where: { $0.kind == .summary }), !summary.text.isEmpty {
                        SessionSummaryCard(note: summary, noteID: summary.id, text: summary.text, sessionID: session.id)
                    }

                    if let experienceID = session.sharedExperienceID {
                        SharedSessionHeader(experienceID: experienceID, participants: model.sharedParticipants)
                    }

                    PublicLinkMarker(session: session)

                    // Timeline graph — only when at least one dose draws a curve.
                    // A day of nothing but markers (long-acting meds, duration-less
                    // doses) would render an empty axis, so we drop the whole
                    // section and let the entry list speak for itself. Showing
                    // everyone adds the other people's curves, and a session whose
                    // only curves are theirs draws for them.
                    let people = graphShowsEveryone ? model.sharedTimeline : []
                    let ownHasCurves = !visibleStates.isEmpty || !visibleMarkers.isEmpty
                    let mix = SharedTimelineMix.mix(
                        ownStates: visibleStates, ownMarkers: visibleMarkers, people: people, hidden: hiddenLanes,
                    )
                    if !mix.states.isEmpty {
                        SessionTimelineSection(
                            states: mix.states,
                            markers: mix.markers,
                            curveLaneCount: mix.curveLaneCount,
                            markerLaneCount: mix.markerLaneCount,
                            timelineEnlarged: $timelineEnlarged,
                            hasOngoingDose: ongoing,
                            vitals: model.sessionVitals,
                            noteMarkers: SessionResolveModel.noteMarkers(notes: orderedNotes),
                            onNoteTap: { id in
                                guard directory.canEditShown(id) else { return }
                                navigator.present(.sessionNoteEditor(sessionID: session.id, noteID: id))
                            },
                            people: people,
                            ownHasCurves: ownHasCurves,
                            ownDrawsCurve: !visibleStates.isEmpty,
                            drawsOthers: mix.drawsOthers,
                            hiddenLanes: $hiddenLanes,
                        )
                    }

                    // Where the curve is withheld: a Concerta-only day drops the
                    // timeline entirely, and a mixed day shows one only for the
                    // doses it can model. Either way, say why the unmodeled dose is
                    // just a dot rather than leaving a conspicuous gap.
                    if let note = SessionResolveModel.unmodeledFormNote(entries: entries) {
                        UnmodeledFormNote(content: note)
                    }

                    // Effect Estimates — the mechanistic model as its own graph
                    // section between the timeline and the doses. A gateway card
                    // (preview + caveat) pushing to the dedicated multi-lens
                    // screen, shown only once the engine has modeled the session.
                    if day.mechanisticSupported, let mechanisticResult = model.mechanisticResult {
                        EffectEstimatesCard(
                            result: mechanisticResult,
                            startDate: session.startDate,
                            nowHours: nowHours,
                            doseMarks: mechanisticDoseMarks(day),
                            ignored: day.mechanisticIgnored,
                        )
                    }

                    // A linked profile's session is the sharer's: Health, check-ins and their
                    // schedule are the owner's own journal's.
                    let linked = directory.showsLinkedProfile
                    if !linked, shouldOfferVitals(visibleStates) {
                        VitalsOfferBanner()
                    }

                    let notes = orderedNotes.filter { $0.kind != .summary }
                    SessionEntryListSection(
                        entries: entries, displays: entryDisplays(day),
                        notes: notes, noteDisplays: SessionNoteDisplay.make(from: notes),
                        sessionID: session.id, isRecentDay: isRecentDay,
                    )

                    // Who else was here: their doses and curves, never in your
                    // entries, totals or interactions.
                    if let experienceID = session.sharedExperienceID {
                        SharedSessionSection(experienceID: experienceID, participants: model.sharedParticipants)
                        // Reminders about them are the owner's own journal's, like its check-ins.
                        if !directory.showsLinkedProfile, let participants = model.sharedParticipants, !participants.isEmpty {
                            FriendCheckInSection(participants: participants)
                        }
                    }

                    // In Your Body — per-substance session totals merged with the
                    // live elimination model (what's still circulating, clearance
                    // projections, the curve on tap). Replaces the bare cumulative
                    // totals: a total is just the "dosed" side of body load.
                    SessionBodyLoadSection(entries: entries, colorMap: activeColorMap)

                    // Check-ins after the doses and their totals: they are about
                    // what comes next, which matters less than what was taken.
                    if !linked, CheckInScheduler.shouldOffer(session: session, hasOngoingDose: ongoing) {
                        CheckInOfferBanner(session: session)
                    }

                    // The schedule, once there is one — the offer above and this
                    // are mutually exclusive, since `shouldOffer` requires that
                    // the session runs none.
                    if !linked, session.checkInIntervalMinutes != nil {
                        SessionCheckInSection(session: session)
                    }

                    // Safety — interaction warnings shown in full plus a heart-rate
                    // summary. Headerless; the severity-tinted interaction rows
                    // already name it.
                    SessionSafetySection(
                        interactions: day.interactions,
                        pkFindings: day.pkFindings,
                        hrSummary: model.hrSummary,
                    )

                    // Recovery — per-category comedown guidance for what this
                    // session actually contained, plus a link into the full guide.
                    SessionRecoverySection(categories: SessionResolveModel.recoveryCategories(entries: entries))
                }
            }
            .listRowBackground(CardBackground())
        }
        .insetGroupedListStyle()
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        #if canImport(UIKit)
            // Section margins, not horizontal content margins: on a List those
            // replace the safe area, so cards slide under iPhone Duo's vertical bar.
            .listSectionMargins(.horizontal, Spacing.xxl)
            .listSectionSpacing(Spacing.xxl)
        #else
            .contentMargins(.horizontal, Spacing.xxl, for: .scrollContent)
        #endif
            .skinBackdrop()
            .readableWidth()
            .task(id: session.sharedExperienceID) {
                await model.followSharedExperience(session.sharedExperienceID)
            }
            .task(id: colorSignature) {
                model.loadColorMap(colors: substanceColors)
            }
            .task(id: vitalsTaskKey) {
                await model.loadVitals(
                    session: session, entries: entries,
                    windowEnd: vitalsWindowEnd(resolvedDay.states), showSessionVitals: showSessionVitals,
                    readsHealth: !directory.showsLinkedProfile,
                )
            }
            .task(id: mechanisticTaskKey) {
                await SubstanceStore.loaded()
                let resolved = resolvedDay
                await model.computeMechanistic(
                    supported: resolved.mechanisticSupported,
                    doses: resolved.mechanisticDoses,
                    pharmacology: resolved.mechanisticPharmacology,
                    startDate: session.startDate,
                    signature: SessionResolveModel.mechanisticSignature(doses: resolved.mechanisticDoses),
                    useHealthKitCalibration: readsHealth,
                )
                #if DEBUG
                    if !Task.isCancelled, model.mechanisticResult != nil {
                        if ScreenshotTour.takeStagedOpenEffectEstimates() {
                            try? await Task.sleep(for: .milliseconds(400))
                            tourOpenEffectEstimates = true
                        }
                        ScreenshotTour.signalMechanisticFinished()
                    }
                #endif
            }
        #if DEBUG
            .navigationDestination(isPresented: $tourOpenEffectEstimates) {
                if let mechanisticResult = model.mechanisticResult {
                    let resolved = resolvedDay
                    EffectEstimatesView(
                        result: mechanisticResult,
                        startDate: session.startDate,
                        nowHours: nowHours,
                        doseMarks: mechanisticDoseMarks(resolved),
                        ignored: resolved.mechanisticIgnored,
                    )
                }
            }
        #endif
            .navigationTitle(session.title ?? SessionDateTitle.full(date))
            .inlineNavigationTitle()
            .toolbar {
                if !entries.isEmpty {
                    ToolbarItem(placement: .platformTopBarTrailing) {
                        Button {
                            showShareSession = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel(Text("Share session"))
                        .accessibilityInputLabels([Text("Share session"), Text("Share")])
                        .popoverTip(ShareSessionTip())
                    }
                }
                ToolbarItem(placement: .platformTopBarTrailing) {
                    SessionMenu(
                        session: session,
                        hasCurves: !day.states.isEmpty,
                        hasSharedCurves: model.sharedTimeline.contains { !$0.states.isEmpty },
                        isToday: isToday,
                        hasOngoingDose: ongoing,
                        longestBreakPivot: SessionMenu.longestBreakPivot(in: entries),
                        onRename: {
                            titleDraft = session.title ?? ""
                            showRename = true
                        },
                        onAddNote: { navigator.present(.sessionNoteEditor(sessionID: session.id)) },
                        onEditSummary: editSummary,
                        onToggleLiveActivity: toggleLiveActivity,
                        onOpenFullScreen: openFullScreenTimeline,
                    )
                    .popoverTip(SessionMenuTip(), arrowEdge: .top)
                }
            }
            .task { await OnboardingTips.retireDataTipAfterSessionMenuTip() }
            .screenshotShareOffer(isEnabled: !entries.isEmpty && !showShareSession) {
                showShareSession = true
            }
            // The primary "Record an Entry" action lives in the tab bar's bottom accessory
            // (always on screen beneath this detail), so the day view floats no add
            // button of its own.
            .alert("Rename Session", isPresented: $showRename) {
                TextField("Session title", text: $titleDraft)
                Button("Cancel", role: .cancel) {}
                Button("Save") { SessionService.setTitle(titleDraft, for: session) }
            }
            .sheet(item: $editing.entryToAdjustTime) { entry in
                NavigationStack {
                    TimeAdjustSheet(entry: entry)
                }
                .presentationDetents([.medium])
            }
            .sheet(item: $editing.entryToMove) { entry in
                MoveToSessionView(dose: entry)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showShareSession, onDismiss: {
                guard sendsToPeopleAfterShare else { return }
                sendsToPeopleAfterShare = false
                navigator.present(.shareSession(sessionID: session.id))
            }) {
                SessionShareSheet(
                    title: session.title ?? "",
                    dateText: SessionDateTitle.full(date),
                    entries: entries,
                    colors: Array(substanceColors),
                    stackRedoses: stackRedoses,
                    doseHR: model.doseHR,
                    session: session,
                    onSendToPeople: !ShareSessionView.isOffered(for: session.id, directory: directory) ? nil : {
                        sendsToPeopleAfterShare = true
                        showShareSession = false
                    },
                )
            }
            .sheet(item: $editing.recolorRequest) { request in
                SubstanceColorPickerView(substanceName: request.substanceName) { editing.recolorRequest = nil }
            }
        #if os(iOS)
            .fullScreenCover(item: $fullScreenTimeline) { content in
                SessionTimelineFullScreen(content: content)
            }
        #else
            .sheet(item: $fullScreenTimeline) { content in
                SessionTimelineFullScreen(content: content)
            }
        #endif
    }

    /// The day's curves and markers minus the substances hidden from timelines.
    private static func visibleTimeline(
        _ day: ResolvedDay,
        hidden: Set<String>,
    ) -> (states: [ActiveSubstanceState], markers: [DoseMarker]) {
        guard !hidden.isEmpty else { return (day.states, day.markers) }
        return (
            day.states.filter { !TimelineVisibility.hides(state: $0, hidden: hidden) },
            day.markers.filter { !TimelineVisibility.hides(substanceName: $0.substanceName, hidden: hidden) },
        )
    }

    /// Opens the full-screen timeline on the graph the screen draws: the same
    /// visible curves, and everyone's when the graph shows everyone.
    private func openFullScreenTimeline() {
        let day = resolvedDay
        let (states, markers) = Self.visibleTimeline(day, hidden: TimelineVisibility.decode(hiddenTimelineRaw))
        let mix = SharedTimelineMix.mix(
            ownStates: states, ownMarkers: markers,
            people: graphShowsEveryone ? model.sharedTimeline : [], hidden: hiddenLanes,
        )
        fullScreenTimeline = SessionTimelineContent(
            title: session.title ?? SessionDateTitle.full(date),
            states: mix.states,
            markers: mix.markers,
            noteMarkers: SessionResolveModel.noteMarkers(notes: session.orderedNotes),
            vitals: model.sessionVitals,
            showsMilestones: !mix.drawsOthers && CurveMilestonePolicy.allows(mix.states),
        )
    }

    /// Each dose row's render-ready facts: the resolved substance core (memoized
    /// with the day) plus the two things that change without the content — the
    /// row tint and the heart-rate response.
    private func entryDisplays(_ day: ResolvedDay) -> [DayEntryDisplay] {
        entries.enumerated().map { index, entry in
            let hr = model.doseHR[entry.id]
            return DayEntryDisplay(
                core: day.entryCores[index], color: resolvedColor(entry.substance), hr: hr,
                confounderColors: (hr?.confounders ?? []).map { resolvedColor($0) },
            )
        }
    }

    /// Row tint for a substance. Reads the cached `colorMap` once it's warm; on
    /// the very first frame — before `.task(id: colorSignature)` populates it —
    /// falls back to a direct resolve so the dots don't flash from the accent
    /// tint to their real color. The fallback pays the full map build for that
    /// one frame only; once `colorMapReady` flips, a miss means the substance
    /// genuinely has no assigned color, so it returns the accent without
    /// rebuilding the map every body pass.
    private func resolvedColor(_ name: String) -> Color {
        let key = name.lowercased()
        if let color = model.colorMap[key] { return color }
        guard !model.colorMapReady else { return Theme.accent }
        return Array(substanceColors).colorMap[key] ?? Theme.accent
    }

    /// Open the summary in the note sheet: the existing `.summary` note, or a
    /// fresh one of that kind (which the shim also creates from a pre-notes
    /// `Session.note`).
    private func editSummary() {
        let summary = SessionNoteService.ensureSummaryNote(for: session)
        navigator.present(.sessionNoteEditor(sessionID: session.id, noteID: summary?.id, summary: summary == nil))
    }

    private func toggleLiveActivity() {
        if LiveActivityManager.shared.isLiveActivityRunning {
            LiveActivityManager.shared.hideLiveActivity()
        } else {
            ActiveSessionManager.shared.restartFromEntries(
                entries,
                allColors: Array(substanceColors),
            )
            LiveActivityManager.shared.startLiveActivity()
        }
    }
}
