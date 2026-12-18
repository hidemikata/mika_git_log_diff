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
    static let findHit = dyn((1.0, 0.93, 0.45), (0.85, 0.78, 0.30))
    static let findCurrent = dyn((1.0, 0.62, 0.15), (1.0, 0.62, 0.15))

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
    enum Side: Int { case left = 0, right = 1 }
    struct TextPos: Comparable {
        var row: Int
        var col: Int   // UTF-16 インデックス
        static func < (a: TextPos, b: TextPos) -> Bool { a.row != b.row ? a.row < b.row : a.col < b.col }
    }
    struct Hit { var row: Int; var range: NSRange }

    var result = DiffResult() {
        didSet {
            intraCache = [:]; hOffset = 0
            selAnchor = nil; selHead = nil
            hits = [[], []]; hitsByRow = [[:], [:]]; hitCurrent = [-1, -1]
            relayout()
        }
    }
    var loadingText: String? = "読み込み中…"
    var onNext: (() -> Void)?
    var onPrev: (() -> Void)?

    /// 最後にクリックされた側（検索対象の既定）
    private(set) var activeSide: Side = .right
    private var clicked = false
    private var selSide: Side = .right
    private var selAnchor: TextPos?
    private var selHead: TextPos?
    private(set) var hits: [[Hit]] = [[], []]
    private var hitsByRow: [[Int: [Int]]] = [[:], [:]]
    private(set) var hitCurrent: [Int] = [-1, -1]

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

        let ns = text as NSString
        let len = ns.length
        // 表示範囲だけを切り出して描画する(超長行対策)
        let columns = max(1, Int(ceil(clip.width / charW)))
        var slice = NSRange(location: 0, length: len)
        if len > columns * 4 + 128 {
            let start = min(len, max(0, Int(hOffset / charW) - columns * 2 - 64))
            let end = min(len, max(start, Int(hOffset / charW) + columns * 2 + 64))
            let safeStart = start < len ? ns.rangeOfComposedCharacterSequence(at: start).location : len
            let safeEnd = end < len ? NSMaxRange(ns.rangeOfComposedCharacterSequence(at: end)) : len
            slice = NSRange(location: safeStart, length: safeEnd - safeStart)
            if slice.location > 0 && !text.utf16.prefix(slice.location).allSatisfy({ $0 < 0x80 }) {
                slice = NSRange(location: 0, length: len)
            }
        }
        let attr = NSMutableAttributedString(string: ns.substring(with: slice), attributes: [.font: font, .foregroundColor: DiffColors.text])
        func localRange(_ range: NSRange) -> NSRange? {
            let intersection = NSIntersectionRange(range, slice)
            guard intersection.length > 0 else { return nil }
            return NSRange(location: intersection.location - slice.location, length: intersection.length)
        }
        if row.kind == .change, row.left != nil, row.right != nil {
            let ranges = intra(i, row)
            let color = left ? DiffColors.delIntra : DiffColors.addIntra
            for r in (left ? ranges.0 : ranges.1) where r.location + r.length <= len {
                if let local = localRange(r) { attr.addAttribute(.backgroundColor, value: color, range: local) }
            }
        }
        let side: Side = left ? .left : .right
        if let idxs = hitsByRow[side.rawValue][i] {
            let cur = hitCurrent[side.rawValue]
            for h in idxs {
                let r = hits[side.rawValue][h].range
                guard r.location + r.length <= len else { continue }
                if let local = localRange(r) {
                    attr.addAttributes([.backgroundColor: h == cur ? DiffColors.findCurrent : DiffColors.findHit,
                                        .foregroundColor: NSColor.black], range: local)
                }
            }
        }
        if selSide == side, let (a, b) = orderedSelection(), a.row <= i, i <= b.row {
            let s = i == a.row ? min(a.col, len) : 0
            let e = i == b.row ? min(b.col, len) : len
            if e > s, let local = localRange(NSRange(location: s, length: e - s)) {
                let focused = window?.isKeyWindow == true && window?.firstResponder === self
                attr.addAttributes([.backgroundColor: focused ? NSColor.selectedTextBackgroundColor : NSColor.unemphasizedSelectedTextBackgroundColor,
                                    .foregroundColor: NSColor.selectedTextColor], range: local)
            }
        }
        NSGraphicsContext.saveGraphicsState()
        clip.clip()
        attr.draw(at: NSPoint(x: tx - hOffset + CGFloat(slice.location) * charW, y: y + ascentPad))
        NSGraphicsContext.restoreGraphicsState()
    }

    private func intra(_ i: Int, _ row: DiffRow) -> ([NSRange], [NSRange]) {
        if ((row.left ?? "") as NSString).length > 20000 { return ([], []) }
        if ((row.right ?? "") as NSString).length > 20000 { return ([], []) }
        if let c = intraCache[i] { return c }
        let r = IntraDiff.compute(row.left ?? "", row.right ?? "")
        intraCache[i] = r
        return r
    }

    // MARK: テキスト選択

    private var half: CGFloat { floor(bounds.width / 2) }
    private func textX(_ side: Side) -> CGFloat { (side == .left ? 0 : half + 1) + gutterW + signW + 4 }
    private var textW: CGFloat { half - gutterW - signW - 8 }

    func text(_ row: Int, _ side: Side) -> String? {
        guard row >= 0, row < result.rows.count else { return nil }
        let r = result.rows[row]
        if r.kind == .hunk { return nil }
        return side == .left ? r.left : r.right
    }

    private func ctLine(_ text: String) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
    }

    private func caretIndex(_ text: String, x: CGFloat) -> Int {
        let n = (text as NSString).length
        if x <= 0 || n == 0 { return 0 }
        let idx = CTLineGetStringIndexForPosition(ctLine(text), CGPoint(x: x, y: 0))
        return idx == kCFNotFound ? n : min(max(0, idx), n)
    }

    private func hit(_ p: NSPoint, _ side: Side) -> TextPos {
        let count = result.rows.count
        guard count > 0 else { return TextPos(row: 0, col: 0) }
        if p.y < 0 { return TextPos(row: 0, col: 0) }
        let row = Int(p.y / lineH)
        if row >= count { return TextPos(row: count - 1, col: ((text(count - 1, side) ?? "") as NSString).length) }
        return TextPos(row: row, col: caretIndex(text(row, side) ?? "", x: p.x - textX(side) + hOffset))
    }

    private func orderedSelection() -> (TextPos, TextPos)? {
        guard let a = selAnchor, let b = selHead, a != b else { return nil }
        return a < b ? (a, b) : (b, a)
    }

    private func wordRange(_ text: String, at col: Int) -> NSRange {
        let ns = text as NSString
        let n = ns.length
        guard n > 0 else { return NSRange(location: 0, length: 0) }
        let c = min(col, n - 1)
        func cls(_ i: Int) -> Int {
            let u = ns.character(at: i)
            if u == 32 || u == 9 { return 1 }
            if u == 95 { return 0 }
            guard let s = Unicode.Scalar(u) else { return 0 }
            return CharacterSet.alphanumerics.contains(s) ? 0 : 2
        }
        let k = cls(c)
        if k == 2 { return NSRange(location: c, length: 1) }
        var s = c, e = c + 1
        while s > 0 && cls(s - 1) == k { s -= 1 }
        while e < n && cls(e) == k { e += 1 }
        return NSRange(location: s, length: e - s)
    }

    /// 1 行内の選択文字列（検索語の初期値用）
    func singleLineSelection(_ side: Side) -> String? {
        guard selSide == side, let (a, b) = orderedSelection(), a.row == b.row, let t = text(a.row, side) else { return nil }
        let ns = t as NSString
        let s = min(a.col, ns.length), e = min(b.col, ns.length)
        return e > s ? ns.substring(with: NSRange(location: s, length: e - s)) : nil
    }

    /// 検索対象の側：最後にクリックした側。未クリックならマウス位置の側
    func sideForFind() -> Side {
        if clicked { return activeSide }
        if let w = window {
            let p = convert(w.mouseLocationOutsideOfEventStream, from: nil)
            if bounds.contains(p) { return p.x < half ? .left : .right }
        }
        return activeSide
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .iBeam)
    }

    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard !result.rows.isEmpty else { return }
        let p = convert(e.locationInWindow, from: nil)
        let side: Side = p.x < half ? .left : .right
        activeSide = side
        clicked = true
        let pos = hit(p, side)
        switch e.clickCount {
        case 1:
            if e.modifierFlags.contains(.shift), selSide == side, selAnchor != nil {
                selHead = pos
            } else {
                selSide = side; selAnchor = pos; selHead = pos
            }
        case 2:
            let w = wordRange(text(pos.row, side) ?? "", at: pos.col)
            selSide = side
            selAnchor = TextPos(row: pos.row, col: w.location)
            selHead = TextPos(row: pos.row, col: w.location + w.length)
        default:
            selSide = side
            selAnchor = TextPos(row: pos.row, col: 0)
            selHead = TextPos(row: pos.row, col: ((text(pos.row, side) ?? "") as NSString).length)
        }
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) {
        guard selAnchor != nil, !result.rows.isEmpty else { return }
        autoscroll(with: e)
        let p = convert(e.locationInWindow, from: nil)
        let x0 = textX(selSide)
        if p.x > x0 + textW { setHOffset(hOffset + charW * 2) }
        else if p.x < x0 && hOffset > 0 { setHOffset(hOffset - charW * 2) }
        selHead = hit(p, selSide)
        needsDisplay = true
    }

    @objc func copy(_ sender: Any?) {
        guard let (a, b) = orderedSelection() else { NSSound.beep(); return }
        var lines: [String] = []
        for r in a.row...b.row {
            guard let t = text(r, selSide) else { continue }   // 空き行・ハンク見出しは含めない
            let ns = t as NSString
            let s = r == a.row ? min(a.col, ns.length) : 0
            let e = r == b.row ? min(b.col, ns.length) : ns.length
            lines.append(ns.substring(with: NSRange(location: s, length: max(0, e - s))))
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(lines.joined(separator: "\n"), forType: .string)
    }

    override func selectAll(_ sender: Any?) {
        guard !result.rows.isEmpty else { return }
        selSide = activeSide
        let last = result.rows.count - 1
        selAnchor = TextPos(row: 0, col: 0)
        selHead = TextPos(row: last, col: ((text(last, selSide) ?? "") as NSString).length)
        needsDisplay = true
    }

    // MARK: 検索

    /// 検索を実行し、表示位置以降の最初の一致を現在位置にする。一致数を返す
    @discardableResult
    func find(_ q: String, side: Side) -> Int {
        let s = side.rawValue
        var list: [Hit] = []
        var byRow: [Int: [Int]] = [:]
        if !q.isEmpty {
            for (i, row) in result.rows.enumerated() where row.kind != .hunk {
                guard let t = side == .left ? row.left : row.right, !t.isEmpty else { continue }
                let ns = t as NSString
                var from = 0
                while from < ns.length {
                    let f = ns.range(of: q, options: [.caseInsensitive], range: NSRange(location: from, length: ns.length - from))
                    if f.location == NSNotFound { break }
                    byRow[i, default: []].append(list.count)
                    list.append(Hit(row: i, range: f))
                    from = f.location + max(1, f.length)
                }
            }
        }
        hits[s] = list
        hitsByRow[s] = byRow
        let top = Int(visibleRect.minY / lineH)
        hitCurrent[s] = list.isEmpty ? -1 : (list.firstIndex { $0.row >= top } ?? 0)
        needsDisplay = true
        return list.count
    }

    func clearFind(_ side: Side) {
        hits[side.rawValue] = []; hitsByRow[side.rawValue] = [:]; hitCurrent[side.rawValue] = -1
        needsDisplay = true
    }

    func findStep(_ side: Side, _ dir: Int) {
        let s = side.rawValue
        let n = hits[s].count
        guard n > 0 else { NSSound.beep(); return }
        hitCurrent[s] = ((hitCurrent[s] + dir) % n + n) % n
        revealCurrent(side)
        needsDisplay = true
    }

    func revealCurrent(_ side: Side) {
        let s = side.rawValue
        guard hitCurrent[s] >= 0, let sv = enclosingScrollView else { return }
        let h = hits[s][hitCurrent[s]]
        let vis = sv.contentView.bounds
        let y = CGFloat(h.row) * lineH
        if y < vis.minY || y + lineH > vis.maxY { scroll(toY: y - vis.height / 3) }
        if let t = text(h.row, side) {
            let line = ctLine(t)
            let x1 = CTLineGetOffsetForStringIndex(line, h.range.location, nil)
            let x2 = CTLineGetOffsetForStringIndex(line, h.range.location + h.range.length, nil)
            if x1 < hOffset || x2 > hOffset + textW { setHOffset(x1 - textW / 3) }
        }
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

// MARK: - 検索バー（左右それぞれ）

final class FindBar: NSView, NSSearchFieldDelegate {
    let side: DiffView.Side
    let field = NSSearchField()
    private let countLabel = NSTextField(labelWithString: "")
    var onChange: (() -> Void)?
    var onStep: ((Int) -> Void)?
    var onClose: (() -> Void)?

    init(side: DiffView.Side) {
        self.side = side
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        let label = NSTextField(labelWithString: side == .left ? "− 左を検索" : "+ 右を検索")
        label.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        label.textColor = side == .left ? DiffColors.delSign : DiffColors.addSign
        field.placeholderString = "検索"
        field.delegate = self
        field.controlSize = .small
        field.font = NSFont.systemFont(ofSize: 12)
        field.sendsSearchStringImmediately = true
        field.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        let prev = NSButton(image: NSImage(systemSymbolName: "chevron.up", accessibilityDescription: "前へ")!, target: self, action: #selector(prevHit))
        let next = NSButton(image: NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "次へ")!, target: self, action: #selector(nextHit))
        let close = NSButton(title: "完了", target: self, action: #selector(closeBar))
        prev.toolTip = "前を検索（⇧Enter / ⇧⌘G）"
        next.toolTip = "次を検索（Enter / ⌘G）"
        for b in [prev, next, close] { b.controlSize = .small; b.bezelStyle = .rounded }

        let stack = NSStackView(views: [label, field, countLabel, prev, next, NSView(), close])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
            field.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
        ])
        let w = field.widthAnchor.constraint(equalToConstant: 320)
        w.priority = .defaultLow
        w.isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirty: NSRect) {
        DiffColors.gutter.setFill(); bounds.fill()
        DiffColors.divider.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    var isEditing: Bool {
        guard let tv = window?.firstResponder as? NSTextView else { return false }
        return tv.delegate as? NSSearchField === field
    }

    func setCount(current: Int, total: Int) {
        if field.stringValue.isEmpty { countLabel.stringValue = ""; countLabel.textColor = .secondaryLabelColor }
        else if total == 0 { countLabel.stringValue = "見つかりません"; countLabel.textColor = .systemRed }
        else { countLabel.stringValue = "\(current + 1) / \(total)"; countLabel.textColor = .secondaryLabelColor }
    }

    func controlTextDidChange(_ obj: Notification) { onChange?() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            onStep?(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1); return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?(); return true
        default:
            return false
        }
    }

    @objc private func prevHit() { onStep?(-1) }
    @objc private func nextHit() { onStep?(1) }
    @objc private func closeBar() { onClose?() }
}

// MARK: - ウィンドウ

final class DiffWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let ctl = windowController as? DiffWindowController {
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            if event.keyCode == 53 {
                if !ctl.handleEscape() { close() }
                return
            }
            if event.keyCode == 3 && (mods == .control || mods == .command) {   // Ctrl+F / ⌘F
                ctl.showFind()
                return
            }
            if event.keyCode == 5 && mods == .command {   // ⌘G / ⇧⌘G
                ctl.findStepActive(event.modifierFlags.contains(.shift) ? -1 : 1)
                return
            }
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
    private let findRow = NSView()
    private let leftBar = FindBar(side: .left)
    private let rightBar = FindBar(side: .right)
    private var findRowH: NSLayoutConstraint!
    private var full: Bool
    private var gen = 0
    private var findTimers: [Timer?] = [nil, nil]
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
        let hint = NSTextField(labelWithString: "⌃F 検索 ・ ESC で閉じる")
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

        // 検索バー（左右それぞれ）
        findRow.translatesAutoresizingMaskIntoConstraints = false
        findRow.addSubview(leftBar)
        findRow.addSubview(rightBar)
        findRowH = findRow.heightAnchor.constraint(equalToConstant: 0)
        for b in [leftBar, rightBar] {
            b.onChange = { [weak self, weak b] in
                guard let self, let b else { return }
                let side = b.side
                self.findTimers[side.rawValue]?.invalidate()
                self.findTimers[side.rawValue] = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in
                    self?.findTimers[side.rawValue] = nil
                    self?.runFind(side, reveal: true)
                }
            }
            b.onStep = { [weak self] d in self?.findStep(b.side, d) }
            b.onClose = { [weak self] in self?.closeFind(b.side) }
        }
        NSLayoutConstraint.activate([
            leftBar.topAnchor.constraint(equalTo: findRow.topAnchor),
            leftBar.bottomAnchor.constraint(equalTo: findRow.bottomAnchor),
            leftBar.leadingAnchor.constraint(equalTo: findRow.leadingAnchor),
            leftBar.trailingAnchor.constraint(equalTo: findRow.centerXAnchor),
            rightBar.topAnchor.constraint(equalTo: findRow.topAnchor),
            rightBar.bottomAnchor.constraint(equalTo: findRow.bottomAnchor),
            rightBar.leadingAnchor.constraint(equalTo: findRow.centerXAnchor, constant: 1),
            rightBar.trailingAnchor.constraint(equalTo: findRow.trailingAnchor),
        ])

        let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
        [header, sep, pane, findRow, scroll, ruler].forEach { content.addSubview($0) }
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
            findRow.topAnchor.constraint(equalTo: pane.bottomAnchor),
            findRow.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            findRow.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            findRowH,
            scroll.topAnchor.constraint(equalTo: findRow.bottomAnchor),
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
        for timer in findTimers { timer?.invalidate() }
        findTimers = [nil, nil]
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
                for b in [self.leftBar, self.rightBar] where !b.isHidden { self.runFind(b.side, reveal: false) }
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

    // MARK: 検索

    private func bar(_ side: DiffView.Side) -> FindBar { side == .left ? leftBar : rightBar }

    func showFind() {
        let side = leftBar.isEditing ? .left : (rightBar.isEditing ? .right : diffView.sideForFind())
        findTimers[side.rawValue]?.invalidate()
        findTimers[side.rawValue] = nil
        let b = bar(side)
        if let s = diffView.singleLineSelection(side), !b.isEditing { b.field.stringValue = s }
        if b.isHidden {
            b.isHidden = false
            findRowH.constant = 34
        }
        window?.makeFirstResponder(b.field)
        runFind(side, reveal: true)
    }

    private func runFind(_ side: DiffView.Side, reveal: Bool) {
        findTimers[side.rawValue]?.invalidate()
        findTimers[side.rawValue] = nil
        let b = bar(side)
        let n = diffView.find(b.field.stringValue, side: side)
        if reveal { diffView.revealCurrent(side) }
        b.setCount(current: diffView.hitCurrent[side.rawValue], total: n)
    }

    private func findStep(_ side: DiffView.Side, _ dir: Int) {
        if findTimers[side.rawValue] != nil {
            findTimers[side.rawValue]?.invalidate()
            findTimers[side.rawValue] = nil
            runFind(side, reveal: true)
        }
        diffView.findStep(side, dir)
        bar(side).setCount(current: diffView.hitCurrent[side.rawValue], total: diffView.hits[side.rawValue].count)
    }

    func findStepActive(_ dir: Int) {
        let side = leftBar.isEditing ? .left : (rightBar.isEditing ? .right : diffView.sideForFind())
        if bar(side).isHidden { showFind() } else { findStep(side, dir) }
    }

    private func closeFind(_ side: DiffView.Side) {
        findTimers[side.rawValue]?.invalidate()
        findTimers[side.rawValue] = nil
        bar(side).isHidden = true
        diffView.clearFind(side)
        if leftBar.isHidden && rightBar.isHidden { findRowH.constant = 0 }
        window?.makeFirstResponder(diffView)
    }

    /// ESC: 検索欄の編集中ならその検索バーを閉じる
    func handleEscape() -> Bool {
        for b in [leftBar, rightBar] where b.isEditing {
            closeFind(b.side)
            return true
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        for timer in findTimers { timer?.invalidate() }
        findTimers = [nil, nil]
        NotificationCenter.default.removeObserver(self)
        gen += 1
        DispatchQueue.main.async {
            DiffWindowController.openWindows.removeAll { $0 === self }
        }
    }
}
