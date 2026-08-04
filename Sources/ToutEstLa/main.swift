import AppKit

if CommandLine.arguments.contains("--selftest") {
    runSelfTest()   // exits internally
}

if let i = CommandLine.arguments.firstIndex(of: "--bench"), i + 1 < CommandLine.arguments.count {
    runBench(root: CommandLine.arguments[i + 1])   // exits internally
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
