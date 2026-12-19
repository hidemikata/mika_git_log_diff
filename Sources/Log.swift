import Foundation

struct Ref {
    enum Kind: UInt8 { case head, branch, remote, tag, detached }
    let name: String
    let kind: Kind
}

/// グラフ1行分の描画情報。
/// segs は UInt32 にパック: from(11bit) | to(11bit) | kind(2bit) | color(8bit)
struct GraphRow {
    var node: UInt16
    var color: UInt8
    var segs: [UInt32]

    enum SegKind: UInt32 { case top = 0, bottom = 1, full = 2 }

    static func pack(_ from: Int, _ to: Int, _ k: SegKind, _ c: UInt8) -> UInt32 {
        UInt32(from & 0x7FF) | (UInt32(to & 0x7FF) << 11) | (k.rawValue << 22) | (UInt32(c) << 24)
    }
    @inline(__always) static func unpack(_ v: UInt32) -> (from: Int, to: Int, kind: UInt32, color: Int) {
        (Int(v & 0x7FF), Int((v >> 11) & 0x7FF), (v >> 22) & 0x3, Int(v >> 24))
    }
}

struct Commit {
    let hash: String
    var parents: [String]
    let author: String
    let time: Int
    let refs: [Ref]
    let subject: String
    var graph: GraphRow
    var isMerge: Bool { parents.count > 1 }
    var short: String { String(hash.prefix(7)) }
}

/// コミットグラフのレーン割り当て（ストリーミングで1行ずつ計算）
final class GraphBuilder {
    private var lanes: [String?] = []
    private var colors: [UInt8] = []
    private var next: UInt8 = 0

    private func newColor() -> UInt8 { defer { next &+= 1 }; return next }

    private func freeSlot() -> Int {
        if let i = lanes.firstIndex(where: { $0 == nil }) { return i }
        lanes.append(nil); colors.append(0)
        return lanes.count - 1
    }

    func add(_ hash: String, _ parents: [String]) -> GraphRow {
        var segs: [UInt32] = []
        segs.reserveCapacity(lanes.count + parents.count)
        var node: Int
        if let f = lanes.firstIndex(where: { $0 == hash }) {
            node = f
        } else {
            node = freeSlot()
            colors[node] = newColor()
        }
        let nodeColor = colors[node]

        // 上半分（このコミットへ収束する線）と通過レーン
        for i in 0..<lanes.count {
            guard let h = lanes[i] else { continue }
            if h == hash {
                segs.append(GraphRow.pack(i, node, .top, colors[i]))
                lanes[i] = nil
            } else {
                segs.append(GraphRow.pack(i, i, .full, colors[i]))
            }
        }
        // 下半分（親へ向かう線）
        if let p0 = parents.first {
            if let j = lanes.firstIndex(where: { $0 == p0 }) {
                segs.append(GraphRow.pack(node, j, .bottom, colors[j]))
            } else {
                lanes[node] = p0
                colors[node] = nodeColor
                segs.append(GraphRow.pack(node, node, .bottom, nodeColor))
            }
        }
        for p in parents.dropFirst() {
            if let j = lanes.firstIndex(where: { $0 == p }) {
                segs.append(GraphRow.pack(node, j, .bottom, colors[j]))
            } else {
                let j = freeSlot()
                lanes[j] = p
                colors[j] = newColor()
                segs.append(GraphRow.pack(node, j, .bottom, colors[j]))
            }
        }
        while let last = lanes.last, last == nil { lanes.removeLast(); colors.removeLast() }
        return GraphRow(node: UInt16(min(node, 0x7FF)), color: nodeColor, segs: segs)
    }
}

/// git log をストリーミングで読み込み、バッチ単位でメインスレッドへ渡す
final class LogLoader {
    private let lock = NSLock()
    private var cancelled = false
    private var process: Process?

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func cancel() {
        lock.lock(); cancelled = true; let p = process; lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }

    /// path を指定すると、そのファイルを変更したコミットだけを読み込む
    func start(repo: String, path: String? = nil, remotes: Set<String>,
               batch: @escaping ([Commit]) -> Void,
               done: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let args = ["log", "--exclude=refs/stash", "--exclude=refs/notes/*", "--exclude=refs/prefetch/*",
                        "--all", "--date-order", "--no-color", "--decorate=full",
                        "--format=%H%x1f%P%x1f%an%x1f%at%x1f%D%x1f%s"]
                + (path.map { ["--parents", "--", ":(literal)" + $0] } ?? [])   // --parents: グラフ用に親を書き換え
            let (p, out) = Git.makeProcess(args, repo: repo)
            lock.lock(); process = p; lock.unlock()
            do { try p.run() } catch {
                DispatchQueue.main.async { done() }
                return
            }
            // run() 前に cancel() が呼ばれていた場合、terminate されていないのでここで止める
            if isCancelled, p.isRunning { p.terminate() }
            let fh = out.fileHandleForReading
            let builder = GraphBuilder()
            var buf = [UInt8]()
            var pending: [Commit] = []
            var sent = 0
            var lastSend = Date()

            func flush() {
                guard !pending.isEmpty else { return }
                var b = pending
                if path != nil {
                    // グラフは書き換え後の親で描き、詳細・差分は本来の親を使う
                    let real = Git.realParents(b.map(\.hash), repo: repo)
                    for k in b.indices { if let r = real[b[k].hash] { b[k].parents = r } }
                }
                pending = []
                sent += b.count
                lastSend = Date()
                DispatchQueue.main.async { if !self.isCancelled { batch(b) } }
            }

            while true {
                let d = fh.availableData
                if d.isEmpty || isCancelled { break }
                buf.append(contentsOf: d)
                var start = 0
                buf.withUnsafeBufferPointer { bp in
                    var i = 0
                    let n = bp.count
                    while i < n {
                        if bp[i] == 10 {
                            if let c = LogLoader.parse(UnsafeBufferPointer(rebasing: bp[start..<i]), remotes: remotes, builder: builder) {
                                pending.append(c)
                            }
                            start = i + 1
                        }
                        i += 1
                    }
                }
                if start > 0 { buf.removeFirst(start) }
                if (sent == 0 && pending.count >= 300) || pending.count >= 20000 || Date().timeIntervalSince(lastSend) > 0.3 {
                    flush()
                }
            }
            if !isCancelled { flush() }
            // 読み取りを打ち切った場合、git がパイプ書き込みで詰まったまま残らないようにする
            if isCancelled, p.isRunning { p.terminate() }
            p.waitUntilExit()
            DispatchQueue.main.async { if !self.isCancelled { done() } }
        }
    }

    private static func parse(_ line: UnsafeBufferPointer<UInt8>, remotes: Set<String>, builder: GraphBuilder) -> Commit? {
        var fields: [String] = []
        fields.reserveCapacity(6)
        var s = 0
        for i in 0..<line.count where line[i] == 0x1F && fields.count < 5 {
            fields.append(String(decoding: UnsafeBufferPointer(rebasing: line[s..<i]), as: UTF8.self))
            s = i + 1
        }
        fields.append(String(decoding: UnsafeBufferPointer(rebasing: line[s..<line.count]), as: UTF8.self))
        guard fields.count == 6, !fields[0].isEmpty else { return nil }
        let hash = fields[0]
        let parents = fields[1].isEmpty ? [] : fields[1].split(separator: " ").map(String.init)
        let refs = parseRefs(fields[4], remotes: remotes)
        let g = builder.add(hash, parents)
        return Commit(hash: hash, parents: parents, author: fields[2], time: Int(fields[3]) ?? 0,
                      refs: refs, subject: fields[5], graph: g)
    }

    static func parseRefs(_ s: String, remotes: Set<String>) -> [Ref] {
        guard !s.isEmpty else { return [] }
        var head: [Ref] = [], branches: [Ref] = [], others: [Ref] = []
        for part in s.components(separatedBy: ", ") {
            if part.hasPrefix("HEAD -> ") {
                let n = String(part.dropFirst(8))
                head.append(Ref(name: strip(n), kind: .head))
            } else if part == "HEAD" {
                head.append(Ref(name: "HEAD", kind: .detached))
            } else if part.hasPrefix("tag: ") {
                others.append(Ref(name: strip(String(part.dropFirst(5))), kind: .tag))
            } else if part.hasPrefix("refs/heads/") {
                branches.append(Ref(name: String(part.dropFirst(11)), kind: .branch))
            } else if part.hasPrefix("refs/remotes/") {
                let n = String(part.dropFirst(13))
                if n.hasSuffix("/HEAD") { continue }
                others.append(Ref(name: n, kind: .remote))
            } else {
                others.append(Ref(name: strip(part), kind: .branch))
            }
        }
        return head + branches + others
    }

    private static func strip(_ s: String) -> String {
        for p in ["refs/heads/", "refs/tags/", "refs/remotes/"] where s.hasPrefix(p) { return String(s.dropFirst(p.count)) }
        return s
    }
}
