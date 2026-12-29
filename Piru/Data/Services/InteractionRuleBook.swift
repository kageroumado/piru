import Foundation
import Synchronization

/// One class-pair rule from `interaction_rules`, with its sentence in the app language.
struct InteractionRule {
    let classA: DrugClass
    let classB: DrugClass
    let severity: InteractionSeverity
    /// Piru's own localized sentence for the pair where it has one, and the
    /// database row's English note where it does not — see ``InteractionRuleCopy``.
    let description: String

    /// The class pair this rule is written against, order-independent. This is
    /// the rule's identity: two pairs firing the same rule share a cause, which
    /// two pairs merely sharing boilerplate prose do not.
    var key: String {
        InteractionRuleCopy.key(classA, classB)
    }

    /// A hard pharmacological edge whose danger **outlasts the subjective
    /// effect curve** — irreversible MAO inhibition (lethal days after the
    /// felt effects fade), lithium, or a chronic serotonergic at steady state
    /// (an SSRI taken today is effectively present for weeks). These are *not*
    /// gated on effect-curve overlap and are never suppressed on dose; they
    /// keep firing on co-presence within the existing long pharmacological
    /// window. The additive depressant/cardio pile (where the false reds and
    /// the wall-of-red live) is everything else, and gets the full gate.
    var isPersistent: Bool {
        InteractionChecker.persistentClasses.contains(classA)
            || InteractionChecker.persistentClasses.contains(classB)
    }
}

/// Every class-pair rule in the bundled database, read once per language and looked up by class pair.
enum InteractionRuleBook {
    /// The highest-severity rule across every class-pair combination of two
    /// substances, or `nil` if none interact.
    static func worstRule(_ classesA: [DrugClass], _ classesB: [DrugClass]) -> InteractionRule? {
        var best: InteractionRule?
        for a in classesA {
            for b in classesB {
                if let rule = findRule(a, b), best.map({ rule.severity > $0.severity }) ?? true {
                    best = rule
                }
            }
        }
        return best
    }

    /// Whether any rule mentions `drugClass`. A class no rule mentions makes
    /// every substance routed to it interaction-invisible.
    static func hasAnyRule(_ drugClass: DrugClass) -> Bool {
        if drugClass == .qtProlonging {
            return SubstanceStore.shared.mechanisticDDITables().pdRules.contains {
                $0.traitA == "qt_prolonging" || $0.traitB == "qt_prolonging"
            }
        }
        return lookup.values.contains { $0.classA == drugClass || $0.classB == drugClass }
    }

    /// Class pairs the database declares more than once. `UNIQUE (class_a,
    /// class_b)` is on the **ordered** tuple, so the same pair written
    /// back-to-front by two ingesters satisfies it and then silently decides by
    /// row order here — harmless while both say the same thing, invisible when
    /// they stop.
    static var duplicateKeys: [String] {
        var seen: Set<String> = []
        var duplicates: [String] = []
        for bundled in SubstanceStore.shared.classInteractionRules() {
            guard let classA = DrugClass(rawValue: bundled.classA),
                  let classB = DrugClass(rawValue: bundled.classB) else { continue }
            let key = InteractionRuleCopy.key(classA, classB)
            if !seen.insert(key).inserted { duplicates.append(key) }
        }
        return duplicates
    }

    private static let cache = Mutex<[String: InteractionRule]?>(nil)

    /// Drop the rule table, whose sentences are localized, after a language switch.
    static func invalidate() {
        cache.withLock { $0 = nil }
    }

    /// Every `interaction_rules` row, keyed by its sorted class pair for O(1)
    /// lookup. Renders the localized sentence from ``InteractionRuleCopy``,
    /// falling back to the database row's English note if a rule lacks copy.
    ///
    /// Never memoize an empty result. Every rule the app has comes from one
    /// read, so caching a failed one would leave the process with no
    /// interaction warnings at all, and nothing on screen would say so.
    private static var lookup: [String: InteractionRule] {
        if let cached = cache.withLock({ $0 }) { return cached }
        var dict: [String: InteractionRule] = [:]
        for bundled in SubstanceStore.shared.classInteractionRules() {
            guard let classA = DrugClass(rawValue: bundled.classA),
                  let classB = DrugClass(rawValue: bundled.classB),
                  let severity = InteractionSeverity(bundledName: bundled.severity)
            else { continue }
            let copy = InteractionRuleCopy.note(classA, classB)
            dict[InteractionRuleCopy.key(classA, classB)] = InteractionRule(
                classA: classA,
                classB: classB,
                severity: severity,
                description: copy.map { String(localized: $0) } ?? bundled.note,
            )
        }
        let loaded = dict
        if !loaded.isEmpty { cache.withLock { $0 = loaded } }
        return loaded
    }

    private static func findRule(_ a: DrugClass, _ b: DrugClass) -> InteractionRule? {
        lookup[InteractionRuleCopy.key(a, b)]
    }
}
