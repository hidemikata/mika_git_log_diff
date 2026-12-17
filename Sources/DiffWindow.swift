import AppKit

// MARK: - 配色

enum DiffColors {
    static func dyn(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(name: nil) { ap in
            let d = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = d ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }
    static let bg = dyn((1, 1, 1), (0.115, 0.118, 0.13))
    static let gutter = dyn((0.965, 0.968, 0.975), (0.15, 0.155, 0.17))
    static let delBg = dyn((1.0, 0.925, 0.92), (0.28, 0.13, 0.145))
    static let delGutter = dyn((1.0, 0.85, 0.84), (0.36, 0.15, 0.17))
    static let delIntra = dyn((1.0, 0.70, 0.70), (0.58, 0.20, 0.23))
    static let addBg = dyn((0.90, 0.985, 0.915), (0.11, 0.25, 0.155))
    static let addGutter = dyn((0.78, 0.96, 0.82), (0.13, 0.33, 0.19))
    static let addIntra = dyn((0.60, 0.92, 0.68), (0.17, 0.48, 0.26))
    static let hunkBg = dyn((0.88, 0.94, 1.0), (0.13, 0.19, 0.28))
    static let hunkText = dyn((0.30, 0.42, 0.62), (0.60, 0.72, 0.90))
    static let delSign = dyn((0.80, 0.18, 0.18), (1.0, 0.50, 0.50))
    static let addSign = dyn((0.10, 0.55, 0.22), (0.45, 0.90, 0.55))
    static let lineNo = dyn((0.58, 0.60, 0.64), (0.45, 0.47, 0.52))
    static let text = dyn((0.10, 0.11, 0.13), (0.88, 0.89, 0.91))
    static let divider = dyn((0.82, 0.83, 0.86), (0.28, 0.29, 0.32))

    static func filler(dark: Bool) -> NSColor {
        let size = NSSize(width: 8, height: 8)
        let img = NSImage(size: size, flipped: false) { r in
            (dark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.955, alpha: 1)).setFill()
            r.fill()
            let p = NSBezierPath()
            p.move(to: NSPoint(x: 0, y: 0)); p.line(to: NSPoint(x: 8, y: 8))
            p.move(to: NSPoint(x: -4, y: 4)); p.line(to: NSPoint(x: 4, y: 12))
            p.move(to: NSPoint(x: 4, y: -4)); p.line(to: NSPoint(x: 12, y: 4))
            p.lineWidth = 1
            (dark ? NSColor(white: 0.19, alpha: 1) : NSColor(white: 0.89, alpha: 1)).setStroke()
            p.stroke()
            return true
        }
        return NSColor(patternImage: img)
    }
    static let fillerLight = filler(dark: false)
    static let fillerDark = filler(dark: true)
}

// MARK: - 差分ビュー（表示行のみ描画する高速ビュー）

final class DiffView: NSView {
    var result = DiffResult() { didSet { intraCache = [:]; hOffset = 0; relayout() } }
    var loadingText: String? = "読み込み中…"
    var onNext: (() -> Void)?
    var onPrev: (() -> Void)?

    let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    let numFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private(set) var lineH: CGFloat = 18
    private var charW: CGFloat = 7.5
    private var ascentPad: CGFloat = 2
    private var intraCache: [Int: ([NSRange], [NSRange])] = [:]
    private(set) var hOffset: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        lineH = ceil(font.ascender - font.descender + font.leading) + 4
        charW = ("M" as NSString).size(withAttributes: [.font: font]).width
        ascentPad = 2
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var gutterW: CGFloat {
        let digits = max(3, String(result.maxLineNo).count)
        return CGFloat(digits) * 7 + 16
    }
    private var signW: CGFloat { 16 }

    func relayout() {
        guard let clip = superview else { return }
        let h = max(CGFloat(result.rows.count) * lineH, clip.bounds.height)
        setFrameSize(NSSize(width: clip.bounds.width, height: h))
        needsDisplay = true
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        super.resize(withOldSuperviewSize: oldSize)
        relayout()
    }

    private var maxHOffset: CGFloat {
        let half = floor(bounds.width / 2)
        let textW = half - gutterW - signW - 8
        return max(0, CGFloat(result.maxCols) * charW - textW + 20)
    }

    func setHOffset(_ v: CGFloat) {
        let n = min(max(0, v), maxHOffset)
        if n != hOffset { hOffset = n; needsDisplay = true }
    }

    // MARK: 描画

    override func draw(_ dirty: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        DiffColors.bg.setFill()
        dirty.fill()

        if result.rows.isEmpty {
            let msg = loadingText ?? result.message ?? ""
            let attr = NSAttributedString(string: msg, attributes: [.font: NSFont.systemFont(ofSize: 16, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor])
            let sz = attr.size()
            let vr = visibleRect
            attr.draw(at: NSPoint(x: vr.midX - sz.width / 2, y: vr.midY - sz.height / 2 - 40))
            return
        }

        let half = floor(bounds.width / 2)
        let first = max(0, Int(floor(dirty.minY / lineH)))
        let last = min(result.rows.count - 1, Int(ceil(dirty.maxY / lineH)))
        let filler = dark ? DiffColors.fillerDark : DiffColors.fillerLight
        if first <= last {
            for i in first...last {
                let y = CGFloat(i) * lineH
                let row = result.rows[i]
                if row.kind == .hunk {
                    drawHunk(row, y: y)
                    continue
                }
                drawSide(i, row, left: true, x0: 0, w: half, y: y, filler: filler)
                drawSide(i, row, left: false, x0: half + 1, w: bounds.width - half - 1, y: y, filler: filler)
            }
        }
        DiffColors.divider.setFill()
        NSRect(x: half, y: dirty.minY, width: 1, height: dirty.height).fill()
    }

    private func drawHunk(_ row: DiffRow, y: CGFloat) {
        let r = NSRect(x: 0, y: y, width: bounds.width, height: lineH)
        DiffColors.hunkBg.setFill(); r.fill()
        DiffColors.divider.setFill()
        NSRect(x: 0, y: y, width: bounds.width, height: 1).fill()
        let attr = NSAttributedString(string: "⋯   " + (row.left ?? ""), attributes: [.font: numFont, .foregroundColor: DiffColors.hunkText])
        attr.draw(at: NSPoint(x: 12, y: y + (lineH - attr.size().height) / 2))
    }

    private func drawSide(_ i: Int, _ row: DiffRow, left: Bool, x0: CGFloat, w: CGFloat, y: CGFloat, filler: NSColor) {
        let text = left ? row.left : row.right
        let no = left ? row.lno : row.rno
        let rect = NSRect(x: x0, y: y, width: w, height: lineH)
        let gw = gutterW
        let gutterRect = NSRect(x: x0, y: y, width: gw, height: lineH)

        enum K { case ctx, del, add, empty }
        let k: K = row.kind == .context ? .ctx : (text == nil ? .empty : (left ? .del : .add))

        switch k {
        case .ctx:
            DiffColors.gutter.setFill(); gutterRect.fill()
        case .del:
            DiffColors.delBg.setFill(); rect.fill()
            DiffColors.delGutter.setFill(); gutterRect.fill()
        case .add:
            DiffColors.addBg.setFill(); rect.fill()
            DiffColors.addGutter.setFill(); gutterRect.fill()
        case .empty:
            filler.setFill()
            NSGraphicsContext.current?.patternPhase = NSPoint(x: 0, y: 0)
            rect.fill()
            return
        }

        if no > 0 {
            let s = NSAttributedString(string: String(no), attributes: [.font: numFont, .foregroundColor: DiffColors.lineNo])
            let sz = s.size()
            s.draw(at: NSPoint(x: x0 + gw - 8 - sz.width, y: y + (lineH - sz.height) / 2))
        }
        if k == .del || k == .add {
            let sign = NSAttributedString(string: k == .del ? "−" : "+",
                                          attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .bold),
                                                       .foregroundColor: k == .del ? DiffColors.delSign : DiffColors.addSign])
            sign.draw(at: NSPoint(x: x0 + gw + 4, y: y + ascentPad))
        }
        guard let text, !text.isEmpty else { return }
        let tx = x0 + gw + signW + 4
        let clip = NSRect(x: tx, y: y, width: max(0, x0 + w - tx - 4), height: lineH)
        guard clip.width > 0 else { return }

        let attr = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: DiffColors.text])
        if row.kind == .change, row.left != nil, row.right != nil {
            let ranges = intra(i, row)
            let color = left ? DiffColors.delIntra : DiffColors.addIntra
            let len = attr.length
            for r in (left ? ranges.0 : ranges.1) where r.location + r.length <= len {
                attr.addAttribute(.backgroundColor, value: color, range: r)
            }
        }
        NSGraphicsContext.saveGraphicsState()
        clip.clip()
        attr.draw(at: NSPoint(x: tx - hOffset, y: y + ascentPad))
        NSGraphicsContext.restoreGraphicsState()
    }

    private func intra(_ i: Int, _ row: DiffRow) -> ([NSRange], [NSRange]) {
        if let c = intraCache[i] { return c }
        let r = IntraDiff.compute(row.left ?? "", row.right ?? "")
        intraCache[i] = r
        return r
    }

    // MARK: スクロール・キー操作

    override func scrollWheel(with e: NSEvent) {
        if abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) {
            let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 10
            setHOffset(hOffset - e.scrollingDeltaX * k)
        } else {
            super.scrollWheel(with: e)
        }
    }

    func scroll(toY y: CGFloat) {
        guard let sv = enclosingScrollView else { return }
        let clipH = sv.contentView.bounds.height
        let maxY = max(0, bounds.height - clipH)
        sv.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, y), maxY)))
        sv.reflectScrolledClipView(sv.contentView)
    }

    func scrollBy(_ dy: CGFloat) {
        guard let sv = enclosingScrollView else { return }
        scroll(toY: sv.contentView.bounds.minY + dy)
    }

    override func keyDown(with e: NSEvent) {
        guard let sv = enclosingScrollView else { super.keyDown(with: e); return }
        let page = sv.contentView.bounds.height - lineH * 2
        let cmd = e.modifierFlags.contains(.command)
        let opt = e.modifierFlags.contains(.option)
        let shift = e.modifierFlags.contains(.shift)
        switch e.keyCode {
        case 53: window?.close()
        case 125: if opt { onNext?() } else if cmd { scroll(toY: .greatestFiniteMagnitude) } else { scrollBy(lineH * 3) }
        case 126: if opt { onPrev?() } else if cmd { scroll(toY: 0) } else { scrollBy(-lineH * 3) }
        case 123: setHOffset(hOffset - charW * 8)
        case 124: setHOffset(hOffset + charW * 8)
        case 121: scrollBy(page)
        case 116: scrollBy(-page)
        case 115: scroll(toY: 0)
        case 119: scroll(toY: .greatestFiniteMagnitude)
        case 49: scrollBy(shift ? -page : page)
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "n", "j": onNext?()
            case "p", "k": onPrev?()
            default: super.keyDown(with: e)
            }
        }
    }
}

// MARK: - 変更箇所のオーバービュー（右端）

final class OverviewRuler: NSView {
    weak var diff: DiffView?
    override var isFlipped: Bool { true }

    override func draw(_ dirty: NSRect) {
        DiffColors.gutter.setFill()
        bounds.fill()
        DiffColors.divider.setFill()
        NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
        guard let d = diff, !d.result.rows.isEmpty else { return }
        let total = CGFloat(d.result.rows.count)
        let H = bounds.height
        for b in d.result.blocks {
            let y = CGFloat(b.start) / total * H
            let h = max(3, CGFloat(b.end - b.start + 1) / total * H)
            let c: NSColor = b.hasDel && b.hasAdd ? .systemOrange : (b.hasDel ? .systemRed : .systemGreen)
            c.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: NSRect(x: 3, y: y, width: bounds.width - 5, height: h), xRadius: 1.5, yRadius: 1.5).fill()
        }
        if let sv = d.enclosingScrollView, d.bounds.height > 0 {
            let vis = sv.contentView.bounds
            let y = vis.minY / d.bounds.height * H
            let h = max(8, vis.height / d.bounds.height * H)
            let r = NSRect(x: 1, y: y, width: bounds.width - 1, height: min(h, H - y))
            NSColor.labelColor.withAlphaComponent(0.10).setFill()
            r.fill()
            NSColor.labelColor.withAlphaComponent(0.35).setStroke()
            let p = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = 1; p.stroke()
        }
    }

    override func mouseDown(with e: NSEvent) { jump(e) }
    override func mouseDragged(with e: NSEvent) { jump(e) }

    private func jump(_ e: NSEvent) {
        guard let d = diff, let sv = d.enclosingScrollView, bounds.height > 0 else { return }
        let p = convert(e.locationInWindow, from: nil)
        let ratio = min(max(0, p.y / bounds.height), 1)
        d.scroll(toY: ratio * d.bounds.height - sv.contentView.bounds.height / 2)
    }
}

// MARK: - 左右ペインの見出し

final class PaneHeader: NSView {
    var leftTitle = ""
    var rightTitle = ""
    override var isFlipped: Bool { true }

    override func draw(_ dirty: NSRect) {
        let half = floor(bounds.width / 2)
        let l = NSRect(x: 0, y: 0, width: half, height: bounds.height)
        let r = NSRect(x: half + 1, y: 0, width: bounds.width - half - 1, height: bounds.height)
        DiffColors.delGutter.setFill(); l.fill()
        DiffColors.addGutter.setFill(); r.fill()
        DiffColors.divider.setFill()
        NSRect(x: half, y: 0, width: 1, height: bounds.height).fill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingMiddle
        for (t, rect, sign, color) in [(leftTitle, l, "−", DiffColors.delSign), (rightTitle, r, "+", DiffColors.addSign)] {
            let s = NSMutableAttributedString(string: sign + "  ", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .heavy), .foregroundColor: color])
            s.append(NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: para]))
            let h = ceil(s.size().height)
            s.draw(with: NSRect(x: rect.minX + 12, y: (bounds.height - h) / 2, width: rect.width - 24, height: h),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}

// MARK: - ウィンドウ

final class DiffWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && event.keyCode == 53 {
            close()
            return
        }
        super.sendEvent(event)
    }
}

final class DiffWindowController: NSWindowController, NSWindowDelegate {
    private static var openWindows: [DiffWindowController] = []

    let repo: String
    let commit: Commit
    let parent: String?
    let file: FileChange

    private let diffView = DiffView(frame: .zero)
    private let ruler = OverviewRuler()
    private let pane = PaneHeader()
    private let scroll = NSScrollView()
    private let statLabel = NSTextField(labelWithString: "")
    private let modeSeg = NSSegmentedControl(labels: ["ファイル全体", "変更箇所のみ"], trackingMode: .selectOne, target: nil, action: nil)
    private let posLabel = NSTextField(labelWithString: "")
    private var full: Bool
    private var gen = 0
    private var lastJump: (index: Int, y: CGFloat)?

    static func show(repo: String, commit: Commit, parent: String?, file: FileChange, screen: NSScreen?) {
        let c = DiffWindowController(repo: repo, commit: commit, parent: parent, file: file, screen: screen ?? NSScreen.main)
        openWindows.append(c)
        c.showWindow(nil)
        c.window?.makeKeyAndOrderFront(nil)
        c.window?.makeFirstResponder(c.diffView)
        c.load()
    }

    init(repo: String, commit: Commit, parent: String?, file: FileChange, screen: NSScreen?) {
        self.repo = repo
        self.commit = commit
        self.parent = parent
        self.file = file
        self.full = UserDefaults.standard.object(forKey: "DiffFullMode") as? Bool ?? true
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
        let win = DiffWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.title = (file.path as NSString).lastPathComponent + " — 差分"
        win.minSize = NSSize(width: 600, height: 400)
        super.init(window: win)
        win.delegate = self
        buildUI()
        win.setFrame(frame, display: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // ヘッダー
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: (file.path as NSString).lastPathComponent))
        icon.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: file.path)
        title.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        title.lineBreakMode = .byTruncatingMiddle
        title.isSelectable = true
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let status = NSTextField(labelWithString: statusText())
        status.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        status.textColor = .secondaryLabelColor

        modeSeg.target = self
        modeSeg.action = #selector(modeChanged)
        modeSeg.selectedSegment = full ? 0 : 1
        modeSeg.controlSize = .regular

        let prev = NSButton(title: "▲ 前の変更", target: self, action: #selector(prevChange))
        let next = NSButton(title: "▼ 次の変更", target: self, action: #selector(nextChange))
        prev.toolTip = "P / K / ⌥↑"
        next.toolTip = "N / J / ⌥↓"
        posLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        posLabel.textColor = .secondaryLabelColor
        let hint = NSTextField(labelWithString: "ESC で閉じる")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor

        let stack = NSStackView(views: [icon, title, status, statLabel, NSView(), posLabel, prev, next, modeSeg, hint])
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.setCustomSpacing(6, after: icon)
        stack.setCustomSpacing(16, after: modeSeg)
        stack.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 20), icon.heightAnchor.constraint(equalToConstant: 20),
            stack.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ])

        // 左右見出し
        let pShort = parent.map { String($0.prefix(7)) } ?? "（なし）"
        let oldPath = file.oldPath ?? file.path
        pane.leftTitle = file.status == "A" ? "\(pShort)（親）　— 新規ファイル" : "\(pShort)（親）　\(oldPath)"
        pane.rightTitle = file.status == "D" ? "\(commit.short)　— 削除されたファイル" : "\(commit.short)　\(file.path)"
        pane.translatesAutoresizingMaskIntoConstraints = false

        // 本体
        scroll.documentView = diffView
        diffView.autoresizingMask = [.width]
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = DiffColors.bg
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)

        ruler.diff = diffView
        ruler.translatesAutoresizingMaskIntoConstraints = false
        diffView.onNext = { [weak self] in self?.nextChange() }
        diffView.onPrev = { [weak self] in self?.prevChange() }

        let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
        [header, sep, pane, scroll, ruler].forEach { content.addSubview($0) }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 46),
            sep.topAnchor.constraint(equalTo: header.bottomAnchor),
            sep.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            pane.topAnchor.constraint(equalTo: sep.bottomAnchor),
            pane.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            pane.heightAnchor.constraint(equalToConstant: 28),
            scroll.topAnchor.constraint(equalTo: pane.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            ruler.topAnchor.constraint(equalTo: pane.topAnchor),
            ruler.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            ruler.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            ruler.leadingAnchor.constraint(equalTo: scroll.trailingAnchor),
            ruler.widthAnchor.constraint(equalToConstant: 16),
        ])
    }

    private func statusText() -> String {
        switch file.status {
        case "A": return "新規"
        case "D": return "削除"
        case "M": return "変更"
        case "R": return "名前変更"
        case "C": return "コピー"
        case "T": return "種類変更"
        default: return String(file.status)
        }
    }

    private func load() {
        gen += 1
        let g = gen
        let repo = repo, hash = commit.hash, parent = parent, file = file, full = full
        diffView.loadingText = "読み込み中…"
        diffView.result = DiffResult()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = Git.diff(repo: repo, hash: hash, parent: parent, file: file, context: full ? 99_999_999 : 3)
            let res = DiffParser.parse(data, full: full)
            DispatchQueue.main.async {
                guard g == self.gen else { return }
                self.diffView.loadingText = nil
                self.diffView.result = res
                self.lastJump = nil
                self.updateStats()
                self.ruler.needsDisplay = true
                if full, let b = res.blocks.first {
                    self.scrollToBlock(0, b)
                } else {
                    self.diffView.scroll(toY: 0)
                }
            }
        }
    }

    private func updateStats() {
        let r = diffView.result
        let s = NSMutableAttributedString(string: "+\(r.adds)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold), .foregroundColor: NSColor.systemGreen])
        s.append(NSAttributedString(string: "  −\(r.dels)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold), .foregroundColor: NSColor.systemRed]))
        statLabel.attributedStringValue = s
        posLabel.stringValue = r.blocks.isEmpty ? "" : "変更 \(r.blocks.count) 箇所"
    }

    @objc private func modeChanged() {
        full = modeSeg.selectedSegment == 0
        UserDefaults.standard.set(full, forKey: "DiffFullMode")
        load()
    }

    @objc private func scrolled() {
        ruler.needsDisplay = true
    }

    private func scrollToBlock(_ idx: Int, _ b: DiffBlock) {
        let clipH = scroll.contentView.bounds.height
        diffView.scroll(toY: CGFloat(b.start) * diffView.lineH - clipH / 3)
        lastJump = (idx, scroll.contentView.bounds.minY)
        posLabel.stringValue = "変更 \(idx + 1) / \(diffView.result.blocks.count)"
    }

    @objc func nextChange() { jump(1) }
    @objc func prevChange() { jump(-1) }

    private func jump(_ dir: Int) {
        let blocks = diffView.result.blocks
        guard !blocks.isEmpty else { NSSound.beep(); return }
        let y = scroll.contentView.bounds.minY
        var target: Int?
        if let lj = lastJump, abs(lj.y - y) < 1 {
            let t = lj.index + dir
            if t >= 0 && t < blocks.count { target = t }
        } else {
            let anchor = Int((y + scroll.contentView.bounds.height / 3) / diffView.lineH)
            if dir > 0 { target = blocks.firstIndex { $0.start > anchor } }
            else { target = blocks.lastIndex { $0.start < anchor } }
        }
        guard let t = target else { NSSound.beep(); return }
        scrollToBlock(t, blocks[t])
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        gen += 1
        DispatchQueue.main.async {
            DiffWindowController.openWindows.removeAll { $0 === self }
        }
    }
}
