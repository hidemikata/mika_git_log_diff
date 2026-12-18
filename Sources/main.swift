import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var main: MainWindowController?
    private var openRequested = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        if main == nil && !openRequested {
            if let p = argumentPath() ?? cwdPath() ?? lastRepo() {
                DispatchQueue.global(qos: .userInitiated).async {
                    let top = Git.topLevel(of: p)
                    DispatchQueue.main.async {
                        guard self.main == nil && !self.openRequested else { return }
                        if let top = top { self.open(top) } else { self.chooseRepository() }
                    }
                }
            } else if main == nil && !openRequested {
                chooseRepository()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Finder / Dock へのフォルダのドロップ、`open -a MikaGitLogDiff <dir>`
    func application(_ application: NSApplication, open urls: [URL]) {
        openRequested = true
        guard let u = urls.first else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let top = Git.topLevel(of: u.path) else {
                DispatchQueue.main.async {
                    if self.main == nil { self.chooseRepository() }
                }
                return
            }
            DispatchQueue.main.async { self.open(top) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func open(_ repo: String) {
        UserDefaults.standard.set(repo, forKey: "LastRepository")
        if let m = main {
            if m.repo == repo { m.window?.makeKeyAndOrderFront(nil); return }
            m.window?.delegate = nil
            m.close()
        }
        let m = MainWindowController(repo: repo)
        main = m
        m.showWindow(nil)
        m.start()
    }

    private func argumentPath() -> String? {
        let args = Array(CommandLine.arguments.dropFirst())
        var i = 0
        var result: String?
        while i < args.count {
            let a = args[i]
            if a.hasPrefix("-NS") || a.hasPrefix("-Apple") { i += 2; continue }
            if a.hasPrefix("-psn_") || a.hasPrefix("-") { i += 1; continue }
            var isDir: ObjCBool = false
            let path = (a as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir) {
                result = isDir.boolValue ? path : (path as NSString).deletingLastPathComponent
                break
            }
            i += 1
        }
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
            if Git.isDubiousOwnership(path: url.path) {
                let path = url.path.replacingOccurrences(of: "'", with: "'\\''")
                alert.informativeText = "所有者が現在のユーザーと異なるため git が拒否しています。次を実行すると許可できます:\n\ngit config --global --add safe.directory '\(path)'"
            }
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
