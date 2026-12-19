import AppKit
import UniformTypeIdentifiers

final class MainWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate {
    let repo: String
    /// 指定時はこのファイル（トップからの相対パス）を変更したコミットだけを表示
    private(set) var filterPath: String?

    // データ
    private var commits: [Commit] = []
    private var index: [String: Int] = [:]
    private var headHash: String?
    private var loader: LogLoader?
    private var firstBatch = true
    private var pendingSelect: String?
    private var lastSignature = ""
    private var loading = false

    private var selectedCommit: Commit?
    private var parentIdx = 0
    private var files: [FileChange] = []
    private var filesOwner: (hash: String, parent: String?)?
    private var detailGen = 0
    private var infoGen = 0

    // UI
    private let commitTable = KeyTableView()
    private let fileTable = KeyTableView()
    private let infoView = NSTextView()
    private let branchLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let filterChip = NSView()
    private let filterLabel = NSTextField(labelWithString: "")
    private let filesTitle = NSTextField(labelWithString: "変更ファイル")
    private let parentLabel = NSTextField(labelWithString: "比較対象:")
    private let parentSeg = NSSegmentedControl()
    private var iconCache: [String: NSImage] = [:]

    init(repo: String) {
        self.repo = repo
        let win = DropWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = (repo as NSString).lastPathComponent
        win.subtitle = repo
        win.minSize = NSSize(width: 700, height: 450)
        win.isReleasedWhenClosed = false
        super.init(window: win)
        win.delegate = self
        win.onDropFile = { [weak self] path in self?.dropped(path) }
        win.registerForDraggedTypes([.fileURL])
        buildUI()
        win.center()
        win.setFrameAutosaveName("MainWindow")
        NotificationCenter.default.addObserver(self, selector: #selector(appActivated),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// ウィンドウを閉じずに破棄する場合（リポジトリ切替）の後始末
    func shutdown() {
        loader?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - UI 構築

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // ---- 上部バー：現在のブランチ ----
        let top = NSView()
        top.translatesAutoresizingMaskIntoConstraints = false

        let pill = NSView()
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 7
        pill.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        pill.translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView(image: NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        icon.translatesAutoresizingMaskIntoConstraints = false
        branchLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        branchLabel.textColor = .labelColor
        branchLabel.lineBreakMode = .byTruncatingTail
        branchLabel.isSelectable = true
        branchLabel.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(icon); pill.addSubview(branchLabel)

        let caption = NSTextField(labelWithString: "現在のブランチ")
        caption.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        caption.textColor = .secondaryLabelColor
        caption.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = NSFont.systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        let reload = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "再読み込み") ?? NSImage(),
                              target: self, action: #selector(reloadAction(_:)))
        reload.bezelStyle = .rounded
        reload.toolTip = "再読み込み (⌘R)"
        reload.translatesAutoresizingMaskIntoConstraints = false

        // 絞り込み中のファイル
        filterChip.wantsLayer = true
        filterChip.layer?.cornerRadius = 7
        filterChip.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.16).cgColor
        filterChip.translatesAutoresizingMaskIntoConstraints = false
        filterChip.isHidden = true
        let fIcon = NSImageView(image: NSImage(systemSymbolName: "line.3.horizontal.decrease.circle.fill", accessibilityDescription: nil) ?? NSImage())
        fIcon.contentTintColor = .systemOrange
        fIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        fIcon.translatesAutoresizingMaskIntoConstraints = false
        filterLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        filterLabel.lineBreakMode = .byTruncatingMiddle
        filterLabel.isSelectable = true
        filterLabel.translatesAutoresizingMaskIntoConstraints = false
        filterLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let fClear = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "絞り込み解除") ?? NSImage(),
                              target: self, action: #selector(clearFilter))
        fClear.isBordered = false
        fClear.contentTintColor = .secondaryLabelColor
        fClear.toolTip = "絞り込みを解除してすべてのコミットを表示"
        fClear.translatesAutoresizingMaskIntoConstraints = false
        [fIcon, filterLabel, fClear].forEach { filterChip.addSubview($0) }

        let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
        [caption, pill, filterChip, countLabel, reload, sep].forEach { top.addSubview($0) }

        NSLayoutConstraint.activate([
            caption.leadingAnchor.constraint(equalTo: top.leadingAnchor, constant: 14),
            caption.centerYAnchor.constraint(equalTo: top.centerYAnchor),
            pill.leadingAnchor.constraint(equalTo: caption.trailingAnchor, constant: 8),
            pill.centerYAnchor.constraint(equalTo: top.centerYAnchor),
            pill.heightAnchor.constraint(equalToConstant: 28),
            icon.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 9),
            icon.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            branchLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            branchLabel.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -11),
            branchLabel.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -12),
            filterChip.leadingAnchor.constraint(equalTo: pill.trailingAnchor, constant: 12),
            filterChip.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -12),
            filterChip.centerYAnchor.constraint(equalTo: top.centerYAnchor),
            filterChip.heightAnchor.constraint(equalToConstant: 28),
            fIcon.leadingAnchor.constraint(equalTo: filterChip.leadingAnchor, constant: 8),
            fIcon.centerYAnchor.constraint(equalTo: filterChip.centerYAnchor),
            filterLabel.leadingAnchor.constraint(equalTo: fIcon.trailingAnchor, constant: 6),
            filterLabel.centerYAnchor.constraint(equalTo: filterChip.centerYAnchor),
            fClear.leadingAnchor.constraint(equalTo: filterLabel.trailingAnchor, constant: 6),
            fClear.trailingAnchor.constraint(equalTo: filterChip.trailingAnchor, constant: -6),
            fClear.centerYAnchor.constraint(equalTo: filterChip.centerYAnchor),
            reload.trailingAnchor.constraint(equalTo: top.trailingAnchor, constant: -12),
            reload.centerYAnchor.constraint(equalTo: top.centerYAnchor),
            countLabel.trailingAnchor.constraint(equalTo: reload.leadingAnchor, constant: -10),
            countLabel.centerYAnchor.constraint(equalTo: top.centerYAnchor),
            sep.leadingAnchor.constraint(equalTo: top.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: top.trailingAnchor),
            sep.bottomAnchor.constraint(equalTo: top.bottomAnchor),
        ])
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        // ---- コミット一覧 ----
        setupCommitTable()
        let commitScroll = scrollView(for: commitTable)

        // ---- 変更ファイル一覧 ----
        setupFileTable()
        let fileScroll = scrollView(for: fileTable)

        filesTitle.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        parentLabel.font = NSFont.systemFont(ofSize: 11)
        parentLabel.textColor = .secondaryLabelColor
        parentSeg.segmentStyle = .rounded
        parentSeg.controlSize = .small
        parentSeg.target = self
        parentSeg.action = #selector(parentChanged)
        parentSeg.trackingMode = .selectOne
        let hdr = NSStackView(views: [filesTitle, NSView(), parentLabel, parentSeg])
        hdr.orientation = .horizontal
        hdr.spacing = 6
        hdr.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 8)
        hdr.translatesAutoresizingMaskIntoConstraints = false
        setParentSelectorVisible(false)

        let filesPane = NSView()
        let hsep = NSBox(); hsep.boxType = .separator; hsep.translatesAutoresizingMaskIntoConstraints = false
        fileScroll.translatesAutoresizingMaskIntoConstraints = false
        [hdr, hsep, fileScroll].forEach { filesPane.addSubview($0) }
        NSLayoutConstraint.activate([
            hdr.topAnchor.constraint(equalTo: filesPane.topAnchor),
            hdr.leadingAnchor.constraint(equalTo: filesPane.leadingAnchor),
            hdr.trailingAnchor.constraint(equalTo: filesPane.trailingAnchor),
            hdr.heightAnchor.constraint(equalToConstant: 30),
            hsep.topAnchor.constraint(equalTo: hdr.bottomAnchor),
            hsep.leadingAnchor.constraint(equalTo: filesPane.leadingAnchor),
            hsep.trailingAnchor.constraint(equalTo: filesPane.trailingAnchor),
            fileScroll.topAnchor.constraint(equalTo: hsep.bottomAnchor),
            fileScroll.leadingAnchor.constraint(equalTo: filesPane.leadingAnchor),
            fileScroll.trailingAnchor.constraint(equalTo: filesPane.trailingAnchor),
            fileScroll.bottomAnchor.constraint(equalTo: filesPane.bottomAnchor),
        ])

        // ---- コミット詳細 ----
        infoView.isEditable = false
        infoView.unregisterDraggedTypes()   // ドロップはウインドウで受ける
        infoView.isSelectable = true
        infoView.drawsBackground = true
        infoView.backgroundColor = .textBackgroundColor
        infoView.textContainerInset = NSSize(width: 12, height: 10)
        infoView.delegate = self
        infoView.isVerticallyResizable = true
        infoView.isHorizontallyResizable = false
        infoView.autoresizingMask = [.width]
        infoView.textContainer?.widthTracksTextView = true
        infoView.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        let infoScroll = NSScrollView()
        infoScroll.documentView = infoView
        infoScroll.hasVerticalScroller = true
        infoScroll.borderType = .noBorder

        let bottom = NSSplitView()
        bottom.isVertical = true
        bottom.dividerStyle = .thin
        bottom.addArrangedSubview(filesPane)
        bottom.addArrangedSubview(infoScroll)
        bottom.autosaveName = "BottomSplit"

        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(commitScroll)
        split.addArrangedSubview(bottom)
        split.setHoldingPriority(NSLayoutConstraint.Priority(240), forSubviewAt: 0)
        split.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 1)
        split.autosaveName = "MainSplit"
        split.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(top)
        content.addSubview(split)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            top.heightAnchor.constraint(equalToConstant: 44),
            split.topAnchor.constraint(equalTo: top.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            split.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])

        let d = UserDefaults.standard
        let needMain = d.object(forKey: "NSSplitView Subview Frames MainSplit") == nil
        let needBottom = d.object(forKey: "NSSplitView Subview Frames BottomSplit") == nil
        DispatchQueue.main.async {
            content.layoutSubtreeIfNeeded()
            if needMain { split.setPosition(split.bounds.height * 0.62, ofDividerAt: 0) }
            if needBottom { bottom.setPosition(bottom.bounds.width * 0.55, ofDividerAt: 0) }
        }
    }

    private func scrollView(for t: NSTableView) -> NSScrollView {
        let s = NSScrollView()
        s.documentView = t
        s.hasVerticalScroller = true
        s.hasHorizontalScroller = true
        s.autohidesScrollers = true
        s.borderType = .noBorder
        return s
    }

    private func addColumn(_ t: NSTableView, _ id: String, _ title: String, width: CGFloat, min: CGFloat, flex: Bool = false, align: NSTextAlignment = .left) {
        let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
        c.title = title
        c.width = width
        c.minWidth = min
        c.maxWidth = 5000
        c.resizingMask = flex ? [.autoresizingMask, .userResizingMask] : [.userResizingMask]
        c.headerCell.alignment = align
        t.addTableColumn(c)
    }

    private func setupCommitTable() {
        let t = commitTable
        t.style = .plain
        t.rowHeight = 24
        t.intercellSpacing = NSSize(width: 6, height: 0)
        t.usesAlternatingRowBackgroundColors = true
        t.allowsColumnResizing = true
        t.allowsColumnReordering = true
        t.allowsMultipleSelection = false
        t.allowsEmptySelection = true
        t.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        addColumn(t, "graph", "グラフ", width: 110, min: 24)
        addColumn(t, "message", "メッセージ", width: 520, min: 80, flex: true)
        addColumn(t, "author", "作成者", width: 140, min: 40)
        addColumn(t, "date", "日時", width: 128, min: 40)
        addColumn(t, "hash", "コミット", width: 72, min: 40)
        addColumn(t, "parents", "親コミット（マージ）", width: 150, min: 40)
        t.autosaveName = "CommitTable"
        t.autosaveTableColumns = true
        t.dataSource = self
        t.delegate = self
        t.onCopy = { [weak self] in
            guard let self, let c = self.selectedCommit else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(c.hash, forType: .string)
        }
        t.onEnter = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.fileTable)
            if self.fileTable.numberOfRows > 0 && self.fileTable.selectedRow < 0 {
                self.fileTable.selectRowIndexes([0], byExtendingSelection: false)
            }
        }
    }

    private func setupFileTable() {
        let t = fileTable
        t.style = .plain
        t.rowHeight = 22
        t.intercellSpacing = NSSize(width: 6, height: 0)
        t.usesAlternatingRowBackgroundColors = true
        t.allowsColumnResizing = true
        t.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        addColumn(t, "status", "状態", width: 36, min: 24, align: .center)
        addColumn(t, "path", "ファイル", width: 420, min: 80, flex: true)
        addColumn(t, "adds", "追加", width: 50, min: 30, align: .right)
        addColumn(t, "dels", "削除", width: 50, min: 30, align: .right)
        t.autosaveName = "FileTable"
        t.autosaveTableColumns = true
        t.dataSource = self
        t.delegate = self
        t.target = self
        t.doubleAction = #selector(openDiffFromDoubleClick)
        t.onEnter = { [weak self] in self?.openDiff(row: self?.fileTable.selectedRow ?? -1) }
        t.onCopy = { [weak self] in
            guard let self, self.fileTable.selectedRow >= 0 else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.files[self.fileTable.selectedRow].path, forType: .string)
        }
    }

    private func setParentSelectorVisible(_ v: Bool) {
        parentLabel.isHidden = !v
        parentSeg.isHidden = !v
    }

    // MARK: - 読み込み

    func start() { reload() }

    /// ファイルで絞り込む（nil で解除）
    func setFilter(_ path: String?, reload doReload: Bool = true) {
        guard path != filterPath else { return }
        filterPath = path
        filterChip.isHidden = path == nil
        filterLabel.stringValue = path.map { "このファイルの変更のみ:  \($0)" } ?? ""
        filterChip.toolTip = path
        selectedCommit = nil
        commitTable.deselectAll(nil)
        clearDetail()
        if doReload { reload() }
    }

    @objc private func clearFilter() { setFilter(nil) }

    private func dropped(_ path: String) {
        if let f = Git.fileInRepo(path), f.top == repo {
            setFilter(f.rel)
        } else {
            (NSApp.delegate as? AppDelegate)?.openPath(path)
        }
    }

    @objc func reloadAction(_ sender: Any?) { reload() }

    func reload() {
        loader?.cancel()
        pendingSelect = selectedCommit?.hash
        let repo = repo
        DispatchQueue.global(qos: .userInitiated).async {
            let sig = Git.refsSignature(repo: repo)
            let br = Git.currentBranch(repo: repo)
            let remotes = Git.remotes(repo: repo)
            DispatchQueue.main.async {
                self.lastSignature = sig
                self.headHash = br.head
                if let n = br.name {
                    self.branchLabel.stringValue = n
                    self.branchLabel.textColor = .labelColor
                } else if let h = br.head {
                    self.branchLabel.stringValue = "HEAD（デタッチ） \(h.prefix(7))"
                    self.branchLabel.textColor = .systemRed
                } else {
                    self.branchLabel.stringValue = "（コミットなし）"
                }
                self.startLog(remotes: remotes)
            }
        }
    }

    private func startLog(remotes: Set<String>) {
        let l = LogLoader()
        loader = l
        firstBatch = true
        loading = true
        countLabel.stringValue = "読み込み中…"
        l.start(repo: repo, path: filterPath, remotes: remotes, batch: { [weak self, weak l] b in
            guard let self, let l, self.loader === l else { return }
            self.append(b)
        }, done: { [weak self, weak l] in
            guard let self, let l, self.loader === l else { return }
            self.loading = false
            if self.firstBatch { self.append([]) }
            if self.pendingSelect != nil {
                self.pendingSelect = nil
                if self.commitTable.selectedRow < 0 && !self.commits.isEmpty { self.select(row: 0) }
            }
            self.updateCount()
        })
    }

    private func append(_ batch: [Commit]) {
        if firstBatch {
            firstBatch = false
            commits = []
            index = [:]
            index.reserveCapacity(batch.count)
        }
        let base = commits.count
        for (k, c) in batch.enumerated() { index[c.hash] = base + k }
        commits.append(contentsOf: batch)
        if base == 0 {
            commitTable.reloadData()
            if let p = pendingSelect {
                if let i = index[p] { pendingSelect = nil; select(row: i) }
            } else if !commits.isEmpty {
                select(row: 0)
            } else {
                clearDetail()
            }
        } else {
            commitTable.noteNumberOfRowsChanged()
            if let p = pendingSelect, let i = index[p] { pendingSelect = nil; select(row: i) }
        }
        updateCount()
    }

    private func updateCount() {
        let n = NumberFormatter.localizedString(from: NSNumber(value: commits.count), number: .decimal)
        let fin = !loading && filterPath != nil && commits.isEmpty ? "（このファイルの変更履歴はありません）" : ""
        countLabel.stringValue = loading ? "\(n) コミット（読み込み中…）" : "\(n) コミット" + fin
    }

    private func select(row: Int) {
        commitTable.selectRowIndexes([row], byExtendingSelection: false)
        commitTable.scrollRowToVisible(row)
    }

    @objc private func appActivated() {
        guard window?.isVisible == true, !loading else { return }
        let repo = repo
        DispatchQueue.global(qos: .utility).async {
            let sig = Git.refsSignature(repo: repo)
            DispatchQueue.main.async {
                if sig != self.lastSignature { self.reload() }
            }
        }
    }

    // MARK: - テーブル

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === commitTable ? commits.count : files.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn else { return nil }
        let id = col.identifier
        if tableView === commitTable {
            guard row < commits.count else { return nil }
            let c = commits[row]
            switch id.rawValue {
            case "graph":
                let v = tableView.makeView(withIdentifier: id, owner: nil) as? GraphCellView ?? {
                    let g = GraphCellView(); g.identifier = id; return g }()
                v.configure(c, head: c.hash == headHash)
                return v
            case "message":
                let v = tableView.makeView(withIdentifier: id, owner: nil) as? MessageCellView ?? {
                    let m = MessageCellView(); m.identifier = id; return m }()
                v.configure(c)
                return v
            case "author":
                let v = textCell(tableView, id, NSFont.systemFont(ofSize: 12))
                v.textField?.stringValue = c.author
                return v
            case "date":
                let v = textCell(tableView, id, NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular))
                v.textField?.stringValue = Fmt.short(c.time)
                v.textField?.textColor = .secondaryLabelColor
                return v
            case "hash":
                let v = textCell(tableView, id, NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular))
                v.textField?.stringValue = c.short
                v.textField?.textColor = .secondaryLabelColor
                return v
            case "parents":
                let v = textCell(tableView, id, NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular))
                v.textField?.stringValue = c.isMerge ? "⑂ " + c.parents.map { String($0.prefix(7)) }.joined(separator: " + ") : ""
                v.textField?.textColor = .systemPurple
                return v
            default: return nil
            }
        } else {
            guard row < files.count else { return nil }
            let f = files[row]
            switch id.rawValue {
            case "status":
                let v = textCell(tableView, id, NSFont.systemFont(ofSize: 12, weight: .heavy), align: .center)
                v.textField?.stringValue = String(f.status)
                v.textField?.textColor = statusColor(f.status)
                v.toolTip = statusName(f.status)
                return v
            case "path":
                let v = tableView.makeView(withIdentifier: id, owner: nil) as? FileCellView ?? FileCellView(id: id)
                if let o = f.oldPath, o != f.path {
                    v.textField?.stringValue = "\(o)  →  \(f.path)"
                } else {
                    v.textField?.stringValue = f.path
                }
                v.imageView?.image = icon(for: f.path)
                return v
            case "adds":
                let v = textCell(tableView, id, NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), align: .right)
                v.textField?.stringValue = f.adds.map { $0 < 0 ? "bin" : "+\($0)" } ?? ""
                v.textField?.textColor = .systemGreen
                return v
            case "dels":
                let v = textCell(tableView, id, NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), align: .right)
                v.textField?.stringValue = f.dels.map { $0 < 0 ? "" : "−\($0)" } ?? ""
                v.textField?.textColor = .systemRed
                return v
            default: return nil
            }
        }
    }

    private func textCell(_ t: NSTableView, _ id: NSUserInterfaceItemIdentifier, _ font: NSFont, align: NSTextAlignment = .left) -> TextCellView {
        t.makeView(withIdentifier: id, owner: nil) as? TextCellView ?? TextCellView(id: id, font: font, align: align)
    }

    private func icon(for path: String) -> NSImage {
        let ext = (path as NSString).pathExtension.lowercased()
        if let i = iconCache[ext] { return i }
        let type = UTType(filenameExtension: ext) ?? .data
        let i = NSWorkspace.shared.icon(for: type)
        iconCache[ext] = i
        return i
    }

    private func statusColor(_ s: Character) -> NSColor {
        switch s {
        case "A": return .systemGreen
        case "D": return .systemRed
        case "M": return .systemOrange
        case "R": return .systemPurple
        case "C": return .systemBlue
        default: return .systemTeal
        }
    }

    private func statusName(_ s: Character) -> String {
        switch s {
        case "A": return "追加"
        case "D": return "削除"
        case "M": return "変更"
        case "R": return "名前変更"
        case "C": return "コピー"
        case "T": return "種類変更"
        default: return String(s)
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard (notification.object as? NSTableView) === commitTable else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(commitSelectionChanged), object: nil)
        perform(#selector(commitSelectionChanged), with: nil, afterDelay: 0.03)
    }

    // MARK: - 詳細

    private func clearDetail() {
        selectedCommit = nil
        files = []
        filesOwner = nil
        fileTable.reloadData()
        filesTitle.stringValue = "変更ファイル"
        infoView.textStorage?.setAttributedString(NSAttributedString())
        setParentSelectorVisible(false)
    }

    @objc private func commitSelectionChanged() {
        let row = commitTable.selectedRow
        guard row >= 0, row < commits.count else { clearDetail(); return }
        let c = commits[row]
        if selectedCommit?.hash == c.hash { return }
        selectedCommit = c
        parentIdx = 0
        if c.isMerge {
            parentSeg.segmentCount = c.parents.count
            for (k, p) in c.parents.enumerated() {
                parentSeg.setLabel("親\(k + 1): \(p.prefix(7))", forSegment: k)
                parentSeg.setWidth(0, forSegment: k)
            }
            parentSeg.selectedSegment = 0
            setParentSelectorVisible(true)
        } else {
            setParentSelectorVisible(false)
        }
        loadFiles()
        loadInfo(c)
    }

    @objc private func parentChanged() {
        guard let c = selectedCommit, parentSeg.selectedSegment >= 0, parentSeg.selectedSegment < c.parents.count else { return }
        parentIdx = parentSeg.selectedSegment
        loadFiles()
    }

    private func loadFiles() {
        guard let c = selectedCommit else { return }
        detailGen += 1
        let g = detailGen
        let repo = repo, hash = c.hash
        let parent: String? = c.parents.isEmpty ? nil : c.parents[parentIdx]
        DispatchQueue.global(qos: .userInitiated).async {
            let f = Git.changedFiles(repo: repo, hash: hash, parent: parent)
            DispatchQueue.main.async {
                guard g == self.detailGen else { return }
                self.files = f
                self.filesOwner = (hash, parent)
                self.fileTable.reloadData()
                if let fp = self.filterPath, let r = f.firstIndex(where: { $0.path == fp || $0.oldPath == fp }) {
                    self.fileTable.selectRowIndexes([r], byExtendingSelection: false)
                    self.fileTable.scrollRowToVisible(r)
                } else if !f.isEmpty { self.fileTable.scrollRowToVisible(0) }
                let a = f.compactMap { $0.adds }.filter { $0 > 0 }.reduce(0, +)
                let d = f.compactMap { $0.dels }.filter { $0 > 0 }.reduce(0, +)
                self.filesTitle.stringValue = "変更ファイル  \(f.count)　+\(a) −\(d)"
            }
        }
    }

    private func loadInfo(_ c: Commit) {
        infoGen += 1
        let g = infoGen
        let repo = repo
        infoView.textStorage?.setAttributedString(buildInfo(c, nil))
        DispatchQueue.global(qos: .userInitiated).async {
            let d = Git.commitDetail(repo: repo, hash: c.hash)
            DispatchQueue.main.async {
                guard g == self.infoGen else { return }
                self.infoView.textStorage?.setAttributedString(self.buildInfo(c, d))
            }
        }
    }

    private func buildInfo(_ c: Commit, _ d: CommitDetail?) -> NSAttributedString {
        let s = NSMutableAttributedString()
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]
        let value: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: NSColor.labelColor]
        let mono: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.labelColor]
        let tab = NSMutableParagraphStyle()
        tab.tabStops = [NSTextTab(textAlignment: .left, location: 86)]
        tab.headIndent = 86
        tab.paragraphSpacing = 3

        let msg = d?.message ?? c.subject
        var lines = msg.components(separatedBy: "\n")
        let subj = lines.isEmpty ? c.subject : lines.removeFirst()
        let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let sp = NSMutableParagraphStyle(); sp.paragraphSpacing = 6
        s.append(NSAttributedString(string: subj + "\n", attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: sp]))
        if !body.isEmpty {
            s.append(NSAttributedString(string: body + "\n", attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: NSColor.labelColor, .paragraphStyle: sp]))
        }
        s.append(NSAttributedString(string: "\n", attributes: value))

        func row(_ l: String, _ v: NSAttributedString) {
            let r = NSMutableAttributedString(string: l + "\t", attributes: label)
            r.append(v)
            r.append(NSAttributedString(string: "\n"))
            r.addAttribute(.paragraphStyle, value: tab, range: NSRange(location: 0, length: r.length))
            s.append(r)
        }
        row("コミット", NSAttributedString(string: c.hash, attributes: mono))
        let author = d.map { "\($0.authorName) <\($0.authorEmail)>" } ?? c.author
        row("作成者", NSAttributedString(string: author, attributes: value))
        row("日時", NSAttributedString(string: Fmt.long(d?.authorTime ?? c.time), attributes: value))
        if let d, d.committerName != d.authorName || d.committerEmail != d.authorEmail {
            row("コミッター", NSAttributedString(string: "\(d.committerName) <\(d.committerEmail)>  \(Fmt.long(d.commitTime))", attributes: value))
        }
        if !c.refs.isEmpty {
            row("参照", NSAttributedString(string: c.refs.map { $0.name }.joined(separator: ", "), attributes: value))
        }
        if c.parents.isEmpty {
            row("親コミット", NSAttributedString(string: "なし（ルートコミット）", attributes: value))
        }
        if c.isMerge {
            s.append(NSAttributedString(string: "\nマージコミット（親 \(c.parents.count) 件）\n",
                                        attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .bold), .foregroundColor: NSColor.systemPurple]))
        }
        for (k, p) in c.parents.enumerated() {
            let v = NSMutableAttributedString()
            var link = mono
            link[.link] = URL(string: "gitcommit:\(p)")
            v.append(NSAttributedString(string: String(p.prefix(10)), attributes: link))
            if let i = index[p] {
                let pc = commits[i]
                v.append(NSAttributedString(string: "  " + pc.subject, attributes: value))
                v.append(NSAttributedString(string: "\n\(pc.author)・\(Fmt.short(pc.time))", attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor]))
            }
            row(c.isMerge ? "親\(k + 1)" + (k == 0 ? "（本流）" : "（取込）") : "親コミット", v)
        }
        return s
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        let str = (link as? URL)?.absoluteString ?? (link as? String) ?? ""
        guard str.hasPrefix("gitcommit:") else { return false }
        let h = String(str.dropFirst("gitcommit:".count))
        if let i = index[h] {
            select(row: i)
            window?.makeFirstResponder(commitTable)
        } else {
            NSSound.beep()
        }
        return true
    }

    // MARK: - 差分

    @objc private func openDiffFromDoubleClick() {
        openDiff(row: fileTable.clickedRow)
    }

    private func openDiff(row: Int) {
        guard row >= 0, row < files.count, let owner = filesOwner,
              let ci = index[owner.hash] else { return }
        DiffWindowController.show(repo: repo, commit: commits[ci], parent: owner.parent, file: files[row], screen: window?.screen)
    }

    func windowWillClose(_ notification: Notification) {
        loader?.cancel()
        NSApp.terminate(nil)
    }
}

/// ファイル・フォルダのドロップを受けるウインドウ
final class DropWindow: NSWindow, NSDraggingDestination {
    var onDropFile: ((String) -> Void)?

    private func path(_ info: NSDraggingInfo) -> String? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first?.path
    }
    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { path(sender) != nil ? .generic : [] }
    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let p = path(sender) else { return false }
        onDropFile?(p)
        return true
    }
}
