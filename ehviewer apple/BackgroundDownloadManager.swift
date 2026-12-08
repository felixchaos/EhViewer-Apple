//
//  BackgroundDownloadManager.swift
//  ehviewer apple
//
//  后台下载系统调度，队列与传输仍由 DownloadManager 管理
//

import Foundation
import BackgroundTasks
import EhDownload

/// Connect BGTaskScheduler to the existing download queue.
final class BackgroundDownloadManager: @unchecked Sendable {
    static let shared = BackgroundDownloadManager()

    private let downloadTaskIdentifier = "Stellatrix.ehviewer-apple.download"
    private let refreshTaskIdentifier = "Stellatrix.ehviewer-apple.refresh"

    /// 防止重复注册后台任务
    @MainActor private var isRegistered = false

    private init() {}

    // MARK: - Background Task Registration

    /// 注册后台任务 (在 App 启动时调用, 仅注册一次)
    @MainActor
    func registerBackgroundTasks() {
        guard !isRegistered else { return }
        isRegistered = true
        #if os(iOS) && !targetEnvironment(simulator)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: downloadTaskIdentifier,
            using: nil
        ) { @Sendable [weak self] task in
            guard let self, let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handleBackgroundDownload(task: processingTask)
        }

        // This identifier was previously registered but did not refresh any
        // data. Finish any legacy delivery without scheduling another no-op.
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: refreshTaskIdentifier,
            using: nil
        ) { @Sendable task in
            task.setTaskCompleted(success: task is BGAppRefreshTask)
        }
        #endif
    }

    /// 调度后台下载任务
    func scheduleBackgroundDownload() {
        #if os(iOS) && !targetEnvironment(simulator)
        let request = BGProcessingTaskRequest(identifier: downloadTaskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false

        do {
            try BGTaskScheduler.shared.submit(request)
            debugLog("Background download task scheduled")
        } catch {
            debugLog("Failed to schedule background download: \(error)")
        }
        #endif
    }

    // MARK: - Task Handlers

    #if os(iOS) && !targetEnvironment(simulator)
    private func handleBackgroundDownload(task: BGProcessingTask) {
        let run = DownloadBackgroundExecution { outcome in
            switch outcome {
            case .completed(let success):
                task.setTaskCompleted(success: success)
            case .expired:
                // Do not self-reschedule a drained/empty queue indefinitely.
                self.scheduleBackgroundDownload()
                task.setTaskCompleted(success: false)
            }
        }
        task.expirationHandler = { run.expire() }
        run.start { await AppDownloadRuntime.manager.runPendingBackgroundDownloads() }
    }
    #endif
}

// The OS expiration callback can arrive off the main queue. Consume
// completion under one lock, without invoking any callbacks while locked.
final class DownloadBackgroundExecution: @unchecked Sendable {
    enum Outcome: Equatable {
        case completed(Bool)
        case expired
    }

    private let lock = NSLock()
    private var complete: ((Outcome) -> Void)?
    private var worker: Task<Void, Never>?

    init(complete: @escaping (Outcome) -> Void) {
        self.complete = complete
    }

    @discardableResult
    func start(_ work: @escaping @Sendable () async -> Bool) -> Task<Void, Never>? {
        lock.withLock {
            guard complete != nil, worker == nil else { return nil }
            let task = Task {
                let success = if Task.isCancelled { false } else { await work() }
                self.finish(.completed(success))
            }
            worker = task
            return task
        }
    }

    func expire() {
        finish(.expired)
    }

    private func finish(_ outcome: Outcome) {
        let terminal = lock.withLock {
            let terminal = (completion: complete, worker: worker)
            complete = nil
            worker = nil
            return terminal
        }
        if outcome == .expired { terminal.worker?.cancel() }
        terminal.completion?(outcome)
    }
}
