import AppKit
import UniformTypeIdentifiers

/// Results table: Return opens the selection
final class ResultsTableView: NSTableView {
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {   // Return / Enter
            if event.modifierFlags.contains(.command) {
                (delegate as? MainWindowController)?.revealSelection(nil)
            } else {
                (delegate as? MainWindowController)?.openSelection(nil)
            }
            return
        }
        super.keyDown(with: event)
    }
}

final class MainWindowController: NSWindowController, NSWindowDelegate,
                                  NSTableViewDataSource, NSTableViewDelegate,
                                  NSSearchFieldDelegate {

    let searchField = NSSearchField()
    let filterPopup = NSPopUpButton()
    let tableView = ResultsTableView()
    let statusLabel = NSTextField(labelWithString: "")
    let progress = NSProgressIndicator()
    let fdaBanner = NSView()
    let fdaLabel = NSTextField(labelWithString: "")
    let fdaButton = NSButton(title: "", target: nil, action: nil)

    // Data currently on display (snapshot + results; rendering never touches the live index)
    var snap: IndexSnapshot?
    var results: [Int32] = []
    var stats = SearchStats()
    var sortKey: SortKey = .name
    var sortAscending = true
    /// The index instance the indices in `results` belong to (rebuilds swap the
    /// instance; this prevents stale indices from being misapplied)
    private var displayIndex: FileIndex?
    private var lastSearchMutations: UInt64 = 0
    private var needsRefreshOnShow = false

    private var scanTimer: Timer?
    private var iconCache: [String: NSImage] = [:]
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f
    }()
    private static let sizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()
    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 660),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "Tout est là"
        win.minSize = NSSize(width: 640, height: 360)
        win.center()
        win.setFrameAutosaveName("MainWindow")
        self.init(window: win)
        win.delegate = self
        buildUI()
        observeIndex()
        runSearch()
    }

    // MARK: - UI construction

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // Search field
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = S.searchPlaceholder
        searchField.delegate = self
        searchField.sendsWholeSearchString = false
        searchField.font = NSFont.systemFont(ofSize: 15)

        // Type filter
        filterPopup.translatesAutoresizingMaskIntoConstraints = false
        for f in TypeFilter.allCases {
            filterPopup.addItem(withTitle: f.displayName)
            filterPopup.lastItem?.representedObject = f
        }
        filterPopup.target = self
        filterPopup.action = #selector(filterChanged)

        // Full Disk Access banner
        fdaBanner.translatesAutoresizingMaskIntoConstraints = false
        fdaBanner.wantsLayer = true
        fdaBanner.layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.18).cgColor
        fdaLabel.translatesAutoresizingMaskIntoConstraints = false
        fdaLabel.font = NSFont.systemFont(ofSize: 12)
        fdaLabel.stringValue = S.fdaBanner
        fdaButton.title = S.fdaOpenSettings
        fdaButton.target = self
        fdaButton.action = #selector(openFDASettings)
        fdaButton.translatesAutoresizingMaskIntoConstraints = false
        fdaButton.bezelStyle = .rounded
        fdaButton.controlSize = .small
        fdaBanner.addSubview(fdaLabel)
        fdaBanner.addSubview(fdaButton)
        NSLayoutConstraint.activate([
            fdaLabel.leadingAnchor.constraint(equalTo: fdaBanner.leadingAnchor, constant: 12),
            fdaLabel.centerYAnchor.constraint(equalTo: fdaBanner.centerYAnchor),
            fdaButton.trailingAnchor.constraint(equalTo: fdaBanner.trailingAnchor, constant: -12),
            fdaButton.centerYAnchor.constraint(equalTo: fdaBanner.centerYAnchor),
        ])
        fdaBanner.isHidden = AppState.hasFullDiskAccess()

        // Table columns
        func makeColumn(_ id: String, _ title: String, _ width: CGFloat, sortable: Bool = true) -> NSTableColumn {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            col.minWidth = 60
            if sortable {
                col.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            }
            return col
        }
        tableView.addTableColumn(makeColumn("name", S.colName, 320))
        tableView.addTableColumn(makeColumn("path", S.colPath, 380))
        tableView.addTableColumn(makeColumn("size", S.colSize, 90))
        tableView.addTableColumn(makeColumn("mtime", S.colDate, 140))
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 20
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.doubleAction = #selector(openSelection)
        tableView.target = self
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]

        rebuildContextMenu()

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true

        // Status bar
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.style = .spinning
        progress.controlSize = .small
        progress.isHidden = true

        content.addSubview(searchField)
        content.addSubview(filterPopup)
        content.addSubview(fdaBanner)
        content.addSubview(scroll)
        content.addSubview(statusLabel)
        content.addSubview(progress)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: filterPopup.leadingAnchor, constant: -8),
            filterPopup.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            filterPopup.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            filterPopup.widthAnchor.constraint(equalToConstant: 120),

            fdaBanner.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            fdaBanner.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            fdaBanner.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            fdaBanner.heightAnchor.constraint(equalToConstant: AppState.hasFullDiskAccess() ? 0 : 32),

            scroll.topAnchor.constraint(equalTo: fdaBanner.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),

            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: progress.leadingAnchor, constant: -8),
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -6),
            progress.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            progress.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),
        ])

        window?.initialFirstResponder = searchField
    }

    private func rebuildContextMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: S.open, action: #selector(openSelection), keyEquivalent: "")
        menu.addItem(withTitle: S.revealInFinder, action: #selector(revealSelection), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: S.copy, action: #selector(copyFiles), keyEquivalent: "")
        menu.addItem(withTitle: S.copyFullPath, action: #selector(copyPaths), keyEquivalent: "")
        menu.addItem(withTitle: S.copyName, action: #selector(copyNames), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: S.moveToTrash, action: #selector(trashSelection), keyEquivalent: "")
        for item in menu.items { item.target = self }
        tableView.menu = menu
    }

    /// Refresh all visible copy immediately after a language switch
    func applyLanguage() {
        searchField.placeholderString = S.searchPlaceholder
        fdaLabel.stringValue = S.fdaBanner
        fdaButton.title = S.fdaOpenSettings
        for col in tableView.tableColumns {
            switch col.identifier.rawValue {
            case "name": col.title = S.colName
            case "path": col.title = S.colPath
            case "size": col.title = S.colSize
            case "mtime": col.title = S.colDate
            default: break
            }
        }
        for item in filterPopup.itemArray {
            if let f = item.representedObject as? TypeFilter { item.title = f.displayName }
        }
        rebuildContextMenu()
        updateStatus()
    }

    private func observeIndex() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: .telIndexStarted, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.progress.isHidden = false
            self.progress.startAnimation(nil)
            self.scanTimer?.invalidate()
            self.scanTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.updateStatusScanning()
                self?.runSearch()   // refresh results live while scanning
            }
        }
        nc.addObserver(forName: .telIndexFinished, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.scanTimer?.invalidate()
            self.scanTimer = nil
            self.progress.stopAnimation(nil)
            self.progress.isHidden = true
            self.runSearch()
        }
        nc.addObserver(forName: .telIndexChanged, object: nil, queue: .main) { [weak self] _ in
            self?.indexChanged()
        }
    }

    // MARK: - Searching

    var currentOptions: GlobalSearchOptions {
        GlobalSearchOptions(matchCase: Prefs.matchCase, wholeWord: Prefs.wholeWord,
                            matchPath: Prefs.matchPath, useRegex: Prefs.useRegex)
    }

    var currentFilter: TypeFilter {
        (filterPopup.selectedItem?.representedObject as? TypeFilter) ?? .everything
    }

    func runSearch() {
        let text = searchField.stringValue
        let state = AppState.shared
        let searchIndex = state.index
        state.engine.search(index: searchIndex, text: text, options: currentOptions,
                            filter: currentFilter, sortKey: sortKey, ascending: sortAscending) {
            [weak self] snap, results, stats in
            guard let self else { return }
            // Preserve the selection (indices are only comparable within the same index instance)
            var selectedIds: Set<Int32> = []
            if self.displayIndex === searchIndex {
                selectedIds = Set(self.tableView.selectedRowIndexes.compactMap {
                    $0 < self.results.count ? self.results[$0] : nil
                })
            }
            self.displayIndex = searchIndex
            self.lastSearchMutations = snap.mutations
            self.snap = snap
            self.results = results
            self.stats = stats
            self.tableView.reloadData()
            if !selectedIds.isEmpty {
                var sel = IndexSet()
                for (row, id) in results.enumerated() where selectedIds.contains(id) { sel.insert(row) }
                self.tableView.selectRowIndexes(sel, byExtendingSelection: false)
            }
            self.updateStatus()
            self.updateTitle(query: text)
        }
    }

    /// Refresh the current search when the index changes incrementally
    /// (deferred to the next show if the window is hidden)
    private func indexChanged() {
        guard AppState.shared.index.snapshot().mutations != lastSearchMutations else { return }
        if window?.isVisible == true {
            runSearch()
        } else {
            needsRefreshOnShow = true
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if needsRefreshOnShow {
            needsRefreshOnShow = false
            runSearch()
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        runSearch()
    }

    @objc func filterChanged() {
        runSearch()
    }

    private func updateTitle(query: String) {
        let t = query.trimmingCharacters(in: .whitespaces)
        window?.title = t.isEmpty ? "Tout est là" : "\(t) - Tout est là"
    }

    private func updateStatusScanning() {
        let n = AppState.shared.index.count
        let ns = Self.numberFormatter.string(from: NSNumber(value: n)) ?? "\(n)"
        statusLabel.stringValue = S.statusIndexing(ns)
    }

    private func updateStatus() {
        if AppState.shared.scanning {
            updateStatusScanning()
            return
        }
        let total = Self.numberFormatter.string(from: NSNumber(value: stats.totalObjects)) ?? ""
        let found = Self.numberFormatter.string(from: NSNumber(value: stats.resultCount)) ?? ""
        var s = S.statusObjects(total)
        if !searchField.stringValue.isEmpty || currentFilter != .everything {
            s += S.statusMatched(found, String(format: "%.1f", stats.elapsedMs))
        } else {
            s += S.statusItems(found)
        }
        let dur = AppState.shared.lastScanDuration
        if dur > 0 {
            s += S.statusIndexTime(String(format: "%.0f", dur))
        }
        statusLabel.stringValue = s
    }

    // MARK: - Table data source

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let snap = snap, row < results.count, let colID = tableColumn?.identifier.rawValue else { return nil }
        let idx = results[row]

        let reuseID = NSUserInterfaceItemIdentifier("cell_" + colID)
        var cell = tableView.makeView(withIdentifier: reuseID, owner: nil) as? NSTableCellView
        if cell == nil {
            cell = NSTableCellView()
            cell!.identifier = reuseID
            let tf = NSTextField(labelWithString: "")
            tf.translatesAutoresizingMaskIntoConstraints = false
            tf.font = NSFont.systemFont(ofSize: 12)
            tf.lineBreakMode = .byTruncatingMiddle
            cell!.addSubview(tf)
            cell!.textField = tf
            if colID == "name" {
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                cell!.addSubview(iv)
                cell!.imageView = iv
                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 2),
                    iv.centerYAnchor.constraint(equalTo: cell!.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 16),
                    iv.heightAnchor.constraint(equalToConstant: 16),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 5),
                    tf.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -2),
                    tf.centerYAnchor.constraint(equalTo: cell!.centerYAnchor),
                ])
            } else {
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 2),
                    tf.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -2),
                    tf.centerYAnchor.constraint(equalTo: cell!.centerYAnchor),
                ])
            }
        }

        switch colID {
        case "name":
            cell!.textField?.stringValue = snap.nameString(idx)
            cell!.imageView?.image = icon(for: idx, snap: snap)
        case "path":
            cell!.textField?.stringValue = snap.parentPathString(of: idx)
            cell!.textField?.textColor = .secondaryLabelColor
        case "size":
            if snap.isDir(idx) {
                cell!.textField?.stringValue = "—"
                cell!.textField?.textColor = .tertiaryLabelColor
            } else {
                cell!.textField?.stringValue = Self.sizeFormatter.string(fromByteCount: snap.sizes[Int(idx)])
                cell!.textField?.textColor = .labelColor
            }
            cell!.textField?.alignment = .right
        case "mtime":
            let t = snap.mtimes[Int(idx)]
            cell!.textField?.stringValue = t > 0 ? Self.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(t))) : ""
            cell!.textField?.textColor = .secondaryLabelColor
        default:
            break
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let d = tableView.sortDescriptors.first, let key = d.key else { return }
        sortKey = SortKey(rawValue: key) ?? .name
        sortAscending = d.ascending
        runSearch()
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard let snap = snap, row < results.count else { return nil }
        return NSURL(fileURLWithPath: snap.pathString(of: results[row]))
    }

    private func icon(for idx: Int32, snap: IndexSnapshot) -> NSImage {
        let key: String
        let ws = NSWorkspace.shared
        if snap.isDir(idx) {
            key = "//folder"
        } else {
            let ext = String(decoding: snap.lowerExtBytes(of: idx), as: UTF8.self)
            key = ext.isEmpty ? "//file" : ext
        }
        if let img = iconCache[key] { return img }
        let img: NSImage
        switch key {
        case "//folder": img = ws.icon(for: .folder)
        case "//file": img = ws.icon(for: .data)
        default: img = ws.icon(for: UTType(filenameExtension: key) ?? .data)
        }
        img.size = NSSize(width: 16, height: 16)
        iconCache[key] = img
        return img
    }

    // MARK: - Selection paths

    private func selectedPaths() -> [String] {
        guard let snap = snap else { return [] }
        var rows = tableView.selectedRowIndexes
        let clicked = tableView.clickedRow
        if clicked >= 0 && !rows.contains(clicked) {
            rows = IndexSet(integer: clicked)
        }
        return rows.compactMap { $0 < results.count ? snap.pathString(of: results[$0]) : nil }
    }

    // MARK: - Actions

    @objc func openSelection(_ sender: Any?) {
        for p in selectedPaths() {
            NSWorkspace.shared.open(URL(fileURLWithPath: p))
        }
    }

    @objc func revealSelection(_ sender: Any?) {
        let urls = selectedPaths().map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    @objc func copyPaths(_ sender: Any?) {
        let ps = selectedPaths()
        guard !ps.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(ps.joined(separator: "\n"), forType: .string)
    }

    @objc func copyNames(_ sender: Any?) {
        let ns = selectedPaths().map { ($0 as NSString).lastPathComponent }
        guard !ns.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(ns.joined(separator: "\n"), forType: .string)
    }

    @objc func copyFiles(_ sender: Any?) {
        let urls = selectedPaths().map { NSURL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls)
    }

    @objc func trashSelection(_ sender: Any?) {
        guard let snap = snap, let liveIndex = displayIndex else { return }
        var rows = tableView.selectedRowIndexes
        let clicked = tableView.clickedRow
        if clicked >= 0 && !rows.contains(clicked) { rows = IndexSet(integer: clicked) }
        let entries: [(Int32, String)] = rows.compactMap {
            $0 < results.count ? (results[$0], snap.pathString(of: results[$0])) : nil
        }
        guard !entries.isEmpty else { return }

        let alert = NSAlert()
        alert.messageText = S.trashConfirmTitle
        alert.informativeText = S.trashConfirmMessage(entries.count)
        alert.addButton(withTitle: S.trashConfirmOK)
        alert.addButton(withTitle: S.cancel)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        var failed = 0
        for (idx, path) in entries {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
                // Remove from the index immediately instead of waiting for the
                // asynchronous FSEvents reconciliation
                liveIndex.markDeadSubtree(idx)
            } catch {
                failed += 1
            }
        }
        runSearch()   // the result list updates instantly
        if failed > 0 {
            let fa = NSAlert()
            fa.alertStyle = .warning
            fa.messageText = S.trashFailedTitle
            fa.informativeText = S.trashFailedMessage(failed)
            fa.runModal()
        }
    }

    @objc func focusSearch(_ sender: Any?) {
        window?.makeFirstResponder(searchField)
    }

    @objc func openFDASettings(_ sender: Any?) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Export

    @objc func exportResults(_ sender: Any?) {
        guard let snap = snap else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.nameFieldStringValue = S.exportDefaultName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let isCSV = url.pathExtension.lowercased() == "csv"
        var out = isCSV ? S.exportCSVHeader + "\n" : ""
        let localResults = results
        for idx in localResults {
            let name = snap.nameString(idx)
            let path = snap.pathString(of: idx)
            if isCSV {
                let size = snap.isDir(idx) ? "" : String(snap.sizes[Int(idx)])
                let date = Self.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(snap.mtimes[Int(idx)])))
                func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                out += "\(q(name)),\(q(path)),\(size),\(date)\n"
            } else {
                out += path + "\n"
            }
        }
        try? out.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Statistics

    @objc func showStatistics(_ sender: Any?) {
        let s = AppState.shared.index.snapshot()
        var files = 0, dirs = 0
        for i in 0..<s.count where s.flags[i] & (EFlag.dead | EFlag.root) == 0 {
            if s.flags[i] & EFlag.dir != 0 { dirs += 1 } else { files += 1 }
        }
        let nf = Self.numberFormatter
        func fmt(_ n: Int) -> String { nf.string(from: NSNumber(value: n)) ?? "\(n)" }
        let alert = NSAlert()
        alert.messageText = S.statsTitle
        alert.informativeText = S.statsBody(fmt(files), fmt(dirs), fmt(files + dirs), fmt(AppState.shared.deniedDirs))
        alert.runModal()
    }

    // MARK: - Hide/summon (the index stays resident, like Everything)

    private var wasFullScreen = false
    private var hideAfterExitFullScreen = false

    /// Hide the window. In fullscreen we must exit fullscreen first, otherwise
    /// an empty fullscreen Space is left behind (black screen); the fullscreen
    /// state is remembered and restored on the next summon.
    func hideToBackground() {
        guard let w = window else { return }
        if w.styleMask.contains(.fullScreen) {
            wasFullScreen = true
            hideAfterExitFullScreen = true
            w.toggleFullScreen(nil)   // hidden in windowDidExitFullScreen once the exit animation ends
        } else {
            wasFullScreen = false
            w.orderOut(nil)
        }
    }

    /// Summon the window, restoring the fullscreen/windowed state it had before hiding
    func present() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if wasFullScreen, let w = window, !w.styleMask.contains(.fullScreen) {
            w.toggleFullScreen(nil)
        }
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if hideAfterExitFullScreen {
            hideAfterExitFullScreen = false
            window?.orderOut(nil)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hideToBackground()
        return false   // hide instead of quitting
    }
}
