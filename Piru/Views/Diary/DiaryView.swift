import SwiftData
import SwiftUI

/// The Diary: one page a day about how the day was, with Piru.
///
/// A page is written the moment anything on it is answered. It earns the same
/// whatever the answers are, and whatever was or was not taken.
struct DiaryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var pages: [DiaryPage]
    @State private var store = OutfitStore.shared
    /// The day on show. Advances with the journal day while showing today.
    @State private var dayKey = Diary.dayKey()
    @State private var todayKey = Diary.dayKey()
    @State private var pleased = 0

    private enum Metrics {
        static let stage: CGFloat = 240
    }

    private var track: DiaryTrack {
        DiaryTrack(pages: pages.count(where: \.isWritten), isClubOpen: PiruClub.isOpen, earned: store.outfit.earned)
    }

    var body: some View {
        let written = Set(pages.filter(\.isWritten).map(\.dayKey))
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                VStack(spacing: Spacing.sm) {
                    DiarySpeech(isWritten: written.contains(dayKey), dayKey: dayKey)
                    MascotStage(outfit: store.outfit, mood: .current(), pleased: pleased)
                        .frame(height: Metrics.stage)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.cardCornerRadius))
                }
                DiaryWeek(written: written, dayKey: $dayKey)
                DiaryPageCard(dayKey: dayKey) { stamped in
                    if stamped { pleased += 1 }
                    keepEarned()
                }
                .id(dayKey)
                DiaryNextPiece(track: track)
                DiaryDoors()
            }
            .padding(.horizontal)
            .padding(.top, Spacing.xs)
            .padding(.bottom, 80)
        }
        .skinBackdrop()
        .modifier(DiaryBar())
        .rebuildsEachJournalDay()
        .onAppear {
            syncToday()
            keepEarned()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { syncToday() }
        }
    }

    /// Advances `dayKey` across the journal day boundary when it was on today.
    private func syncToday() {
        let current = Diary.dayKey()
        guard current != todayKey else { return }
        if dayKey == todayKey { dayKey = current }
        todayKey = current
    }

    /// Writes down what the pages have opened, so nothing earned can be lost.
    private func keepEarned() {
        store.keepEarned(track: track)
    }
}

/// The Diary's bar: a tab's, with the app's overflow menu, while it is one, and a pushed screen's
/// otherwise.
private struct DiaryBar: ViewModifier {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.isTabRoot) private var isTabRoot

    func body(content: Content) -> some View {
        if isTabRoot {
            content
                .appNavigationBar("Diary") { DiaryOptions() }
                .toolbar { shareItem }
        } else {
            content
                .navigationTitle("Diary")
                .inlineNavigationTitle()
                .toolbar {
                    shareItem
                    ToolbarItem(placement: .platformTopBarTrailing) {
                        Menu("Options", systemImage: "ellipsis") { DiaryOptions() }
                    }
                }
        }
    }

    private var shareItem: some ToolbarContent {
        ToolbarItem(placement: .platformTopBarTrailing) {
            Button("Share Piru", systemImage: "square.and.arrow.up") { navigator.present(.sharePiru) }
        }
    }
}

extension OutfitStore {
    func keepEarned(track: DiaryTrack) {
        let earned = Set(WardrobeCatalog.prizes.filter(track.isEarned).map(\.id))
        guard !earned.isSubset(of: outfit.earned) else { return }
        outfit.earned.formUnion(earned)
    }
}

/// What Piru says, above their head.
private struct DiarySpeech: View {
    let isWritten: Bool
    let dayKey: String

    var body: some View {
        Text(line)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.md)
            .background(Theme.cardBackground, in: Capsule())
            .contentTransition(.opacity)
            .animation(.smooth, value: isWritten)
    }

    private var line: LocalizedStringKey {
        if dayKey != Diary.dayKey() { return isWritten ? "This day is saved." : "You can still log this day." }
        if isWritten { return "Saved for today." }
        let hour = Calendar.current.component(.hour, from: DebugClock.now)
        return switch hour {
        case 5 ..< 12: "Good morning. How is it going?"
        case 12 ..< 18: "How is the day going?"
        default: "How was today?"
        }
    }
}

/// The week as seven days that can be opened. A day without a page is only
/// empty: no color, no mark, nothing lost.
private struct DiaryWeek: View {
    let written: Set<String>
    @Binding var dayKey: String
    @AppStorage(Diary.goalKey) private var goal = Diary.goalDefault

    private enum Metrics {
        static let mark: CGFloat = 34
    }

    var body: some View {
        let keys = Diary.recentKeys()
        VStack(alignment: .leading, spacing: Spacing.xl) {
            HStack(alignment: .firstTextBaseline) {
                Text("This Week").cardTitle()
                Spacer()
                let count = keys.count(where: written.contains)
                Group {
                    if goal > 0 {
                        Text("Goal: \(count)/\(goal)")
                    } else {
                        Text("\(count) days")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
            }
            HStack(spacing: 0) {
                ForEach(keys, id: \.self) { key in
                    day(key)
                }
            }
        }
        .padding(Spacing.xxl)
        .themeCard()
    }

    private func day(_ key: String) -> some View {
        let date = Diary.day(for: key) ?? .now, isWritten = written.contains(key), isShown = key == dayKey
        return Button { dayKey = key } label: {
            VStack(spacing: Spacing.sm) {
                Text(date, format: .dateTime.weekday(.narrow))
                    .font(.caption)
                    .foregroundStyle(isShown ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondaryLabel))
                Image(systemName: isWritten ? "heart.fill" : "heart")
                    .font(.system(size: Metrics.mark * 0.5))
                    .foregroundStyle(isWritten ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                    .frame(width: Metrics.mark, height: Metrics.mark)
                    .background(isShown ? Theme.accent.opacity(Theme.Opacity.tint) : .clear, in: Circle())
            }
            .frame(maxWidth: .infinity, minHeight: IconSize.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).month().day()))
        .accessibilityValue(isWritten ? Text("Written") : Text("Empty"))
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

/// One day's page: its questions, the routine as it happened, and a line.
private struct DiaryPageCard: View {
    let dayKey: String
    /// Runs after every change; `true` when it was the one that began the page.
    let changed: (Bool) -> Void

    @Environment(\.modelContext) private var modelContext
    @Query private var pages: [DiaryPage]
    @AppStorage(Diary.questionsKey) private var questions = Diary.questionsDefault
    @State private var note = ""
    @FocusState private var isWriting: Bool

    init(dayKey: String, changed: @escaping (Bool) -> Void) {
        self.dayKey = dayKey
        self.changed = changed
        _pages = Query(filter: #Predicate<DiaryPage> { $0.dayKey == dayKey })
    }

    private var page: DiaryPage? {
        pages.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxl) {
            ForEach(Diary.questions(in: questions)) { question in
                DiaryQuestionRow(question: question, answer: page?[keyPath: question.path]) { answer in
                    write { $0[keyPath: question.path] = answer }
                }
            }
            DiaryRoutineRow(dayKey: dayKey, isReviewed: page?.routineReviewed ?? false) { reviewed in
                write { $0.routineReviewed = reviewed }
            }
            TextField("Anything to remember?", text: $note, axis: .vertical)
                .lineLimit(2 ... 6)
                .focused($isWriting)
                .padding(Spacing.xl)
                .background(Color.platformTertiarySystemFill, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.input))
                .accessibilityLabel("Diary note")
                .accessibilityIdentifier("diary.note")
        }
        .padding(Spacing.xxl)
        .themeCard()
        .onAppear { note = page?.note ?? "" }
        .onChange(of: page?.note) { _, incoming in
            if !isWriting { note = incoming ?? "" }
        }
        .onChange(of: isWriting) { _, writing in
            if !writing { keepNote() }
        }
        .onDisappear(perform: keepNote)
    }

    private func keepNote() {
        guard note != page?.note ?? "" else { return }
        write { $0.note = note }
    }

    private func write(_ change: @escaping (DiaryPage) -> Void) {
        let wasWritten = page?.isWritten ?? false
        let page = DiaryPages.write(dayKey, in: modelContext, change)
        changed(!wasWritten && page?.isWritten == true)
    }
}

/// One question and its five answers. Tapping the answer given takes it back.
private struct DiaryQuestionRow: View {
    let question: DiaryQuestion
    let answer: Int?
    let give: (Int?) -> Void

    private enum Metrics {
        static let dot: CGFloat = 30
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Label { Text(question.title) } icon: { Image(systemName: question.icon).foregroundStyle(Theme.accent) }
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 0) {
                ForEach(Array(Diary.scale), id: \.self) { value in
                    Button { give(value == answer ? nil : value) } label: {
                        Text(value, format: .number)
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(value == answer ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .frame(width: Metrics.dot, height: Metrics.dot)
                            .background(value == answer ? Theme.accent : Color.platformTertiarySystemFill, in: Circle())
                            .frame(maxWidth: .infinity, minHeight: IconSize.touchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(question.title) \(value)"))
                    .accessibilityValue(value == answer ? Text("Selected") : Text(""))
                    .accessibilityIdentifier("diary.rating.\(question.rawValue).\(value)")
                    .accessibilityAddTraits(value == answer ? .isSelected : [])
                }
            }
            HStack {
                Text(question.ends.low)
                Spacer()
                Text(question.ends.high)
            }
            .captionSecondary()
            .accessibilityHidden(true)
        }
        .sensoryFeedback(.selection, trigger: answer)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(question.title))
    }
}

/// The day's routine, read over. Whether the doses were taken is shown and
/// never judged: the check says only that the record is right.
private struct DiaryRoutineRow: View {
    let dayKey: String
    let isReviewed: Bool
    let review: (Bool) -> Void

    @Query private var occurrences: [RoutineOccurrence]

    init(dayKey: String, isReviewed: Bool, review: @escaping (Bool) -> Void) {
        self.dayKey = dayKey
        self.isReviewed = isReviewed
        self.review = review
        let day = Diary.day(for: dayKey) ?? .distantPast
        let next = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
        _occurrences = Query(filter: #Predicate<RoutineOccurrence> { $0.dueDay >= day && $0.dueDay < next })
    }

    private func count(_ states: RoutineOccurrence.State...) -> Int {
        occurrences.count { states.contains($0.state) }
    }

    var body: some View {
        if !occurrences.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                NavigationLink(value: PushRoute.myMeds) {
                    HStack {
                        Label { Text("Routine") } icon: { Image(systemName: "pills").foregroundStyle(Theme.accent) }
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(summary).font(.subheadline).foregroundStyle(Theme.secondaryLabel)
                        GlanceCardChevron()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                ReliableToggle(
                    "Record is accurate",
                    isOn: Binding { isReviewed } set: { review($0) },
                    accessibilityID: "diary.routineAccurate",
                )
                .font(.subheadline)
                .tint(Theme.accent)
                .frame(minHeight: IconSize.touchTarget)
                .contentShape(Rectangle())
            }
        }
    }

    private var summary: String {
        var parts: [String] = []
        let taken = count(.logged), skipped = count(.skipped), missed = count(.missed), open = count(.pending)
        if taken > 0 { parts.append(String(localized: "\(taken) taken")) }
        if skipped > 0 { parts.append(String(localized: "\(skipped) skipped")) }
        if missed > 0 { parts.append(String(localized: "\(missed) missed")) }
        if open > 0 { parts.append(String(localized: "\(open) open")) }
        return parts.joined(separator: " · ")
    }
}

/// The next thing in the wardrobe, and how many pages away it is.
private struct DiaryNextPiece: View {
    let track: DiaryTrack

    private enum Metrics {
        static let picture: CGFloat = 72
    }

    var body: some View {
        NavigationLink(value: PushRoute.wardrobe) {
            HStack(spacing: Spacing.xl) {
                if let next = track.next(in: WardrobeCatalog.prizes), let piece = WardrobeCatalog.byID[next.id] {
                    MascotPicture(outfit: OutfitStore.shared.outfit, piece: piece.id, side: Metrics.picture)
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(piece.title).font(.headline)
                        Text("Pages to go: \(track.pagesToGo(next))").font(.subheadline).foregroundStyle(Theme.secondaryLabel)
                        ProgressView(value: Double(track.pages), total: Double(max(1, next.pages)))
                    }
                } else {
                    MascotPicture(outfit: OutfitStore.shared.outfit, side: Metrics.picture)
                    Text("You have every wardrobe item.").font(.headline)
                    Spacer(minLength: 0)
                }
                GlanceCardChevron()
            }
            .padding(Spacing.xxl)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .themeCard()
        .accessibilityElement(children: .combine)
    }
}

/// The other things to do with Piru.
private struct DiaryDoors: View {
    var body: some View {
        Grid(horizontalSpacing: Spacing.xl, verticalSpacing: Spacing.xl) {
            GridRow {
                DiaryDoorCard(
                    id: "whatChanged",
                    icon: "chart.dots.scatter",
                    title: Text("What Changed?"),
                    subtitle: Text("Compare your weeks"),
                    route: .diaryReview,
                )
                DiaryDoorCard(
                    id: "nextAppointment",
                    icon: "stethoscope",
                    title: Text("Next Appointment"),
                    subtitle: Text("Questions, and one page to bring"),
                    route: .appointment,
                )
            }
            GridRow {
                DiaryDoorCard(
                    id: "focus",
                    icon: "book",
                    title: Text("Focus with Piru"),
                    subtitle: Text("Simple focus timer"),
                    route: .focus,
                )
                DiaryDoorCard(
                    id: "wardrobe",
                    icon: "hanger",
                    title: Text("Wardrobe"),
                    subtitle: Text("Dress Piru"),
                    route: .wardrobe,
                )
            }
        }
    }
}

/// Equal-height door card matching ``CompactRouteCard`` while stretching to
/// fill its row height across both columns of ``DiaryDoors``.
private struct DiaryDoorCard: View {
    let id: String
    let icon: String
    let title: Text
    let subtitle: Text
    let route: PushRoute

    var body: some View {
        RouteLink(route) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Image(systemName: icon)
                    .font(.piru(.title3))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                title
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                subtitle
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .themeCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("diary.door.\(id)")
    }
}

/// Which questions the page asks, and how many days a week to aim for.
private struct DiaryOptions: View {
    @AppStorage(Diary.goalKey) private var goal = Diary.goalDefault
    @AppStorage(Diary.questionsKey) private var stored = Diary.questionsDefault
    @AppStorage(DiaryToolbarItem.shownKey) private var showsInJournal = DiaryToolbarItem.defaultShown

    var body: some View {
        Section("Questions") {
            ForEach(DiaryQuestion.allCases) { question in
                Toggle(isOn: binding(question)) { Label { Text(question.title) } icon: { Image(systemName: question.icon) } }
            }
        }
        Picker("Weekly Goal", selection: $goal) {
            ForEach(Diary.goals, id: \.self) { days in
                if days == 0 { Text("No goal").tag(days) } else { Text("\(days) days").tag(days) }
            }
        }
        .pickerStyle(.menu)
        Toggle("Show Piru in the Journal", isOn: $showsInJournal)
    }

    private func binding(_ question: DiaryQuestion) -> Binding<Bool> {
        Binding { Diary.questions(in: stored).contains(question) } set: { isOn in
            let chosen = Diary.questions(in: stored)
            stored = Diary.stored(DiaryQuestion.allCases.filter { $0 == question ? isOn : chosen.contains($0) })
        }
    }
}

/// Piru in the Journal's bar, dressed as they are today: the way into the Diary.
struct DiaryToolbarItem: ToolbarContent {
    @Environment(\.appNavigator) private var navigator
    @AppStorage(DiaryToolbarItem.shownKey) private var isShown = DiaryToolbarItem.defaultShown

    static let shownKey = "piruInJournal"
    static let defaultShown = false

    private enum Metrics {
        static let side: CGFloat = 40
    }

    var body: some ToolbarContent {
        if isShown {
            ToolbarItem(placement: .platformTopBarLeading) {
                Button { navigator.open(.diary, home: .tools) } label: {
                    MascotPicture(outfit: OutfitStore.shared.outfit, side: Metrics.side)
                }
                .accessibilityLabel(Text("Diary"))
            }
        }
    }
}
