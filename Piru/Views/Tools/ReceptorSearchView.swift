import SwiftUI

/// Query the substance store by receptor target, Ki
/// threshold, and substance-name fragment. Each result row carries explicit
/// source attribution (slug + DOI/PMID when known) so users can apply their
/// own trust filter on top of the global source priority.
///
/// The Receptor Search tool (``Tool/receptorSearch``).
struct ReceptorSearchView: View {
    @State private var availableTargets: [(target: String, substanceCount: Int)] = []
    @State private var selectedTarget: String?
    @State private var kiCeilingNm: Double = 1_000
    @State private var kiCeilingEnabled = false
    @State private var substanceQuery = ""
    @State private var results: [BindingHit] = []

    private let kiSliderRange: ClosedRange<Double> = 1 ... 10_000

    var body: some View {
        List {
            filterSection
            // Hidden until a filter is set: an unfiltered query never runs, so
            // an empty list there would read as a search that found nothing.
            if queryParams.isActive {
                resultsSection
            }
        }
        .navigationTitle(Text(Tool.receptorSearch.name))
        .task {
            await SubstanceStore.shared.ensureAllLoaded()
            reloadTargets()
            #if DEBUG
                if let target = ScreenshotTour.takeStagedReceptorTarget() {
                    selectedTarget = target
                    runQuery()
                }
            #endif
        }
        // Debounce every filter change through one task so dragging the Ki
        // slider (10 nM steps → up to ~1000 events) doesn't fire a SQLite scan
        // per step. Skips the scan entirely when no filter is active, so an
        // unfiltered query never auto-runs on appear.
        .task(id: queryParams) {
            guard queryParams.isActive else {
                results = []
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            runQuery()
        }
    }

    /// The fields the bindings query depends on, folded into one `Equatable`
    /// value so a single `.task(id:)` debounces all of them.
    private struct QueryParams: Equatable {
        let target: String?
        let kiAtMost: Double?
        let contains: String

        var isActive: Bool {
            target != nil || kiAtMost != nil || !contains.isEmpty
        }
    }

    private var queryParams: QueryParams {
        QueryParams(
            target: selectedTarget,
            kiAtMost: kiCeilingEnabled ? kiCeilingNm : nil,
            contains: substanceQuery.trimmingCharacters(in: .whitespacesAndNewlines),
        )
    }

    private var filterSection: some View {
        Section {
            TextField("Search substances", text: $substanceQuery)
                .neverAutocapitalize()
                .autocorrectionDisabled()

            Picker("Receptor target", selection: $selectedTarget) {
                Text("Any").tag(String?.none)
                ForEach(availableTargets, id: \.target) { entry in
                    Text("\(entry.target) (\(entry.substanceCount))")
                        .tag(String?(entry.target))
                }
            }

            Toggle("Ki ≤ \(Int(kiCeilingNm)) nM", isOn: $kiCeilingEnabled)
            if kiCeilingEnabled {
                Slider(value: $kiCeilingNm, in: kiSliderRange, step: 10)
                    .accessibilityLabel(Text("Maximum Ki"))
                    .accessibilityValue(Text("\(Int(kiCeilingNm)) nM"))
            }
        } header: {
            Text("Filters")
        } footer: {
            Text("Lower Ki means tighter binding; Ki below 100 nM indicates high affinity.")
        }
    }

    private var resultsSection: some View {
        Section {
            if results.isEmpty {
                Text("No bindings match these filters.")
                    .foregroundStyle(Theme.secondaryLabel)
            } else {
                ForEach(results) { hit in
                    BindingHitRow(hit: hit)
                }
            }
        } header: {
            Text("Results (\(results.count))")
        }
    }

    /// The canonical names of the substances whose shown title contains `query`: the
    /// database only knows the canonical one, so "ケタミン" would find nothing.
    private static func canonicalNames(titled query: String) -> [String] {
        guard !query.isEmpty, SubstanceStore.shared.isBatchCacheWarm else { return [] }
        return SubstanceLibrary.all
            .filter { $0.displayTitle != $0.name && $0.displayTitle.localizedCaseInsensitiveContains(query) }
            .prefix(maxTitleMatches)
            .map(\.name)
    }

    /// Keeps the query's `IN` list far below SQLite's limit on bound values.
    private static let maxTitleMatches = 200

    private func reloadTargets() {
        availableTargets = SubstanceStore.shared.availableBindingTargets()
    }

    /// The bindings query is a synchronous SQLite read — runs in <10 ms even
    /// for unfiltered scans. No loading state needed; if that ever changes,
    /// move the call into a `Task` and re-introduce a progress indicator.
    private func runQuery() {
        let p = queryParams
        results = SubstanceStore.shared.bindings(
            target: p.target,
            kiNmAtMost: p.kiAtMost,
            substanceContains: p.contains.isEmpty ? nil : p.contains,
            orNamed: Self.canonicalNames(titled: p.contains),
        )
    }
}

private struct BindingHitRow: View {
    let hit: BindingHit

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text(verbatim: MutedInteractionPairsStore.displayTitle(for: hit.substanceName))
                    .substanceTitle()
                Spacer()
                if let ki = hit.kiNm {
                    Text("Ki \(formatNm(ki)) nM")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                } else if let ec = hit.ec50Nm {
                    Text("EC50 \(formatNm(ec)) nM")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            HStack(spacing: Spacing.sm) {
                Text(hit.target)
                    .font(.caption.monospaced())
                Middot()
                actionLabel
                if let species = hit.species, !species.isEmpty {
                    Middot()
                    Text(species)
                        .italic()
                }
            }
            .captionSecondary()
            sourceLine(slug: hit.sourceSlug, detail: nil, citation: hit.citation, accent: Theme.accent)
        }
        .accessibilityElement(children: .combine)
        .padding(.vertical, Spacing.xxs)
    }

    /// The action's display name; an action the app has no case for shows as stored.
    private var actionLabel: Text {
        if let action = BindingAction(rawValue: hit.action) {
            Text(action.displayName)
        } else {
            Text(verbatim: hit.action)
        }
    }
}

#Preview {
    NavigationStack { ReceptorSearchView() }
}
