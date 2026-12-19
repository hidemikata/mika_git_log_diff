import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var main: MainWindowController?
    private var launched = false
    private var pendingOpen: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        launched = true
        if main == nil {
            if let a = pendingOpen ?? argumentPath(), openPath(a) {
                // 引数のフォルダ／ファイルを開いた
            } else if let p = cwdPath() ?? lastRepo(), let top = Git.topLevel(of: p) {
                open(top)
            } else {
                chooseRepository()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Finder / Dock へのドロップ、`open -a MikaGitLogDiff <dir|file>`
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let u = urls.first else { return }
        if !launched {
            pendingOpen = u.path   // 起動時は applicationDidFinishLaunching で開く
            return
        }
        _ = openPath(u.path)
    }

    /// フォルダならそのリポジトリを、ファイルならそのファイルを変更したコミットだけを表示する
    @discardableResult
    func openPath(_ path: String) -> Bool {
        if let f = Git.fileInRepo(path) {
            open(f.top, filter: f.rel)
            return true
        }
        guard let top = Git.topLevel(of: path) else { return false }
        open(top)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func open(_ repo: String, filter: String? = nil) {
        UserDefaults.standard.set(repo, forKey: "LastRepository")
        if let m = main {
            if m.repo == repo {
                m.setFilter(filter)
                m.window?.makeKeyAndOrderFront(nil)
                return
            }
            m.window?.delegate = nil
            m.shutdown()
            m.close()
        }
        let m = MainWindowController(repo: repo)
        main = m
        m.showWindow(nil)
        m.setFilter(filter, reload: false)
        m.start()
    }

    private func argumentPath() -> String? {
        var args = Array(CommandLine.arguments.dropFirst())
        var i = 0
        var result: String?
        while i < args.count {
            let a = args[i]
            if a.hasPrefix("-NS") || a.hasPrefix("-Apple") { i += 2; continue }
            if a.hasPrefix("-psn_") || a.hasPrefix("-") { i += 1; continue }
            var isDir: ObjCBool = false
            let path = (a as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir) {
                result = path
                break
            }
            i += 1
        }
        args.removeAll()
        return result
    }

    private func cwdPath() -> String? {
        let cwd = FileManager.default.currentDirectoryPath
        return cwd == "/" ? nil : cwd
    }

    private func lastRepo() -> String? {
        guard let p = UserDefaults.standard.string(forKey: "LastRepository"),
              FileManager.default.fileExists(atPath: p) else { return nil }
        return p
    }

    private func chooseRepository() {
        while true {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.message = "表示する Git リポジトリのフォルダを選択してください"
            panel.prompt = "開く"
            guard panel.runModal() == .OK, let url = panel.url else { NSApp.terminate(nil); return }
            if let top = Git.topLevel(of: url.path) { open(top); return }
            let alert = NSAlert()
            alert.messageText = "Git リポジトリではありません"
            alert.informativeText = url.path
            alert.runModal()
        }
    }

    @objc func reload(_ sender: Any?) { main?.reload() }

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "MikaGitLogDiff について", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "MikaGitLogDiff を隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let other = appMenu.addItem(withTitle: "ほかを隠す", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        other.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "MikaGitLogDiff を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "編集")
        editMenu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "表示")
        let r = viewMenu.addItem(withTitle: "再読み込み", action: #selector(reload(_:)), keyEquivalent: "r")
        r.target = self
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        let winItem = NSMenuItem()
        let winMenu = NSMenu(title: "ウインドウ")
        winMenu.addItem(withTitle: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = winMenu
        mainMenu.addItem(winItem)
        NSApp.windowsMenu = winMenu

        NSApp.mainMenu = mainMenu
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
