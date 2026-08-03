import Foundation

// 索引条目标志位
enum EFlag {
    static let dir: UInt8 = 1 << 0
    static let dead: UInt8 = 1 << 1
    static let symlink: UInt8 = 1 << 2
    static let root: UInt8 = 1 << 3
}

// 扫描器产出的单个条目
struct ScannedItem {
    var nameOrig: [UInt8]
    var nameLower: [UInt8]
    var isDir: Bool
    var isSymlink: Bool
    var size: Int64
    var mtime: Int64
    var ctime: Int64
}

/// 全盘文件索引。Struct-of-Arrays 布局:文件名连续存放在两个字节 blob
/// (原始大小写 + 小写折叠)中,目录树用 parent/firstChild/nextSibling 表示,
/// 与 Everything 相同的思路 —— 全路径按需由父链拼出,内存占用极小。
final class FileIndex {
    var nameOrigBlob: [UInt8] = []
    var nameOrigOff: [UInt32] = [0]
    var nameLowerBlob: [UInt8] = []
    var nameLowerOff: [UInt32] = [0]
    var parents: [Int32] = []
    var firstChild: [Int32] = []
    var nextSibling: [Int32] = []
    var sizes: [Int64] = []
    var mtimes: [Int64] = []
    var ctimes: [Int64] = []
    var flags: [UInt8] = []
    var rootIndices: [Int32] = []
    var rootNames: [Int32: String] = [:]
    private(set) var deadCount = 0
    private(set) var mutations: UInt64 = 0

    private let lockPtr: UnsafeMutablePointer<pthread_rwlock_t>

    init() {
        lockPtr = .allocate(capacity: 1)
        pthread_rwlock_init(lockPtr, nil)
    }
    deinit {
        pthread_rwlock_destroy(lockPtr)
        lockPtr.deallocate()
    }

    func rlock() { pthread_rwlock_rdlock(lockPtr) }
    func wlock() { pthread_rwlock_wrlock(lockPtr) }
    func unlock() { pthread_rwlock_unlock(lockPtr) }

    var count: Int { parents.count }
    var liveCount: Int {
        rlock(); defer { unlock() }
        return parents.count - deadCount - rootIndices.count
    }

    // MARK: - 写入(内部方法要求已持有写锁)

    @discardableResult
    private func appendEntryLocked(nameOrig: [UInt8], nameLower: [UInt8], parent: Int32,
                                   isDir: Bool, isSymlink: Bool,
                                   size: Int64, mtime: Int64, ctime: Int64,
                                   extraFlags: UInt8 = 0) -> Int32 {
        let idx = Int32(parents.count)
        nameOrigBlob.append(contentsOf: nameOrig)
        nameOrigOff.append(UInt32(nameOrigBlob.count))
        nameLowerBlob.append(contentsOf: nameLower)
        nameLowerOff.append(UInt32(nameLowerBlob.count))
        parents.append(parent)
        firstChild.append(-1)
        if parent >= 0 {
            nextSibling.append(firstChild[Int(parent)])
            firstChild[Int(parent)] = idx
        } else {
            nextSibling.append(-1)
        }
        sizes.append(size)
        mtimes.append(mtime)
        ctimes.append(ctime)
        var f: UInt8 = extraFlags
        if isDir { f |= EFlag.dir }
        if isSymlink { f |= EFlag.symlink }
        flags.append(f)
        mutations &+= 1
        return idx
    }

    /// 添加索引根(如 "/" 或 "/Volumes/外置盘")
    func addRoot(path: String) -> Int32 {
        wlock(); defer { unlock() }
        let name = (path == "/") ? "" : path
        let orig = Array(name.precomposedStringWithCanonicalMapping.utf8)
        let lower = Array(name.precomposedStringWithCanonicalMapping.lowercased().utf8)
        let idx = appendEntryLocked(nameOrig: orig, nameLower: lower, parent: -1,
                                    isDir: true, isSymlink: false,
                                    size: 0, mtime: 0, ctime: 0, extraFlags: EFlag.root)
        rootIndices.append(idx)
        rootNames[idx] = path
        return idx
    }

    /// 批量追加一个目录下的所有子项,返回与 items 对齐的新索引数组
    func appendBatch(parent: Int32, items: [ScannedItem]) -> [Int32] {
        wlock(); defer { unlock() }
        var out: [Int32] = []
        out.reserveCapacity(items.count)
        for it in items {
            out.append(appendEntryLocked(nameOrig: it.nameOrig, nameLower: it.nameLower,
                                         parent: parent, isDir: it.isDir, isSymlink: it.isSymlink,
                                         size: it.size, mtime: it.mtime, ctime: it.ctime))
        }
        return out
    }

    /// 单个追加(FSEvents 增量更新用)
    func appendSingle(parent: Int32, item: ScannedItem) -> Int32 {
        wlock(); defer { unlock() }
        return appendEntryLocked(nameOrig: item.nameOrig, nameLower: item.nameLower,
                                 parent: parent, isDir: item.isDir, isSymlink: item.isSymlink,
                                 size: item.size, mtime: item.mtime, ctime: item.ctime)
    }

    func updateMeta(_ idx: Int32, size: Int64, mtime: Int64, ctime: Int64) {
        wlock(); defer { unlock() }
        let i = Int(idx)
        guard i < parents.count, flags[i] & EFlag.dead == 0 else { return }
        sizes[i] = size
        mtimes[i] = mtime
        ctimes[i] = ctime
        mutations &+= 1
    }

    /// 标记整棵子树为已删除,并从父目录的子链中摘除
    func markDeadSubtree(_ idx: Int32) {
        wlock(); defer { unlock() }
        let i = Int(idx)
        guard i < parents.count, flags[i] & EFlag.dead == 0, flags[i] & EFlag.root == 0 else { return }
        // 从父链摘除
        let p = parents[i]
        if p >= 0 {
            if firstChild[Int(p)] == idx {
                firstChild[Int(p)] = nextSibling[i]
            } else {
                var c = firstChild[Int(p)]
                while c >= 0 && nextSibling[Int(c)] != idx { c = nextSibling[Int(c)] }
                if c >= 0 { nextSibling[Int(c)] = nextSibling[i] }
            }
        }
        // DFS 标记
        var stack: [Int32] = [idx]
        while let cur = stack.popLast() {
            let ci = Int(cur)
            if flags[ci] & EFlag.dead != 0 { continue }
            flags[ci] |= EFlag.dead
            deadCount += 1
            var ch = firstChild[ci]
            while ch >= 0 {
                stack.append(ch)
                ch = nextSibling[Int(ch)]
            }
        }
        mutations &+= 1
    }

    // MARK: - 读取

    func findChildLocked(_ dir: Int32, lowerName: [UInt8]) -> Int32 {
        var c = firstChild[Int(dir)]
        while c >= 0 {
            let ci = Int(c)
            if flags[ci] & EFlag.dead == 0 {
                let lo = Int(nameLowerOff[ci]), hi = Int(nameLowerOff[ci + 1])
                if hi - lo == lowerName.count {
                    var eq = true
                    for k in 0..<lowerName.count where nameLowerBlob[lo + k] != lowerName[k] { eq = false; break }
                    if eq { return c }
                }
            }
            c = nextSibling[ci]
        }
        return -1
    }

    /// 把绝对路径解析为索引下标(大小写不敏感)
    func resolve(path: String) -> Int32 {
        rlock(); defer { unlock() }
        return resolveLocked(path: path)
    }

    func resolveLocked(path: String) -> Int32 {
        let norm = path.hasSuffix("/") && path != "/" ? String(path.dropLast()) : path
        // 选取最长匹配的根
        var best: (idx: Int32, rest: Substring)? = nil
        for r in rootIndices {
            guard let rp = rootNames[r] else { continue }
            if norm == rp { return r }
            let prefix = rp == "/" ? "/" : rp + "/"
            if norm.hasPrefix(prefix) {
                if best == nil || rp.count > (rootNames[best!.idx]?.count ?? 0) {
                    best = (r, norm.dropFirst(prefix.count))
                }
            }
        }
        guard let (rootIdx, rest) = best else { return -1 }
        var cur = rootIdx
        for comp in rest.split(separator: "/") {
            let lower = Array(String(comp).precomposedStringWithCanonicalMapping.lowercased().utf8)
            cur = findChildLocked(cur, lowerName: lower)
            if cur < 0 { return -1 }
        }
        return cur
    }

    func nameStringLocked(_ idx: Int32) -> String {
        let i = Int(idx)
        let lo = Int(nameOrigOff[i]), hi = Int(nameOrigOff[i + 1])
        return String(decoding: nameOrigBlob[lo..<hi], as: UTF8.self)
    }

    func pathLocked(of idx: Int32) -> String {
        let i = Int(idx)
        if flags[i] & EFlag.root != 0 { return rootNames[idx] ?? "/" }
        var comps: [String] = []
        var cur = idx
        while cur >= 0 && flags[Int(cur)] & EFlag.root == 0 {
            comps.append(nameStringLocked(cur))
            cur = parents[Int(cur)]
        }
        let rootPath = cur >= 0 ? (rootNames[cur] ?? "/") : "/"
        let joined = comps.reversed().joined(separator: "/")
        return rootPath == "/" ? "/" + joined : rootPath + "/" + joined
    }

    // MARK: - 快照(搜索与 UI 均基于快照,拿到后无需加锁;数组为 CoW 引用,开销 O(1))

    func snapshot() -> IndexSnapshot {
        rlock(); defer { unlock() }
        return IndexSnapshot(
            nameOrigBlob: nameOrigBlob, nameOrigOff: nameOrigOff,
            nameLowerBlob: nameLowerBlob, nameLowerOff: nameLowerOff,
            parents: parents, firstChild: firstChild, nextSibling: nextSibling,
            sizes: sizes, mtimes: mtimes, ctimes: ctimes, flags: flags,
            rootNames: rootNames, count: parents.count,
            deadCount: deadCount, rootCount: rootIndices.count,
            mutations: mutations)
    }
}

/// 索引的不可变快照 —— 搜索、排序、表格渲染全部走这里,无锁。
struct IndexSnapshot {
    let nameOrigBlob: [UInt8]
    let nameOrigOff: [UInt32]
    let nameLowerBlob: [UInt8]
    let nameLowerOff: [UInt32]
    let parents: [Int32]
    let firstChild: [Int32]
    let nextSibling: [Int32]
    let sizes: [Int64]
    let mtimes: [Int64]
    let ctimes: [Int64]
    let flags: [UInt8]
    let rootNames: [Int32: String]
    let count: Int
    let deadCount: Int
    let rootCount: Int
    let mutations: UInt64

    var liveCount: Int { count - deadCount - rootCount }

    func isDir(_ idx: Int32) -> Bool { flags[Int(idx)] & EFlag.dir != 0 }

    func nameString(_ idx: Int32) -> String {
        let i = Int(idx)
        let lo = Int(nameOrigOff[i]), hi = Int(nameOrigOff[i + 1])
        return String(decoding: nameOrigBlob[lo..<hi], as: UTF8.self)
    }

    func lowerNameRange(_ idx: Int32) -> (Int, Int) {
        let i = Int(idx)
        return (Int(nameLowerOff[i]), Int(nameLowerOff[i + 1]))
    }

    func origNameRange(_ idx: Int32) -> (Int, Int) {
        let i = Int(idx)
        return (Int(nameOrigOff[i]), Int(nameOrigOff[i + 1]))
    }

    func pathString(of idx: Int32) -> String {
        let i = Int(idx)
        if flags[i] & EFlag.root != 0 { return rootNames[idx] ?? "/" }
        var comps: [String] = []
        var cur = idx
        while cur >= 0 && flags[Int(cur)] & EFlag.root == 0 {
            comps.append(nameString(cur))
            cur = parents[Int(cur)]
        }
        let rootPath = cur >= 0 ? (rootNames[cur] ?? "/") : "/"
        let joined = comps.reversed().joined(separator: "/")
        return rootPath == "/" ? "/" + joined : rootPath + "/" + joined
    }

    func parentPathString(of idx: Int32) -> String {
        let p = parents[Int(idx)]
        if p < 0 { return "" }
        return pathString(of: p)
    }

    /// 小写全路径字节(path: 搜索用)
    func lowerPathBytes(of idx: Int32) -> [UInt8] {
        let i = Int(idx)
        if flags[i] & EFlag.root != 0 {
            return Array((rootNames[idx] ?? "/").lowercased().utf8)
        }
        var chain: [Int32] = []
        var cur = idx
        while cur >= 0 && flags[Int(cur)] & EFlag.root == 0 {
            chain.append(cur)
            cur = parents[Int(cur)]
        }
        let rootPath = cur >= 0 ? (rootNames[cur] ?? "/") : "/"
        var out: [UInt8] = Array(rootPath == "/" ? "".utf8 : rootPath.lowercased().utf8)
        for c in chain.reversed() {
            out.append(UInt8(ascii: "/"))
            let (lo, hi) = lowerNameRange(c)
            out.append(contentsOf: nameLowerBlob[lo..<hi])
        }
        return out
    }

    /// 原始大小写全路径字节(区分大小写的 path: 搜索用)
    func origPathBytes(of idx: Int32) -> [UInt8] {
        return Array(pathString(of: idx).utf8)
    }

    /// 提取小写扩展名字节(不含点);无扩展名返回空
    func lowerExtBytes(of idx: Int32) -> ArraySlice<UInt8> {
        let (lo, hi) = lowerNameRange(idx)
        var dot = -1
        var k = hi - 1
        while k > lo {
            if nameLowerBlob[k] == UInt8(ascii: ".") { dot = k; break }
            k -= 1
        }
        if dot <= lo { return nameLowerBlob[hi..<hi] }
        return nameLowerBlob[(dot + 1)..<hi]
    }

    /// 目录是否为空(无存活子项)
    func isEmptyDir(_ idx: Int32) -> Bool {
        guard isDir(idx) else { return false }
        var c = firstChild[Int(idx)]
        while c >= 0 {
            if flags[Int(c)] & EFlag.dead == 0 { return false }
            c = nextSibling[Int(c)]
        }
        return true
    }

    /// idx 是否位于 ancestor 目录之下(任意深度)
    func isDescendant(_ idx: Int32, of ancestor: Int32) -> Bool {
        var cur = parents[Int(idx)]
        while cur >= 0 {
            if cur == ancestor { return true }
            cur = parents[Int(cur)]
        }
        return false
    }

    /// 解析绝对路径(与 FileIndex.resolve 相同逻辑,但在快照上)
    func resolve(path: String) -> Int32 {
        let norm = path.hasSuffix("/") && path != "/" ? String(path.dropLast()) : path
        var roots: [(Int32, String)] = []
        for (idx, rp) in rootNames { roots.append((idx, rp)) }
        var best: (idx: Int32, rest: Substring)? = nil
        for (r, rp) in roots {
            if norm == rp { return r }
            let prefix = rp == "/" ? "/" : rp + "/"
            if norm.hasPrefix(prefix) {
                if best == nil || rp.count > (rootNames[best!.idx]?.count ?? 0) {
                    best = (r, norm.dropFirst(prefix.count))
                }
            }
        }
        guard let (rootIdx, rest) = best else { return -1 }
        var cur = rootIdx
        for comp in rest.split(separator: "/") {
            let lower = Array(String(comp).precomposedStringWithCanonicalMapping.lowercased().utf8)
            cur = findChild(cur, lowerName: lower)
            if cur < 0 { return -1 }
        }
        return cur
    }

    func findChild(_ dir: Int32, lowerName: [UInt8]) -> Int32 {
        var c = firstChild[Int(dir)]
        while c >= 0 {
            let ci = Int(c)
            if flags[ci] & EFlag.dead == 0 {
                let lo = Int(nameLowerOff[ci]), hi = Int(nameLowerOff[ci + 1])
                if hi - lo == lowerName.count {
                    var eq = true
                    for k in 0..<lowerName.count where nameLowerBlob[lo + k] != lowerName[k] { eq = false; break }
                    if eq { return c }
                }
            }
            c = nextSibling[ci]
        }
        return -1
    }
}
