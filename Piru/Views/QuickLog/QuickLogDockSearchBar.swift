import SwiftUI

// MARK: - Pinned search bar

/// The single pinned field — present in every detent, so SwiftUI animates it
/// in place as the sheet resizes and the content morphs beneath it. A clear
/// button trails the field once text exists; a full-size glass cancel appears
/// beside the field while searching. Dictation is the keyboard's own mic key —
/// the app never touches the microphone.
///
/// `searchFocused` stays owned by ``QuickLogDock`` (its handlers release focus
/// on cancel, detent drags, and custom-substance presentation), so it arrives
/// as a `@FocusState.Binding` rather than being declared here.
struct DockSearchBar: View {
    @Binding var searchText: String
    let searchActive: Bool
    @FocusState.Binding var searchFocused: Bool
    /// Box-label scanner grouped inside the search capsule on supported iOS
    /// devices; `nil` hides the scan button (macOS or unsupported hardware).
    var onScan: (() -> Void)?
    let onCancel: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: Spacing.md) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
                TextField(text: $searchText, prompt: prompt) { Text("Search") }
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .neverAutocapitalize()
                    .focused($searchFocused)
                    .accessibilityLabel("Search substances")
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                } else if let onScan {
                    Button(action: onScan) {
                        Image(systemName: "camera.viewfinder")
                            .font(.body)
                            .foregroundStyle(Theme.secondaryLabel)
                            .frame(minWidth: 30, minHeight: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Scan a label")
                    .tourAnchor(.quickLogScanner)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: QuickLogDockMetrics.fieldHeight)
            .background(Color.platformSecondarySystemFill, in: skinChipShape())

            if searchActive {
                // Same fill and height as the field — the pair reads as one
                // control system, not two materials (glass here clashed with
                // the field's flat fill and shrank the glyph).
                Button {
                    onCancel()
                } label: {
                    Image(systemName: "xmark")
                        .screenTitle()
                        .foregroundStyle(Theme.secondaryLabel)
                        .frame(width: QuickLogDockMetrics.fieldHeight, height: QuickLogDockMetrics.fieldHeight)
                        .background(Color.platformSecondarySystemFill, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel search")
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: searchActive)
        .animation(.snappy, value: searchText.isEmpty)
    }

    /// Names the scan button beside it, focused or not, so the field reads the
    /// same before and after a tap.
    ///
    /// The prompt is the field's only visible label, and the system placeholder
    /// gray is under 2:1 on this fill — so under Increase Contrast it takes the
    /// secondary label color.
    private var prompt: Text {
        let text = onScan != nil ? Text("Search or scan a label") : Text("Search substances")
        return contrast == .increased ? text.foregroundStyle(Theme.secondaryLabel) : text
    }
}
