import AppKit
import BalloonCore
import CoreGraphics
import Darwin
import Foundation

private let maxConcurrentBalloons = 8

private func hasActiveGUISession() -> Bool {
    guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
        return false
    }
    return (dict[kCGSessionOnConsoleKey as String] as? Bool) ?? true
}

private func runningOtherBalloonPIDs() -> [pid_t] {
    let selfPID = getpid()
    let byteCount = proc_listallpids(nil, 0)
    guard byteCount > 0 else { return [] }

    var pids = [pid_t](repeating: 0, count: Int(byteCount) / MemoryLayout<pid_t>.size + 64)
    let actualBytes = pids.withUnsafeMutableBytes { buf in
        proc_listallpids(buf.baseAddress, Int32(buf.count))
    }
    guard actualBytes > 0 else { return [] }

    let count = Int(actualBytes) / MemoryLayout<pid_t>.size
    var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    var matches: [pid_t] = []

    for i in 0..<min(count, pids.count) {
        let pid = pids[i]
        guard pid > 0, pid != selfPID else { continue }
        let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
        guard len > 0 else { continue }
        let path = String(decoding: pathBuf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        if (path as NSString).lastPathComponent == "balloon-notifier" {
            matches.append(pid)
        }
    }
    return matches.sorted()
}

private func clearAllBalloons() {
    for pid in runningOtherBalloonPIDs() {
        kill(pid, SIGTERM)
    }
}

private func enforceProcessCap() {
    let others = runningOtherBalloonPIDs()
    let excess = others.count - (maxConcurrentBalloons - 1)
    guard excess > 0 else { return }
    for pid in others.prefix(excess) {
        kill(pid, SIGTERM)
    }
}

/// Cycles across 5 horizontal screen lanes with slight jitter so concurrent balloons don't stack.
private func nextSpawnLaneFraction() -> CGFloat {
    let lanes: [CGFloat] = [0.20, 0.35, 0.50, 0.65, 0.80]
    let laneFile = "/tmp/balloon-notifier-\(getuid()).lane"
    var idx = Int.random(in: 0..<lanes.count)

    let fd = open(laneFile, O_RDWR | O_CREAT, 0o600)
    if fd >= 0 {
        defer { close(fd) }
        if flock(fd, LOCK_EX) == 0 {
            defer { flock(fd, LOCK_UN) }
            var buf = [UInt8](repeating: 0, count: 16)
            let n = pread(fd, &buf, buf.count, 0)
            if n > 0, let str = String(bytes: buf.prefix(n), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               let prev = Int(str) {
                idx = (prev + 1) % lanes.count
            }
            let nextStr = "\(idx)\n"
            ftruncate(fd, 0)
            _ = nextStr.withCString { pwrite(fd, $0, strlen($0), 0) }
        }
    }
    return lanes[idx] + CGFloat.random(in: -0.025...0.025)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: CLIOptions
    private var panel: OverlayPanel?
    private var balloonView: BalloonView?
    private var screenObserver: NSObjectProtocol?

    init(options: CLIOptions) {
        self.options = options
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = activeScreen() else {
            NSApp.terminate(nil)
            return
        }

        let overlay = OverlayPanel()
        let ceilingY = screen.visibleFrame.maxY - screen.frame.minY
        let spawnX = screen.frame.width * nextSpawnLaneFraction()
        let view = BalloonView(
            screenFrame: screen.frame,
            ceilingY: ceilingY,
            message: options.message,
            color: options.color,
            scale: screen.backingScaleFactor,
            spawnX: spawnX,
            timeout: options.timeout,
            panel: overlay
        )
        overlay.contentView = view
        overlay.orderFrontRegardless()

        self.panel = overlay
        self.balloonView = view

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.realignToScreen()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        balloonView?.tearDown()
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func realignToScreen() {
        guard let panel, let balloonView else { return }
        guard let screen = panel.screen ?? activeScreen() else { return }
        let ceilingY = screen.visibleFrame.maxY - screen.frame.minY
        balloonView.handleScreenChange(
            newFrame: screen.frame,
            newCeilingY: ceilingY,
            newScale: screen.backingScaleFactor
        )
    }
}

private func spawnDetached(options: CLIOptions) -> Never {
    let process = Process()
    if let exeURL = Bundle.main.executableURL {
        process.executableURL = exeURL
    } else {
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    }
    var args = ["--run", "--color", options.color.rawValue]
    if let timeout = options.timeout {
        args.append(contentsOf: ["--timeout", String(timeout)])
    }
    args.append(contentsOf: ["--", options.message])
    process.arguments = args
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice

    do {
        try process.run()
        exit(0)
    } catch {
        fputs("balloon-notifier: failed to launch background process: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

let rawArgs = Array(CommandLine.arguments.dropFirst())
switch CLIParser.parse(arguments: rawArgs) {
case .help:
    print(CLIParser.usage)
    exit(0)
case .clear:
    clearAllBalloons()
    exit(0)
case .error(let msg):
    fputs("Error: \(msg)\n\n\(CLIParser.usage)\n", stderr)
    exit(1)
case .options(let options):
    guard hasActiveGUISession() else {
        fputs("balloon-notifier: no active macOS GUI session (headless/SSH environment).\n", stderr)
        exit(1)
    }

    if !options.wait && !options.isDetachedRun {
        enforceProcessCap()
        spawnDetached(options: options)
    }

    enforceProcessCap()
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate(options: options)
    app.delegate = delegate
    app.run()
}
