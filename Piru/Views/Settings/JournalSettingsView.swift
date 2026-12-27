import SwiftUI

/// Day-grouping, hidden-class and adherence-calendar preferences. The
/// timeline's own options are Settings ▸ Timeline (``TimelineSettingsView``).
struct JournalSettingsView: View {
    @AppStorage(Calendar.dayBoundaryHourKey, store: UserDefaults(suiteName: AppIdentity.appGroup)) private var dayBoundaryHour = 4
    @AppStorage(AdherenceCalculator.splitsDayKey) private var adherenceSplitsDay = true
    @AppStorage(JournalVisibility.hidesSupplementsKey, store: UserDefaults(suiteName: JournalVisibility.suite)) private var hidesSupplements = false
    @AppStorage(JournalVisibility.hidesMedsKey, store: UserDefaults(suiteName: JournalVisibility.suite)) private var hidesMeds = false

    var body: some View {
        List {
            Group {
                Section {
                    Stepper(value: $dayBoundaryHour, in: 0 ... 12) {
                        HStack {
                            CaptionedRowLabel(
                                title: "Day Starts At",
                                systemImage: "moon.stars",
                                caption: Text("Entries before this hour count toward the previous day. Set to midnight for standard calendar days."),
                            )
                            Spacer()
                            Text(boundaryHourLabel)
                                .foregroundStyle(Theme.secondaryLabel)
                        }
                    }

                    NavigationLink {
                        EntryTimesSettingsView()
                    } label: {
                        CaptionedRowLabel(
                            title: "Entry Times",
                            systemImage: "clock",
                            caption: Text("Customize quick offsets and over-time durations in the log time menu."),
                        )
                    }
                }

                Section {
                    Toggle(isOn: $hidesSupplements) {
                        CaptionedRowLabel(
                            title: "Hide Supplements",
                            systemImage: "pill",
                            caption: Text("Excludes supplements and Quiet Med doses from the Journal."),
                        )
                    }
                    .tint(Theme.accent)

                    Toggle(isOn: $hidesMeds) {
                        CaptionedRowLabel(
                            title: "Hide Meds & Other Classes",
                            systemImage: "cross.case",
                            caption: Text("Excludes Peptides, Mind & Cognition, Pharmaceuticals, and Miscellaneous entries from the Journal."),
                        )
                    }
                    .tint(Theme.accent)
                } header: {
                    Text("Hidden Classes")
                } footer: {
                    Text("Hidden entries stay in Search, exports, and Insights. Usage excludes supplements, Quiet Med doses, and classes hidden here.")
                }

                Section {
                    Toggle(isOn: $adherenceSplitsDay) {
                        CaptionedRowLabel(
                            title: "Split Days at Noon",
                            systemImage: "circle.lefthalf.filled",
                            caption: Text("Shows morning and evening doses as two halves of each day. When off, a dose logged at any time counts toward the whole day."),
                        )
                    }
                    .tint(Theme.accent)
                } header: {
                    Text("Adherence")
                }

                QuickLogInteractionSettingsSection()
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Journal")
        .inlineNavigationTitle()
    }

    private var boundaryHourLabel: String {
        var components = DateComponents()
        components.hour = dayBoundaryHour
        let date = Calendar.current.date(from: components) ?? .now
        return date.formatted(.dateTime.hour())
    }
}

private struct QuickLogInteractionSettingsSection: View {
    @AppStorage(TrayInteractionCheck.warnMilderActiveKey, store: UserDefaults(suiteName: TrayInteractionCheck.settingsSuite))
    private var warnMilderActiveInteractions = false

    var body: some View {
        Section {
            Toggle(isOn: $warnMilderActiveInteractions) {
                CaptionedRowLabel(
                    title: "Warn on Milder Active Interactions",
                    systemImage: "exclamationmark.triangle",
                    caption: Text("Also flags unsafe and caution interactions against active doses in the Quick Log tray."),
                )
            }
            .tint(Theme.accent)
        } header: {
            Text("Quick Log")
        }
    }
}
