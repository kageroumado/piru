import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

/// What this device is called in a label: "This iPhone", "This iPad", "This Mac", or
/// "This Phone" on Android. Sentences say "this device".
enum ThisDevice {
    enum Kind {
        case iPhone
        case iPad
        case mac
        case phone
    }

    static var kind: Kind {
        #if os(macOS)
            .mac
        #elseif os(Android)
            .phone
        #else
            UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #endif
    }

    /// The row and tile title for this device.
    static var title: LocalizedStringKey {
        switch kind {
        case .iPhone: "This iPhone"
        case .iPad: "This iPad"
        case .mac: "This Mac"
        case .phone: "This Phone"
        }
    }

    /// The value of a row that lists devices when this one is alone.
    static var only: LocalizedStringKey {
        switch kind {
        case .iPhone: "This iPhone only"
        case .iPad: "This iPad only"
        case .mac: "This Mac only"
        case .phone: "This Phone only"
        }
    }

    /// The button that makes this device one of the journal's.
    static var add: LocalizedStringResource {
        switch kind {
        case .iPhone: "Add This iPhone"
        case .iPad: "Add This iPad"
        case .mac: "Add This Mac"
        case .phone: "Add This Phone"
        }
    }

    /// The + menu item in Profiles that adds a profile kept on this device.
    static var newProfile: LocalizedStringKey {
        switch kind {
        case .iPhone: "New Profile on This iPhone"
        case .iPad: "New Profile on This iPad"
        case .mac: "New Profile on This Mac"
        case .phone: "New Profile on This Phone"
        }
    }

    static var symbol: String {
        switch kind {
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .mac: "laptopcomputer"
        case .phone: "smartphone"
        }
    }
}
