// Diff・Log・Git の純ロジックを検証する。
// 実行方法: ./scripts/test.sh
import Foundation

var passed = 0, failed = 0
func check(_ name: String, _ condition: @autoclosure () -> Bool) {
    if condition() { passed += 1; print("PASS: \(name)") }
    else { failed += 1; print("FAIL: \(name)") }
}
let diff = "--- a\n+++ b\n@@ -2,3 +4,3 @@ section\n same\n-old\n+new\n tail\n@@ -10,1 +12,2 @@\n-gone\n+one\n+two\n\\ No newline at end of file\n"
for full in [true, false] {
    let r = DiffParser.parse(Data(diff.utf8), full: full)
    let changes = r.rows.filter { $0.kind == .change }
    check("diff counts full=\(full)", r.dels == 2 && r.adds == 3 && changes.count == 3)
    check("diff line numbers full=\(full)", changes.count == 3 && changes[0].lno == 3 && changes[0].rno == 5 && changes[1].lno == 10 && changes[1].rno == 12 && changes[2].lno == 0 && changes[2].rno == 13)
    let offset = full ? 0 : 1
    check("diff blocks full=\(full)", r.blocks.count == 2 && r.blocks[0].start == 1 + offset && r.blocks[0].end == 1 + offset && r.blocks[1].start == 3 + 2 * offset && r.blocks[1].end == 4 + 2 * offset && r.blocks.allSatisfy { $0.hasDel && $0.hasAdd })
    check("diff context and hunks full=\(full)", r.rows.filter { $0.kind == .context }.count == 2 && r.rows.filter { $0.kind == .hunk }.count == (full ? 0 : 2))
}
let only = DiffParser.parse(Data("@@ -1 +1 @@\n-x\n y\n+z\n".utf8), full: true)
check("separate deletion and addition blocks", only.blocks.count == 2 && only.blocks[0].hasDel && !only.blocks[0].hasAdd && !only.blocks[1].hasDel && only.blocks[1].hasAdd)
let binary = DiffParser.parse(Data("Binary files a and b differ\n".utf8), full: true)
let empty = DiffParser.parse(Data(), full: true)
check("binary and unchanged messages", binary.rows.isEmpty && empty.rows.isEmpty && binary.message != nil && empty.message != nil && binary.message != empty.message)
let sjis: [UInt8] = [0x82,0xb1,0x82,0xf1,0x82,0xc9,0x82,0xbf,0x82,0xcd]
func encodingCase(_ name: String, _ left: [UInt8], _ right: [UInt8], _ expectedRight: String) {
    var d = Data("@@ -1 +1 @@\n-".utf8); d.append(contentsOf: left); d.append(contentsOf: "\n+".utf8); d.append(contentsOf: right); d.append(10)
    let r = DiffParser.parse(d, full: true)
    check(name, r.rows.count == 1 && r.rows[0].left == "こんにちは" && r.rows[0].right == expectedRight)
}
encodingCase("mixed SJIS UTF8", sjis, Array("こんにちは世界".utf8), "こんにちは世界")
encodingCase("UTF8", Array("こんにちは".utf8), Array("こんにちは世界".utf8), "こんにちは世界")
encodingCase("SJIS", sjis, sjis, "こんにちは")
check("expandTabs", DiffParser.expandTabs("a\tb\t") == "a   b   " && DiffParser.expandTabs("あ\tx", width: 4) == "あ   x")
check("cols", DiffParser.cols("aあ😀") == 7)
func valid(_ ranges: [NSRange], _ s: String) -> Bool { ranges.allSatisfy { $0.location >= 0 && $0.length > 0 && $0.location + $0.length <= s.utf16.count } }
let same = IntraDiff.compute("same", "same")
check("intra identical", same.0.isEmpty && same.1.isEmpty)
let near = IntraDiff.compute("hello old world", "hello new world")
check("intra similar", near.0 == [NSRange(location: 6, length: 3)] && near.1 == [NSRange(location: 6, length: 3)])
let far = IntraDiff.compute("abc", "xyz")
check("intra unrelated", far.0.isEmpty && far.1.isEmpty)
let la = String(repeating: "あ", count: 500) + "X" + String(repeating: "い", count: 500)
let lb = String(repeating: "あ", count: 500) + "Y" + String(repeating: "い", count: 500)
let long = IntraDiff.compute(la, lb)
check("intra long prefix suffix", long.0 == [NSRange(location: 500, length: 1)] && long.1 == [NSRange(location: 500, length: 1)] && valid(long.0, la) && valid(long.1, lb))
let g = GraphBuilder()
let a = g.add("a", ["b"]), b = g.add("b", ["c"]), c = g.add("c", [])
check("graph linear", a.node == 0 && b.node == 0 && c.node == 0 && a.segs.count == 1 && b.segs.count == 2 && c.segs.count == 1)
let m = GraphBuilder()
let merge = m.add("m", ["p", "q"]), p = m.add("p", ["root"]), q = m.add("q", ["root"]), root = m.add("root", []), reuse = m.add("new", [])
check("graph merge and lane release", merge.node == 0 && merge.segs.count == 2 && GraphRow.unpack(merge.segs[1]).to == 1 && p.node == 0 && q.node == 1 && root.node == 0 && reuse.node == 0 && q.segs.contains { GraphRow.unpack($0).kind == GraphRow.SegKind.bottom.rawValue && GraphRow.unpack($0).to == 0 })
let packed = GraphRow.unpack(GraphRow.pack(2047, 1234, .full, 255))
check("graph pack roundtrip", packed.from == 2047 && packed.to == 1234 && packed.kind == 2 && packed.color == 255)
let refs = LogLoader.parseRefs("HEAD -> main, origin/main, tag: v1, refs/heads/x, refs/remotes/origin/HEAD, refs/remotes/origin/dev", remotes: ["origin"])
check("parseRefs", refs.map { $0.name } == ["main", "x", "origin/main", "v1", "origin/dev"] && refs.map { $0.kind } == [.head, .branch, .branch, .tag, .remote])
check("parseRefs detached and empty", LogLoader.parseRefs("HEAD", remotes: []).first?.kind == .detached && LogLoader.parseRefs("", remotes: []).isEmpty)
check("splitZ", Git.splitZ(Data([97,0,0,98,0])) == ["a", "", "b"] && Git.splitZ(Data()).isEmpty && Git.splitZ(Data([97])) == ["a"])
print("Total: \(passed) PASS, \(failed) FAIL")
if failed > 0 { exit(1) }
