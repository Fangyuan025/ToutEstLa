import Foundation

extension Notification.Name {
    static let telIndexProgress = Notification.Name("telIndexProgress")
    static let telIndexFinished = Notification.Name("telIndexFinished")
    static let telIndexStarted = Notification.Name("telIndexStarted")
    static let telIndexChanged = Notification.Name("telIndexChanged")   // FSEvents 增量更新后
}

/// 用户偏好
struct Prefs {
    static var includeExternalVolumes: Bool {
        get { UserDefaults.standard.bool(forKey: "includeExternalVolumes") }
        set { UserDefaults.standard.set(newValue, forKey: "includeExternalVolumes") }
    }
    static var userExcludes: [String] {
        get { UserDefaults.standard.stringArray(forKey: "userExcludes") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "userExcludes") }
    }
    static var hotkeyEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "hotkeyEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hotkeyEnabled") }
    }
    static var matchCase: Bool {
        get { UserDefaults.standard.bool(forKey: "matchCase") }
        set { UserDefaults.standard.set(newValue, forKey: "matchCase") }
    }
    static var wholeWord: Bool {
        get { UserDefaults.standard.bool(forKey: "wholeWord") }
        set { UserDefaults.standard.set(newValue, forKey: "wholeWord") }
    }
    static var matchPath: Bool {
        get { UserDefaults.standard.bool(forKey: "matchPath") }
        set { UserDefaults.standard.set(newValue, forKey: "matchPath") }
    }
    static var useRegex: Bool {
        get { UserDefaults.standard.bool(forKey: "useRegex") }
        set { UserDefaults.standard.set(newValue, forKey: "useRegex") }
    }
}

/// 全局应用状态:索引生命周期管理
final class AppState {
    static let shared = AppState()

    private(set) var index = FileIndex()
    let engine = SearchEngine()
    private var scanner: DiskScanner?
    private var watcher: FSEventsWatcher?
    private(set) var scanning = false
    private(set) var indexReady = false
    private(set) var lastScanDuration: TimeInterval = 0
    private(set) var deniedDirs = 0
    private var scanStartEventId: UInt64 = 0
    private var saveTimer: Timer?

    // 系统级默认排除:固件链接去重 + 系统卷噪音
    static let defaultPathExcludes: Set<String> = [
        "/System/Volumes/Data",       // 与固件链接内容重复
        "/System/Volumes/Preboot",
        "/System/Volumes/VM",
        "/System/Volumes/Update",
        "/System/Volumes/Hardware",
        "/System/Volumes/iSCPreboot",
        "/System/Volumes/xarts",
        "/System/Volumes/Recovery",
        "/private/var/vm",
        "/dev",
        "/Volumes",                   // 外置卷单独作为根处理
        "/home",
        "/net",
        "/cores",
    ]
    static let defaultNameExcludes: Set<String> = [
        ".fseventsd", ".Spotlight-V100", ".DocumentRevisions-V100",
        ".TemporaryItems", ".PKInstallSandboxManager-SystemSoftware",
        "com.apple.TimeMachine.localsnapshots",
    ]

    var pathExcludes: Set<String> {
        Self.defaultPathExcludes.union(Prefs.userExcludes)
    }
    var nameExcludes: Set<String> { Self.defaultNameExcludes }

    /// 索引根:环境变量 TEL_ROOTS 可覆盖(测试用)
    var roots: [String] {
        if let env = ProcessInfo.processInfo.environment["TEL_ROOTS"], !env.isEmpty {
            return env.components(separatedBy: ":")
        }
        var r = ["/"]
        if Prefs.includeExternalVolumes {
            let fm = FileManager.default
            if let vols = try? fm.contentsOfDirectory(atPath: "/Volumes") {
                for v in vols {
                    let p = "/Volumes/" + v
                    var isDir: ObjCBool = false
                    // 跳过指向 "/" 的符号链接(启动盘别名)
                    if let attrs = try? fm.attributesOfItem(atPath: p),
                       attrs[.type] as? FileAttributeType == .typeSymbolicLink { continue }
                    if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
                        r.append(p)
                    }
                }
            }
        }
        return r
    }

    private var configHash: UInt64 {
        IndexPersistence.configHash(roots: roots, excludes: Array(pathExcludes).sorted())
    }

    // MARK: - 启动

    func bootstrap() {
        if ProcessInfo.processInfo.environment["TEL_ROOTS"] == nil,
           let (loaded, eventId) = IndexPersistence.load(expectedConfigHash: configHash) {
            // 秒开:加载持久化索引 + FSEvents 事件重放补差
            index = loaded
            indexReady = true
            startWatcher(sinceWhen: eventId)
            NotificationCenter.default.post(name: .telIndexFinished, object: nil)
            scheduleAutoSave()
        } else {
            rebuild()
        }
    }

    // MARK: - 全量重建

    func rebuild() {
        guard !scanning else { return }
        scanning = true
        indexReady = false
        watcher?.stop()
        watcher = nil
        scanner?.cancel()

        let newIndex = FileIndex()
        index = newIndex
        scanStartEventId = FSEventsWatcher.currentEventId()
        let t0 = Date()
        let sc = DiskScanner(index: newIndex, pathExcludes: pathExcludes, nameExcludes: nameExcludes)
        scanner = sc
        NotificationCenter.default.post(name: .telIndexStarted, object: nil)
        sc.start(roots: roots) { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.scanning = false
                self.indexReady = true
                self.lastScanDuration = Date().timeIntervalSince(t0)
                self.deniedDirs = sc.deniedDirs
                self.startWatcher(sinceWhen: self.scanStartEventId)
                NotificationCenter.default.post(name: .telIndexFinished, object: nil)
                self.saveIndexAsync()
                self.scheduleAutoSave()
            }
        }
    }

    // MARK: - FSEvents

    private func startWatcher(sinceWhen: UInt64) {
        let w = FSEventsWatcher(index: index, pathExcludes: pathExcludes, nameExcludes: nameExcludes)
        w.onIdsWrapped = { [weak self] in
            DispatchQueue.main.async { self?.rebuild() }
        }
        watcher = w
        w.start(paths: roots, sinceWhen: sinceWhen)
    }

    // MARK: - 持久化

    func saveIndexAsync() {
        guard indexReady, ProcessInfo.processInfo.environment["TEL_ROOTS"] == nil else { return }
        let idx = index
        let eventId = watcher?.lastEventId ?? scanStartEventId
        let hash = configHash
        DispatchQueue.global(qos: .utility).async {
            IndexPersistence.save(index: idx, lastEventId: eventId, configHash: hash)
        }
    }

    func saveIndexSync() {
        guard indexReady, ProcessInfo.processInfo.environment["TEL_ROOTS"] == nil else { return }
        let eventId = watcher?.lastEventId ?? scanStartEventId
        IndexPersistence.save(index: index, lastEventId: eventId, configHash: configHash)
    }

    private func scheduleAutoSave() {
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            self?.saveIndexAsync()
        }
    }

    // MARK: - 完全磁盘访问权限检测

    static func hasFullDiskAccess() -> Bool {
        let probe = "/Library/Application Support/com.apple.TCC/TCC.db"
        let fd = open(probe, O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return errno != EPERM && errno != EACCES
    }
}
