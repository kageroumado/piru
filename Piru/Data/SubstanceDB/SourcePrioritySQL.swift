import Foundation
import Synchronization

/// The SQL fragments that rank a source-attributed row by the user's enabled-source order: the
/// `CASE src.slug …` priority expression, the enabled-slug list, and the per-field ranking terms.
///
/// Pure SQL builders, parameterised by the enabled-source order so they can
/// run on a background thread during the off-main batch prewarm (see
/// ``SubstanceReadModel/loadAllSubstancesBatch(db:order:)``) as well as from the main-actor
/// per-substance resolvers.
///
/// These are rebuilt on *every* `substance`/`resolveRoutes` call (and
/// several times within each), yet the enabled-source order changes only
/// when the user reorders sources — so the string-building (per-slug escape +
/// join) showed up in launch profiles. A single-entry memo keyed by the
/// order (value-compared, cheaper than rebuilding) collapses the repeats.
/// The lock keeps it correct across the main-actor resolvers and the
/// off-main batch prewarm sharing the same `static`.
nonisolated enum SourcePrioritySQL {
    private nonisolated struct Built {
        let order: [String]
        let priorityCase: String
        let enabledList: String
    }

    private static let memo = Mutex<Built?>(nil)

    private static func built(_ order: [String]) -> Built {
        memo.withLock { memo in
            if let memo, memo.order == order { return memo }
            let built = Built(
                order: order,
                priorityCase: buildPriorityCase(order),
                enabledList: buildEnabledList(order),
            )
            memo = built
            return built
        }
    }

    /// Builds a `CASE src.slug WHEN ... THEN ... END` expression that maps
    /// enabled source slugs to their priority rank. Used in `ORDER BY`.
    static func priorityCase(_ order: [String]) -> String {
        built(order).priorityCase
    }

    /// The enabled slugs as a quoted SQL list, `''` when none is enabled.
    static func enabledList(_ order: [String]) -> String {
        built(order).enabledList
    }

    /// The SQL a source-attributed table is ranked by: the `source_field_priority`
    /// join and the `ORDER BY` terms. Every resolver of a field builds this from
    /// the same call, so the value shown and the source attributed to it cannot
    /// come out of different orderings.
    nonisolated struct FieldRank {
        /// `LEFT JOIN source_field_priority …`, spliced in after the `sources`
        /// join. Empty when the field has no override.
        let join: String
        /// Ranking expressions, most significant first.
        let terms: [String]

        /// The terms as an `ORDER BY` list.
        var orderBy: String {
            terms.map { "\($0) ASC" }.joined(separator: ", ")
        }
    }

    /// Ranking SQL for one field of a source-attributed table aliased `alias`.
    ///
    /// `field`, when given, names a field in `source_field_priority` — the
    /// bundled DB's per-field rank overrides. A source with a row there resolves
    /// that one field at that rank instead of its position in the user's source
    /// order, which is why the plain priority case stays on as the last term: a
    /// tie falls back to the ordinary order. Passing nil ranks on the source
    /// order alone, so an override has to be asked for and a row added to the
    /// table cannot move a field nobody meant to move.
    ///
    /// `doseContextLast` sorts a `dose_context = 'therapeutic'` row behind every
    /// recreational or unknown one before rank is consulted at all. A therapeutic
    /// ladder next to a dose somebody logged reads as a recommendation to take
    /// that much, and it is the recreational ladder their number means anything
    /// against.
    ///
    /// `rangesFirst` sorts a `durations` row that states an interval
    /// (`max_minutes > min_minutes`) ahead of every single-figure one before rank
    /// is consulted, so a phase takes the first *range* in priority order and
    /// falls back to the first point only when no enabled source gives a range.
    /// substance.wiki derives its phases from curve boundaries, so each is a lone
    /// figure ("29.5 min") that reads as a measurement it is not.
    ///
    /// `field` and `alias` are fixed internal literals (no injection surface).
    static func fieldRank(
        field: String?,
        alias: String,
        order: [String],
        doseContextLast: Bool = false,
        rangesFirst: Bool = false,
    ) -> FieldRank {
        let rank = priorityCase(order)
        var terms: [String] = []
        if doseContextLast {
            terms.append("(\(alias).dose_context = 'therapeutic')")
        }
        if rangesFirst {
            terms.append("(\(alias).max_minutes <= \(alias).min_minutes)")
        }
        guard let field else {
            terms.append(rank)
            return FieldRank(join: "", terms: terms)
        }
        terms.append("COALESCE(sfp.priority, \(rank))")
        terms.append(rank)
        return FieldRank(
            join: """
            LEFT JOIN source_field_priority sfp
                   ON sfp.source_id = \(alias).source_id
                  AND sfp.field = '\(field.replacingOccurrences(of: "'", with: "''"))'
            """,
            terms: terms,
        )
    }

    private static func buildPriorityCase(_ order: [String]) -> String {
        guard !order.isEmpty else {
            return "999"
        }
        let cases = order.enumerated().map { idx, slug in
            "WHEN '\(slug.replacingOccurrences(of: "'", with: "''"))' THEN \(idx)"
        }.joined(separator: " ")
        return "CASE src.slug \(cases) ELSE 999 END"
    }

    private static func buildEnabledList(_ order: [String]) -> String {
        if order.isEmpty { return "''" }
        return order.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ", ")
    }
}
