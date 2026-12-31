import SwiftData
import SwiftUI

/// Devices & Backup's row into Journal Tools, shown for the owner's own journal: the one whose
/// copies Saved Copies lists (``JournalToolsWriter/saveCopy()``).
struct JournalToolsSection: View {
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        if directory.lens == .real, directory.activeProfile.isOwner {
            ToolsRow()
        }
    }
}

private struct ToolsRow: View {
    var body: some View {
        Section {
            NavigationLink {
                JournalToolsView()
            } label: {
                CaptionedRowLabel(
                    title: "Journal Tools",
                    systemImage: "wrench.and.screwdriver",
                    caption: Text("Duplicates, units, times, moving and splitting out entries"),
                )
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// Journal Tools: what Check Journal found, then the five tools that change the journal. Native
/// versions of lammersbjorn's piru-tools, run on the journal in place.
struct JournalToolsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var store = JournalToolsStore()

    var body: some View {
        List {
            JournalCheckSection(report: store.report, store: store)
            Section {
                ForEach(JournalTool.allCases) { tool in
                    NavigationLink {
                        JournalToolScreen(tool: tool, store: store)
                    } label: {
                        CaptionedRowLabel(title: tool.title, systemImage: tool.systemImage, caption: Text(tool.caption))
                    }
                }
            } header: {
                Text("Tools")
            } footer: {
                Text("Based on piru-tools by lammersbjorn.")
                    .wrappingFooter()
            }
            .listRowBackground(CardBackground())
        }
        .insetGroupedListStyle()
        .themedPage()
        .navigationTitle("Journal Tools")
        .inlineNavigationTitle()
        .task(id: DoseLogService.shared.shownRevision) {
            await store.load(in: modelContext)
        }
    }
}

/// The screen of one tool.
struct JournalToolScreen: View {
    let tool: JournalTool
    let store: JournalToolsStore

    var body: some View {
        switch tool {
        case .removeDuplicates: RemoveDuplicatesView(store: store)
        case .moveSubstance: MoveSubstanceView(store: store)
        case .fixUnits: FixUnitsView(store: store)
        case .shiftTimes: ShiftTimesView(store: store)
        case .splitOut: SplitOutView(store: store)
        }
    }
}

extension JournalTool {
    var title: LocalizedStringKey {
        switch self {
        case .removeDuplicates: "Remove Duplicates"
        case .moveSubstance: "Move to Another Substance"
        case .fixUnits: "Fix Units"
        case .shiftTimes: "Shift Times"
        case .splitOut: "Split Out"
        }
    }

    var caption: LocalizedStringKey {
        switch self {
        case .removeDuplicates: "Keep one copy of each entry logged twice."
        case .moveSubstance: "Move entries logged under one name to another."
        case .fixUnits: "Convert between µg, mg and g, or rename a unit."
        case .shiftTimes: "Move entries earlier, later or to another day."
        case .splitOut: "Save entries to a backup file of their own, then remove them if you want."
        }
    }

    var systemImage: String {
        switch self {
        case .removeDuplicates: "square.on.square"
        case .moveSubstance: "arrow.right.square"
        case .fixUnits: "scalemass"
        case .shiftTimes: "clock.arrow.2.circlepath"
        case .splitOut: "square.and.arrow.up.on.square"
        }
    }
}

// MARK: - Check Journal

/// The journal's size and each problem Check Journal counted, a problem a tool fixes opening it.
private struct JournalCheckSection: View {
    let report: JournalCheckReport?
    let store: JournalToolsStore

    var body: some View {
        Section {
            if let report {
                JournalCountRow(title: "Entries", count: report.entryCount)
                JournalCountRow(title: "Substances", count: report.substanceCount)
                JournalCountRow(title: "Sessions", count: report.sessionCount)
                if let first = report.first, let last = report.last {
                    LabeledContent("Dates") {
                        Text(verbatim: "\(first.formatted(date: .abbreviated, time: .omitted)) – \(last.formatted(date: .abbreviated, time: .omitted))")
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
                if report.problems.isEmpty {
                    Label("No problems found", systemImage: "checkmark.circle")
                        .foregroundStyle(Theme.secondaryLabel)
                } else {
                    ForEach(report.problems) { problem in
                        if let fix = problem.fix {
                            NavigationLink {
                                JournalToolScreen(tool: fix, store: store)
                            } label: {
                                JournalProblemRow(problem: problem)
                            }
                        } else {
                            JournalProblemRow(problem: problem)
                        }
                    }
                }
            } else {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            }
        } header: {
            Text("Check Journal")
        }
        .listRowBackground(CardBackground())
    }
}

private struct JournalProblemRow: View {
    let problem: JournalProblem

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(problem.kind.title)
                Spacer()
                Text(problem.count, format: .number)
                    .foregroundStyle(Color.cautionText)
            }
            if let caption {
                caption.captionSecondary()
            }
            ForEach(Array(problem.examples.enumerated()), id: \.offset) { _, example in
                Text(verbatim: Self.text(of: example))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    private var caption: Text? {
        switch problem.kind {
        case .exactDuplicates: Text("Extra copies of ^[\(problem.groupCount) entry](inflect: true)")
        case .nearDuplicates: Text("The same dose within 60 seconds of another, µg and μg read as one.")
        case .unusualUnits: Text("Units a substance was rarely logged in.")
        case .mixedMicroSigns: Text("Some entries write µ as the micro sign, others as the Greek letter μ.")
        case .unresolved: Text("Names neither the library nor your custom substances know.")
        case .future, .zeroAmount, .negativeAmount, .overlongSessions, .emptySessions: nil
        }
    }

    private static func text(of example: JournalProblem.Example) -> String {
        switch example {
        case let .dose(dose):
            "\(dose.title) · \(dose.amountText) · \(dose.timeText)"
        case let .name(name, count):
            "\(name) · \(String(inflecting: "^[\(count) entry](inflect: true)"))"
        case let .unit(substance, unit, count):
            "\(substance) · \(unit) · \(String(inflecting: "^[\(count) entry](inflect: true)"))"
        case let .session(start, doseCount):
            "\(start.formatted(date: .abbreviated, time: .shortened)) · \(String(inflecting: "^[\(doseCount) entry](inflect: true)"))"
        }
    }
}

extension JournalProblem.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .exactDuplicates: "Exact Duplicates"
        case .nearDuplicates: "Near Duplicates"
        case .future: "More Than a Day Ahead"
        case .zeroAmount: "Amount of 0"
        case .negativeAmount: "Negative Amounts"
        case .unusualUnits: "Unusual Units"
        case .mixedMicroSigns: "Two Spellings of µg"
        case .unresolved: "Unknown Substances"
        case .overlongSessions: "Sessions Over 24 Hours"
        case .emptySessions: "Empty Sessions"
        }
    }
}
