import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var mainWC: MainWindowController?
    var prefsWC: PrefsWindowController?
    var helpWC: HelpWindowController?
    var hotKey: GlobalHotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        buildMenu()
        let wc = MainWindowController()
        mainWC = wc
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        AppState.shared.bootstrap()

        if Prefs.hotkeyEnabled {
            hotKey = GlobalHotKey { [weak self] in self?.toggleWindow() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.saveIndexSync()
    }

    func showMainWindow() {
        mainWC?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        mainWC?.window?.makeKeyAndOrderFront(nil)
    }

    func toggleWindow() {
        if NSApp.isActive, let w = mainWC?.window, w.isVisible {
            NSApp.hide(nil)
        } else {
            showMainWindow()
            if let sf = mainWC?.searchField {
                mainWC?.window?.makeFirstResponder(sf)
                sf.selectText(nil)
            }
        }
    }

    // MARK: - 菜单

    private func buildMenu() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "关于 Tout est là", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        let prefsItem = NSMenuItem(title: "设置…", action: #selector(showPrefs), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "隐藏 Tout est là", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 Tout est là", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // 文件
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "文件")
        fileItem.submenu = fileMenu
        fileMenu.addItem(mk("打开", #selector(MainWindowController.openSelection(_:)), "o"))
        fileMenu.addItem(mk("在 Finder 中显示", #selector(MainWindowController.revealSelection(_:)), "\r"))
        fileMenu.items.last?.keyEquivalentModifierMask = [.command]
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(mk("导出搜索结果…", #selector(MainWindowController.exportResults(_:)), "e"))
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(mk("移到废纸篓", #selector(MainWindowController.trashSelection(_:)), "\u{8}"))
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        // 编辑
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(mk("复制完整路径", #selector(MainWindowController.copyPaths(_:)), "C"))
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(mk("查找", #selector(MainWindowController.focusSearch(_:)), "f"))

        // 搜索
        let searchItem = NSMenuItem()
        mainMenu.addItem(searchItem)
        let searchMenu = NSMenu(title: "搜索")
        searchItem.submenu = searchMenu
        searchMenu.addItem(mkSelf("区分大小写", #selector(toggleMatchCase), "i"))
        searchMenu.addItem(mkSelf("全字匹配", #selector(toggleWholeWord), "b"))
        searchMenu.addItem(mkSelf("匹配路径", #selector(toggleMatchPath), "u"))
        searchMenu.addItem(mkSelf("正则表达式", #selector(toggleRegex), "r"))

        // 索引
        let indexItem = NSMenuItem()
        mainMenu.addItem(indexItem)
        let indexMenu = NSMenu(title: "索引")
        indexItem.submenu = indexMenu
        indexMenu.addItem(mkSelf("重建索引", #selector(rebuildIndex), ""))
        indexMenu.addItem(mk("索引统计…", #selector(MainWindowController.showStatistics(_:)), ""))

        // 帮助
        let helpItem = NSMenuItem()
        mainMenu.addItem(helpItem)
        let helpMenu = NSMenu(title: "帮助")
        helpItem.submenu = helpMenu
        helpMenu.addItem(mkSelf("搜索语法帮助", #selector(showHelp), "?"))

        NSApp.mainMenu = mainMenu
    }

    private func mk(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        return item   // target 走响应链到 MainWindowController
    }

    private func mkSelf(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    // MARK: - 搜索选项开关

    @objc func toggleMatchCase() { Prefs.matchCase.toggle(); mainWC?.runSearch() }
    @objc func toggleWholeWord() { Prefs.wholeWord.toggle(); mainWC?.runSearch() }
    @objc func toggleMatchPath() { Prefs.matchPath.toggle(); mainWC?.runSearch() }
    @objc func toggleRegex() { Prefs.useRegex.toggle(); mainWC?.runSearch() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleMatchCase): menuItem.state = Prefs.matchCase ? .on : .off
        case #selector(toggleWholeWord): menuItem.state = Prefs.wholeWord ? .on : .off
        case #selector(toggleMatchPath): menuItem.state = Prefs.matchPath ? .on : .off
        case #selector(toggleRegex): menuItem.state = Prefs.useRegex ? .on : .off
        case #selector(rebuildIndex): return !AppState.shared.scanning
        default: break
        }
        return true
    }

    // MARK: - 其他动作

    @objc func rebuildIndex() {
        AppState.shared.rebuild()
    }

    @objc func showPrefs() {
        if prefsWC == nil { prefsWC = PrefsWindowController() }
        prefsWC?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showHelp() {
        if helpWC == nil { helpWC = HelpWindowController() }
        helpWC?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
