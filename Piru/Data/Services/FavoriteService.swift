import Foundation
import SwiftData

/// The one place that owns the ``FavoriteSubstance`` insert/delete rules, shared
/// by the Library browse, category lists, substance detail, and quick-log dock
/// rather than each holding its own copy of the toggle.
///
/// Matching is on substance **identity** (``FavoriteSubstance/identityKey`` — the
/// PSID family plus form facets, or the lowercased name when unresolved), so a
/// Concerta favorite (Methylphenidate·XR) is distinct from a plain Methylphenidate
/// one, and two casings of one name still collapse. New favorites always append at
/// the end of the user-arranged order — see ``FavoriteSubstance/sortOrder`` — so
/// favoriting from *any* surface never displaces the order set in the quick-log
/// Edit sheet. Every change is saved here, so no surface's favorite waits on
/// autosave. Presentation concerns (haptics, animations, view-local caches) stay
/// with the callers.
///
/// Favorites never change in a linked profile's mirror (``changes(in:directory:)``).
@MainActor
enum FavoriteService {
    /// Whether favorites may change in `context`: never in the mirror of a linked profile on
    /// screen, which holds only the sharer's doses, sessions and notes, so a favorite written
    /// there would never leave this device.
    static func changes(in context: ModelContext, directory: ProfileDirectory = .shared) -> Bool {
        !(directory.showsLinkedProfile && context.container === directory.activeContainer)
    }

    /// Toggle a substance's membership in Favorites. Returns `true` when it is now
    /// a favorite, `false` when it was just removed. The Library favorites a plain
    /// family (no facets); a quick-log card passes its form facets + product so the
    /// favorite pins that exact form. In a linked profile's mirror nothing changes, and the
    /// answer is whether it is a favorite there.
    @discardableResult
    static func toggle(
        substance: String,
        substanceUID: String? = nil,
        isomer: String? = nil,
        releaseForm: String? = nil,
        saltForm: String? = nil,
        productName: String? = nil,
        in context: ModelContext,
    ) -> Bool {
        let (substance, substanceUID, saltForm) = esterIdentity(substance: substance, substanceUID: substanceUID, saltForm: saltForm)
        let favorites = fetchAll(in: context)
        let identity = QuickLogDose.identityKey(
            substanceUID: substanceUID, substance: substance,
            isomer: isomer, releaseForm: releaseForm, saltForm: saltForm,
        )
        guard changes(in: context) else { return favorites.contains { $0.identityKey == identity } }
        let nowFavorite: Bool
        if let existing = favorites.first(where: { $0.identityKey == identity }) {
            context.delete(existing)
            nowFavorite = false
        } else {
            insert(
                substance: substance, substanceUID: substanceUID, isomer: isomer,
                releaseForm: releaseForm, saltForm: saltForm, productName: productName,
                after: favorites, in: context,
            )
            nowFavorite = true
        }
        commit(context)
        return nowFavorite
    }

    /// Make a substance a favorite, leaving one that already is untouched.
    /// Returns `true` when it was added; never in a linked profile's mirror.
    @discardableResult
    static func add(substance: String, substanceUID: String? = nil, in context: ModelContext) -> Bool {
        guard changes(in: context) else { return false }
        let (substance, substanceUID, saltForm) = esterIdentity(substance: substance, substanceUID: substanceUID, saltForm: nil)
        let favorites = fetchAll(in: context)
        let identity = QuickLogDose.identityKey(
            substanceUID: substanceUID, substance: substance,
            isomer: nil, releaseForm: nil, saltForm: saltForm,
        )
        guard !favorites.contains(where: { $0.identityKey == identity }) else { return false }
        insert(
            substance: substance, substanceUID: substanceUID, isomer: nil,
            releaseForm: nil, saltForm: saltForm, productName: nil,
            after: favorites, in: context,
        )
        commit(context)
        return true
    }

    /// The name, family and salt form a favorite is kept under: an ester typed
    /// into the name keys on its ester facet, as a logged dose does
    /// (``EsterIdentityBackfillMigration/stampIdentity(on:)``).
    private static func esterIdentity(
        substance: String, substanceUID: String?, saltForm: String?,
    ) -> (substance: String, substanceUID: String?, saltForm: String?) {
        guard saltForm == nil, let ester = EsterIdentityBackfillMigration.esterIdentity(for: substance) else {
            return (substance, substanceUID, saltForm)
        }
        return (ester.base, ester.uid, ester.ester)
    }

    private static func insert(
        substance: String,
        substanceUID: String?,
        isomer: String?,
        releaseForm: String?,
        saltForm: String?,
        productName: String?,
        after favorites: [FavoriteSubstance],
        in context: ModelContext,
    ) {
        let nextOrder = (favorites.map(\.sortOrder).max() ?? -1) + 1
        context.insert(FavoriteSubstance(
            substance: substance, sortOrder: nextOrder,
            substanceUID: substanceUID, isomer: isomer,
            releaseForm: releaseForm, saltForm: saltForm, productName: productName,
        ))
    }

    /// Saves the change, then reflects it on the watch at once: the
    /// favorites/recents manifest otherwise only refreshes on a dose log.
    private static func commit(_ context: ModelContext) {
        context.saveOrLog("favorites")
        #if os(iOS)
            PhoneSyncCoordinator.shared.pushManifest()
        #endif
    }

    private static func fetchAll(in context: ModelContext) -> [FavoriteSubstance] {
        (try? context.fetch(FetchDescriptor<FavoriteSubstance>())) ?? []
    }
}
