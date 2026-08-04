import Foundation

/// Performance benchmark: scan the given root, then report index speed and the
/// latency of a few typical queries
func runBench(root: String) {
    var rootPath = root
    if let rp = realpath(root, nil) { rootPath = String(cString: rp); free(rp) }

    print("Scanning \(rootPath) …")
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
    print(String(format: "Indexed %d items in %.2f s (%.0f items/s), %d access-denied dirs",
                 snap.liveCount, scanTime, perSec, scanner.deniedDirs))

    let mem = snap.nameOrigBlob.count + snap.nameLowerBlob.count
        + (snap.parents.count * 4 * 3) + (snap.sizes.count * 8 * 3) + snap.flags.count
        + (snap.nameOrigOff.count + snap.nameLowerOff.count) * 4
    print(String(format: "Core index memory ≈ %.1f MB", Double(mem) / 1024 / 1024))

    // Name-sort verification: sort everything and spot-check monotonicity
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
                    print("  Out of order: '\(a)' > '\(b)'")
                    break
                }
            }
        }
        print(String(format: "Full name sort of %d items in %.0f ms, monotonic %@, first 3: %@",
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
        print(String(format: "  %-32s %8d results %7.1f ms", (q as NSString).utf8String!, r.count, ms))
    }
    exit(0)
}
