import UIKit

/// The medical PDF report's page geometry, type and colors, shared by its
/// page (``PDFPage``), its sections (``PDFReportGenerator``) and its charts
/// (``PDFConcentrationChart``).
nonisolated enum PDFReportStyle {
    /// The report is written in English, so its dates and numbers take the US
    /// form ("Jan 5, 2026", "1.5 mg") in the Gregorian calendar, whatever the
    /// device's language, region and calendar.
    static let locale = Locale(identifier: "en_US")
    static let calendar = Calendar(identifier: .gregorian)

    enum Layout {
        static let pageSize = CGSize(width: 612, height: 792)
        static let margin: CGFloat = 50
        static let contentWidth: CGFloat = pageSize.width - margin * 2
        static let lineSpacing: CGFloat = 4
        static let sectionSpacing: CGFloat = 24
        static let rowHeight: CGFloat = 18
    }

    enum Fonts {
        static let title = UIFont.systemFont(ofSize: 22, weight: .bold)
        static let subtitle = UIFont.systemFont(ofSize: 11, weight: .regular)
        static let sectionHeader = UIFont.systemFont(ofSize: 14, weight: .semibold)
        static let body = UIFont.systemFont(ofSize: 10, weight: .regular)
        static let bodyBold = UIFont.systemFont(ofSize: 10, weight: .semibold)
        static let caption = UIFont.systemFont(ofSize: 8.5, weight: .regular)
    }

    enum Colors {
        static let accent = UIColor(red: 0.93, green: 0.34, blue: 0.53, alpha: 1)
        static let text = UIColor.black
        static let secondaryText = UIColor.darkGray
        static let lightGray = UIColor(white: 0.92, alpha: 1)
        static let zebraStripe = UIColor(white: 0.96, alpha: 1)
        static let tableHeaderBg = UIColor(white: 0.94, alpha: 1)
        static let accentLight = UIColor(red: 0.93, green: 0.34, blue: 0.53, alpha: 0.08)
        static let dangerousBg = UIColor(red: 1.0, green: 0.90, blue: 0.90, alpha: 1)
        static let unsafeBg = UIColor(red: 1.0, green: 0.95, blue: 0.88, alpha: 1)
        static let cautionBg = UIColor(red: 1.0, green: 0.98, blue: 0.88, alpha: 1)
        static let dangerousRed = UIColor(red: 0.85, green: 0.15, blue: 0.15, alpha: 1)
        static let unsafeOrange = UIColor(red: 0.90, green: 0.55, blue: 0.10, alpha: 1)
        static let cautionYellow = UIColor(red: 0.65, green: 0.55, blue: 0.10, alpha: 1)
    }
}
