import Foundation

/// 无界面自测:构造文件树 → 扫描建索引 → 验证全部搜索语法 → 验证 FSEvents 实时更新。
func runSelfTest() {
    var passed = 0
    var failed = 0

    func check(_ cond: Bool, _ name: String) {
        if cond { passed += 1; print("  PASS  \(name)") }
        else { failed += 1; print("* FAIL  \(name)") }
    }

    // 1. 构造测试文件树
    var base = NSTemporaryDirectory() + "tel-selftest-\(ProcessInfo.processInfo.processIdentifier)"
    let fm = FileManager.default
    try? fm.removeItem(atPath: base)
    try? fm.createDirectory(atPath: base, withIntermediateDirectories: true)
    // FSEvents 回调返回真实路径(/private/var/...),索引根必须一致
    if let rp = realpath(base, nil) {
        base = String(cString: rp)
        free(rp)
    }
    func mkdir(_ p: String) { try! fm.createDirectory(atPath: base + p, withIntermediateDirectories: true) }
    func mkfile(_ p: String, _ size: Int = 10) {
        fm.createFile(atPath: base + p, contents: Data(repeating: 65, count: size))
    }
    mkdir("/Docs")
    mkfile("/Docs/report.pdf", 100)
    mkfile("/Docs/notes.txt", 20)
    mkdir("/Music")
    mkfile("/Music/song.mp3", 5000)
    mkdir("/src")
    mkfile("/src/main.swift", 300)
    mkdir("/src/Sub")
    mkfile("/src/Sub/deep file.txt", 40)
    mkdir("/Empty")
    mkdir("/CaseTest")
    mkfile("/CaseTest/README.md", 15)
    mkfile("/.secret.txt", 5)
    mkfile("/文件名测试.txt", 8)
    mkfile("/caf\u{00E9}.txt", 8)          // NFC é
    print("测试目录: \(base)")

    // 2. 扫描
    let index = FileIndex()
    let sem = DispatchSemaphore(value: 0)
    let scanner = DiskScanner(index: index, pathExcludes: [], nameExcludes: [], workers: 4)
    scanner.start(roots: [base]) { sem.signal() }
    _ = sem.wait(timeout: .now() + 30)
    let snap0 = index.snapshot()
    print("已索引 \(snap0.liveCount) 项")
    check(snap0.liveCount == 15, "索引条目数 == 15(实际 \(snap0.liveCount))")

    // 3. 查询辅助
    func query(_ text: String, options: GlobalSearchOptions = GlobalSearchOptions(),
               filter: TypeFilter = .everything) -> [String] {
        let snap = index.snapshot()
        var node = QueryCompiler.compile(text, options: options, snapshot: snap)
        if let f = filter.compile() { node = .and([f, node]) }
        let r = SearchEngine.executeQuery(node, snap: snap)
        return r.map { snap.nameString($0) }.sorted()
    }

    // 4. 语法测试
    check(query("report") == ["report.pdf"], "子串匹配")
    check(query("txt").count == 5, "多结果子串(txt → 5)")
    check(query("notes txt") == ["notes.txt"], "空格 = AND")
    check(query("mp3|pdf").count == 2, "| = OR")
    check(query("txt !deep").count == 4, "! = NOT")
    check(query("<mp3|pdf> !song") == ["report.pdf"], "<> 分组")
    check(query("\"deep file\"") == ["deep file.txt"], "引号短语")
    check(query("*.swift") == ["main.swift"], "通配符 *")
    check(query("s?ng.mp3") == ["song.mp3"], "通配符 ?")
    check(query("ext:txt").count == 5, "ext:")
    check(query("ext:md;pdf").count == 2, "ext: 多扩展名")
    check(query("size:>1kb") == ["song.mp3"], "size:>")
    check(query("size:10..100").count > 0, "size: 区间")
    check(query("dm:today").count == 15, "dm:today")
    check(query("dc:today").count == 15, "dc:today")
    check(query("dm:2001") == [], "dm: 历史年份为空")
    check(query("folder:").count == 6, "folder: 只匹配目录")
    check(query("file:").count == 9, "file: 只匹配文件")
    check(query("empty:") == ["Empty"], "empty: 空目录")
    check(query("folder:sub") == ["Sub"], "folder:词")
    check(query("case:README", options: GlobalSearchOptions()) == ["README.md"], "case: 区分大小写")
    check(query("case:readme") == [], "case: 不匹配错误大小写")
    check(query("ww:deep") == ["deep file.txt"], "ww: 全字")
    check(query("ww:dee") == [], "ww: 部分词不匹配")
    check(query("regex:^ma.*ift$") == ["main.swift"], "regex:")
    check(query("path:src ext:swift") == ["main.swift"], "path: 路径匹配")
    check(query("src/Sub").count == 2, "含 / 的词自动按路径匹配")
    check(query("parent:\(base)/src").count == 2, "parent: 直接子项")
    check(query("infolder:\(base)/src").count == 3, "infolder: 递归")
    check(query("文件名") == ["文件名测试.txt"], "中文文件名")
    check(query("café") == ["café.txt"], "Unicode NFC/NFD 归一")
    check(query(".secret") == [".secret.txt"], "隐藏文件")
    check(query("", filter: .document).count == 8, "类型筛选:文档")
    check(query("", filter: .audio) == ["song.mp3"], "类型筛选:音频")
    check(query("", filter: .folder).count == 6, "类型筛选:文件夹")

    // 大小写全局开关
    var caseOpts = GlobalSearchOptions(); caseOpts.matchCase = true
    check(query("Readme", options: caseOpts) == [], "全局区分大小写开关")

    // 排序
    do {
        let snap = index.snapshot()
        let node = QueryCompiler.compile("ext:txt", options: GlobalSearchOptions(), snapshot: snap)
        let r = SearchEngine.executeQuery(node, snap: snap)
        let byName = sortResults(r, snap: snap, key: .name, ascending: true).map { snap.nameString($0) }
        let expected = [".secret.txt", "café.txt", "deep file.txt", "notes.txt", "文件名测试.txt"]
        check(byName == expected, "按名称排序(实际 \(byName))")
        let bySize = sortResults(r, snap: snap, key: .size, ascending: false)
        check(snap.sizes[Int(bySize.first!)] >= snap.sizes[Int(bySize.last!)], "按大小排序")
    }

    // 5. FSEvents 实时更新
    print("测试 FSEvents 实时更新…")
    let watcher = FSEventsWatcher(index: index, pathExcludes: [], nameExcludes: [])
    watcher.start(paths: [base], sinceWhen: FSEventsWatcher.currentEventId())

    mkfile("/Docs/livefile.xyz", 33)
    var found = false
    for _ in 0..<40 {
        Thread.sleep(forTimeInterval: 0.25)
        if query("livefile") == ["livefile.xyz"] { found = true; break }
    }
    check(found, "FSEvents:新文件出现在索引")

    mkdir("/Docs/NewDir/Nested")
    mkfile("/Docs/NewDir/Nested/inner.dat", 12)
    var foundNested = false
    for _ in 0..<40 {
        Thread.sleep(forTimeInterval: 0.25)
        if query("inner.dat").count == 1 { foundNested = true; break }
    }
    check(foundNested, "FSEvents:新目录整树收录")

    try? fm.removeItem(atPath: base + "/Docs/livefile.xyz")
    var gone = false
    for _ in 0..<40 {
        Thread.sleep(forTimeInterval: 0.25)
        if query("livefile").isEmpty { gone = true; break }
    }
    check(gone, "FSEvents:删除的文件从索引消失")

    watcher.stop()

    // 5.5 应用内删除路径:markDeadSubtree 后必须立即从查询消失(不等 FSEvents)
    do {
        let delIdx = index.resolve(path: base + "/Music/song.mp3")
        check(delIdx >= 0, "resolve 待删除文件")
        index.markDeadSubtree(delIdx)
        check(query("song.mp3").isEmpty, "标记删除后立即从查询消失")
        check(query("ext:mp3").isEmpty, "标记删除后 blob 快扫路径也不返回")
    }

    // 6. 持久化往返
    do {
        let snap = index.snapshot()
        let tmpSave = IndexPersistence.configHash(roots: [base], excludes: [])
        IndexPersistence.save(index: index, lastEventId: 1, configHash: tmpSave)
        if let (loaded, _) = IndexPersistence.load(expectedConfigHash: tmpSave) {
            let lsnap = loaded.snapshot()
            check(lsnap.liveCount == snap.liveCount, "持久化往返条目数一致")
            let node = QueryCompiler.compile("report", options: GlobalSearchOptions(), snapshot: lsnap)
            let r = SearchEngine.executeQuery(node, snap: lsnap)
            check(r.count == 1 && lsnap.nameString(r[0]) == "report.pdf", "持久化后可搜索")
        } else {
            check(false, "持久化加载失败")
        }
        try? FileManager.default.removeItem(at: IndexPersistence.fileURL)
    }

    try? fm.removeItem(atPath: base)
    print("\n结果: \(passed) 通过, \(failed) 失败")
    exit(failed == 0 ? 0 : 1)
}
