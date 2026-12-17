import Foundation

enum RowKind: UInt8 { case context, change, hunk }

struct DiffRow {
    var kind: RowKind
    var lno: Int32       // 0 = なし
    var rno: Int32
    var left: String?    // nil = 空き（相手側のみ存在）
    var right: String?
}

/// 連続した変更行のかたまり（ナビゲーション・オーバービュー用）
struct DiffBlock {
    var start: Int
    var end: Int
    var hasDel: Bool
    var hasAdd: Bool
}

struct DiffResult {
    var rows: [DiffRow] = []
    var blocks: [DiffBlock] = []
    var adds = 0
    var dels = 0
    var maxCols = 0
    var maxLineNo: Int32 = 0
    var message: String?
}

enum DiffParser {
    static func parse(_ data: Data, full: Bool) -> DiffResult {
        var res = DiffResult()
        let utf8 = String(data: data, encoding: .utf8) != nil
        let sjis = !utf8 && String(data: data, encoding: .shiftJIS) != nil

        func decode(_ b: Data.SubSequence) -> String {
            var s: String
            if utf8 { s = String(decoding: b, as: UTF8.self) }
            else if sjis { s = String(data: Data(b), encoding: .shiftJIS) ?? String(decoding: b, as: UTF8.self) }
            else { s = String(decoding: b, as: UTF8.self) }
            if s.hasSuffix("\r") { s.removeLast() }
            return expandTabs(s)
        }

        var inHunk = false
        var binary = false
        var lno: Int32 = 0, rno: Int32 = 0
        var dels: [String] = [], addsL: [String] = []

        func flush() {
            guard !dels.isEmpty || !addsL.isEmpty else { return }
            let start = res.rows.count
            let n = max(dels.count, addsL.count)
            for k in 0..<n {
                let l: String? = k < dels.count ? dels[k] : nil
                let r: String? = k < addsL.count ? addsL[k] : nil
                res.rows.append(DiffRow(kind: .change,
                                        lno: l != nil ? lno + Int32(k) : 0,
                                        rno: r != nil ? rno + Int32(k) : 0,
                                        left: l, right: r))
                if let l { res.maxCols = max(res.maxCols, cols(l)) }
                if let r { res.maxCols = max(res.maxCols, cols(r)) }
            }
            res.blocks.append(DiffBlock(start: start, end: res.rows.count - 1, hasDel: !dels.isEmpty, hasAdd: !addsL.isEmpty))
            lno += Int32(dels.count); rno += Int32(addsL.count)
            res.dels += dels.count; res.adds += addsL.count
            dels.removeAll(keepingCapacity: true); addsL.removeAll(keepingCapacity: true)
        }

        for line in data.split(separator: 10, omittingEmptySubsequences: false) {
            guard let c = line.first else { continue }
            if !inHunk {
                if c == UInt8(ascii: "@") && line.starts(with: [64, 64]) { inHunk = true }
                else {
                    if line.starts(with: Array("Binary files".utf8)) { binary = true }
                    continue
                }
            }
            switch c {
            case UInt8(ascii: "@"):
                flush()
                let h = String(decoding: line, as: UTF8.self)
                let (l, r) = parseHunk(h)
                lno = l; rno = r
                if !full {
                    var text = h
                    if let range = h.range(of: "@@", range: h.index(h.startIndex, offsetBy: 2)..<h.endIndex) {
                        let ctx = h[range.upperBound...].trimmingCharacters(in: .whitespaces)
                        text = "\(l) 行目〜" + (ctx.isEmpty ? "" : "    \(ctx)")
                    }
                    res.rows.append(DiffRow(kind: .hunk, lno: 0, rno: 0, left: text, right: nil))
                }
            case UInt8(ascii: " "):
                flush()
                let s = decode(line.dropFirst())
                res.rows.append(DiffRow(kind: .context, lno: lno, rno: rno, left: s, right: s))
                res.maxCols = max(res.maxCols, cols(s))
                lno += 1; rno += 1
            case UInt8(ascii: "-"):
                dels.append(decode(line.dropFirst()))
            case UInt8(ascii: "+"):
                addsL.append(decode(line.dropFirst()))
            case UInt8(ascii: "\\"):
                continue
            default:
                if line.starts(with: Array("diff --git".utf8)) { inHunk = false; continue }
                flush()
            }
        }
        flush()
        res.maxLineNo = max(lno, rno)
        if res.rows.isEmpty {
            res.message = binary ? "バイナリファイルのため差分を表示できません"
                                 : "内容の差分はありません（ファイル名・属性の変更のみ）"
        }
        return res
    }

    private static func parseHunk(_ h: String) -> (Int32, Int32) {
        // @@ -l[,n] +r[,n] @@
        var l: Int32 = 1, r: Int32 = 1
        let parts = h.split(separator: " ")
        for p in parts {
            if p.hasPrefix("-") { l = Int32(p.dropFirst().split(separator: ",").first ?? "1") ?? 1 }
            else if p.hasPrefix("+") { r = Int32(p.dropFirst().split(separator: ",").first ?? "1") ?? 1; break }
        }
        return (max(l, 1), max(r, 1))
    }

    static func expandTabs(_ s: String, width: Int = 4) -> String {
        guard s.contains("\t") else { return s }
        var out = ""
        out.reserveCapacity(s.utf16.count + 16)
        var col = 0
        for ch in s.unicodeScalars {
            if ch == "\t" {
                let n = width - (col % width)
                out.append(String(repeating: " ", count: n))
                col += n
            } else {
                out.unicodeScalars.append(ch)
                col += 1
            }
        }
        return out
    }

    /// 表示桁数の概算（非ASCIIは2桁）
    static func cols(_ s: String) -> Int {
        var n = 0
        for u in s.utf16 { n += u < 0x80 ? 1 : 2 }
        return n
    }
}

/// 行内差分（トークン単位 LCS）
enum IntraDiff {
    static func compute(_ a: String, _ b: String) -> ([NSRange], [NSRange]) {
        let ua = Array(a.utf16), ub = Array(b.utf16)
        if ua == ub { return ([], []) }
        let ta = tokens(ua), tb = tokens(ub)
        let n = ta.count, m = tb.count
        if n == 0 || m == 0 { return ([], []) }
        if n * m > 200_000 { return prefixSuffix(ua, ub) }

        var ids: [ArraySlice<UInt16>: Int32] = [:]
        func id(_ s: ArraySlice<UInt16>) -> Int32 {
            if let v = ids[s] { return v }
            let v = Int32(ids.count); ids[s] = v; return v
        }
        let ia = ta.map { id(ua[$0]) }, ib = tb.map { id(ub[$0]) }

        let w = m + 1
        var dp = [Int32](repeating: 0, count: (n + 1) * w)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                dp[i * w + j] = ia[i] == ib[j] ? dp[(i + 1) * w + j + 1] + 1 : max(dp[(i + 1) * w + j], dp[i * w + j + 1])
            }
        }
        var ra: [NSRange] = [], rb: [NSRange] = []
        var matched = 0
        var i = 0, j = 0
        func add(_ arr: inout [NSRange], _ r: Range<Int>) {
            if let last = arr.last, last.location + last.length == r.lowerBound {
                arr[arr.count - 1].length += r.count
            } else {
                arr.append(NSRange(location: r.lowerBound, length: r.count))
            }
        }
        while i < n && j < m {
            if ia[i] == ib[j] { matched += ta[i].count; i += 1; j += 1 }
            else if dp[(i + 1) * w + j] >= dp[i * w + j + 1] { add(&ra, ta[i]); i += 1 }
            else { add(&rb, tb[j]); j += 1 }
        }
        while i < n { add(&ra, ta[i]); i += 1 }
        while j < m { add(&rb, tb[j]); j += 1 }

        // 似ていない行は行内ハイライトしない（ノイズ防止）
        let total = ua.count + ub.count
        if total > 0 && Double(matched * 2) / Double(total) < 0.3 { return ([], []) }
        return (ra, rb)
    }

    private static func isWord(_ u: UInt16) -> Bool {
        (u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 95
    }

    private static func tokens(_ u: [UInt16]) -> [Range<Int>] {
        var r: [Range<Int>] = []
        var i = 0
        let n = u.count
        while i < n {
            let c = u[i]
            var j = i + 1
            if isWord(c) {
                while j < n && isWord(u[j]) { j += 1 }
            } else if c == 32 {
                while j < n && u[j] == 32 { j += 1 }
            } else if c >= 0xD800 && c <= 0xDBFF && j < n {
                j += 1
            }
            r.append(i..<j)
            i = j
        }
        return r
    }

    private static func prefixSuffix(_ a: [UInt16], _ b: [UInt16]) -> ([NSRange], [NSRange]) {
        var p = 0
        while p < a.count && p < b.count && a[p] == b[p] { p += 1 }
        var s = 0
        while s < a.count - p && s < b.count - p && a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        let la = a.count - p - s, lb = b.count - p - s
        return (la > 0 ? [NSRange(location: p, length: la)] : [], lb > 0 ? [NSRange(location: p, length: lb)] : [])
    }
}
