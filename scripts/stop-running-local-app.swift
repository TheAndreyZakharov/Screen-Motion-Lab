import AppKit
import Foundation

let targetPaths = Set(CommandLine.arguments.dropFirst().map {
    URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path
})
let running = NSWorkspace.shared.runningApplications.filter { application in
    guard let bundleURL = application.bundleURL else { return false }
    return targetPaths.contains(bundleURL.resolvingSymlinksInPath().standardizedFileURL.path)
}

if !running.isEmpty {
    print("Closing the running Screen Motion Lab before replacing its local build…")
}
for application in running where !application.isTerminated {
    guard application.terminate() || application.isTerminated else {
        fputs("Could not ask the running Screen Motion Lab to quit. The existing build was preserved.\n", stderr)
        exit(1)
    }
}

let deadline = Date().addingTimeInterval(20)
while running.contains(where: { !$0.isTerminated }) && Date() < deadline {
    Thread.sleep(forTimeInterval: 0.1)
}
if running.contains(where: { !$0.isTerminated }) {
    print("The local app did not quit in time; closing that exact bundle now…")
    for application in running where !application.isTerminated {
        _ = application.forceTerminate()
    }
    let forceDeadline = Date().addingTimeInterval(5)
    while running.contains(where: { !$0.isTerminated }) && Date() < forceDeadline {
        Thread.sleep(forTimeInterval: 0.1)
    }
    if running.contains(where: { !$0.isTerminated }) {
        fputs("Screen Motion Lab is still running. The existing build was preserved.\n", stderr)
        exit(1)
    }
}
