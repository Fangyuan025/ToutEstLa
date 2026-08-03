import AppKit

final class PrefsWindowController: NSWindowController, NSTableViewDataSource {
    private let hotkeyCheck = NSButton(checkboxWithTitle: "启用全局热键 ⌥ + 空格 呼出窗口(需重启应用生效)", target: nil, action: nil)
    private let externalCheck = NSButton(checkboxWithTitle: "索引外置卷(/Volumes 下的磁盘)", target: nil, action: nil)
    private let excludesTable = NSTableView()
    private var excludes: [String] = Prefs.userExcludes

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                           styleMask: [.titled, .closable],
                           backing: .buffered, defer: false)
        win.title = "设置"
        win.center()
        self.init(window: win)
        buildUI()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        hotkeyCheck.translatesAutoresizingMaskIntoConstraints = false
        hotkeyCheck.state = Prefs.hotkeyEnabled ? .on : .off
        hotkeyCheck.target = self
        hotkeyCheck.action = #selector(hotkeyToggled)

        externalCheck.translatesAutoresizingMaskIntoConstraints = false
        externalCheck.state = Prefs.includeExternalVolumes ? .on : .off
        externalCheck.target = self
        externalCheck.action = #selector(externalToggled)

        let excludesLabel = NSTextField(labelWithString: "排除下列文件夹(不参与索引):")
        excludesLabel.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        col.title = "路径"
        col.width = 400
        excludesTable.addTableColumn(col)
        excludesTable.dataSource = self
        excludesTable.headerView = nil
        excludesTable.rowHeight = 20

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = excludesTable
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let addBtn = NSButton(title: "＋ 添加…", target: self, action: #selector(addExclude))
        addBtn.translatesAutoresizingMaskIntoConstraints = false
        let removeBtn = NSButton(title: "－ 移除", target: self, action: #selector(removeExclude))
        removeBtn.translatesAutoresizingMaskIntoConstraints = false

        let rebuildBtn = NSButton(title: "应用并重建索引", target: self, action: #selector(applyAndRebuild))
        rebuildBtn.translatesAutoresizingMaskIntoConstraints = false
        rebuildBtn.keyEquivalent = "\r"

        let note = NSTextField(wrappingLabelWithString: "提示:更改外置卷或排除项后需重建索引才会生效。")
        note.translatesAutoresizingMaskIntoConstraints = false
        note.font = NSFont.systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor

        for v in [hotkeyCheck, externalCheck, excludesLabel, scroll, addBtn, removeBtn, rebuildBtn, note] {
            content.addSubview(v)
        }

        NSLayoutConstraint.activate([
            hotkeyCheck.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            hotkeyCheck.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),

            externalCheck.topAnchor.constraint(equalTo: hotkeyCheck.bottomAnchor, constant: 10),
            externalCheck.leadingAnchor.constraint(equalTo: hotkeyCheck.leadingAnchor),

            excludesLabel.topAnchor.constraint(equalTo: externalCheck.bottomAnchor, constant: 18),
            excludesLabel.leadingAnchor.constraint(equalTo: hotkeyCheck.leadingAnchor),

            scroll.topAnchor.constraint(equalTo: excludesLabel.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.heightAnchor.constraint(equalToConstant: 160),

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
    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 620),
                           styleMask: [.titled, .closable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "搜索语法帮助"
        win.center()
        self.init(window: win)

        let text = """
        基本语法(与 Everything 一致)
        ─────────────────────────────
        空格            AND:所有词都要匹配        报告 2024
        |               OR:任一匹配                jpg|png
        !               NOT:排除                   安装包 !dmg
        " "             精确短语(含空格)          "project plan"
        < >  或 ( )     分组                        <jpg|png> 截图
        *  ?            通配符(匹配整个名字)      *.swift    IMG_????.jpg

        函数与修饰符
        ─────────────────────────────
        ext:jpg;png     按扩展名(分号分隔多个)
        size:>10mb      大小:> < >= <= = 与区间 size:1mb..10mb
                        也支持 empty/tiny/small/medium/large/huge/gigantic
        dm:today        修改日期:today/yesterday/thisweek/lastweek/
                        thismonth/lastmonth/thisyear/lastyear/2024/2024-06/
                        2024-06-15,支持 > < 与区间 dm:2024-01..2024-06
        dc:…            创建日期,取值同上
        file:           只匹配文件      file:报告
        folder:         只匹配文件夹    folder:项目
        empty:          空文件夹
        path:关键词     在完整路径中匹配(含 / 的词自动按路径匹配)
        parent:/某目录  仅该目录的直接子项
        infolder:/某目录 该目录下所有层级
        case:词         区分大小写      case:README
        ww:词           全字匹配        ww:log
        regex:模式      正则表达式      regex:^IMG_\\d+

        组合示例
        ─────────────────────────────
        ext:mp4 size:>100mb dm:thisyear     今年修改的大视频
        infolder:/Users 报告 ext:pdf;docx   用户目录下的报告文档
        regex:\\d{4}-\\d{2}-\\d{2} ext:log    文件名含日期的日志

        快捷键
        ─────────────────────────────
        ⌥空格   全局呼出/隐藏窗口          ⌘F      聚焦搜索框
        回车     打开选中项                 ⌘回车   在 Finder 中显示
        ⌘I/⌘B/⌘U/⌘R  切换 大小写/全字/路径/正则
        """

        let scroll = NSScrollView(frame: win.contentView!.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        let tv = NSTextView(frame: scroll.bounds)
        tv.isEditable = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.string = text
        tv.textContainerInset = NSSize(width: 16, height: 16)
        tv.autoresizingMask = [.width]
        scroll.documentView = tv
        win.contentView?.addSubview(scroll)
    }
}
