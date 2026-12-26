import SwiftData
import SwiftUI

// MARK: - Time-of-day groups

/// The derived time-of-day buckets of the My Meds hub:
/// a med's reminder times slot it into
/// Morning/Afternoon/Evening/Night automatically — no named containers to
/// create. Meds without times are "Anytime"; PRN meds get their own group.
enum MedTimeGroup: Int, CaseIterable, Identifiable {
    case morning
    case afternoon
    case evening
    case night
    case anytime
    case asNeeded

    var id: Int {
        rawValue
    }

    static func group(forMinutes minutes: Int) -> MedTimeGroup {
        switch minutes {
        case ..<720: .morning
        case ..<1_020: .afternoon
        case ..<1_260: .evening
        default: .night
        }
    }

    var label: LocalizedStringResource {
        switch self {
        case .morning: "Morning"
        case .afternoon: "Afternoon"
        case .evening: "Evening"
        case .night: "Night"
        case .anytime: "Anytime"
        case .asNeeded: "As Needed"
        }
    }

    var symbol: String {
        switch self {
        case .morning: "sunrise"
        case .afternoon: "sun.max"
        case .evening: "sunset"
        case .night: "moon"
        case .anytime: "pills"
        case .asNeeded: "cross.vial"
        }
    }

    /// Stable string id — rides in notification anchors, deep links
    /// (`piru://quicklog?routine=morning`), and QuickLog group pills.
    var slug: String {
        switch self {
        case .morning: "morning"
        case .afternoon: "afternoon"
        case .evening: "evening"
        case .night: "night"
        case .anytime: "anytime"
        case .asNeeded: "as-needed"
        }
    }

    init?(slug: String) {
        guard let match = Self.allCases.first(where: { $0.slug == slug }) else { return nil }
        self = match
    }

    /// Whether a med shows in this group: PRN meds live in `asNeeded`, meds
    /// without times in `anytime`, and a multi-time med appears in every
    /// group it has a time in.
    static func belongs(_ item: DailyDoseItem, to group: MedTimeGroup) -> Bool {
        if item.isAsNeeded {
            return group == .asNeeded
        }
        if let cutoff = item.cutoffMinutes {
            return Self.group(forMinutes: item.windowStartMinutes ?? cutoff) == group
        }
        let times = item.reminderTimesMinutes
        guard !times.isEmpty else { return group == .anytime }
        return times.contains { Self.group(forMinutes: $0) == group }
    }

    /// The one slot of a med with no set time: any dose that day fills it.
    private static let anytimeSlotMinutes = 0

    /// The members of `group` a reminder stages in quick log: every member due
    /// today except a scheduled med whose slots in this group today's doses
    /// already satisfy, by the rule My Meds ticks slots off with
    /// (``MedSchedule/takenSlots(_:doses:boundaryHour:)``). An as-needed med
    /// always stays. `todayEntries` are the doses of today's journal day.
    static func membersToStage(
        of group: MedTimeGroup, items: [DailyDoseItem], todayEntries: [DoseEntry],
        calendar: Calendar = .current, now: Date = .now,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [DailyDoseItem] {
        openMembers(
            of: group, items: items, todayEntries: todayEntries,
            calendar: calendar, now: now, boundaryHour: boundaryHour,
        ).map(\.item)
    }

    /// What one tap on `group`'s quick-log pill stages: the open members
    /// (``membersToStage(of:items:todayEntries:calendar:now:boundaryHour:)``)
    /// whose slot in the group is due within ``DueNowSlot/dueSoonLeadMinutes``,
    /// so a 7:00 tap on Morning leaves an 11:00 med to its own time. A group
    /// with nothing due that soon stages every open member (evening meds taken
    /// early), and a group with none open stages every member due today, as a
    /// re-log.
    static func pillMembers(
        of group: MedTimeGroup, items: [DailyDoseItem], todayEntries: [DoseEntry],
        calendar: Calendar = .current, now: Date = .now,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [DailyDoseItem] {
        let open = openMembers(
            of: group, items: items, todayEntries: todayEntries,
            calendar: calendar, now: now, boundaryHour: boundaryHour,
        )
        guard !open.isEmpty else {
            let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
            return items.filter { belongs($0, to: group) && ($0.isAsNeeded || AdherenceCalculator.isDue($0, on: today, calendar: calendar)) }
        }
        let nowMinutes = calendar.journalMinutes(for: now, loggedIn: nil, boundaryHour: boundaryHour)
        let dueSoon = open.filter { member in
            if let cutoff = member.item.cutoffMinutes {
                if case .open = MedSchedule.windowPhase(
                    windowStartMinutes: member.item.windowStartMinutes,
                    cutoffMinutes: cutoff,
                    nowMinutes: nowMinutes,
                    boundaryHour: boundaryHour,
                ) {
                    return true
                }
                return false
            }
            return member.item.isAsNeeded || member.item.reminderTimesMinutes.isEmpty || member.openSlots.contains {
                Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour) <= nowMinutes + DueNowSlot.dueSoonLeadMinutes
            }
        }
        return (dueSoon.isEmpty ? open : dueSoon).map(\.item)
    }

    /// Each member of `group` due today that still has a slot open in it,
    /// with those open slots (minutes from midnight; an anytime med's one
    /// slot is ``anytimeSlotMinutes``). An as-needed member always stays and
    /// carries no slots.
    private static func openMembers(
        of group: MedTimeGroup, items: [DailyDoseItem], todayEntries: [DoseEntry],
        calendar: Calendar, now: Date,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [(item: DailyDoseItem, openSlots: [Int])] {
        let products = CustomSubstanceStore.shared.productMeds
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        return items.compactMap { item -> (item: DailyDoseItem, openSlots: [Int])? in
            guard belongs(item, to: group) else { return nil }
            guard !item.isAsNeeded else { return (item, []) }
            guard AdherenceCalculator.isDue(item, on: today, calendar: calendar) else { return nil }
            let doses = todayEntries
                .filter { AdherenceCalculator.entryMatches(entry: $0, item: item, products: products) }
                .map { entry in
                    (minutes: entry.journalMinutes(in: calendar, boundaryHour: boundaryHour), slot: entry.medSlotMinutes)
                }
            if let cutoff = item.cutoffMinutes {
                return doses.isEmpty ? (item, [cutoff]) : nil
            }
            let times = item.reminderTimesMinutes
            let slots = times.isEmpty ? [anytimeSlotMinutes] : times
            let slotsInGroup = times.isEmpty ? slots : times.filter { Self.group(forMinutes: $0) == group }
            let taken = MedSchedule.takenSlots(slots, doses: doses, boundaryHour: boundaryHour)
            let open = slotsInGroup.filter { !taken.contains($0) }
            return open.isEmpty ? nil : (item, open)
        }
    }
}

// MARK: - Hub

/// The one front door for everything a user takes on a schedule — replaces
/// the Routines screen. Meds auto-group by time of day. The hub is a *place*:
/// it pushes med details onto whatever stack hosts it (the Journal tab stack,
/// or the sheet's own bound stack when opened via `.dailyDoseSettings`); only
/// the add/edit *task* is modal.
struct MyMedsHubView: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList
    @Query(sort: \DailyDoseItem.sortOrder) private var items: [DailyDoseItem]
    @Query private var substanceColors: [SubstanceColor]

    @State private var showingAddMed = false
    /// A saved product no med names yet, opened in the add form to become one.
    @State private var adoptingProduct: CustomSubstanceEntry?

    private var groups: [(group: MedTimeGroup, items: [DailyDoseItem])] {
        MedTimeGroup.allCases.compactMap { group in
            let members = items.filter { belongs($0, to: group) }
            return members.isEmpty ? nil : (group, members)
        }
    }

    var body: some View {
        List {
            CombinationProductTipSection(items: items) {
                showingAddMed = true
            }
            if items.isEmpty {
                emptyState
            } else {
                let colorMap = substanceColors.colorMap
                ForEach(groups, id: \.group) { group, members in
                    Section {
                        ForEach(members) { item in
                            MedRow(
                                item: item,
                                group: group,
                                color: SubstancePalette.color(for: item.substance, colorMap: colorMap),
                            ) {
                                navigator.openRecord(
                                    .medDetail(identityKey: item.identityKey, sortOrder: item.sortOrder),
                                    besideList: opensRecordsBesideList,
                                )
                            }
                        }
                    } header: {
                        Text(group.label)
                    }
                    .listRowBackground(CardBackground())
                }

                Section {
                    NavigationLink(value: PushRoute.insight(.adherence)) {
                        Label("Adherence", systemImage: "calendar")
                    }
                    NavigationLink {
                        NotificationSettingsView()
                    } label: {
                        Label("Notification Settings", systemImage: "bell.badge")
                    }
                }
                .listRowBackground(CardBackground())
            }

            UnlistedProductsSection(items: items) { product in
                adoptingProduct = product
            }
        }
        .themedPage()
        .navigationTitle("My Meds")
        .largeNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingAddMed = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add a Med")
                .accessibilityIdentifier("mymeds.toolbar.add")
            }
        }
        .sheet(isPresented: $showingAddMed) {
            MedFormView()
        }
        .sheet(item: $adoptingProduct) { product in
            MedFormView(product: product)
        }
    }

    private var emptyState: some View {
        Section {
            VStack(spacing: Spacing.xxl) {
                ContentUnavailableView(
                    "No Meds Yet",
                    systemImage: "pills",
                    description: Text("Track prescriptions, supplements, and vitamins on a schedule with optional reminders."),
                )
                addMedButton
            }
        }
        .listRowBackground(CardBackground())
    }

    private var addMedButton: some View {
        GlassPillButton(title: "Add a Med") {
            showingAddMed = true
        }
        .accessibilityIdentifier("mymeds.empty.add")
    }

    private func belongs(_ item: DailyDoseItem, to group: MedTimeGroup) -> Bool {
        MedTimeGroup.belongs(item, to: group)
    }
}

private struct CombinationProductTipSection: View {
    let items: [DailyDoseItem]
    let onAddMed: () -> Void

    @State private var tips = ContextualTipStore.shared
    @State private var customStore = CustomSubstanceStore.shared

    private var showsTip: Bool {
        let hasCombination = customStore.all.contains(where: \.isCombination)
        let maxSharedSlot = ContextualTipRules.maxSameSlotMedCount(
            reminderSlotsPerMed: items.map(\.reminderTimesMinutes),
        )
        return tips.shouldShowCombinationProducts(
            hasExistingCombination: hasCombination,
            sameSlotMedCount: maxSharedSlot,
        )
    }

    var body: some View {
        if showsTip {
            Section {
                ContextualTipBanner(
                    tip: .combinationProducts,
                    actionIdentifier: "mymeds.tip.add",
                    onAction: {
                        tips.dismiss(.combinationProducts)
                        onAddMed()
                    },
                    onDismiss: {
                        tips.dismiss(.combinationProducts)
                    },
                )
            }
            .listRowBackground(CardBackground())
        }
    }
}

// MARK: - Unlisted products

/// The combination products no med names, such as one whose med was deleted.
/// Tapping one opens the add form on it, so it becomes an As needed med with
/// its own pill; Delete Product, by swipe or context menu, removes it.
private struct UnlistedProductsSection: View {
    let items: [DailyDoseItem]
    let onAdopt: (CustomSubstanceEntry) -> Void

    @State private var store = CustomSubstanceStore.shared
    @State private var deleting: CustomSubstanceEntry?

    private var unlisted: [CustomSubstanceEntry] {
        let named = store.productNames(takenBy: items.map(\.substance))
        return store.all.filter { $0.isCombination && !named.contains($0.name) }
    }

    var body: some View {
        let products = unlisted
        if !products.isEmpty {
            Section {
                ForEach(products) { product in
                    Button {
                        onAdopt(product)
                    } label: {
                        HStack(spacing: Spacing.xl) {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(product.resolvedDisplayName)
                                    .foregroundStyle(.primary)
                                if let listing = product.componentsListing {
                                    Text(listing)
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.secondaryLabel)
                                        .lineLimit(2)
                                }
                            }
                            Spacer()
                            Image(systemName: "plus.circle")
                                .foregroundStyle(Theme.accent)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Adds it to My Meds")
                    .swipeActions {
                        Button(role: .destructive) { deleting = product } label: {
                            Label("Delete Product", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) { deleting = product } label: {
                            Label("Delete Product", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("Your Products")
            } footer: {
                Text("Custom products you created, ready to add to My Meds.")
            }
            .listRowBackground(CardBackground())
            .confirmationDialog(
                "Delete this product?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting,
            ) { product in
                Button("Delete Product", role: .destructive) { store.delete(product) }
            } message: { _ in
                Text("Doses you logged with it stay in your journal.")
            }
        }
    }
}

// MARK: - Row

/// One med in one group. A multi-time med appears once per group it has a
/// time in, showing that group's time first and the others as "also …".
private struct MedRow: View {
    let item: DailyDoseItem
    let group: MedTimeGroup
    /// The substance's color, for the leading dot.
    let color: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Spacing.xl) {
                Circle()
                    .fill(color)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    let rowTitle = item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance)
                    Text(rowTitle)
                        .font(.body)
                        .foregroundStyle(.primary)
                    if let brandSubtitle = DoseTitle.localBrandSubtitle(forSubstance: item.substance, displayedTitle: rowTitle) {
                        Text(verbatim: "\(brandSubtitle) · \(subtitle)")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    } else {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }

                Spacer()

                let hasReminder = item.hasConfiguredReminder
                let hasAlarm = hasReminder && item.useAlarm && !item.isQuiet && MedAlarmManager.isSupported
                Image(systemName: hasAlarm ? "alarm.fill" : (hasReminder ? "bell.fill" : "bell.slash"))
                    .font(.caption)
                    .foregroundStyle(hasReminder ? Theme.accent : Theme.secondaryLabel)
                    .accessibilityLabel(hasAlarm ? "Alarm on" : (hasReminder ? "Reminders on" : "Reminders off"))
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(Theme.tertiaryLabel)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        let dose = item.doseLabel
        if item.isAsNeeded {
            if let limit = item.maxPerDay {
                return "\(dose) · \(String(localized: "up to \(limit)× daily"))"
            }
            return dose
        }
        let times = item.reminderTimesMinutes
        var text: String
        if let hours = item.intervalHours, hours > 0 {
            text = "\(dose) · \(String(localized: "Every \(hours) hours"))"
            if let first = times.min() {
                text += " · \(ClockTime.text(first))"
            }
            if item.shiftsFromLastDose {
                text += " · \(String(localized: "Shifts from last dose"))"
            }
            return text
        } else if let cutoff = item.cutoffMinutes {
            if let start = item.windowStartMinutes {
                text = "\(dose) · \(ClockTime.text(start))–\(ClockTime.text(cutoff))"
            } else {
                text = "\(dose) · \(String(localized: "Take by \(ClockTime.text(cutoff))"))"
            }
        } else if times.isEmpty {
            text = "\(dose) · \(String(localized: "anytime"))"
        } else {
            let inGroup = times.filter { MedTimeGroup.group(forMinutes: $0) == group }
            let others = times.filter { MedTimeGroup.group(forMinutes: $0) != group }
            text = "\(dose) · \(inGroup.map(ClockTime.text).joined(separator: " · "))"
            if !others.isEmpty {
                text += " · \(String(localized: "also \(others.map(ClockTime.text).joined(separator: ", "))"))"
            }
        }
        if item.frequency != .daily {
            text += " · \(item.frequencyShortLabel)"
        }
        if item.usesShiftingInterval {
            text += " · \(String(localized: "Shifts from last dose"))"
        }
        return text
    }
}
