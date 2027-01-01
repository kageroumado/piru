// Piru's wardrobe and the Diary (Piru/Views/Wardrobe and Piru/Views/Diary, excluded) are drawn with
// Metal, which Android has not. Tools shows no card for them, the Journal no button, and the routes
// they would push draw nothing. The records behind them (Shared/Models/DiaryPage.swift,
// Appointment.swift, Piru/Data/Services/Outfit.swift) compile, so sync and imports keep them.

import SwiftUI

struct DiaryToolCard: View {
    var body: some View {
        EmptyView()
    }
}

struct WardrobeView: View {
    var body: some View {
        EmptyView()
    }
}

struct DiaryView: View {
    var body: some View {
        EmptyView()
    }
}

struct DiaryReviewView: View {
    var body: some View {
        EmptyView()
    }
}

struct AppointmentView: View {
    var body: some View {
        EmptyView()
    }
}

struct FocusView: View {
    var body: some View {
        EmptyView()
    }
}

struct ClubView: View {
    var lead: ClubLead?

    var body: some View {
        EmptyView()
    }
}

/// Draws nothing: Android sells no Pro, so no feature wears its mark.
struct ClubMark: View {
    var title: LocalizedStringKey = "Pro"

    var body: some View {
        EmptyView()
    }
}

struct SharePiruView: View {
    var body: some View {
        EmptyView()
    }
}

struct AppIconView: View {
    var body: some View {
        EmptyView()
    }
}

struct DiaryToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem {
            EmptyView()
        }
    }
}
