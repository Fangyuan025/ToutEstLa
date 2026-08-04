import Foundation

extension Notification.Name {
    static let telLanguageChanged = Notification.Name("telLanguageChanged")
}

/// Language preference: follow the system (default) / Simplified Chinese / English
enum AppLanguage: String, CaseIterable {
    case system
    case zhHans = "zh-Hans"
    case en
}

enum L10n {
    static var preference: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "appLanguage") }
    }

    /// The string table currently in effect
    private(set) static var current: Strings = resolve()

    /// Only Simplified Chinese systems default to Chinese; everything else gets English
    static func resolve() -> Strings {
        switch preference {
        case .zhHans: return .zh
        case .en: return .en
        case .system:
            let lang = Locale.preferredLanguages.first ?? "en"
            let isSimplified = lang.hasPrefix("zh-Hans") || lang.hasPrefix("zh-CN") || lang.hasPrefix("zh-SG")
            return isSimplified ? .zh : .en
        }
    }

    static func apply() {
        current = resolve()
        NotificationCenter.default.post(name: .telLanguageChanged, object: nil)
    }
}

/// Global string access: `S.xxx`
var S: Strings { L10n.current }

struct Strings {
    // Main window
    let searchPlaceholder: String
    let filterNames: [TypeFilter: String]
    let colName: String
    let colPath: String
    let colSize: String
    let colDate: String
    let fdaBanner: String
    let fdaOpenSettings: String
    let statusIndexing: (String) -> String            // N items collected so far
    let statusObjects: (String) -> String             // N objects
    let statusMatched: (String, String) -> String     // N matches in X ms
    let statusItems: (String) -> String               // N items
    let statusIndexTime: (String) -> String           // indexed in N s

    // Context menu / file actions
    let open: String
    let revealInFinder: String
    let copy: String
    let copyFullPath: String
    let copyName: String
    let moveToTrash: String
    let trashConfirmTitle: String
    let trashConfirmMessage: (Int) -> String
    let trashConfirmOK: String
    let cancel: String
    let trashFailedTitle: String
    let trashFailedMessage: (Int) -> String

    // Export / statistics
    let exportDefaultName: String
    let exportCSVHeader: String
    let statsTitle: String
    let statsBody: (String, String, String, String) -> String

    // Menu bar
    let menuAbout: String
    let menuSettings: String
    let menuHide: String
    let menuQuit: String
    let menuFile: String
    let menuExport: String
    let menuCloseWindow: String
    let menuEdit: String
    let menuUndo: String
    let menuRedo: String
    let menuCut: String
    let menuCopy: String
    let menuPaste: String
    let menuSelectAll: String
    let menuFind: String
    let menuSearch: String
    let menuMatchCase: String
    let menuWholeWord: String
    let menuMatchPath: String
    let menuRegex: String
    let menuIndex: String
    let menuRebuildIndex: String
    let menuStats: String
    let menuHelp: String
    let menuSyntaxHelp: String

    // Settings window
    let prefsTitle: String
    let prefsLanguage: String
    let prefsLangSystem: String
    let prefsHotkey: String
    let prefsExternal: String
    let prefsExcludes: String
    let prefsAdd: String
    let prefsRemove: String
    let prefsApplyRebuild: String
    let prefsNote: String
    let prefsPathColumn: String

    // Help window
    let helpTitle: String
    let helpText: String

    // About panel
    let aboutTagline: String
    let aboutCopyright: String

    // MARK: - Simplified Chinese

    static let zh = Strings(
        searchPlaceholder: "搜索全部文件与文件夹(支持 Everything 语法)",
        filterNames: [.everything: "全部", .audio: "音频", .compressed: "压缩包", .document: "文档",
                      .executable: "可执行", .folder: "文件夹", .picture: "图片", .video: "视频"],
        colName: "名称", colPath: "路径", colSize: "大小", colDate: "修改日期",
        fdaBanner: "未授予“完全磁盘访问权限”,部分系统与隐私目录不会被索引。",
        fdaOpenSettings: "打开系统设置…",
        statusIndexing: { "正在建立索引… 已收录 \($0) 项" },
        statusObjects: { "\($0) 个对象" },
        statusMatched: { " — 匹配 \($0) 项,用时 \($1) 毫秒" },
        statusItems: { " — \($0) 项" },
        statusIndexTime: { "(索引耗时 \($0) 秒)" },
        open: "打开",
        revealInFinder: "在 Finder 中显示",
        copy: "拷贝",
        copyFullPath: "复制完整路径",
        copyName: "复制名称",
        moveToTrash: "移到废纸篓",
        trashConfirmTitle: "移到废纸篓",
        trashConfirmMessage: { "确定把选中的 \($0) 项移到废纸篓吗?" },
        trashConfirmOK: "移到废纸篓",
        cancel: "取消",
        trashFailedTitle: "部分项目未能移到废纸篓",
        trashFailedMessage: { "\($0) 项删除失败(可能无权限或文件已被移动)。" },
        exportDefaultName: "搜索结果.csv",
        exportCSVHeader: "名称,路径,大小,修改日期",
        statsTitle: "索引统计",
        statsBody: { "文件:\($0)\n文件夹:\($1)\n对象总数:\($2)\n无权限目录:\($3)" },
        menuAbout: "关于 Tout est là",
        menuSettings: "设置…",
        menuHide: "隐藏 Tout est là",
        menuQuit: "退出 Tout est là",
        menuFile: "文件",
        menuExport: "导出搜索结果…",
        menuCloseWindow: "关闭窗口",
        menuEdit: "编辑",
        menuUndo: "撤销", menuRedo: "重做", menuCut: "剪切", menuCopy: "拷贝",
        menuPaste: "粘贴", menuSelectAll: "全选", menuFind: "查找",
        menuSearch: "搜索",
        menuMatchCase: "区分大小写", menuWholeWord: "全字匹配",
        menuMatchPath: "匹配路径", menuRegex: "正则表达式",
        menuIndex: "索引",
        menuRebuildIndex: "重建索引", menuStats: "索引统计…",
        menuHelp: "帮助", menuSyntaxHelp: "搜索语法帮助",
        prefsTitle: "设置",
        prefsLanguage: "语言:",
        prefsLangSystem: "跟随系统",
        prefsHotkey: "启用全局热键 ⌥ + 空格 呼出窗口(需重启应用生效)",
        prefsExternal: "索引外置卷(/Volumes 下的磁盘)",
        prefsExcludes: "排除下列文件夹(不参与索引):",
        prefsAdd: "＋ 添加…",
        prefsRemove: "－ 移除",
        prefsApplyRebuild: "应用并重建索引",
        prefsNote: "提示:更改外置卷或排除项后需重建索引才会生效。",
        prefsPathColumn: "路径",
        helpTitle: "搜索语法帮助",
        helpText: """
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
        """,
        aboutTagline: "macOS 原生的 Everything —— 全盘文件即时搜索",
        aboutCopyright: "MIT 许可证 © 2026 Fangyuan Lin"
    )

    // MARK: - English

    static let en = Strings(
        searchPlaceholder: "Search all files and folders (Everything syntax supported)",
        filterNames: [.everything: "Everything", .audio: "Audio", .compressed: "Archives", .document: "Documents",
                      .executable: "Executables", .folder: "Folders", .picture: "Pictures", .video: "Video"],
        colName: "Name", colPath: "Path", colSize: "Size", colDate: "Date Modified",
        fdaBanner: "Full Disk Access not granted — some system and privacy-protected folders won't be indexed.",
        fdaOpenSettings: "Open System Settings…",
        statusIndexing: { "Indexing… \($0) items so far" },
        statusObjects: { "\($0) objects" },
        statusMatched: { " — \($0) matches in \($1) ms" },
        statusItems: { " — \($0) items" },
        statusIndexTime: { " (indexed in \($0) s)" },
        open: "Open",
        revealInFinder: "Reveal in Finder",
        copy: "Copy",
        copyFullPath: "Copy Full Path",
        copyName: "Copy Name",
        moveToTrash: "Move to Trash",
        trashConfirmTitle: "Move to Trash",
        trashConfirmMessage: { "Move the \($0) selected item(s) to the Trash?" },
        trashConfirmOK: "Move to Trash",
        cancel: "Cancel",
        trashFailedTitle: "Some items could not be moved to the Trash",
        trashFailedMessage: { "\($0) item(s) failed (no permission, or the file was moved)." },
        exportDefaultName: "Search Results.csv",
        exportCSVHeader: "Name,Path,Size,Date Modified",
        statsTitle: "Index Statistics",
        statsBody: { "Files: \($0)\nFolders: \($1)\nTotal objects: \($2)\nAccess-denied folders: \($3)" },
        menuAbout: "About Tout est là",
        menuSettings: "Settings…",
        menuHide: "Hide Tout est là",
        menuQuit: "Quit Tout est là",
        menuFile: "File",
        menuExport: "Export Search Results…",
        menuCloseWindow: "Close Window",
        menuEdit: "Edit",
        menuUndo: "Undo", menuRedo: "Redo", menuCut: "Cut", menuCopy: "Copy",
        menuPaste: "Paste", menuSelectAll: "Select All", menuFind: "Find",
        menuSearch: "Search",
        menuMatchCase: "Match Case", menuWholeWord: "Match Whole Word",
        menuMatchPath: "Match Path", menuRegex: "Regular Expressions",
        menuIndex: "Index",
        menuRebuildIndex: "Rebuild Index", menuStats: "Index Statistics…",
        menuHelp: "Help", menuSyntaxHelp: "Search Syntax Help",
        prefsTitle: "Settings",
        prefsLanguage: "Language:",
        prefsLangSystem: "Follow System",
        prefsHotkey: "Enable global hotkey ⌥ + Space to summon the window (restart required)",
        prefsExternal: "Index external volumes (disks under /Volumes)",
        prefsExcludes: "Exclude these folders from indexing:",
        prefsAdd: "＋ Add…",
        prefsRemove: "－ Remove",
        prefsApplyRebuild: "Apply & Rebuild Index",
        prefsNote: "Note: changes to external volumes or exclusions take effect after rebuilding the index.",
        prefsPathColumn: "Path",
        helpTitle: "Search Syntax Help",
        helpText: """
        Basics (same as Everything)
        ─────────────────────────────
        space           AND: every term must match     report 2024
        |               OR: any term matches           jpg|png
        !               NOT: exclude                   installer !dmg
        " "             exact phrase (with spaces)     "project plan"
        < >  or ( )     grouping                       <jpg|png> screenshot
        *  ?            wildcards (whole name)         *.swift    IMG_????.jpg

        Functions & modifiers
        ─────────────────────────────
        ext:jpg;png     by extension (separate with ;)
        size:>10mb      size: > < >= <= = and ranges size:1mb..10mb
                        also empty/tiny/small/medium/large/huge/gigantic
        dm:today        date modified: today/yesterday/thisweek/lastweek/
                        thismonth/lastmonth/thisyear/lastyear/2024/2024-06/
                        2024-06-15, with > < and ranges dm:2024-01..2024-06
        dc:…            date created, same values
        file:           files only        file:report
        folder:         folders only      folder:projects
        empty:          empty folders
        path:word       match the full path (terms containing / do this automatically)
        parent:/dir     direct children of a folder only
        infolder:/dir   everything beneath a folder
        case:Word       case-sensitive    case:README
        ww:word         whole word        ww:log
        regex:pattern   regular expression   regex:^IMG_\\d+

        Examples
        ─────────────────────────────
        ext:mp4 size:>100mb dm:thisyear     big videos modified this year
        infolder:/Users report ext:pdf;docx reports in user folders
        regex:\\d{4}-\\d{2}-\\d{2} ext:log    logs with a date in the name

        Shortcuts
        ─────────────────────────────
        ⌥Space   summon/hide window         ⌘F       focus the search field
        Return   open selection             ⌘Return  reveal in Finder
        ⌘I/⌘B/⌘U/⌘R  toggle case/whole word/path/regex
        """,
        aboutTagline: "Everything-style instant file search for macOS",
        aboutCopyright: "MIT License © 2026 Fangyuan Lin"
    )
}
