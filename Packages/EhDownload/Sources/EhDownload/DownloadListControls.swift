//
//  DownloadListControls.swift
//  EhDownload
//
//  The 排序 menu's status filter and the controls of the download list (Android
//  DownloadsScene / DownloadSearchController).
//

import EhModels

/// 根据状态过滤 (menu/scene_download.xml `filter_by_status`), in Android's order.
public enum DownloadStatusFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case finished = "已下载"
    case notStarted = "未启动"
    case waiting = "等待中"
    case downloading = "下载中"
    case failed = "失败"

    public var id: String { rawValue }

    public func includes(_ task: DownloadTask) -> Bool {
        switch self {
        case .all: return true
        case .finished: return task.state == DownloadManager.stateFinish
        case .notStarted: return task.state == DownloadManager.stateNone
        case .waiting: return task.state == DownloadManager.stateWait
        case .downloading: return task.state == DownloadManager.stateDownload
        case .failed: return task.state == DownloadManager.stateFailed
        }
    }
}

/// Android DownloadSearchController: the status filter, kind filter, sort and search each
/// transform the label's whole list (mBackList), so the latest one replaces the others.
/// The search key (mSearchKey) outlives a filter: a label change searches again with it.
public struct DownloadListControls: Equatable, Sendable {
    public private(set) var status: DownloadStatusFilter = .all
    public private(set) var category: DownloadListCategory = .all
    public private(set) var order = DownloadListOrder()
    public private(set) var searchKey = ""
    public private(set) var isSearchApplied = false

    public init(status: DownloadStatusFilter = .all, category: DownloadListCategory = .all,
                order: DownloadListOrder = DownloadListOrder()) {
        self.status = status
        self.category = category
        self.order = order.choice
    }

    private init(searchKey: String) {
        self.searchKey = searchKey
    }

    /// updateForLabel: the label's list as it is; the key is kept.
    public mutating func reload() {
        self = DownloadListControls(searchKey: searchKey)
    }

    /// The drawer's updateForLabel, then the search again if there is a key.
    public mutating func labelChanged() {
        reload()
        isSearchApplied = !searchKey.isEmpty
    }

    public mutating func setStatus(_ filter: DownloadStatusFilter) {
        reload()
        status = filter
    }

    public mutating func setCategory(_ category: DownloadListCategory) {
        reload()
        self.category = category
    }

    public mutating func setOrder(_ order: DownloadListOrder) {
        reload()
        self.order = order.choice
    }

    /// onApplySearch / the dialog's 取消 (an empty key shows the whole list).
    public mutating func applySearch(_ query: String) {
        self = DownloadListControls(searchKey: query)
        isSearchApplied = !query.isEmpty
    }
}

