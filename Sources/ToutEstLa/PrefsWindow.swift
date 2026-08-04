import AppKit

final class PrefsWindowController: NSWindowController, NSTableViewDataSource {
    private let langLabel = NSTextField(labelWithString: "")
    private let langPopup = NSPopUpButton()
    private let hotkeyCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let externalCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let excludesLabel = NSTextField(labelWithString: "")
    private let excludesTable = NSTableView()
    private let addBtn = NSButton(title: "", target: nil, action: nil)
    private let removeBtn = NSButton(title: "", target: nil, action: nil)
    private let rebuildBtn = NSButton(title: "", target: nil, action: nil)
    private let note = NSTextField(wrappingLabelWithString: "")
    private var excludes: [String] = Prefs.userExcludes

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 470),
                           styleMask: [.titled, .closable],
                           backing: .buffered, defer: false)
        win.center()
        self.init(window: win)
        buildUI()
        applyLanguage()
        NotificationCenter.default.addObserver(forName: .telLanguageChanged, object: nil, queue: .main) {
            [weak self] _ in
            self?.applyLanguage()
        }
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        langLabel.translatesAutoresizingMaskIntoConstraints = false
        langPopup.translatesAutoresizingMaskIntoConstraints = false
        langPopup.target = self
        langPopup.action = #selector(languageChanged)

        hotkeyCheck.translatesAutoresizingMaskIntoConstraints = false
        hotkeyCheck.state = Prefs.hotkeyEnabled ? .on : .off
        hotkeyCheck.target = self
        hotkeyCheck.action = #selector(hotkeyToggled)

        externalCheck.translatesAutoresizingMaskIntoConstraints = false
        externalCheck.state = Prefs.includeExternalVolumes ? .on : .off
        externalCheck.target = self
        externalCheck.action = #selector(externalToggled)

        excludesLabel.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        col.width = 420
        excludesTable.addTableColumn(col)
        excludesTable.dataSource = self
        excludesTable.headerView = nil
        excludesTable.rowHeight = 20

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = excludesTable
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        addBtn.translatesAutoresizingMaskIntoConstraints = false
        addBtn.target = self
        addBtn.action = #selector(addExclude)
        removeBtn.translatesAutoresizingMaskIntoConstraints = false
        removeBtn.target = self
        removeBtn.action = #selector(removeExclude)

        rebuildBtn.translatesAutoresizingMaskIntoConstraints = false
        rebuildBtn.target = self
        rebuildBtn.action = #selector(applyAndRebuild)
        rebuildBtn.keyEquivalent = "\r"

        note.translatesAutoresizingMaskIntoConstraints = false
        note.font = NSFont.systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor

        for v in [langLabel, langPopup, hotkeyCheck, externalCheck, excludesLabel,
                  scroll, addBtn, removeBtn, rebuildBtn, note] {
            content.addSubview(v)
        }

        NSLayoutConstraint.activate([
            langLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            langLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            langPopup.centerYAnchor.constraint(equalTo: langLabel.centerYAnchor),
            langPopup.leadingAnchor.constraint(equalTo: langLabel.trailingAnchor, constant: 8),
            langPopup.widthAnchor.constraint(equalToConstant: 160),

            hotkeyCheck.topAnchor.constraint(equalTo: langLabel.bottomAnchor, constant: 14),
            hotkeyCheck.leadingAnchor.constraint(equalTo: langLabel.leadingAnchor),

            externalCheck.topAnchor.constraint(equalTo: hotkeyCheck.bottomAnchor, constant: 10),
            externalCheck.leadingAnchor.constraint(equalTo: langLabel.leadingAnchor),

            excludesLabel.topAnchor.constraint(equalTo: externalCheck.bottomAnchor, constant: 18),
            excludesLabel.leadingAnchor.constraint(equalTo: langLabel.leadingAnchor),

            scroll.topAnchor.constraint(equalTo: excludesLabel.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.heightAnchor.constraint(equalToConstant: 150),

            addBtn.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            addBtn.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            removeBtn.centerYAnchor.constraint(equalTo: addBtn.centerYAnchor),
            removeBtn.leadingAnchor.constraint(equalTo: addBtn.trailingAnchor, constant: 8),

            note.topAnchor.constraint(equalTo: addBtn.bottomAnchor, constant: 14),
            note.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            note.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),

            rebuildBtn.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 14),
            rebuildBtn.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            rebuildBtn.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16),
        ])
    }

    /// Refresh all copy in this window (initially and on language switch)
    private func applyLanguage() {
        window?.title = S.prefsTitle
        langLabel.stringValue = S.prefsLanguage
        hotkeyCheck.title = S.prefsHotkey
        externalCheck.title = S.prefsExternal
        excludesLabel.stringValue = S.prefsExcludes
        addBtn.title = S.prefsAdd
        removeBtn.title = S.prefsRemove
        rebuildBtn.title = S.prefsApplyRebuild
        note.stringValue = S.prefsNote

        langPopup.removeAllItems()
        langPopup.addItem(withTitle: S.prefsLangSystem)
        langPopup.lastItem?.representedObject = AppLanguage.system
        langPopup.addItem(withTitle: "简体中文")
        langPopup.lastItem?.representedObject = AppLanguage.zhHans
        langPopup.addItem(withTitle: "English")
        langPopup.lastItem?.representedObject = AppLanguage.en
        for item in langPopup.itemArray where (item.representedObject as? AppLanguage) == L10n.preference {
            langPopup.select(item)
        }
    }

    @objc private func languageChanged() {
        guard let lang = langPopup.selectedItem?.representedObject as? AppLanguage else { return }
        L10n.preference = lang
        L10n.apply()
    }

    @objc private func hotkeyToggled() {
        Prefs.hotkeyEnabled = hotkeyCheck.state == .on
    }

    @objc private func externalToggled() {
        Prefs.includeExternalVolumes = externalCheck.state == .on
    }

    @objc private func addExclude() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let p = url.path
            if !excludes.contains(p) { excludes.append(p) }
        }
        Prefs.userExcludes = excludes
        excludesTable.reloadData()
    }

    @objc private func removeExclude() {
        let row = excludesTable.selectedRow
        guard row >= 0, row < excludes.count else { return }
        excludes.remove(at: row)
        Prefs.userExcludes = excludes
        excludesTable.reloadData()
    }

    @objc private func applyAndRebuild() {
        Prefs.userExcludes = excludes
        AppState.shared.rebuild()
        window?.close()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { excludes.count }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        excludes[row]
    }
}

final class HelpWindowController: NSWindowController {
    private let textView = NSTextView()

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 620),
                           styleMask: [.titled, .closable, .resizable],
                           backing: .buffered, defer: false)
        win.center()
        self.init(window: win)

        let scroll = NSScrollView(frame: win.contentView!.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        textView.frame = scroll.bounds
        textView.isEditable = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 16, height: 16)
        textView.autoresizingMask = [.width]
        scroll.documentView = textView
        win.contentView?.addSubview(scroll)

        applyLanguage()
        NotificationCenter.default.addObserver(forName: .telLanguageChanged, object: nil, queue: .main) {
            [weak self] _ in
            self?.applyLanguage()
        }
    }

    private func applyLanguage() {
        window?.title = S.helpTitle
        textView.string = S.helpText
    }
}
