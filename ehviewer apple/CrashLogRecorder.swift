//
//  CrashLogRecorder.swift
//  ehviewer apple
//
//  Android 应用崩溃时保存错误日志 (`save_crash_log`, Crash.saveCrashLog): while the setting
//  is on, a crash writes `crash-<time>.log` (package and device information, then the
//  crash: the uncaught exception and the signal's backtrace) into the app's logs folder,
//  where 导出日志 lists and shares it. The system's own crash reports are unaffected.
//
//  The signal handler only uses what was prepared beforehand and async-signal-safe calls
//  (open, write, backtrace_symbols_fd, close), then hands the signal back.
//

import Foundation
import Darwin
#if os(iOS)
import UIKit
#endif

/// Prepared at install: the report's path and the text before the crash information.
nonisolated(unsafe) private var crashLogPath: UnsafeMutablePointer<CChar>?
nonisolated(unsafe) private var crashLogHeader: UnsafeMutablePointer<CChar>?
nonisolated(unsafe) private var previousSignalHandlers: [Int32: sig_t] = [:]
nonisolated(unsafe) private var previousExceptionHandler: (@convention(c) (NSException) -> Void)?

private let crashSignals: [Int32] = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE]

enum CrashLogRecorder {
    private(set) static var isInstalled = false

    static func apply(enabled: Bool) {
        if enabled { install() } else { uninstall() }
    }

    /// Where reports go: the diagnostic logs folder.
    static var directory: URL { LogManager.shared.directory }

    static func reportName(for date: Date) -> String {
        "crash-\(stampFormatter.string(from: date)).log"
    }

    /// Android's collectInfo: the package, then the device, then the crash section header.
    static func header(date: Date) -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        #if os(iOS)
        let system = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        let model = UIDevice.current.model
        #else
        let system = "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        let model = "Mac"
        #endif
        return "TIME=\(stampFormatter.string(from: date))\r\n\r\n"
            + "======== PackageInfo ========\r\nVersionName=\(version)\r\nVersionCode=\(build)\r\n\r\n"
            + "======== DeviceInfo ========\r\nSystem=\(system)\r\nModel=\(model)\r\n\r\n"
            + "======== CrashInfo ========\r\n"
    }

    /// The uncaught exception's section of the report.
    nonisolated static func exceptionReport(name: String, reason: String?, stack: [String]) -> String {
        "\(name): \(reason ?? "")\r\n" + stack.joined(separator: "\r\n") + "\r\n\r\n"
    }

    private static func install() {
        guard !isInstalled else { return }
        let date = Date()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        crashLogPath = strdup(directory.appendingPathComponent(reportName(for: date)).path)
        crashLogHeader = strdup(header(date: date))
        previousExceptionHandler = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler(handleUncaughtException)
        for signal in crashSignals {
            if let previous = Darwin.signal(signal, handleCrashSignal) { previousSignalHandlers[signal] = previous }
        }
        isInstalled = true
    }

    private static func uninstall() {
        guard isInstalled else { return }
        for signal in crashSignals {
            _ = Darwin.signal(signal, previousSignalHandlers[signal] ?? SIG_DFL)
        }
        previousSignalHandlers = [:]
        NSSetUncaughtExceptionHandler(previousExceptionHandler)
        previousExceptionHandler = nil
        free(crashLogPath); crashLogPath = nil
        free(crashLogHeader); crashLogHeader = nil
        isInstalled = false
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        return formatter
    }()
}

/// Opens the report: a new file starts with the header, an existing one (the exception's
/// part, written just before the abort signal) is appended to.
nonisolated private func openCrashLog() -> Int32 {
    guard let path = crashLogPath else { return -1 }
    let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
    if fd >= 0 {
        if let header = crashLogHeader { _ = write(fd, header, strlen(header)) }
        return fd
    }
    return open(path, O_WRONLY | O_APPEND)
}

nonisolated private func handleUncaughtException(_ exception: NSException) {
    let fd = openCrashLog()
    if fd >= 0 {
        let text = CrashLogRecorder.exceptionReport(name: exception.name.rawValue, reason: exception.reason,
                                                     stack: exception.callStackSymbols)
        text.withCString { _ = write(fd, $0, strlen($0)) }
        close(fd)
    }
    previousExceptionHandler?(exception)
}

nonisolated private func handleCrashSignal(_ signal: Int32) {
    let fd = openCrashLog()
    if fd >= 0 {
        writeSignalLine(signal, to: fd)
        withUnsafeTemporaryAllocation(of: UnsafeMutableRawPointer?.self, capacity: 128) { frames in
            let count = backtrace(frames.baseAddress, 128)
            backtrace_symbols_fd(frames.baseAddress, count, fd)
        }
        close(fd)
    }
    // Hand the signal back to the system so it still crashes and reports as usual.
    _ = Darwin.signal(signal, SIG_DFL)
    raise(signal)
}

/// "Signal N\r\n" without allocating.
nonisolated private func writeSignalLine(_ signal: Int32, to fd: Int32) {
    withUnsafeTemporaryAllocation(of: CChar.self, capacity: 24) { buffer in
        var length = 0
        for byte in "Signal ".utf8 { buffer[length] = CChar(bitPattern: byte); length += 1 }
        var value = max(0, Int(signal))
        var reversed = 0
        var scratch = 0
        repeat { scratch = scratch * 10 + value % 10; value /= 10; reversed += 1 } while value > 0
        for _ in 0..<reversed {
            buffer[length] = CChar(48 + scratch % 10); scratch /= 10; length += 1
        }
        buffer[length] = 13; buffer[length + 1] = 10
        _ = write(fd, buffer.baseAddress, length + 2)
    }
}
