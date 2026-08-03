import AppKit

if CommandLine.arguments.contains("--selftest") {
    runSelfTest()   // 内部 exit()
}

if let i = CommandLine.arguments.firstIndex(of: "--bench"), i + 1 < CommandLine.arguments.count {
    runBench(root: CommandLine.arguments[i + 1])   // 内部 exit()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
