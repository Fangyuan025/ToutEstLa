import Foundation

// MARK: - 字节级工具

/// 在 hay 中查找 needle,返回起始偏移;找不到返回 -1。memchr 定位首字节 + memcmp 验证。
@inline(__always)
func findSub(_ hay: UnsafePointer<UInt8>, _ hayLen: Int, _ needle: UnsafePointer<UInt8>, _ nLen: Int, from: Int = 0) -> Int {
    if nLen == 0 { return 0 }
    if nLen > hayLen - from { return -1 }
    var pos = from
    let first = Int32(needle[0])
    let limit = hayLen - nLen
    while pos <= limit {
        guard let hit = memchr(hay + pos, first, hayLen - nLen - pos + 1) else { return -1 }
        let off = UnsafeRawPointer(hit) - UnsafeRawPointer(hay)
        if nLen == 1 || memcmp(hay + off + 1, needle + 1, nLen - 1) == 0 { return off }
        pos = off + 1
    }
    return -1
}

@inline(__always)
private func isWordByte(_ b: UInt8) -> Bool {
    return (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 || b >= 0x80
}

/// 子串匹配 + 可选全字校验
func containsSub(_ hay: UnsafePointer<UInt8>, _ hayLen: Int, _ needle: [UInt8], wholeWord: Bool) -> Bool {
    return needle.withUnsafeBufferPointer { nb -> Bool in
        guard let np = nb.baseAddress else { return true }
        var from = 0
        while true {
            let off = findSub(hay, hayLen, np, nb.count, from: from)
            if off < 0 { return false }
            if !wholeWord { return true }
            let beforeOK = off == 0 || !isWordByte(hay[off - 1])
            let afterOK = off + nb.count >= hayLen || !isWordByte(hay[off + nb.count])
            if beforeOK && afterOK { return true }
            from = off + 1
        }
    }
}

/// 通配符匹配(* ?),对整个名字锚定(Everything 语义)
func globMatch(_ hay: UnsafePointer<UInt8>, _ hayLen: Int, _ pattern: [UInt8]) -> Bool {
    return pattern.withUnsafeBufferPointer { pb -> Bool in
        guard let pat = pb.baseAddress else { return hayLen == 0 }
        let pLen = pb.count
        var s = 0, p = 0
        var starS = -1, starP = -1
        while s < hayLen {
            if p < pLen && (pat[p] == UInt8(ascii: "?") || pat[p] == hay[s]) {
                s += 1; p += 1
            } else if p < pLen && pat[p] == UInt8(ascii: "*") {
                starP = p; starS = s; p += 1
            } else if starP >= 0 {
                starS += 1; s = starS; p = starP + 1
            } else {
                return false
            }
        }
        while p < pLen && pat[p] == UInt8(ascii: "*") { p += 1 }
        return p == pLen
    }
}

// MARK: - 词项求值

/// 每个条目求值时的懒缓存(路径/名字字符串只算一次)
final class EvalScratch {
    var idx: Int32 = -1
    var lowerPath: [UInt8]? = nil
    var origPath: [UInt8]? = nil
    var nameStr: String? = nil
    var pathStr: String? = nil

    @inline(__always)
    func reset(_ i: Int32) {
        idx = i
        lowerPath = nil; origPath = nil; nameStr = nil; pathStr = nil
    }
}

extension CompiledTerm {
    func matches(_ idx: Int32, _ snap: IndexSnapshot, _ scratch: EvalScratch) -> Bool {
        let i = Int(idx)
        switch kind {
        case .fileOnly:
            return snap.flags[i] & EFlag.dir == 0
        case .folderOnly:
            return snap.flags[i] & EFlag.dir != 0
        case .ext(let list):
            if snap.flags[i] & EFlag.dir != 0 { return false }
            let e = snap.lowerExtBytes(of: idx)
            for cand in list where cand.count == e.count {
                var eq = true
                var k = e.startIndex
                for b in cand {
                    if snap.nameLowerBlob[k] != b { eq = false; break }
                    k += 1
                }
                if eq { return true }
            }
            return false
        case .sizeRange(let lo, let hi):
            if snap.flags[i] & EFlag.dir != 0 { return false }
            let s = snap.sizes[i]
            return s >= lo && s < hi
        case .dateRange(let lo, let hi, let creation):
            let t = creation ? snap.ctimes[i] : snap.mtimes[i]
            return t >= lo && t < hi
        case .emptyDir:
            return snap.isEmptyDir(idx)
        case .parentEq(let p):
            return snap.parents[i] == p
        case .inFolder(let p):
            return snap.isDescendant(idx, of: p)
        case .text:
            return matchText(idx, snap, scratch)
        }
    }

    private func matchText(_ idx: Int32, _ snap: IndexSnapshot, _ scratch: EvalScratch) -> Bool {
        // 正则
        if let re = regex {
            let subject: String
            if matchPath {
                if scratch.pathStr == nil { scratch.pathStr = snap.pathString(of: idx) }
                subject = scratch.pathStr!
            } else {
                if scratch.nameStr == nil { scratch.nameStr = snap.nameString(idx) }
                subject = scratch.nameStr!
            }
            let r = NSRange(subject.startIndex..., in: subject)
            return re.firstMatch(in: subject, options: [], range: r) != nil
        }

        let needle = matchCase ? needleOrig : needleLower

        if matchPath {
            let bytes: [UInt8]
            if matchCase {
                if scratch.origPath == nil { scratch.origPath = snap.origPathBytes(of: idx) }
                bytes = scratch.origPath!
            } else {
                if scratch.lowerPath == nil { scratch.lowerPath = snap.lowerPathBytes(of: idx) }
                bytes = scratch.lowerPath!
            }
            return bytes.withUnsafeBufferPointer { bp in
                guard let base = bp.baseAddress else { return false }
                if isGlob { return globMatch(base, bp.count, needle) }
                return containsSub(base, bp.count, needle, wholeWord: wholeWord)
            }
        } else {
            let (lo, hi) = matchCase ? snap.origNameRange(idx) : snap.lowerNameRange(idx)
            let blob = matchCase ? snap.nameOrigBlob : snap.nameLowerBlob
            return blob.withUnsafeBufferPointer { bp in
                guard let base = bp.baseAddress else { return false }
                if isGlob { return globMatch(base + lo, hi - lo, needle) }
                return containsSub(base + lo, hi - lo, needle, wholeWord: wholeWord)
            }
        }
    }
}

extension QNode {
    func matches(_ idx: Int32, _ snap: IndexSnapshot, _ scratch: EvalScratch) -> Bool {
        switch self {
        case .alwaysTrue: return true
        case .alwaysFalse: return false
        case .term(let t): return t.matches(idx, snap, scratch)
        case .not(let n): return !n.matches(idx, snap, scratch)
        case .and(let list):
            for n in list where !n.matches(idx, snap, scratch) { return false }
            return true
        case .or(let list):
            for n in list where n.matches(idx, snap, scratch) { return true }
            return false
        }
    }
}

// MARK: - 排序

enum SortKey: String {
    case name, path, size, mtime
}

func sortResults(_ results: [Int32], snap: IndexSnapshot, key: SortKey, ascending: Bool) -> [Int32] {
    var arr = results
    switch key {
    case .name:
        snap.nameLowerBlob.withUnsafeBufferPointer { bp in
            guard let base = bp.baseAddress else { return }
            arr.sort { a, b in
                let (la, ha) = snap.lowerNameRange(a)
                let (lb, hb) = snap.lowerNameRange(b)
                let c = memcmp(base + la, base + lb, min(ha - la, hb - lb))
                let less: Bool
                if c != 0 { less = c < 0 }
                else if (ha - la) != (hb - lb) { less = (ha - la) < (hb - lb) }
                else { less = a < b }
                return ascending ? less : !less
            }
        }
    case .size:
        arr.sort { a, b in
            let sa = snap.sizes[Int(a)], sb = snap.sizes[Int(b)]
            if sa != sb { return ascending ? sa < sb : sa > sb }
            return a < b
        }
    case .mtime:
        arr.sort { a, b in
            let ta = snap.mtimes[Int(a)], tb = snap.mtimes[Int(b)]
            if ta != tb { return ascending ? ta < tb : ta > tb }
            return a < b
        }
    case .path:
        // 需要物化路径;结果集很大时代价较高,但保持正确性
        let paths = arr.map { snap.pathString(of: $0) }
        var order = Array(arr.indices)
        order.sort { x, y in
            let c = paths[x].compare(paths[y])
            if c != .orderedSame { return ascending ? c == .orderedAscending : c == .orderedDescending }
            return arr[x] < arr[y]
        }
        arr = order.map { arr[$0] }
    }
    return arr
}

// MARK: - 搜索引擎

struct SearchStats {
    var resultCount = 0
    var elapsedMs = 0.0
    var totalObjects = 0
}

final class SearchEngine {
    private let queue = DispatchQueue(label: "search.engine", qos: .userInitiated)
    private let genLock = NSLock()
    private var generation: UInt64 = 0

    private func bumpGeneration() -> UInt64 {
        genLock.lock(); defer { genLock.unlock() }
        generation += 1
        return generation
    }
    private func isCurrent(_ g: UInt64) -> Bool {
        genLock.lock(); defer { genLock.unlock() }
        return g == generation
    }

    /// 异步搜索;完成回调在主线程,若期间有新搜索则本次静默丢弃
    func search(index: FileIndex, text: String, options: GlobalSearchOptions,
                filter: TypeFilter, sortKey: SortKey, ascending: Bool,
                completion: @escaping (IndexSnapshot, [Int32], SearchStats) -> Void) {
        let gen = bumpGeneration()
        queue.async { [weak self] in
            guard let self, self.isCurrent(gen) else { return }
            let t0 = DispatchTime.now()
            let snap = index.snapshot()
            var node = QueryCompiler.compile(text, options: options, snapshot: snap)
            if let filterNode = filter.compile() {
                node = .and([filterNode, node])
            }
            var results = Self.executeQuery(node, snap: snap) { self.isCurrent(gen) }
            guard self.isCurrent(gen) else { return }
            results = sortResults(results, snap: snap, key: sortKey, ascending: ascending)
            guard self.isCurrent(gen) else { return }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1_000_000
            let stats = SearchStats(resultCount: results.count, elapsedMs: elapsed, totalObjects: snap.liveCount)
            DispatchQueue.main.async {
                guard self.isCurrent(gen) else { return }
                completion(snap, results, stats)
            }
        }
    }

    // MARK: 快速路径:从查询中提取一个必要的字面子串,直接对文件名 blob 整体扫描
    // (Everything 同款策略:memchr 扫 40MB 连续内存 ≫ 逐条目匹配)

    /// 从顶层 AND 的必要文本词中选出最长字面 needle;通配符词取其最长字面段
    static func extractScanNeedle(_ node: QNode) -> (needle: [UInt8], useOrig: Bool)? {
        var best: ([UInt8], Bool)? = nil
        func consider(_ t: CompiledTerm) {
            // 单扩展名过滤等价于子串 ".ext",同样可走 blob 快扫
            if case .ext(let list) = t.kind, list.count == 1, list[0].count >= 2 {
                let needle = [UInt8(ascii: ".")] + list[0]
                if best == nil || needle.count > best!.0.count { best = (needle, false) }
                return
            }
            guard case .text = t.kind, t.regex == nil, !t.matchPath else { return }
            var needle = t.matchCase ? t.needleOrig : t.needleLower
            if t.isGlob {
                // 取 * ? 之间最长的字面段
                var bestRun: [UInt8] = []
                var run: [UInt8] = []
                for b in needle {
                    if b == UInt8(ascii: "*") || b == UInt8(ascii: "?") {
                        if run.count > bestRun.count { bestRun = run }
                        run = []
                    } else {
                        run.append(b)
                    }
                }
                if run.count > bestRun.count { bestRun = run }
                needle = bestRun
            }
            guard needle.count >= 2 else { return }
            if best == nil || needle.count > best!.0.count { best = (needle, t.matchCase) }
        }
        switch node {
        case .term(let t): consider(t)
        case .and(let list):
            for sub in list { if case .term(let t) = sub { consider(t) } }
        default: break
        }
        return best
    }

    /// blob 整扫:memchr 找 needle 的所有出现 → 映射回所在条目 → 完整谓词复核
    static func blobScanExecute(_ node: QNode, snap: IndexSnapshot,
                                needle: [UInt8], useOrig: Bool,
                                isCurrent: () -> Bool) -> [Int32] {
        let n = snap.count
        let chunkSize = 131072
        let chunks = (n + chunkSize - 1) / chunkSize
        var buffers = [[Int32]](repeating: [], count: chunks)
        let blob = useOrig ? snap.nameOrigBlob : snap.nameLowerBlob
        let offs = useOrig ? snap.nameOrigOff : snap.nameLowerOff
        let deadOrRoot = EFlag.dead | EFlag.root

        buffers.withUnsafeMutableBufferPointer { bufPtr in
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                guard isCurrent() else { return }
                let loEntry = ci * chunkSize
                let hiEntry = min(n, loEntry + chunkSize)
                var out: [Int32] = []
                let scratch = EvalScratch()
                blob.withUnsafeBufferPointer { bp in
                    guard let base = bp.baseAddress else { return }
                    needle.withUnsafeBufferPointer { nb in
                        guard let np = nb.baseAddress else { return }
                        let nLen = nb.count
                        let chunkEnd = Int(offs[hiEntry])
                        var pos = Int(offs[loEntry])
                        var entry = loEntry
                        while pos < chunkEnd {
                            let hit = findSub(base, chunkEnd, np, nLen, from: pos)
                            if hit < 0 { break }
                            // 定位命中所在条目(偏移递增,游标只前进)
                            while Int(offs[entry + 1]) <= hit { entry += 1 }
                            if hit + nLen <= Int(offs[entry + 1]) {
                                // 完整落在一个名字内 → 复核完整谓词
                                if snap.flags[entry] & deadOrRoot == 0 {
                                    let idx = Int32(entry)
                                    scratch.reset(idx)
                                    if node.matches(idx, snap, scratch) { out.append(idx) }
                                }
                                pos = Int(offs[entry + 1])   // 跳到下一个名字
                            } else {
                                pos = hit + 1                 // 跨名字边界的伪命中
                            }
                        }
                    }
                }
                bufPtr[ci] = out
            }
        }
        var total = 0
        for b in buffers { total += b.count }
        var results = [Int32]()
        results.reserveCapacity(total)
        for b in buffers { results.append(contentsOf: b) }
        return results
    }

    /// 同步执行(自测用)
    static func executeQuery(_ node: QNode, snap: IndexSnapshot, isCurrent: () -> Bool = { true }) -> [Int32] {
        let n = snap.count
        guard n > 0 else { return [] }
        if let (needle, useOrig) = extractScanNeedle(node) {
            return blobScanExecute(node, snap: snap, needle: needle, useOrig: useOrig, isCurrent: isCurrent)
        }
        let chunkSize = 65536
        let chunks = (n + chunkSize - 1) / chunkSize
        var buffers = [[Int32]](repeating: [], count: chunks)

        // 简单查询走快速路径判断
        buffers.withUnsafeMutableBufferPointer { bufPtr in
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                guard isCurrent() else { return }
                let lo = ci * chunkSize
                let hi = min(n, lo + chunkSize)
                var out: [Int32] = []
                out.reserveCapacity(256)
                let scratch = EvalScratch()
                let deadOrRoot = EFlag.dead | EFlag.root
                for i in lo..<hi {
                    if snap.flags[i] & deadOrRoot != 0 { continue }
                    let idx = Int32(i)
                    scratch.reset(idx)
                    if node.matches(idx, snap, scratch) { out.append(idx) }
                }
                bufPtr[ci] = out
            }
        }
        var total = 0
        for b in buffers { total += b.count }
        var results = [Int32]()
        results.reserveCapacity(total)
        for b in buffers { results.append(contentsOf: b) }
        return results
    }
}
