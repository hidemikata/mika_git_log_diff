import Foundation

/// git コマンド実行ヘルパー
enum Git {
    /// xcrun シム (/usr/bin/git) は起動ごとにオーバーヘッドがあるため、実体を優先して使う
    static let executable: String = {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/git",
            "/usr/local/bin/git",
            "/Library/Developer/CommandLineTools/usr/bin/git",
            "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
        ]
        for c in candidates where fm.isExecutableFile(atPath: c) { return c }
        return "/usr/bin/git"
    }()

    static let environment: [String: String] = {
        var e = ProcessInfo.processInfo.environment
        e["GIT_OPTIONAL_LOCKS"] = "0"
        e["GIT_TERMINAL_PROMPT"] = "0"
        e["GIT_PAGER"] = "cat"
        e["GIT_LITERAL_PATHSPECS"] = "1"   // [id].tsx や *.md を glob と解釈させない
        e["PAGER"] = "cat"
        for k in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"] { e.removeValue(forKey: k) }
        return e
    }()

    static let baseArgs = ["-c", "core.quotepath=off", "-c", "color.ui=never", "-c", "log.showSignature=false"]

    static func makeProcess(_ args: [String], repo: String) -> (Process, Pipe) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = ["-C", repo] + baseArgs + args
        p.environment = environment
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        return (p, out)
    }

    @discardableResult
    static func run(_ args: [String], repo: String) -> (data: Data, status: Int32) {
        let (p, out) = makeProcess(args, repo: repo)
        do { try p.run() } catch { return (Data(), -1) }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (d, p.terminationStatus)
    }

    static func string(_ args: [String], repo: String) -> String? {
        let r = run(args, repo: repo)
        guard r.status == 0 else { return nil }
        return String(decoding: r.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// ファイルパスを (リポジトリのトップ, トップからの相対パス) に変換。ディレクトリやリポジトリ外なら nil
    static func fileInRepo(_ path: String) -> (top: String, rel: String)? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        let dir = (path as NSString).deletingLastPathComponent
        guard let s = string(["rev-parse", "--show-toplevel", "--show-prefix"], repo: dir) else { return nil }
        let lines = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let top = lines.first, !top.isEmpty else { return nil }
        let prefix = lines.count > 1 ? lines[1] : ""
        return (top, prefix + (path as NSString).lastPathComponent)
    }

    /// 履歴の単純化を行わない本来の親コミット（hash → parents）
    static func realParents(_ hashes: [String], repo: String) -> [String: [String]] {
        guard !hashes.isEmpty else { return [:] }
        let (p, out) = makeProcess(["rev-list", "--no-walk=unsorted", "--parents", "--stdin"], repo: repo)
        let inPipe = Pipe()
        p.standardInput = inPipe
        do { try p.run() } catch { return [:] }
        let input = Data((hashes.joined(separator: "\n") + "\n").utf8)
        DispatchQueue.global(qos: .userInitiated).async {
            inPipe.fileHandleForWriting.write(input)
            try? inPipe.fileHandleForWriting.close()
        }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var r: [String: [String]] = [:]
        r.reserveCapacity(hashes.count)
        for line in String(decoding: d, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: " ").map(String.init)
            if let h = f.first { r[h] = Array(f.dropFirst()) }
        }
        return r
    }

    static func topLevel(of path: String) -> String? {
        guard let s = string(["rev-parse", "--show-toplevel"], repo: path), !s.isEmpty else { return nil }
        return s
    }

    /// 現在のブランチ名（デタッチ時は nil とハッシュ）
    static func currentBranch(repo: String) -> (name: String?, head: String?) {
        let name = string(["symbolic-ref", "--short", "-q", "HEAD"], repo: repo)
        let head = string(["rev-parse", "-q", "--verify", "HEAD"], repo: repo)
        return (name.flatMap { $0.isEmpty ? nil : $0 }, head.flatMap { $0.isEmpty ? nil : $0 })
    }

    static func remotes(repo: String) -> Set<String> {
        guard let s = string(["remote"], repo: repo) else { return [] }
        return Set(s.split(separator: "\n").map(String.init))
    }

    /// 参照の状態のシグネチャ（変化検知用）
    static func refsSignature(repo: String) -> String {
        let a = run(["show-ref", "--head"], repo: repo).data
        let b = run(["symbolic-ref", "-q", "HEAD"], repo: repo).data
        return String(decoding: a + b, as: UTF8.self)
    }

    static func changedFiles(repo: String, hash: String, parent: String?) -> [FileChange] {
        let base = ["diff-tree", "-r", "-M", "--no-commit-id", "-z"]
        let target = parent.map { [$0, hash] } ?? ["--root", hash]
        let ns = run(base + ["--name-status"] + target, repo: repo).data
        let num = run(base + ["--numstat"] + target, repo: repo).data

        let nsTok = splitZ(ns)
        var files: [FileChange] = []
        var i = 0
        while i < nsTok.count {
            let st = nsTok[i]; i += 1
            guard let c = st.first else { continue }
            if c == "R" || c == "C" {
                guard i + 1 < nsTok.count else { break }
                files.append(FileChange(status: c, oldPath: nsTok[i], path: nsTok[i + 1]))
                i += 2
            } else {
                guard i < nsTok.count else { break }
                files.append(FileChange(status: c, oldPath: nil, path: nsTok[i]))
                i += 1
            }
        }

        var stats: [String: (Int, Int)] = [:]
        let numTok = splitZ(num)
        i = 0
        while i < numTok.count {
            let parts = numTok[i].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            i += 1
            guard parts.count >= 2 else { continue }
            let a = Int(parts[0]) ?? -1, d = Int(parts[1]) ?? -1
            var path: String
            if parts.count == 3 && !parts[2].isEmpty {
                path = String(parts[2])
            } else {
                guard i + 1 < numTok.count else { break }
                path = numTok[i + 1]
                i += 2
            }
            stats[path] = (a, d)
        }
        for k in files.indices {
            if let s = stats[files[k].path] { files[k].adds = s.0; files[k].dels = s.1 }
        }
        return files
    }

    static func commitDetail(repo: String, hash: String) -> CommitDetail? {
        let r = run(["show", "-s", "--format=%an%x00%ae%x00%at%x00%cn%x00%ce%x00%ct%x00%B", hash], repo: repo)
        guard r.status == 0 else { return nil }
        let parts = r.data.split(separator: 0, maxSplits: 6, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard parts.count == 7 else { return nil }
        return CommitDetail(authorName: parts[0], authorEmail: parts[1], authorTime: Int(parts[2]) ?? 0,
                            committerName: parts[3], committerEmail: parts[4], commitTime: Int(parts[5]) ?? 0,
                            message: parts[6].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func diff(repo: String, hash: String, parent: String?, file: FileChange, context: Int) -> Data {
        var paths = [file.path]
        if let o = file.oldPath, o != file.path { paths.insert(o, at: 0) }
        let common = ["--no-color", "--no-ext-diff", "-M", "--diff-algorithm=histogram", "-U\(context)"]
        if let p = parent {
            return run(["diff"] + common + [p, hash, "--"] + paths, repo: repo).data
        } else {
            return run(["show", "--format="] + common + [hash, "--"] + paths, repo: repo).data
        }
    }

    static func splitZ(_ d: Data) -> [String] {
        var r = d.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if r.last == "" { r.removeLast() }
        return r
    }
}

struct FileChange {
    var status: Character
    var oldPath: String?
    var path: String
    var adds: Int? = nil
    var dels: Int? = nil
}

struct CommitDetail {
    var authorName: String
    var authorEmail: String
    var authorTime: Int
    var committerName: String
    var committerEmail: String
    var commitTime: Int
    var message: String
}

enum Fmt {
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f
    }()
    static let dateLong: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy/MM/dd (E) HH:mm:ss"
        return f
    }()
    static func short(_ t: Int) -> String { date.string(from: Date(timeIntervalSince1970: TimeInterval(t))) }
    static func long(_ t: Int) -> String { dateLong.string(from: Date(timeIntervalSince1970: TimeInterval(t))) }
}
