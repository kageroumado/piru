import ActivityKit
import SwiftData
import SwiftUI

struct LogMedicationsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator

    @Query(sort: \DailyDoseItem.sortOrder) private var allItems: [DailyDoseItem]
    @Query private var substanceColors: [SubstanceColor]
    @Query private var recentEntries: [DoseEntry]

    let category: String

    @State private var toggleStates: [String: Bool] = [:]
    @State private var interactionWarnings: [InteractionResult] = []
    @State private var showInteractionSheet = false
    /// When the doses were taken, once the user sets it; `nil` logs them now.
    @State private var takenAt: Date?

    init(category: String) {
        self.category = category
        let cutoff = Date.now.addingTimeInterval(-48 * 3_600)
        _recentEntries = Query(
            filter: #Predicate<DoseEntry> { e in
                e.timestamp >= cutoff
            },
            sort: \DoseEntry.timestamp,
        )
    }

    /// The category's meds due today, and its as-needed ones: a med off its
    /// schedule today is left out, as it is from My Meds.
    private var items: [DailyDoseItem] {
        let today = Calendar.current.journalDay(for: .now)
        return allItems.filter {
            $0.category == category && ($0.isAsNeeded || AdherenceCalculator.isDue($0, on: today))
        }
    }

    private var selectedCount: Int {
        items.count(where: { toggleStates[itemKey(for: $0)] ?? true })
    }

    private var selectedSubstanceNames: [String] {
        items.filter { toggleStates[itemKey(for: $0)] ?? true }.map(\.substance)
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        ForEach(items) { item in
                            Toggle(isOn: binding(for: item)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance))
                                        .font(.body)
                                    Text("\(item.amount.doseFormatted) \(item.unit.unitDisplay(for: item.amount)) · \(String(localized: item.route.localizedName))")
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.secondaryLabel)
                                }
                            }
                        }
                    } header: {
                        Text("Toggle off any you don't want to log today")
                    }

                    Section {
                        DatePicker(
                            "Taken at",
                            selection: Binding(get: { takenAt ?? .now }, set: { takenAt = $0 }),
                            in: ...Date.now,
                        )
                    }

                    Section {
                        Button {
                            attemptLog()
                        } label: {
                            HStack {
                                Spacer()
                                Label("Log ^[\(selectedCount) Item](inflect: true)", systemImage: "checkmark.circle.fill")
                                    .cardTitle()
                                Spacer()
                            }
                        }
                        .disabled(selectedCount == 0)
                    }
                }
                .listRowBackground(CardBackground())
            }
            .themedPage()
            .navigationTitle(category.isEmpty ? "Log Meds" : "Log \(category)")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { navigator.dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
            }
            .sheet(isPresented: $showInteractionSheet) {
                InteractionWarningSheet(
                    warnings: interactionWarnings,
                    onProceed: {
                        showInteractionSheet = false
                        logSelected()
                    },
                    onCancel: {
                        showInteractionSheet = false
                    },
                )
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func itemKey(for item: DailyDoseItem) -> String {
        item.substance + String(item.sortOrder)
    }

    private func binding(for item: DailyDoseItem) -> Binding<Bool> {
        let key = itemKey(for: item)
        return Binding(
            get: { toggleStates[key] ?? true },
            set: { toggleStates[key] = $0 },
        )
    }

    private func attemptLog() {
        let active = InteractionChecker.activeEntries(from: recentEntries)
        // Only a finding that has earned an interruption stops the log. A
        // `caution` pair — two stimulants, cannabis with a benzo — is true and
        // belongs in the session review, not in front of the button; a sheet
        // that appears for those is a sheet people learn to dismiss unread.
        let warnings = MutedInteractionPairsStore.shared.filteringUnmuted(
            InteractionChecker.checkBatch(selectedSubstanceNames, against: active)
                .admitted(.notable),
        )

        if warnings.isEmpty {
            logSelected()
        } else {
            interactionWarnings = warnings
            showInteractionSheet = true
        }
    }

    private func logSelected() {
        let now = takenAt ?? .now
        var batch: [(entry: DoseEntry, substance: Substance?)] = []

        for item in items {
            let isOn = toggleStates[itemKey(for: item)] ?? true
            guard isOn else { continue }

            for entry in DoseEntry.medicationEntries(item, at: now) {
                let matchedSubstance = SubstanceLibrary.lookup(entry.substance).flatMap {
                    $0.name.lowercased() == entry.substance.lowercased() ? $0 : nil
                }
                batch.append((entry, matchedSubstance))
            }
        }

        // Meds pass no deferredBookkeeping: routine medications skip the
        // ramp-down notifications on purpose.
        DoseLogService.shared.logBatch(batch, colors: Array(substanceColors), in: modelContext)

        // Medication log completes a logging flow; clear the entire chain back
        // to root.
        navigator.dismissAll()
    }
}

// MARK: - Interaction Warning Sheet (for batch logging)

struct InteractionWarningSheet: View {
    let warnings: [InteractionResult]
    let onProceed: () -> Void
    let onCancel: () -> Void
    var allowsMuting = true

    @State private var mutedStore = MutedInteractionPairsStore.shared

    private var allMuted: Bool {
        allowsMuting && !warnings.isEmpty && warnings.allSatisfy { mutedStore.isMuted($0.substanceA, $0.substanceB) }
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    ForEach(Array(warnings.enumerated()), id: \.offset) { index, warning in
                        let isMuted = allowsMuting && mutedStore.isMuted(warning.substanceA, warning.substanceB)
                        Section {
                            NavigationLink {
                                InteractionTimelineView(
                                    substanceA: warning.substanceA,
                                    substanceB: warning.substanceB,
                                    severity: warning.severity,
                                    mechanism: warning.description,
                                )
                            } label: {
                                InteractionWarningRow(warning: warning)
                                    .opacity(isMuted ? 0.55 : 1)
                            }
                            .buttonStyle(.plain)

                            if allowsMuting {
                                InteractionWarningMuteRow(
                                    substanceA: warning.substanceA,
                                    substanceB: warning.substanceB,
                                    titleA: warning.titleA,
                                    titleB: warning.titleB,
                                    isMuted: isMuted,
                                    onMute: { mutedStore.mute(warning.substanceA, warning.substanceB) },
                                    onUnmute: { mutedStore.unmute(warning.substanceA, warning.substanceB) },
                                )
                            }
                        } header: {
                            if index == 0 {
                                Text("^[\(warnings.count) interaction](inflect: true) detected")
                            }
                        } footer: {
                            if allowsMuting, index == warnings.count - 1 {
                                Text("Muted pairs only hide My Meds warnings. You can still inspect them in Interactions or unmute them in Settings.")
                            }
                        }
                    }

                    Section {
                        if allMuted {
                            Button {
                                onProceed()
                            } label: {
                                HStack {
                                    Spacer()
                                    Label("Log Meds", systemImage: "checkmark.circle.fill")
                                        .cardTitle()
                                    Spacer()
                                }
                            }
                        } else {
                            Button(role: .destructive) {
                                onProceed()
                            } label: {
                                HStack {
                                    Spacer()
                                    Label("Log Anyway", systemImage: "exclamationmark.triangle")
                                        .cardTitle()
                                    Spacer()
                                }
                            }
                        }
                    }
                }
                .listRowBackground(CardBackground())
            }
            .themedPage()
            .navigationTitle("Interaction Warning")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { onCancel() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
            }
        }
    }
}

private struct InteractionWarningMuteRow: View {
    let substanceA: String
    let substanceB: String
    let titleA: String
    let titleB: String
    let isMuted: Bool
    let onMute: () -> Void
    let onUnmute: () -> Void

    var body: some View {
        if isMuted {
            HStack(spacing: Spacing.md) {
                Label("Won't warn again for this pair", systemImage: "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityLabel(Text("Muted warnings for \(titleA) and \(titleB)"))
                Spacer(minLength: Spacing.sm)
                Button(action: onUnmute) {
                    Text("Undo")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                        .frame(minWidth: IconSize.touchTarget, minHeight: IconSize.touchTarget, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Undo")
                .accessibilityHint(Text("Unmutes warnings for \(titleA) and \(titleB)"))
                .accessibilityIdentifier("interaction.undoMute")
            }
        } else {
            Button(action: onMute) {
                Label("Don't warn again for this pair", systemImage: "bell.slash")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(minHeight: IconSize.touchTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Don't warn again for \(titleA) and \(titleB)"))
            .accessibilityIdentifier("interaction.mute")
        }
    }
}
