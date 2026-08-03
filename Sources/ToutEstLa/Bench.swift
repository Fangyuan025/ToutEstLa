import Foundation

/// 性能基准:扫描指定根目录,报告索引速度与若干典型查询耗时
func runBench(root: String) {
    var rootPath = root
    if let rp = realpath(root, nil) { rootPath = String(cString: rp); free(rp) }

    print("扫描 \(rootPath) …")
    let index = FileIndex()
    let sem = DispatchSemaphore(value: 0)
    let t0 = Date()
    let scanner = DiskScanner(index: index,
                              pathExcludes: AppState.defaultPathExcludes,
                              nameExcludes: AppState.defaultNameExcludes)
    scanner.start(roots: [rootPath]) { sem.signal() }
    sem.wait()
    let scanTime = Date().timeIntervalSince(t0)
    let snap = index.snapshot()
    let perSec = Double(snap.liveCount) / max(scanTime, 0.001)
    print(String(format: "索引 %d 项,耗时 %.2f 秒(%.0f 项/秒),无权限目录 %d 个",
                 snap.liveCount, scanTime, perSec, scanner.deniedDirs))

    let mem = snap.nameOrigBlob.count + snap.nameLowerBlob.count
        + (snap.parents.count * 4 * 3) + (snap.sizes.count * 8 * 3) + snap.flags.count
        + (snap.nameOrigOff.count + snap.nameLowerOff.count) * 4
    print(String(format: "索引核心内存 ≈ %.1f MB", Double(mem) / 1024 / 1024))

    // 名称排序验证:全量排序并抽查顺序单调性
    do {
        let t = Date()
        let all = SearchEngine.executeQuery(.alwaysTrue, snap: snap)
        let sorted = sortResults(all, snap: snap, key: .name, ascending: true)
        let ms = Date().timeIntervalSince(t) * 1000
        var monotonic = true
        for k in stride(from: 0, to: sorted.count - 1, by: max(1, sorted.count / 5000)) {
            let a = snap.nameString(sorted[k]).lowercased()
            let b = snap.nameString(sorted[k + 1]).lowercased()
            if Array(a.utf8).lexicographicallyPrecedes(Array(b.utf8)) == false && a != b {
                if !(Array(b.utf8).lexicographicallyPrecedes(Array(a.utf8)) == false) {
                    monotonic = false
                    print("  乱序: '\(a)' > '\(b)'")
                    break
                }
            }
        }
        print(String(format: "全量名称排序 %d 项 %.0f ms,单调性 %@,前3: %@",
                     sorted.count, ms, monotonic ? "OK" : "FAIL",
                     sorted.prefix(3).map { snap.nameString($0) }.description))
    }

    let queries = ["app", "lib framework", "ext:dylib", "size:>10mb", "*.plist",
                   "regex:^lib.*\\.dylib$", "path:resources ext:png", "dm:thisyear"]
    for q in queries {
        let t = Date()
        let node = QueryCompiler.compile(q, options: GlobalSearchOptions(), snapshot: snap)
        let r = SearchEngine.executeQuery(node, snap: snap)
        let ms = Date().timeIntervalSince(t) * 1000
        print(String(format: "  %-32s %8d 结果  %7.1f ms", (q as NSString).utf8String!, r.count, ms))
    }
    exit(0)
}
