import SwiftUI

extension EnvironmentValues {
    @Entry var appNavigator: AppNavigator = .shared
}

extension EnvironmentValues {
    /// True in the list column of a split tab, where opening a record shows it beside the list.
    @Entry var opensRecordsBesideList = false
    /// The record open beside the list, for the list to mark.
    @Entry var selectedRecord: PushRoute?
}

extension EnvironmentValues {
    /// True for a pinned screen that is its tab's root, so one that builds its own bar can wear
    /// a tab's (``SwiftUICore/View/appNavigationBar(_:enabled:showsOverflow:menuExtras:)``).
    @Entry var isTabRoot = false
}

extension EnvironmentValues {
    /// Shared compound-bubble expansion state across both halves of a split day slice.
    @Entry var timelineCompoundExpansion: TimelineCompoundExpansion?
}

extension EnvironmentValues {
    /// How much of a header form's details show, set per form by
    /// ``HeaderFoldStack``.
    @Entry var headerFoldDetailOpacity: Double = 1
}

extension EnvironmentValues {
    /// Set by an offscreen render of the timeline. An `ImageRenderer` has no
    /// backdrop to sample, so it draws Liquid Glass as an opaque smear of
    /// whatever lies under it; the bubbles take a card fill there instead.
    @Entry var rendersTimelineFlat = false
}

extension EnvironmentValues {
    @Entry var profileDirectory: ProfileDirectory = .shared
}

extension EnvironmentValues {
    @Entry var sessionEditingService: SessionEditingService = .shared
}
