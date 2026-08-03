import Foundation

// MARK: - 全局搜索选项(工具栏/菜单开关,对应 Everything 的"搜索"菜单)

struct GlobalSearchOptions {
    var matchCase = false
    var wholeWord = false
    var matchPath = false
    var useRegex = false
}

// MARK: - 查询 AST

indirect enum QNode {
    case and([QNode])
    case or([QNode])
    case not(QNode)
    case term(CompiledTerm)
    case alwaysTrue
    case alwaysFalse
}

enum TermKind {
    case text
    case ext([[UInt8]])                    // ext:jpg;png
    case sizeRange(Int64, Int64)           // [lo, hi)
    case dateRange(Int64, Int64, Bool)     // [lo, hi), 第三个=是否创建时间
    case emptyDir
    case fileOnly
    case folderOnly
    case parentEq(Int32)                   // 直接位于某目录
    case inFolder(Int32)                   // 位于某目录之下(任意深度)
}

struct CompiledTerm {
    var kind: TermKind = .text
    var needleLower: [UInt8] = []
    var needleOrig: [UInt8] = []
    var isGlob = false
    var regex: NSRegularExpression? = nil
    var matchCase = false
    var wholeWord = false
    var matchPath = false
}

// MARK: - 词法分析

private enum Token {
    case word(String, quoted: Bool)
    case pipe
    case bang
    case lparen
    case rparen
    case eof
}

private struct Tokenizer {
    let chars: [Character]
    var pos = 0

    init(_ s: String) { chars = Array(s) }

    mutating func next() -> Token {
        while pos < chars.count && chars[pos].isWhitespace { pos += 1 }
        guard pos < chars.count else { return .eof }
        let c = chars[pos]
        switch c {
        case "|": pos += 1; return .pipe
        case "<", "(": pos += 1; return .lparen
        case ">", ")": pos += 1; return .rparen
        case "!": pos += 1; return .bang
        default: break
        }
        // 读一个词(引号段可与非引号段拼接,如 path:"/a b/")
        var out = ""
        var quoted = false
        while pos < chars.count {
            let ch = chars[pos]
            if ch == "\"" {
                quoted = true
                pos += 1
                while pos < chars.count && chars[pos] != "\"" {
                    out.append(chars[pos]); pos += 1
                }
                if pos < chars.count { pos += 1 }  // 跳过闭引号
                continue
            }
            if ch.isWhitespace || ch == "|" || ch == "(" || ch == ")" {
                break
            }
            if ch == "<" || ch == ">" {
                // `size:>10mb`、`dm:<=2024` 里的比较符不当作分组:
                // 仅当紧跟在函数冒号之后、且其后尚未出现普通字符时放行
                var inComparatorRun = false
                if let colon = out.lastIndex(of: ":") {
                    inComparatorRun = out[out.index(after: colon)...].allSatisfy { "<>=".contains($0) }
                }
                if !inComparatorRun { break }
            }
            out.append(ch)
            pos += 1
        }
        return .word(out, quoted: quoted)
    }
}

// MARK: - 语法分析 + 编译

struct QueryCompiler {
    let options: GlobalSearchOptions
    let snapshot: IndexSnapshot?

    /// 把查询串编译为可执行的 AST;空查询返回 .alwaysTrue
    static func compile(_ text: String, options: GlobalSearchOptions, snapshot: IndexSnapshot?) -> QNode {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .alwaysTrue }
        var tk = Tokenizer(trimmed)
        var tokens: [Token] = []
        while true {
            let t = tk.next()
            tokens.append(t)
            if case .eof = t { break }
        }
        var parser = Parser(tokens: tokens, compiler: QueryCompiler(options: options, snapshot: snapshot))
        let node = parser.parseOr()
        return reorderByCost(node ?? .alwaysTrue)
    }

    /// AND 子项按求值代价升序:函数过滤(O(1))先行,路径/正则只对幸存者求值
    static func reorderByCost(_ node: QNode) -> QNode {
        switch node {
        case .and(let list):
            let mapped = list.map(reorderByCost)
            return .and(mapped.sorted { cost($0) < cost($1) })
        case .or(let list):
            return .or(list.map(reorderByCost))
        case .not(let inner):
            return .not(reorderByCost(inner))
        default:
            return node
        }
    }

    static func cost(_ node: QNode) -> Double {
        switch node {
        case .alwaysTrue, .alwaysFalse: return 0
        case .term(let t):
            guard case .text = t.kind else { return 1 }
            if t.regex != nil { return t.matchPath ? 5 : 4 }
            return t.matchPath ? 4.5 : 2
        case .not(let inner): return cost(inner)
        case .and(let list), .or(let list):
            return (list.map(cost).max() ?? 0) + 0.1
        }
    }

    private struct Parser {
        let tokens: [Token]
        var pos = 0
        let compiler: QueryCompiler

        func peek() -> Token { tokens[min(pos, tokens.count - 1)] }
        mutating func advance() { pos += 1 }

        mutating func parseOr() -> QNode? {
            var parts: [QNode] = []
            if let first = parseAnd() { parts.append(first) }
            while case .pipe = peek() {
                advance()
                if let next = parseAnd() { parts.append(next) }
            }
            if parts.isEmpty { return nil }
            return parts.count == 1 ? parts[0] : .or(parts)
        }

        mutating func parseAnd() -> QNode? {
            var parts: [QNode] = []
            while true {
                switch peek() {
                case .eof, .pipe, .rparen:
                    if parts.isEmpty { return nil }
                    return parts.count == 1 ? parts[0] : .and(parts)
                default:
                    if let u = parseUnary() { parts.append(u) }
                }
            }
        }

        mutating func parseUnary() -> QNode? {
            switch peek() {
            case .bang:
                advance()
                if let inner = parseUnary() { return .not(inner) }
                return nil
            case .lparen:
                advance()
                let inner = parseOr()
                if case .rparen = peek() { advance() }
                return inner
            case .rparen:
                advance()  // 容错:落单的右括号
                return nil
            case .pipe, .eof:
                return nil
            case .word(let w, let quoted):
                advance()
                return compiler.compileTerm(w, quoted: quoted)
            }
        }
    }

    // MARK: 单个词项编译

    func compileTerm(_ raw: String, quoted: Bool) -> QNode? {
        var text = raw
        var mods = options   // 全局开关作为默认,词项级前缀可覆盖
        var extraNodes: [QNode] = []
        var termRegex = options.useRegex

        // 逐个剥离 `xxx:` 前缀
        if !quoted {
            stripping: while let colon = text.firstIndex(of: ":") {
                let head = text[..<colon].lowercased()
                let rest = String(text[text.index(after: colon)...])
                switch head {
                case "case": mods.matchCase = true; text = rest
                case "nocase": mods.matchCase = false; text = rest
                case "ww", "wholeword": mods.wholeWord = true; text = rest
                case "noww": mods.wholeWord = false; text = rest
                case "path": mods.matchPath = true; text = rest
                case "nopath": mods.matchPath = false; text = rest
                case "regex": termRegex = true; text = rest; break stripping
                case "file", "files":
                    extraNodes.append(.term(CompiledTerm(kind: .fileOnly)))
                    text = rest
                case "folder", "folders":
                    extraNodes.append(.term(CompiledTerm(kind: .folderOnly)))
                    text = rest
                case "ext":
                    let exts = rest.split(separator: ";").map { Array($0.lowercased().utf8) }
                    extraNodes.append(.term(CompiledTerm(kind: .ext(exts))))
                    text = ""
                    break stripping
                case "size":
                    if let (lo, hi) = Self.parseSize(rest) {
                        extraNodes.append(.term(CompiledTerm(kind: .sizeRange(lo, hi))))
                    } else {
                        return .alwaysFalse
                    }
                    text = ""
                    break stripping
                case "dm", "datemodified", "dc", "datecreated":
                    let creation = head == "dc" || head == "datecreated"
                    if let (lo, hi) = Self.parseDate(rest) {
                        extraNodes.append(.term(CompiledTerm(kind: .dateRange(lo, hi, creation))))
                    } else {
                        return .alwaysFalse
                    }
                    text = ""
                    break stripping
                case "empty":
                    extraNodes.append(.term(CompiledTerm(kind: .emptyDir)))
                    text = rest
                case "parent", "infolder":
                    let dir = rest.hasSuffix("/") && rest != "/" ? String(rest.dropLast()) : rest
                    if let snap = snapshot {
                        let idx = snap.resolve(path: dir)
                        if idx < 0 { return .alwaysFalse }
                        extraNodes.append(.term(CompiledTerm(kind: head == "parent" ? .parentEq(idx) : .inFolder(idx))))
                    } else {
                        return .alwaysFalse
                    }
                    text = ""
                    break stripping
                default:
                    break stripping   // 未知前缀:整体按字面处理
                }
            }
        }

        // 纯函数词项(如 `ext:jpg`、`folder:`)没有剩余文本
        if text.isEmpty {
            if extraNodes.isEmpty { return nil }
            return extraNodes.count == 1 ? extraNodes[0] : .and(extraNodes)
        }

        var term = CompiledTerm()
        term.kind = .text
        term.matchCase = mods.matchCase
        term.wholeWord = mods.wholeWord
        term.matchPath = mods.matchPath || (!quoted && text.contains("/"))

        if termRegex {
            var opts: NSRegularExpression.Options = []
            if !mods.matchCase { opts.insert(.caseInsensitive) }
            guard let re = try? NSRegularExpression(pattern: text, options: opts) else {
                return .alwaysFalse
            }
            term.regex = re
        } else {
            let nfc = text.precomposedStringWithCanonicalMapping
            term.needleOrig = Array(nfc.utf8)
            term.needleLower = Array(nfc.lowercased().utf8)
            term.isGlob = !quoted && (text.contains("*") || text.contains("?"))
        }
        extraNodes.append(.term(term))
        return extraNodes.count == 1 ? extraNodes[0] : .and(extraNodes)
    }

    // MARK: size: 解析

    static func parseSize(_ s: String) -> (Int64, Int64)? {
        let str = s.lowercased()
        if str.isEmpty { return nil }
        if let range = str.range(of: "..") {
            let a = String(str[..<range.lowerBound])
            let b = String(str[range.upperBound...])
            guard let lo = parseSizeValue(a), let hi = parseSizeValue(b) else { return nil }
            return (lo, hi + 1)
        }
        if str.hasPrefix(">=") { guard let v = parseSizeValue(String(str.dropFirst(2))) else { return nil }; return (v, .max) }
        if str.hasPrefix("<=") { guard let v = parseSizeValue(String(str.dropFirst(2))) else { return nil }; return (0, v + 1) }
        if str.hasPrefix(">") { guard let v = parseSizeValue(String(str.dropFirst())) else { return nil }; return (v + 1, .max) }
        if str.hasPrefix("<") { guard let v = parseSizeValue(String(str.dropFirst())) else { return nil }; return (0, v) }
        if str.hasPrefix("=") { guard let v = parseSizeValue(String(str.dropFirst())) else { return nil }; return (v, v + 1) }
        // 命名尺寸(Everything 预设)
        switch str {
        case "empty": return (0, 1)
        case "tiny": return (0, 10 * 1024 + 1)
        case "small": return (10 * 1024 + 1, 100 * 1024 + 1)
        case "medium": return (100 * 1024 + 1, 1024 * 1024 + 1)
        case "large": return (1024 * 1024 + 1, 16 * 1024 * 1024 + 1)
        case "huge": return (16 * 1024 * 1024 + 1, 128 * 1024 * 1024 + 1)
        case "gigantic": return (128 * 1024 * 1024 + 1, .max)
        default: break
        }
        guard let v = parseSizeValue(str) else { return nil }
        return (v, v + 1)
    }

    static func parseSizeValue(_ s: String) -> Int64? {
        var numPart = ""
        var unitPart = ""
        for ch in s {
            if ch.isNumber || ch == "." { numPart.append(ch) } else { unitPart.append(ch) }
        }
        guard let num = Double(numPart) else { return nil }
        let mult: Double
        switch unitPart.trimmingCharacters(in: .whitespaces) {
        case "", "b", "bytes": mult = 1
        case "k", "kb": mult = 1024
        case "m", "mb": mult = 1024 * 1024
        case "g", "gb": mult = 1024 * 1024 * 1024
        case "t", "tb": mult = 1024 * 1024 * 1024 * 1024
        default: return nil
        }
        return Int64(num * mult)
    }

    // MARK: dm:/dc: 解析

    static func parseDate(_ s: String) -> (Int64, Int64)? {
        let str = s.lowercased()
        if str.isEmpty { return nil }
        if let range = str.range(of: "..") {
            let a = String(str[..<range.lowerBound])
            let b = String(str[range.upperBound...])
            guard let ra = parseDateRangeValue(a), let rb = parseDateRangeValue(b) else { return nil }
            return (ra.0, rb.1)
        }
        if str.hasPrefix(">=") { guard let r = parseDateRangeValue(String(str.dropFirst(2))) else { return nil }; return (r.0, .max) }
        if str.hasPrefix("<=") { guard let r = parseDateRangeValue(String(str.dropFirst(2))) else { return nil }; return (0, r.1) }
        if str.hasPrefix(">") { guard let r = parseDateRangeValue(String(str.dropFirst())) else { return nil }; return (r.1, .max) }
        if str.hasPrefix("<") { guard let r = parseDateRangeValue(String(str.dropFirst())) else { return nil }; return (0, r.0) }
        return parseDateRangeValue(str)
    }

    /// 返回该时间描述覆盖的 [起, 止) 秒区间
    static func parseDateRangeValue(_ s: String) -> (Int64, Int64)? {
        let cal = Calendar.current
        let now = Date()
        func span(_ start: Date, _ comp: Calendar.Component, _ n: Int = 1) -> (Int64, Int64)? {
            guard let end = cal.date(byAdding: comp, value: n, to: start) else { return nil }
            return (Int64(start.timeIntervalSince1970), Int64(end.timeIntervalSince1970))
        }
        switch s {
        case "today": return span(cal.startOfDay(for: now), .day)
        case "yesterday":
            guard let y = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now)) else { return nil }
            return span(y, .day)
        case "thisweek":
            guard let start = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return nil }
            return span(start, .weekOfYear)
        case "lastweek":
            guard let start = cal.dateInterval(of: .weekOfYear, for: now)?.start,
                  let lw = cal.date(byAdding: .weekOfYear, value: -1, to: start) else { return nil }
            return span(lw, .weekOfYear)
        case "thismonth":
            guard let start = cal.dateInterval(of: .month, for: now)?.start else { return nil }
            return span(start, .month)
        case "lastmonth":
            guard let start = cal.dateInterval(of: .month, for: now)?.start,
                  let lm = cal.date(byAdding: .month, value: -1, to: start) else { return nil }
            return span(lm, .month)
        case "thisyear":
            guard let start = cal.dateInterval(of: .year, for: now)?.start else { return nil }
            return span(start, .year)
        case "lastyear":
            guard let start = cal.dateInterval(of: .year, for: now)?.start,
                  let ly = cal.date(byAdding: .year, value: -1, to: start) else { return nil }
            return span(ly, .year)
        default: break
        }
        // YYYY / YYYY-MM / YYYY-MM-DD(也接受 / 分隔)
        let parts = s.split(whereSeparator: { $0 == "-" || $0 == "/" }).map(String.init)
        var dc = DateComponents()
        guard let year = Int(parts.first ?? ""), year >= 1970, year <= 9999 else { return nil }
        dc.year = year
        var unit: Calendar.Component = .year
        if parts.count >= 2 {
            guard let m = Int(parts[1]), (1...12).contains(m) else { return nil }
            dc.month = m; unit = .month
        }
        if parts.count >= 3 {
            guard let d = Int(parts[2]), (1...31).contains(d) else { return nil }
            dc.day = d; unit = .day
        }
        guard let start = cal.date(from: dc) else { return nil }
        return span(start, unit)
    }
}
