import Foundation

/// Headless self-test: build a fixture tree → scan it into an index → verify
/// the full search syntax → verify FSEvents live updates → verify persistence.
func runSelfTest() {
    var passed = 0
    var failed = 0

    func check(_ cond: Bool, _ name: String) {
        if cond { passed += 1; print("  PASS  \(name)") }
        else { failed += 1; print("* FAIL  \(name)") }
    }

    // 1. Build the fixture tree
    var base = NSTemporaryDirectory() + "tel-selftest-\(ProcessInfo.processInfo.processIdentifier)"
    let fm = FileManager.default
    try? fm.removeItem(atPath: base)
    try? fm.createDirectory(atPath: base, withIntermediateDirectories: true)
    // FSEvents callbacks report real paths (/private/var/...), so the index
    // root must match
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
    mkfile("/文件名测试.txt", 8)          // CJK filename (Unicode test data)
    mkfile("/caf\u{00E9}.txt", 8)          // NFC é
    print("Test directory: \(base)")

    // 2. Scan
    let index = FileIndex()
    let sem = DispatchSemaphore(value: 0)
    let scanner = DiskScanner(index: index, pathExcludes: [], nameExcludes: [], workers: 4)
    scanner.start(roots: [base]) { sem.signal() }
    _ = sem.wait(timeout: .now() + 30)
    let snap0 = index.snapshot()
    print("Indexed \(snap0.liveCount) items")
    check(snap0.liveCount == 15, "index entry count == 15 (actual \(snap0.liveCount))")

    // 3. Query helper
    func query(_ text: String, options: GlobalSearchOptions = GlobalSearchOptions(),
               filter: TypeFilter = .everything) -> [String] {
        let snap = index.snapshot()
        var node = QueryCompiler.compile(text, options: options, snapshot: snap)
        if let f = filter.compile() { node = .and([f, node]) }
        let r = SearchEngine.executeQuery(node, snap: snap)
        return r.map { snap.nameString($0) }.sorted()
    }

    // 4. Syntax tests
    check(query("report") == ["report.pdf"], "substring match")
    check(query("txt").count == 5, "multi-result substring (txt → 5)")
    check(query("notes txt") == ["notes.txt"], "space = AND")
    check(query("mp3|pdf").count == 2, "| = OR")
    check(query("txt !deep").count == 4, "! = NOT")
    check(query("<mp3|pdf> !song") == ["report.pdf"], "<> grouping")
    check(query("\"deep file\"") == ["deep file.txt"], "quoted phrase")
    check(query("*.swift") == ["main.swift"], "wildcard *")
    check(query("s?ng.mp3") == ["song.mp3"], "wildcard ?")
    check(query("ext:txt").count == 5, "ext:")
    check(query("ext:md;pdf").count == 2, "ext: multiple extensions")
    check(query("size:>1kb") == ["song.mp3"], "size:>")
    check(query("size:10..100").count > 0, "size: range")
    check(query("dm:today").count == 15, "dm:today")
    check(query("dc:today").count == 15, "dc:today")
    check(query("dm:2001") == [], "dm: historical year is empty")
    check(query("folder:").count == 6, "folder: matches directories only")
    check(query("file:").count == 9, "file: matches files only")
    check(query("empty:") == ["Empty"], "empty: empty directory")
    check(query("folder:sub") == ["Sub"], "folder:word")
    check(query("case:README", options: GlobalSearchOptions()) == ["README.md"], "case: case-sensitive")
    check(query("case:readme") == [], "case: wrong case does not match")
    check(query("ww:deep") == ["deep file.txt"], "ww: whole word")
    check(query("ww:dee") == [], "ww: partial word does not match")
    check(query("regex:^ma.*ift$") == ["main.swift"], "regex:")
    check(query("path:src ext:swift") == ["main.swift"], "path: path matching")
    check(query("src/Sub").count == 2, "terms containing / match the path automatically")
    check(query("parent:\(base)/src").count == 2, "parent: direct children")
    check(query("infolder:\(base)/src").count == 3, "infolder: recursive")
    check(query("文件名") == ["文件名测试.txt"], "CJK filename")
    check(query("café") == ["café.txt"], "Unicode NFC/NFD normalization")
    check(query(".secret") == [".secret.txt"], "hidden file")
    check(query("", filter: .document).count == 8, "type filter: documents")
    check(query("", filter: .audio) == ["song.mp3"], "type filter: audio")
    check(query("", filter: .folder).count == 6, "type filter: folders")

    // Global match-case toggle
    var caseOpts = GlobalSearchOptions(); caseOpts.matchCase = true
    check(query("Readme", options: caseOpts) == [], "global match-case toggle")

    // Sorting
    do {
        let snap = index.snapshot()
        let node = QueryCompiler.compile("ext:txt", options: GlobalSearchOptions(), snapshot: snap)
        let r = SearchEngine.executeQuery(node, snap: snap)
        let byName = sortResults(r, snap: snap, key: .name, ascending: true).map { snap.nameString($0) }
        let expected = [".secret.txt", "café.txt", "deep file.txt", "notes.txt", "文件名测试.txt"]
        check(byName == expected, "sort by name (actual \(byName))")
        let bySize = sortResults(r, snap: snap, key: .size, ascending: false)
        check(snap.sizes[Int(bySize.first!)] >= snap.sizes[Int(bySize.last!)], "sort by size")
    }

    // 5. FSEvents live updates
    print("Testing FSEvents live updates…")
    let watcher = FSEventsWatcher(index: index, pathExcludes: [], nameExcludes: [])
    watcher.start(paths: [base], sinceWhen: FSEventsWatcher.currentEventId())

    mkfile("/Docs/livefile.xyz", 33)
    var found = false
    for _ in 0..<40 {
        Thread.sleep(forTimeInterval: 0.25)
        if query("livefile") == ["livefile.xyz"] { found = true; break }
    }
    check(found, "FSEvents: new file appears in the index")

    mkdir("/Docs/NewDir/Nested")
    mkfile("/Docs/NewDir/Nested/inner.dat", 12)
    var foundNested = false
    for _ in 0..<40 {
        Thread.sleep(forTimeInterval: 0.25)
        if query("inner.dat").count == 1 { foundNested = true; break }
    }
    check(foundNested, "FSEvents: new directory tree is fully indexed")

    try? fm.removeItem(atPath: base + "/Docs/livefile.xyz")
    var gone = false
    for _ in 0..<40 {
        Thread.sleep(forTimeInterval: 0.25)
        if query("livefile").isEmpty { gone = true; break }
    }
    check(gone, "FSEvents: deleted file disappears from the index")

    watcher.stop()

    // 5.5 In-app deletion path: after markDeadSubtree the entry must disappear
    // from queries immediately (without waiting for FSEvents)
    do {
        let delIdx = index.resolve(path: base + "/Music/song.mp3")
        check(delIdx >= 0, "resolve the file to delete")
        index.markDeadSubtree(delIdx)
        check(query("song.mp3").isEmpty, "gone from queries right after markDead")
        check(query("ext:mp3").isEmpty, "blob fast-scan path excludes it too")
    }

    // 6. Persistence round-trip
    do {
        let snap = index.snapshot()
        let tmpSave = IndexPersistence.configHash(roots: [base], excludes: [])
        IndexPersistence.save(index: index, lastEventId: 1, configHash: tmpSave)
        if let (loaded, _) = IndexPersistence.load(expectedConfigHash: tmpSave) {
            let lsnap = loaded.snapshot()
            check(lsnap.liveCount == snap.liveCount, "persistence round-trip keeps entry count")
            let node = QueryCompiler.compile("report", options: GlobalSearchOptions(), snapshot: lsnap)
            let r = SearchEngine.executeQuery(node, snap: lsnap)
            check(r.count == 1 && lsnap.nameString(r[0]) == "report.pdf", "searchable after reload")
        } else {
            check(false, "persistence load failed")
        }
        try? FileManager.default.removeItem(at: IndexPersistence.fileURL)
    }

    try? fm.removeItem(atPath: base)
    print("\nResult: \(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}
