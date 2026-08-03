import Foundation
import CoreServices

/// FSEvents 实时监听:文件级事件 → 增量维护索引(新增/删除/改名/元数据变化)。
/// 支持从历史事件 ID 重放,配合索引持久化实现"重启秒开不漏更新"。
final class FSEventsWatcher {
    private var stream: FSEventStreamRef?
    private let index: FileIndex
    private let pathExcludes: Set<String>
    private let nameExcludes: Set<String>
    private let queue = DispatchQueue(label: "fsevents.reconcile", qos: .utility)
    private(set) var lastEventId: FSEventStreamEventId = 0
    var onIdsWrapped: (() -> Void)?       // 事件日志被清空 → 需要全量重建
    var onCatchUpDone: (() -> Void)?      // 历史事件重放完毕

    init(index: FileIndex, pathExcludes: Set<String>, nameExcludes: Set<String>) {
        self.index = index
        self.pathExcludes = pathExcludes
        self.nameExcludes = nameExcludes
    }

    func start(paths: [String], sinceWhen: FSEventStreamEventId) {
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, eventIds in
            guard let info = info else { return }
            let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = unsafeBitCast(eventPaths, to: CFArray.self) as! [String]
            for i in 0..<numEvents {
                watcher.handleEvent(path: cfPaths[i], flags: eventFlags[i], id: eventIds[i])
            }
            watcher.eventsBatchDone()
        }

        let flags: UInt32 = UInt32(kFSEventStreamCreateFlagFileEvents)
            | UInt32(kFSEventStreamCreateFlagUseCFTypes)
            | UInt32(kFSEventStreamCreateFlagWatchRoot)

        guard let s = FSEventStreamCreate(kCFAllocatorDefault, callback, &context,
                                          paths as CFArray, sinceWhen, 1.0,
                                          FSEventStreamCreateFlags(flags)) else { return }
        stream = s
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
    }

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    static func currentEventId() -> FSEventStreamEventId {
        return FSEventsGetCurrentEventId()
    }

    // MARK: - 变更通知(节流 1 秒 + 尾随触发,UI 据此刷新当前搜索)

    private var lastChangePost = Date.distantPast
    private var trailingPost: DispatchWorkItem?

    func eventsBatchDone() {
        let now = Date()
        if now.timeIntervalSince(lastChangePost) >= 1.0 {
            lastChangePost = now
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .telIndexChanged, object: nil)
            }
        } else if trailingPost == nil {
            let w = DispatchWorkItem { [weak self] in
                self?.trailingPost = nil
                self?.lastChangePost = Date()
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .telIndexChanged, object: nil)
                }
            }
            trailingPost = w
            queue.asyncAfter(deadline: .now() + 1.0, execute: w)
        }
    }

    // MARK: - 事件处理(在 queue 上串行执行)

    private func handleEvent(path rawPath: String, flags: FSEventStreamEventFlags, id: FSEventStreamEventId) {
        if id > lastEventId { lastEventId = id }

        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagEventIdsWrapped) != 0 {
            onIdsWrapped?()
            return
        }
        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagHistoryDone) != 0 {
            onCatchUpDone?()
            return
        }

        var path = rawPath
        if path.count > 1 && path.hasSuffix("/") { path = String(path.dropLast()) }
        guard !path.isEmpty else { return }
        if isExcluded(path) { return }

        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
            resyncSubtree(path)
            return
        }
        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagUnmount) != 0 {
            let idx = index.resolve(path: path)
            if idx >= 0 { index.markDeadSubtree(idx) }
            return
        }
        reconcile(path)
    }

    private func isExcluded(_ path: String) -> Bool {
        // 路径本身或任一祖先在排除列表
        var p = path
        while true {
            if pathExcludes.contains(p) { return true }
            guard let slash = p.lastIndex(of: "/"), p != "/" else { break }
            p = slash == p.startIndex ? "/" : String(p[..<slash])
            if p == "/" { break }
        }
        // 名称排除
        for comp in path.split(separator: "/") {
            if nameExcludes.contains(String(comp)) { return true }
        }
        return false
    }

    /// 单路径对账:磁盘上存在 → 确保索引里有且元数据最新;不存在 → 从索引移除
    private func reconcile(_ path: String) {
        var st = stat()
        let exists = path.withCString { lstat($0, &st) } == 0

        let idx = index.resolve(path: path)

        if !exists {
            if idx >= 0 { index.markDeadSubtree(idx) }
            return
        }

        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        let isLink = (st.st_mode & S_IFMT) == S_IFLNK
        let size = isDir ? Int64(0) : Int64(st.st_size)
        let mtime = Int64(st.st_mtimespec.tv_sec)
        let ctime = Int64(st.st_birthtimespec.tv_sec)

        if idx >= 0 {
            // 类型变化(文件↔目录)按删除+重建处理
            let snap = index.snapshot()
            if snap.isDir(idx) != isDir {
                index.markDeadSubtree(idx)
                addPath(path, isDir: isDir, isLink: isLink, size: size, mtime: mtime, ctime: ctime)
            } else {
                index.updateMeta(idx, size: size, mtime: mtime, ctime: ctime)
            }
        } else {
            addPath(path, isDir: isDir, isLink: isLink, size: size, mtime: mtime, ctime: ctime)
        }
    }

    /// 添加一个路径(逐级补齐缺失的祖先目录);若是目录则同步扫描其子树
    private func addPath(_ path: String, isDir: Bool, isLink: Bool, size: Int64, mtime: Int64, ctime: Int64) {
        guard let slash = path.lastIndex(of: "/") else { return }
        let parentPath = slash == path.startIndex ? "/" : String(path[..<slash])
        let name = String(path[path.index(after: slash)...])
        guard !name.isEmpty else { return }
        if nameExcludes.contains(name) { return }

        var parentIdx = index.resolve(path: parentPath)
        if parentIdx < 0 {
            // 祖先缺失:递归补齐
            var st = stat()
            guard parentPath.withCString({ lstat($0, &st) }) == 0,
                  (st.st_mode & S_IFMT) == S_IFDIR else { return }
            addPath(parentPath, isDir: true, isLink: false, size: 0,
                    mtime: Int64(st.st_mtimespec.tv_sec), ctime: Int64(st.st_birthtimespec.tv_sec))
            parentIdx = index.resolve(path: parentPath)
            guard parentIdx >= 0 else { return }
        }

        // 防止并发下重复添加
        let existing = index.resolve(path: path)
        if existing >= 0 { return }

        let nfc = name.precomposedStringWithCanonicalMapping
        let item = ScannedItem(nameOrig: Array(nfc.utf8),
                               nameLower: Array(nfc.lowercased().utf8),
                               isDir: isDir, isSymlink: isLink,
                               size: size, mtime: mtime, ctime: ctime)
        let newIdx = index.appendSingle(parent: parentIdx, item: item)
        if isDir && !isLink && !pathExcludes.contains(path) {
            DiskScanner.scanSubtreeSync(index: index, dirIdx: newIdx, path: path,
                                        pathExcludes: pathExcludes, nameExcludes: nameExcludes)
        }
    }

    /// 目录内容需要重扫(事件合并/丢失):删掉这棵子树重建
    private func resyncSubtree(_ path: String) {
        var st = stat()
        let exists = path.withCString { lstat($0, &st) } == 0
        let idx = index.resolve(path: path)
        if idx >= 0 { index.markDeadSubtree(idx) }
        guard exists, (st.st_mode & S_IFMT) == S_IFDIR else { return }
        addPath(path, isDir: true, isLink: false, size: 0,
                mtime: Int64(st.st_mtimespec.tv_sec), ctime: Int64(st.st_birthtimespec.tv_sec))
    }
}
