import AppKit

let lanePalette: [NSColor] = [
    NSColor(srgbRed: 0.20, green: 0.55, blue: 0.95, alpha: 1),
    NSColor(srgbRed: 0.93, green: 0.33, blue: 0.31, alpha: 1),
    NSColor(srgbRed: 0.26, green: 0.70, blue: 0.33, alpha: 1),
    NSColor(srgbRed: 0.96, green: 0.60, blue: 0.12, alpha: 1),
    NSColor(srgbRed: 0.63, green: 0.40, blue: 0.90, alpha: 1),
    NSColor(srgbRed: 0.10, green: 0.70, blue: 0.74, alpha: 1),
    NSColor(srgbRed: 0.92, green: 0.38, blue: 0.66, alpha: 1),
    NSColor(srgbRed: 0.58, green: 0.62, blue: 0.18, alpha: 1),
    NSColor(srgbRed: 0.45, green: 0.52, blue: 0.70, alpha: 1),
    NSColor(srgbRed: 0.80, green: 0.45, blue: 0.25, alpha: 1),
]

/// コミットグラフ描画セル
final class GraphCellView: NSTableCellView {
    var row: GraphRow?
    var isHead = false
    var isMerge = false
    static let laneW: CGFloat = 14

    override var isFlipped: Bool { true }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { if oldValue != backgroundStyle { needsDisplay = true } } }

    func configure(_ c: Commit, head: Bool) {
        row = c.graph
        isHead = head
        isMerge = c.isMerge
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let g = row else { return }
        NSBezierPath(rect: bounds).addClip()
        let h = bounds.height, mid = h / 2
        let lw = GraphCellView.laneW
        func x(_ c: Int) -> CGFloat { 9 + CGFloat(c) * lw }
        let n = lanePalette.count

        for s in g.segs {
            let (a, b, k, c) = GraphRow.unpack(s)
            let path = NSBezierPath()
            path.lineWidth = 2
            path.lineCapStyle = .round
            switch k {
            case 2:
                path.move(to: NSPoint(x: x(a), y: 0)); path.line(to: NSPoint(x: x(a), y: h))
            case 0:
                path.move(to: NSPoint(x: x(a), y: 0))
                if a == b { path.line(to: NSPoint(x: x(b), y: mid)) }
                else { path.curve(to: NSPoint(x: x(b), y: mid), controlPoint1: NSPoint(x: x(a), y: mid * 0.75), controlPoint2: NSPoint(x: x(b), y: mid * 0.35)) }
            default:
                path.move(to: NSPoint(x: x(a), y: mid))
                if a == b { path.line(to: NSPoint(x: x(b), y: h)) }
                else { path.curve(to: NSPoint(x: x(b), y: h), controlPoint1: NSPoint(x: x(a), y: mid + mid * 0.65), controlPoint2: NSPoint(x: x(b), y: mid + mid * 0.25)) }
            }
            lanePalette[c % n].setStroke()
            path.stroke()
        }

        let cx = x(Int(g.node))
        let color = lanePalette[Int(g.color) % n]
        let r: CGFloat = isHead ? 5.5 : 4.5
        let dot = NSBezierPath(ovalIn: NSRect(x: cx - r, y: mid - r, width: r * 2, height: r * 2))
        if isMerge {
            NSColor.textBackgroundColor.setFill(); dot.fill()
            dot.lineWidth = 2.2; color.setStroke(); dot.stroke()
        } else {
            color.setFill(); dot.fill()
        }
        if isHead {
            let ring = NSBezierPath(ovalIn: NSRect(x: cx - r - 2.5, y: mid - r - 2.5, width: (r + 2.5) * 2, height: (r + 2.5) * 2))
            ring.lineWidth = 1.5
            (backgroundStyle == .emphasized ? NSColor.white : NSColor.labelColor).setStroke()
            ring.stroke()
        }
    }
}

/// メッセージ列：参照バッジ + 件名1行
final class MessageCellView: NSTableCellView {
    var subject = ""
    var refs: [Ref] = []

    override var isFlipped: Bool { true }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { if oldValue != backgroundStyle { needsDisplay = true } } }

    static let badgeFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
    static let textFont = NSFont.systemFont(ofSize: 12.5)
    static let para: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return p
    }()

    func configure(_ c: Commit) {
        subject = c.subject
        refs = c.refs
        toolTip = nil
        needsDisplay = true
    }

    static func badgeColor(_ k: Ref.Kind) -> NSColor {
        switch k {
        case .head: return NSColor(srgbRed: 0.16, green: 0.62, blue: 0.30, alpha: 1)
        case .branch: return NSColor(srgbRed: 0.20, green: 0.48, blue: 0.90, alpha: 1)
        case .remote: return NSColor(srgbRed: 0.55, green: 0.38, blue: 0.82, alpha: 1)
        case .tag: return NSColor(srgbRed: 0.85, green: 0.55, blue: 0.10, alpha: 1)
        case .detached: return NSColor(srgbRed: 0.88, green: 0.28, blue: 0.28, alpha: 1)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let h = bounds.height
        let emphasized = backgroundStyle == .emphasized
        var x: CGFloat = 2
        for r in refs {
            let label = r.kind == .tag ? "🏷 " + r.name : (r.kind == .head ? "● " + r.name : r.name)
            let attr = NSAttributedString(string: label, attributes: [.font: MessageCellView.badgeFont, .foregroundColor: NSColor.white])
            let sz = attr.size()
            let bh: CGFloat = 16
            let rect = NSRect(x: x, y: floor((h - bh) / 2), width: ceil(sz.width) + 10, height: bh)
            if rect.maxX > bounds.width - 30 { break }
            let p = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
            MessageCellView.badgeColor(r.kind).setFill()
            p.fill()
            if emphasized {
                NSColor.white.withAlphaComponent(0.8).setStroke(); p.lineWidth = 1; p.stroke()
            }
            attr.draw(at: NSPoint(x: rect.minX + 5, y: rect.minY + (bh - sz.height) / 2))
            x = rect.maxX + 5
        }
        let color: NSColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        let attr = NSAttributedString(string: subject, attributes: [.font: MessageCellView.textFont, .foregroundColor: color, .paragraphStyle: MessageCellView.para])
        let th = ceil(attr.size().height)
        attr.draw(with: NSRect(x: x + 1, y: floor((h - th) / 2), width: max(0, bounds.width - x - 2), height: th),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// テキストのみのセル
final class TextCellView: NSTableCellView {
    init(id: NSUserInterfaceItemIdentifier, font: NSFont, align: NSTextAlignment = .left) {
        super.init(frame: .zero)
        identifier = id
        let tf = NSTextField(labelWithString: "")
        tf.font = font
        tf.alignment = align
        tf.lineBreakMode = .byTruncatingTail
        tf.cell?.truncatesLastVisibleLine = true
        tf.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tf)
        textField = tf
        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            tf.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            tf.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// アイコン + テキストのセル（変更ファイル用）
final class FileCellView: NSTableCellView {
    init(id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        let iv = NSImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iv)
        imageView = iv
        let tf = NSTextField(labelWithString: "")
        tf.font = NSFont.systemFont(ofSize: 12.5)
        tf.lineBreakMode = .byTruncatingMiddle
        tf.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tf)
        textField = tf
        NSLayoutConstraint.activate([
            iv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            iv.centerYAnchor.constraint(equalTo: centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: 16),
            iv.heightAnchor.constraint(equalToConstant: 16),
            tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 5),
            tf.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            tf.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// コールバック付きテーブル（Enter / ⌘C 対応）
final class KeyTableView: NSTableView {
    var onEnter: (() -> Void)?
    var onCopy: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76), let f = onEnter { f(); return }
        super.keyDown(with: event)
    }
    @objc func copy(_ sender: Any?) { onCopy?() }
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return onCopy != nil && selectedRow >= 0 }
        return super.validateUserInterfaceItem(item)
    }
}
