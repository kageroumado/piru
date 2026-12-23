// Piru's wardrobe (Piru/Views/Wardrobe, excluded) is drawn with Metal, which Android has not. Tools
// shows no card for it and the route it would push draws nothing. The outfit itself
// (Piru/Data/Services/Outfit.swift) compiles, so an import keeps what was worn on an iPhone.

import SwiftUI

struct WardrobeToolCard: View {
    var body: some View {
        EmptyView()
    }
}

struct WardrobeView: View {
    var body: some View {
        EmptyView()
    }
}
