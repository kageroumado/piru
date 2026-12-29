import UIKit

/// The page the report is being drawn on: the renderer's context, the pen's
/// height on the page, and the page count, with the drawing every section
/// shares (section headers, zebra rows, table headers, wrapped text). A page
/// break is taken whenever a block would not fit (`ensureSpace(_:)`).
nonisolated struct PDFPage {
    private typealias Layout = PDFReportStyle.Layout
    private typealias Fonts = PDFReportStyle.Fonts
    private typealias Colors = PDFReportStyle.Colors

    private let context: UIGraphicsPDFRendererContext
    /// Where the next line is drawn on the current page.
    var y: CGFloat = 0
    private var pageNumber: Int = 0

    init(context: UIGraphicsPDFRendererContext) {
        self.context = context
    }

    mutating func newPage() {
        if pageNumber > 0 {
            drawPageNumber()
        }
        context.beginPage()
        pageNumber += 1
        y = Layout.margin
    }

    mutating func ensureSpace(_ needed: CGFloat) {
        if y + needed > Layout.pageSize.height - Layout.margin - 30 {
            newPage()
        }
    }

    private func drawPageNumber() {
        let attr: [NSAttributedString.Key: Any] = [
            .font: Fonts.caption,
            .foregroundColor: Colors.secondaryText,
        ]
        let text = "Page \(pageNumber)"
        let size = (text as NSString).size(withAttributes: attr)
        let x = (Layout.pageSize.width - size.width) / 2
        text.draw(at: CGPoint(x: x, y: Layout.pageSize.height - 30), withAttributes: attr)
    }

    /// The last page's number, which no page break draws.
    func drawFinalPageNumber() {
        drawPageNumber()
    }

    mutating func drawSectionHeader(title: String) {
        ensureSpace(80)
        y += 12

        // Left accent bar
        let attr: [NSAttributedString.Key: Any] = [.font: Fonts.sectionHeader, .foregroundColor: Colors.text]
        let titleSize = (title as NSString).size(withAttributes: attr)
        let barRect = CGRect(x: Layout.margin, y: y + 1, width: 3, height: titleSize.height - 2)
        Colors.accent.setFill()
        UIBezierPath(roundedRect: barRect, cornerRadius: 1.5).fill()

        title.draw(at: CGPoint(x: Layout.margin + 10, y: y), withAttributes: attr)
        y += titleSize.height + 6

        let path = UIBezierPath()
        path.move(to: CGPoint(x: Layout.margin, y: y))
        path.addLine(to: CGPoint(x: Layout.margin + Layout.contentWidth, y: y))
        Colors.lightGray.setStroke()
        path.lineWidth = 0.5
        path.stroke()
        y += 8
    }

    func drawRowBackground(rowIndex: Int, height: CGFloat) {
        if rowIndex % 2 == 1 {
            let rect = CGRect(x: Layout.margin - 4, y: y - 1, width: Layout.contentWidth + 8, height: height)
            Colors.zebraStripe.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 2).fill()
        }
    }

    func drawTableHeaderRow() {
        let rect = CGRect(x: Layout.margin - 4, y: y - 2, width: Layout.contentWidth + 8, height: Layout.rowHeight)
        Colors.tableHeaderBg.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 2).fill()
    }

    mutating func drawTableHeaderSeparator() {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: Layout.margin, y: y))
        path.addLine(to: CGPoint(x: Layout.margin + Layout.contentWidth, y: y))
        Colors.secondaryText.withAlphaComponent(0.3).setStroke()
        path.lineWidth = 0.5
        path.stroke()
        y += 4
    }

    mutating func drawWrappedText(text: String, font: UIFont, color: UIColor, indent: CGFloat = 0, maxWidth: CGFloat? = nil) {
        let width = (maxWidth ?? Layout.contentWidth) - indent
        let attr: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let nsText = text as NSString
        let boundingRect = nsText.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attr, context: nil,
        )
        ensureSpace(boundingRect.height + 4)
        nsText.draw(
            in: CGRect(x: Layout.margin + indent, y: y, width: width, height: boundingRect.height + 4),
            withAttributes: attr,
        )
        y += boundingRect.height + 4
    }
}
