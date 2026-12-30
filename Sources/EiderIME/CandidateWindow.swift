import AppKit
import KanaKanjiCore

/// 候補ウィンドウ。1 つだけ作って使い回し、文字は自前で描く（部品を並べるより軽い）。
final class CandidateWindow {
    static let shared = CandidateWindow()

    private let view = CandidateView()
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = view
        return panel
    }()

    /// lineRect は、変換の対象がある行の画面上の位置。その下に出し、入りきらなければ上に出す
    func show(_ page: InputSession.CandidatePage, below lineRect: NSRect) {
        view.page = page
        let size = view.fittingSize
        let screen = NSScreen.screens.first { $0.frame.contains(lineRect.origin) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? .zero
        var origin = NSPoint(x: lineRect.minX - view.textInset, y: lineRect.minY - size.height - 4)
        if origin.y < bounds.minY { origin.y = lineRect.maxY + 4 }
        origin.x = min(max(origin.x, bounds.minX), max(bounds.maxX - size.width, bounds.minX))
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func hide() {
        // まだ一度も出していなければ、ウィンドウを作らずに済ませる
        guard view.page != nil else { return }
        view.page = nil
        panel.orderOut(nil)
    }
}

final class CandidateView: NSView {
    private static let rowHeight: CGFloat = 24
    private static let padding: CGFloat = 5
    private static let font = NSFont.systemFont(ofSize: 15)
    private static let smallFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    /// 候補の文字が始まる位置。入力中の文字と左端がそろうようにする
    let textInset = padding + 8

    var page: InputSession.CandidatePage? {
        didSet {
            needsDisplay = true
            // 文字の幅を測るのは重いので、候補の中身が変わったときだけにする
            guard let page, page.allItems != oldValue?.allItems else { return }
            let widest = page.allItems.map { ($0 as NSString).size(withAttributes: [.font: Self.font]).width }.max() ?? 0
            width = ceil(min(max(widest, 60), 600)) + textInset * 2
        }
    }
    private var width: CGFloat = 0

    override var isFlipped: Bool { true }

    /// 2 ページ以上あるときは、最後のページの候補が少なくても同じ大きさにする
    override var fittingSize: NSSize {
        guard let page else { return .zero }
        let rows = page.pageCount > 1 ? InputSession.pageSize : page.items.count
        let footer: CGFloat = page.pageCount > 1 ? 18 : 0
        return NSSize(width: width, height: CGFloat(rows) * Self.rowHeight + Self.padding * 2 + footer)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let page else { return }
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.windowBackgroundColor.setFill()
        outline.fill()
        NSColor.separatorColor.setStroke()
        outline.stroke()

        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingMiddle
        for (index, item) in page.items.enumerated() {
            let row = NSRect(x: Self.padding, y: Self.padding + CGFloat(index) * Self.rowHeight,
                             width: bounds.width - Self.padding * 2, height: Self.rowHeight)
            let isSelected = index == page.selected
            if isSelected {
                NSColor.selectedContentBackgroundColor.setFill()
                NSBezierPath(roundedRect: row, xRadius: 5, yRadius: 5).fill()
            }
            (item as NSString).draw(in: NSRect(x: textInset, y: row.minY + 3, width: bounds.width - textInset * 2, height: Self.rowHeight - 4), withAttributes: [
                .font: Self.font, .foregroundColor: isSelected ? NSColor.alternateSelectedControlTextColor : .labelColor,
                .paragraphStyle: truncating,
            ])
        }
        if page.pageCount > 1 {
            let label = "\(page.page) / \(page.pageCount)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: Self.smallFont, .foregroundColor: NSColor.secondaryLabelColor]
            label.draw(at: NSPoint(x: bounds.maxX - label.size(withAttributes: attributes).width - 10, y: bounds.maxY - 20), withAttributes: attributes)
        }
    }
}
