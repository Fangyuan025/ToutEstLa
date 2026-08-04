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

        NotificationCenter.default.addObserver(forName: .telLanguageChanged, object: nil, queue: .main) {
            [weak self] _ in
            self?.buildMenu()
            self?.mainWC?.applyLanguage()
        }

        if let mode = ProcessInfo.processInfo.environment["TEL_UITEST"] {
            if mode == "about" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.showAbout() }
            } else {
                runFullScreenUITest()
            }
        }
    }

    /// Self-driving UI smoke test: close/summon behavior in fullscreen and
    /// windowed states (runs when TEL_UITEST=1)
    private func runFullScreenUITest() {
        func at(_ sec: Double, _ block: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + sec, execute: block)
        }
        func fail(_ msg: String) {
            print("UITEST FAIL: \(msg)")
            exit(1)
        }
        at(2) { self.mainWC?.window?.toggleFullScreen(nil) }
        at(6) {
            guard let w = self.mainWC?.window, w.styleMask.contains(.fullScreen) else { return fail("did not enter fullscreen") }
            self.mainWC?.hideToBackground()   // equivalent to clicking the red close button
        }
        at(10) {
            guard let w = self.mainWC?.window else { return fail("window lost") }
            if w.isVisible || w.styleMask.contains(.fullScreen) { return fail("not hidden properly after fullscreen close (black-screen hazard)") }
            print("UITEST: fullscreen close → exited fullscreen and hid ✓")
            self.showMainWindow()
        }
        at(15) {
            guard let w = self.mainWC?.window, w.isVisible, w.styleMask.contains(.fullScreen) else {
                return fail("fullscreen not restored after summon")
            }
            print("UITEST: summon → fullscreen restored ✓")
            w.toggleFullScreen(nil)           // manually return to windowed mode
        }
        at(19) {
            guard let w = self.mainWC?.window, !w.styleMask.contains(.fullScreen) else { return fail("did not exit fullscreen") }
            self.mainWC?.hideToBackground()   // red close button in windowed mode
        }
        at(21) {
            guard let w = self.mainWC?.window, !w.isVisible else { return fail("not hidden after windowed close") }
            self.showMainWindow()
        }
        at(23) {
            guard let w = self.mainWC?.window, w.isVisible, !w.styleMask.contains(.fullScreen) else {
                return fail("wrong state after windowed summon")
            }
            print("UITEST: windowed close/summon → stays windowed ✓")
            print("UITEST PASS")
            exit(0)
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
        mainWC?.present()
    }

    func toggleWindow() {
        if NSApp.isActive, let w = mainWC?.window, w.isVisible {
            mainWC?.hideToBackground()
        } else {
            showMainWindow()
            if let sf = mainWC?.searchField {
                mainWC?.window?.makeFirstResponder(sf)
                sf.selectText(nil)
            }
        }
    }

    // MARK: - Menus

    private func buildMenu() {
        let mainMenu = NSMenu()

        // Application menu
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(mkSelf(S.menuAbout, #selector(showAbout), ""))
        appMenu.addItem(NSMenuItem.separator())
        let prefsItem = NSMenuItem(title: S.menuSettings, action: #selector(showPrefs), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: S.menuHide, action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: S.menuQuit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // File
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: S.menuFile)
        fileItem.submenu = fileMenu
        fileMenu.addItem(mk(S.open, #selector(MainWindowController.openSelection(_:)), "o"))
        fileMenu.addItem(mk(S.revealInFinder, #selector(MainWindowController.revealSelection(_:)), "\r"))
        fileMenu.items.last?.keyEquivalentModifierMask = [.command]
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(mk(S.menuExport, #selector(MainWindowController.exportResults(_:)), "e"))
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(mk(S.moveToTrash, #selector(MainWindowController.trashSelection(_:)), "\u{8}"))
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: S.menuCloseWindow, action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        // Edit
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: S.menuEdit)
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: S.menuUndo, action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: S.menuRedo, action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: S.menuCut, action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: S.menuCopy, action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(mk(S.copyFullPath, #selector(MainWindowController.copyPaths(_:)), "C"))
        editMenu.addItem(withTitle: S.menuPaste, action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: S.menuSelectAll, action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(mk(S.menuFind, #selector(MainWindowController.focusSearch(_:)), "f"))

        // Search
        let searchItem = NSMenuItem()
        mainMenu.addItem(searchItem)
        let searchMenu = NSMenu(title: S.menuSearch)
        searchItem.submenu = searchMenu
        searchMenu.addItem(mkSelf(S.menuMatchCase, #selector(toggleMatchCase), "i"))
        searchMenu.addItem(mkSelf(S.menuWholeWord, #selector(toggleWholeWord), "b"))
        searchMenu.addItem(mkSelf(S.menuMatchPath, #selector(toggleMatchPath), "u"))
        searchMenu.addItem(mkSelf(S.menuRegex, #selector(toggleRegex), "r"))

        // Index
        let indexItem = NSMenuItem()
        mainMenu.addItem(indexItem)
        let indexMenu = NSMenu(title: S.menuIndex)
        indexItem.submenu = indexMenu
        indexMenu.addItem(mkSelf(S.menuRebuildIndex, #selector(rebuildIndex), ""))
        indexMenu.addItem(mk(S.menuStats, #selector(MainWindowController.showStatistics(_:)), ""))

        // Help
        let helpItem = NSMenuItem()
        mainMenu.addItem(helpItem)
        let helpMenu = NSMenu(title: S.menuHelp)
        helpItem.submenu = helpMenu
        helpMenu.addItem(mkSelf(S.menuSyntaxHelp, #selector(showHelp), "?"))

        NSApp.mainMenu = mainMenu
    }

    private func mk(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        return item   // target resolves via the responder chain to MainWindowController
    }

    private func mkSelf(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    // MARK: - Search option toggles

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

    // MARK: - Other actions

    @objc func rebuildIndex() {
        AppState.shared.rebuild()
    }

    /// Custom About panel: tagline and copyright follow the app language, with
    /// a link to the repository
    @objc func showAbout() {
        let credits = NSMutableAttributedString(
            string: S.aboutTagline + "\n",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])
        credits.append(NSAttributedString(
            string: "github.com/Fangyuan025/ToutEstLa",
            attributes: [.link: URL(string: "https://github.com/Fangyuan025/ToutEstLa")!,
                         .font: NSFont.systemFont(ofSize: 11)]))
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        credits.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): S.aboutCopyright,
        ])
        NSApp.activate(ignoringOtherApps: true)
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
