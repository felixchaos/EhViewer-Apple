import Foundation
import EhModels
import EhSettings
import EhParser

// MARK: - SpiderQueen (Android SpiderQueen.java)
//
// One queen per gallery, shared by the reader and the downloader through
// `SpiderQueenRegistry` (Android `sQueenMap`). Scheduling is Android's:
// - the queen task reads `SpiderInfo` from local storage (download folder, then the
//   spider-info cache) or, failing that, from the gallery page, and then serves page-token
//   requests one at a time;
// - a fixed pool of `clamp(multiThreadDownload, 1, 10)` workers takes pages strictly in the
//   order force-request queue, request queue, preload queue, download cursor;
// - the client API (`request`, `forceRequest`, `cancelRequest`) is synchronous and returns
//   the page's state at once, like Android's.
//
// State lives behind one lock (Android's `synchronized` blocks); all waiting is done on
// continuations, never by polling.

public final class SpiderQueen: @unchecked Sendable {

    public enum Mode: Sendable { case read, download }

    /// Android `request()`'s return value: null (wait), Float (percent), String (error).
    /// Decoding stays with the client, so a finished page answers `.finished` and the
    /// client reads it with `imageData(_:)` (Android queues it for its decoder instead).
    public enum PageState: Sendable, Equatable {
        case waiting
        case loading(progress: Float?)
        case failed(SpiderError)
        case finished
    }

    /// Android `size()`: STATE_ERROR, STATE_WAIT or the page count.
    public enum Size: Sendable, Equatable {
        case failed
        case waiting
        case pages(Int)
    }

    static let tokenFailed = "failed"   // Android SpiderInfo.TOKEN_FAILED

    private enum State { case none, downloading, finished, failed }

    private enum Job {
        case skip
        case page(Int, force: Bool)
    }

    public let galleryInfo: GalleryInfo
    let den: SpiderDen
    private let environment: SpiderEnvironment
    private let configuration: SpiderConfiguration
    private let showKeyLock = AsyncLock()
    private let infoWriteLock = NSLock()

    private let lock = NSLock()
    // Everything below is guarded by `lock`.
    private var readReference = 0
    private var downloadReference = 0
    private var readTransport: SpiderTransport
    private var downloadTransport: SpiderTransport?
    private var downloadQuality: DownloadQuality?
    private var alive = true                      // Android mQueenThread != null
    private var stopped = false
    private var spiderInfo: SpiderInfo?
    private var pageStates: [State]?
    private var pageErrors: [Int: SpiderError] = [:]
    private var pagePercents: [Int: Float] = [:]
    private var downloadedPages = 0
    private var finishedPages = 0
    private var forceQueue: [Int] = []           // mForceRequestPageQueue
    private var requestQueue: [Int] = []         // mRequestPageQueue
    private var preloadQueue: [Int] = []         // mRequestPageQueue2
    private var downloadCursor = -1              // mDownloadPage
    private var showKey: String?
    private var listeners: [UUID: AsyncStream<SpiderEvent>.Continuation] = [:]
    private var queenTask: Task<Void, Never>?
    private var workerTasks: [Task<Void, Never>] = []
    private var activeWorkers = 0
    private var parkedWorkers: [CheckedContinuation<Bool, Never>] = []
    private var tokenRequests: [Int] = []        // mRequestPTokenQueue
    private var resolverWaiter: CheckedContinuation<Int?, Never>?
    private var tokenWaiters: [CheckedContinuation<Void, Never>] = []

    init(galleryInfo: GalleryInfo, environment: SpiderEnvironment, downloadDirectory: URL) {
        self.galleryInfo = galleryInfo
        self.environment = environment
        self.configuration = environment.configuration()
        self.den = SpiderDen(galleryID: galleryInfo.gid, mode: .read, downloadDirectory: downloadDirectory,
                             readerCache: environment.readerCache)
        self.readTransport = environment.makeTransport(.read, nil)
    }

    // MARK: - Mode (Android setMode / clearMode / updateMode)

    func attach(mode: Mode, listener id: UUID, continuation: AsyncStream<SpiderEvent>.Continuation,
                downloadDirectory: URL?, downloadQuality: DownloadQuality?) {
        lock.withLock {
            listeners[id] = continuation
            switch mode {
            case .read:
                readReference += 1
                if downloadReference == 0, let downloadDirectory { den.setDownloadDirectory(downloadDirectory) }
            case .download:
                downloadReference += 1
                if let downloadDirectory { den.setDownloadDirectory(downloadDirectory) }
                self.downloadQuality = downloadQuality
                downloadTransport?.invalidate()
                downloadTransport = environment.makeTransport(.download, downloadQuality)
            }
            updateModeLocked()
            // A queen whose start-up failed never runs a worker again (Android leaves such a
            // queen in the map until released). Tell the newcomer at once instead of never.
            if !alive {
                continuation.yield(.finish(finished: finishedPages, downloaded: downloadedPages,
                                           total: pageStates?.count ?? -1))
            }
        }
    }

    /// Returns true when no reference is left and the queen has been stopped.
    func detach(mode: Mode, listener id: UUID) -> Bool {
        lock.withLock {
            // A lease is released once; a second release changes nothing.
            guard let listener = listeners.removeValue(forKey: id) else { return false }
            listener.finish()
            switch mode {
            case .read: readReference = max(0, readReference - 1)
            case .download:
                downloadReference = max(0, downloadReference - 1)
                if downloadReference == 0 {
                    downloadTransport?.invalidate()
                    downloadTransport = nil
                    downloadQuality = nil
                }
            }
            updateModeLocked()
            return readReference == 0 && downloadReference == 0
        }
    }

    private func updateModeLocked() {
        let mode: Mode = downloadReference > 0 ? .download : .read
        den.setMode(mode == .download ? .download : .read)

        var intoDownloadMode = false
        if mode == .download {
            if downloadCursor < 0 {
                downloadCursor = 0
                intoDownloadMode = true
            }
        } else {
            downloadCursor = -1
        }

        if intoDownloadMode, var states = pageStates {
            // Clear download state
            for index in states.indices where states[index] != .downloading { states[index] = .none }
            pageStates = states
            downloadedPages = 0
            finishedPages = 0
            pageErrors.removeAll()
            pagePercents.removeAll()
            ensureWorkersLocked()
        }
    }

    // MARK: - Lifecycle (Android start / stop / run)

    func start() {
        let task = Task.detached(priority: .utility) { [self] in await runQueen() }
        lock.withLock { queenTask = task }
    }

    /// Android `stop()`: interrupts the queen and, through it, every worker.
    func stop() {
        let tasks: [Task<Void, Never>] = lock.withLock {
            alive = false
            stopped = true
            wakeEveryoneLocked()
            return workerTasks + [queenTask].compactMap { $0 }
        }
        for task in tasks { task.cancel() }
    }

    /// Wait until the queen and its workers have returned, i.e. stopped writing pages.
    func drain() async {
        let tasks: [Task<Void, Never>] = lock.withLock { workerTasks + [queenTask].compactMap { $0 } }
        for task in tasks { await task.value }
        let transports = lock.withLock { [readTransport] + [downloadTransport].compactMap { $0 } }
        for transport in transports { transport.invalidate() }
    }

    private func wakeEveryoneLocked() {
        for worker in parkedWorkers { worker.resume(returning: false) }
        parkedWorkers.removeAll()
        for waiter in tokenWaiters { waiter.resume() }
        tokenWaiters.removeAll()
        resolverWaiter?.resume(returning: nil)
        resolverWaiter = nil
    }

    private func runQueen() async {
        // Read spider info
        var info = readSpiderInfoFromLocal()
        if Task.isCancelled { return finishQueen() }
        // Spider info from internet
        if info == nil { info = await readSpiderInfoFromInternet() }
        guard let info, !Task.isCancelled else { return finishQueen() }
        lock.withLock { spiderInfo = info }
        // Write spider info to file
        writeSpiderInfoToLocal(info)
        if Task.isCancelled { return finishQueen() }

        lock.withLock {
            guard !stopped else { return }
            // Setup page state
            pageStates = Array(repeating: .none, count: info.pages)
            emitLocked(.getPages(info.pages))
            // The fixed worker pool. Each worker parks until there is work.
            for _ in 0..<configuration.workers {
                workerTasks.append(Task.detached(priority: .utility) { [self] in await workerLoop() })
            }
        }

        // Handle pToken requests, one at a time.
        while let index = await nextTokenRequest() {
            if lock.withLock({ spiderInfo?.pTokenMap[index] != nil }) {
                wakeTokenWaiters()
                continue
            }
            var token = await getPTokenFromInternet(index)
            // Preview size may have changed, so try to get pToken twice
            if token == nil, !Task.isCancelled { token = await getPTokenFromInternet(index) }
            if token == nil {
                lock.withLock { spiderInfo?.pTokenMap[index] = Self.tokenFailed }
            }
            wakeTokenWaiters()
        }
        finishQueen()
    }

    private func finishQueen() {
        lock.withLock {
            alive = false
            stopped = true
            wakeEveryoneLocked()
            emitLocked(.finish(finished: finishedPages, downloaded: downloadedPages, total: pageStates?.count ?? -1))
        }
        for task in lock.withLock({ workerTasks }) { task.cancel() }
    }

    // MARK: - Client API (Android request / forceRequest / cancelRequest / size)

    public func size() -> Size {
        lock.withLock {
            if !alive { return .failed }
            guard let pageStates else { return .waiting }
            return .pages(pageStates.count)
        }
    }

    /// Ask for a page; also replaces the preload window with the next `preloadImage` pages.
    /// A failed page is retried (Android ignores the error on a plain request).
    @discardableResult
    public func request(_ index: Int) -> PageState {
        request(index, ignoreError: true, force: false, addNeighbor: true)
    }

    /// Ask for a page ahead of every other request, re-downloading it even if finished.
    @discardableResult
    public func forceRequest(_ index: Int) -> PageState {
        request(index, ignoreError: true, force: true, addNeighbor: false)
    }

    /// Remove a page from the request queue. A page already in a worker keeps loading.
    public func cancelRequest(_ index: Int) {
        lock.withLock {
            guard alive, let position = requestQueue.firstIndex(of: index) else { return }
            requestQueue.remove(at: position)
        }
    }

    /// The bytes of a finished page. A finished page whose file has gone (evicted from the
    /// reader cache) is reset and requested again, as Android's decoder does.
    public func imageData(_ index: Int) -> Data? {
        guard lock.withLock({ pageStateLocked(index) == .finished }) else { return nil }
        if let data = den.read(index: index) { return data }
        lock.withLock {
            guard pageStateLocked(index) == .finished else { return }
            updatePageStateLocked(index, .none)
            _ = requestLocked(index, ignoreError: false, force: false, addNeighbor: false)
        }
        return nil
    }

    /// The file of a finished page in the download folder, if it is stored there.
    public func imageFileURL(_ index: Int) -> URL? {
        guard lock.withLock({ pageStateLocked(index) == .finished }) else { return nil }
        return den.getImageFileURL(index: index)
    }

    /// Android `getStartPage` / `putStartPage`: the reading position kept in `SpiderInfo`.
    public func startPage() -> Int {
        readSpiderInfoFromLocal()?.startPage ?? 0
    }

    public func putStartPage(_ page: Int) {
        if lock.withLock({ spiderInfo == nil }), let local = readSpiderInfoFromLocal() {
            lock.withLock { if spiderInfo == nil { spiderInfo = local } }
        }
        let snapshot: SpiderInfo? = lock.withLock {
            spiderInfo?.startPage = page
            return spiderInfo
        }
        guard let snapshot else { return }
        Task.detached(priority: .utility) { [self] in writeSpiderInfoToLocal(snapshot) }
    }

    private func request(_ index: Int, ignoreError: Bool, force: Bool, addNeighbor: Bool) -> PageState {
        lock.withLock { requestLocked(index, ignoreError: ignoreError, force: force, addNeighbor: addNeighbor) }
    }

    private func requestLocked(_ index: Int, ignoreError: Bool, force: Bool, addNeighbor: Bool) -> PageState {
        guard alive else { return .waiting }
        var state = pageStateLocked(index)

        // Fix state for force
        if (force && (state == .finished || state == .failed)) || (ignoreError && state == .failed) {
            updatePageStateLocked(index, .none)
            state = .none
        }

        // Add to request
        if state == .none {
            if force { forceQueue.append(index) } else { requestQueue.append(index) }
        }

        // Add next some pages to request queue
        if addNeighbor {
            preloadQueue.removeAll()
            let size = pageStates?.count ?? Int.max
            var page = index + 1
            while page < index + 1 + configuration.preload, page < size {
                if pageStateLocked(page) == .none { preloadQueue.append(page) }
                page += 1
            }
        }

        let result: PageState
        switch state {
        case .none: result = .waiting
        case .downloading: result = .loading(progress: pagePercents[index])
        case .failed: result = .failed(pageErrors[index] ?? .unknown)
        case .finished: result = .finished
        }

        ensureWorkersLocked()
        return result
    }

    // MARK: - Listeners (Android OnSpiderListener)

    private func emitLocked(_ event: SpiderEvent) {
        for listener in listeners.values { listener.yield(event) }
    }

    private func emit(_ event: SpiderEvent) {
        lock.withLock { emitLocked(event) }
    }

    // MARK: - Page state (Android updatePageState)

    private func pageStateLocked(_ index: Int) -> State {
        guard let pageStates, pageStates.indices.contains(index) else { return .none }
        return pageStates[index]
    }

    private static func isDone(_ state: State) -> Bool { state == .finished || state == .failed }

    private func updatePageStateLocked(_ index: Int, _ state: State, error: SpiderError? = nil) {
        guard var states = pageStates, states.indices.contains(index) else { return }
        let oldState = states[index]
        states[index] = state
        pageStates = states

        if !Self.isDone(oldState) && Self.isDone(state) {
            downloadedPages += 1
        } else if Self.isDone(oldState) && !Self.isDone(state) {
            downloadedPages -= 1
        }
        if oldState != .finished && state == .finished {
            finishedPages += 1
        } else if oldState == .finished && state != .finished {
            finishedPages -= 1
        }

        // Clear
        if state == .downloading {
            pageErrors.removeValue(forKey: index)
        } else if Self.isDone(state) {
            pagePercents.removeValue(forKey: index)
        }

        let total = states.count
        if state == .failed {
            let error = error ?? .unknown
            pageErrors[index] = error
            emitLocked(.pageFailure(index: index, error: error, finished: finishedPages,
                                    downloaded: downloadedPages, total: total))
        } else if state == .finished {
            emitLocked(.pageSuccess(index: index, finished: finishedPages, downloaded: downloadedPages, total: total))
        }
    }

    private func updatePageState(_ index: Int, _ state: State, error: SpiderError? = nil) {
        lock.withLock { updatePageStateLocked(index, state, error: error) }
    }

    // MARK: - Workers (Android ensureWorkers / SpiderWorker)

    private func hasWorkLocked() -> Bool {
        guard let pageStates, !stopped else { return false }
        return !forceQueue.isEmpty || !requestQueue.isEmpty || !preloadQueue.isEmpty
            || (downloadCursor >= 0 && downloadCursor < pageStates.count)
    }

    /// Android `tryToEnsureWorkers` / `ensureWorkers`: wake every parked worker when there is work.
    private func ensureWorkersLocked() {
        guard hasWorkLocked() else { return }
        activeWorkers += parkedWorkers.count
        for worker in parkedWorkers { worker.resume(returning: true) }
        parkedWorkers.removeAll()
    }

    /// Park until there is work; false when the queen stops. Android's worker thread ends
    /// when it finds nothing to do and `onFinish` follows when the last one ends; a parked
    /// worker counts the same way.
    private func park(initial: Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            lock.withLock {
                if stopped {
                    continuation.resume(returning: false)
                } else if hasWorkLocked() {
                    if initial { activeWorkers += 1 }
                    continuation.resume(returning: true)
                } else {
                    if !initial {
                        activeWorkers -= 1
                        if activeWorkers == 0 {
                            emitLocked(.finish(finished: finishedPages, downloaded: downloadedPages,
                                               total: pageStates?.count ?? -1))
                        }
                    }
                    parkedWorkers.append(continuation)
                }
            }
        }
    }

    private func workerLoop() async {
        var initial = true
        while await park(initial: initial) {
            initial = false
            while let job = nextJob() {
                guard case let .page(index, force) = job else { continue }
                guard await runJob(index: index, force: force) else { return }
            }
        }
    }

    private func nextJob() -> Job? {
        lock.withLock {
            guard !stopped, let states = pageStates else { return nil }
            let size = states.count
            let index: Int
            var force = false
            if !forceQueue.isEmpty {
                index = forceQueue.removeFirst()
                force = true
            } else if !requestQueue.isEmpty {
                index = requestQueue.removeFirst()
            } else if !preloadQueue.isEmpty {
                index = preloadQueue.removeFirst()
            } else if downloadCursor >= 0 && downloadCursor < size {
                index = downloadCursor
                downloadCursor += 1
            } else {
                return nil
            }
            // Check out of range
            guard index >= 0, index < size else { return .skip }
            // Check the page state
            let state = states[index]
            if state == .downloading || (!force && Self.isDone(state)) { return .skip }
            updatePageStateLocked(index, .downloading)
            return .page(index, force: force)
        }
    }

    /// Android `SpiderWorker.runInternal` after the index is chosen. False stops the worker.
    private func runJob(index: Int, force: Bool) async -> Bool {
        let (isDownload, quality) = lock.withLock { (downloadReference > 0, downloadQuality) }

        // Check exist for not force request
        if !force, den.contain(index: index, allowReaderCache: quality == nil,
                               verifiesExistingPage: isDownload && quality == .original) {
            updatePageState(index, .finished)
            return true
        }

        // Clear TOKEN_FAILED for force request
        if force {
            lock.withLock {
                if spiderInfo?.pTokenMap[index] == Self.tokenFailed { spiderInfo?.pTokenMap[index] = nil }
            }
        }

        guard let pToken = await awaitToken(index) else {
            updatePageState(index, .failed, error: .interrupted)
            return false
        }
        var previousPToken: String?
        if index > 0 {
            previousPToken = await awaitToken(index - 1)
            if previousPToken == Self.tokenFailed { previousPToken = nil }
        }
        if pToken == Self.tokenFailed {
            updatePageState(index, .failed, error: .pTokenFailed)
            return true
        }
        return await downloadImage(index: index, pToken: pToken, previousPToken: previousPToken)
    }

    // MARK: - Page tokens (Android mRequestPTokenQueue, served by the queen thread)

    private enum TokenLookup { case stopped, found(String), missing }

    private func awaitToken(_ index: Int) async -> String? {
        while true {
            let lookup: TokenLookup = lock.withLock {
                if stopped { return .stopped }
                return spiderInfo?.pTokenMap[index].map(TokenLookup.found) ?? .missing
            }
            switch lookup {
            case .stopped: return nil
            case .found(let token): return token
            case .missing: break
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.withLock {
                    if stopped || spiderInfo?.pTokenMap[index] != nil {
                        continuation.resume()
                        return
                    }
                    tokenRequests.append(index)
                    tokenWaiters.append(continuation)
                    if let resolver = resolverWaiter {
                        resolverWaiter = nil
                        resolver.resume(returning: tokenRequests.removeFirst())
                    }
                }
            }
        }
    }

    private func nextTokenRequest() async -> Int? {
        await withCheckedContinuation { continuation in
            lock.withLock {
                if stopped {
                    continuation.resume(returning: nil)
                } else if !tokenRequests.isEmpty {
                    continuation.resume(returning: tokenRequests.removeFirst())
                } else {
                    resolverWaiter = continuation
                }
            }
        }
    }

    private func wakeTokenWaiters() {
        lock.withLock {
            for waiter in tokenWaiters { waiter.resume() }
            tokenWaiters.removeAll()
        }
    }

    private func getPTokenFromInternet(_ index: Int) async -> String? {
        guard let info = lock.withLock({ spiderInfo }) else { return nil }
        // Check previewIndex
        var previewIndex = info.previewPerPage > 0 ? index / info.previewPerPage : 0
        if info.previewPages > 0 { previewIndex = min(previewIndex, info.previewPages - 1) }
        do {
            let body = try await fetchText(galleryDetailRequest(previewPage: previewIndex))
            let snapshot: SpiderInfo? = lock.withLock {
                guard var current = spiderInfo else { return nil }
                Self.readPreviews(body, previewIndex: previewIndex, into: &current, gallery: galleryInfo)
                spiderInfo = current
                return current
            }
            guard let snapshot else { return nil }
            // Save to local
            writeSpiderInfoToLocal(snapshot)
            return snapshot.pTokenMap[index]
        } catch {
            return nil
        }
    }

    // MARK: - SpiderInfo (Android readSpiderInfoFromLocal / FromInternet / writeSpiderInfoToLocal)

    private func isValid(_ info: SpiderInfo?) -> Bool {
        guard let info else { return false }
        return info.gid == galleryInfo.gid && info.token == galleryInfo.token && info.pages > 0
    }

    func readSpiderInfoFromLocal() -> SpiderInfo? {
        if let info = lock.withLock({ spiderInfo }) { return info }
        var fromDownload: SpiderInfo?
        if let directory = den.getDownloadDir(), let read = SpiderInfoFile.read(from: directory), isValid(read) {
            fromDownload = read
        }
        var fromCache = environment.spiderInfoCache?.read(gid: galleryInfo.gid)
        if !isValid(fromCache) { fromCache = nil }
        guard var fromDownload else { return fromCache }
        guard let fromCache else { return fromDownload }
        fromDownload.startPage = max(fromDownload.startPage, fromCache.startPage)
        return fromDownload
    }

    private func readSpiderInfoFromInternet() async -> SpiderInfo? {
        do {
            let body = try await fetchText(galleryDetailRequest(previewPage: 0))
            var info = SpiderInfo(gid: galleryInfo.gid, token: galleryInfo.token)
            info.pages = SpiderPreviewPage.pages(in: body) ?? galleryInfo.pages
            guard info.pages > 0 else { return nil }
            Self.readPreviews(body, previewIndex: 0, into: &info, gallery: galleryInfo)
            return info
        } catch {
            return nil
        }
    }

    private static func readPreviews(_ body: String, previewIndex: Int, into info: inout SpiderInfo,
                                     gallery: GalleryInfo) {
        if let pages = SpiderPreviewPage.pages(in: body) { info.pages = pages }
        if let previewPages = SpiderPreviewPage.previewPages(in: body) { info.previewPages = previewPages }
        let tokens = GalleryPageUrlParser.previewTokens(in: body, gallery: gallery.gid, pageCount: info.pages)
        if let first = tokens.keys.min() {
            info.previewPerPage = previewIndex == 0 ? tokens.count : first / previewIndex
        }
        info.pTokenMap.merge(tokens) { _, new in new }
    }

    func writeSpiderInfoToLocal(_ info: SpiderInfo) {
        infoWriteLock.withLock {
            // Sync into an existing download folder; never create one.
            if let directory = den.getDownloadDir() { try? SpiderInfoFile.write(info, to: directory) }
            environment.spiderInfoCache?.write(info)
        }
    }

    // MARK: - Image (Android SpiderWorker.downloadImage)

    private func pageUrl(index: Int, pToken: String) -> String {
        EhURL.pageUrl(gid: galleryInfo.gid, index: index, pToken: pToken, site: configuration.site)
    }

    private static func is509(_ url: String) -> Bool {
        url.hasSuffix("/509.gif") || url.hasSuffix("/509s.gif")
    }

    private struct ImagePage {
        var imageUrl: String
        var skipHathKey: String?
        var originImageUrl: String?
        var showKey: String?
    }

    /// False stops the worker (interrupted).
    private func downloadImage(index: Int, pToken: String, previousPToken: String?) async -> Bool {
        var skipHathKey: String?
        var skipHathKeys: [String] = []
        var originImageUrl: String?
        var pageUrl: String?
        var error: SpiderError?
        var forceHtml = false
        var interrupt = false
        var leakSkipHathKey = false

        attempts: for _ in 0..<5 {
            var imageUrl: String?
            var localShowKey: String?

            // Check show key. One worker at a time fetches the page HTML.
            await showKeyLock.lock()
            localShowKey = lock.withLock { showKey }
            if localShowKey == nil || forceHtml {
                if leakSkipHathKey {
                    showKeyLock.unlock()
                    break attempts
                }
                // Try to get show key
                let url = Self.appendingSkipHathKey(pageUrl ?? self.pageUrl(index: index, pToken: pToken), skipHathKey)
                pageUrl = url
                do {
                    let result = try await fetchPageResultFromHtml(index: index, pageUrl: url)
                    imageUrl = result.imageUrl
                    skipHathKey = result.skipHathKey
                    originImageUrl = result.originImageUrl
                    localShowKey = result.showKey
                    if let key = skipHathKey, !key.isEmpty {
                        if skipHathKeys.contains(key) {
                            // Duplicate skip hath key
                            leakSkipHathKey = true
                        } else {
                            skipHathKeys.append(key)
                        }
                    } else {
                        leakSkipHathKey = true
                    }
                    let newKey = result.showKey
                    lock.withLock { showKey = newKey }
                } catch let failure {
                    showKeyLock.unlock()
                    let outcome = Self.classify(failure)
                    error = outcome.error
                    interrupt = outcome.interrupted
                    break attempts
                }
                if Task.isCancelled {
                    showKeyLock.unlock()
                    error = .interrupted
                    interrupt = true
                    break attempts
                }
            }
            showKeyLock.unlock()

            if imageUrl == nil {
                guard let key = localShowKey else {
                    error = .showKey
                    break attempts
                }
                do {
                    let result = try await fetchPageResultFromApi(index: index, pToken: pToken, showKey: key,
                                                                  previousPToken: previousPToken)
                    imageUrl = result.imageUrl
                    skipHathKey = result.skipHathKey
                    originImageUrl = result.originImageUrl
                } catch SpiderError.keyMismatch {
                    // Show key is wrong, enter a new loop to get the new show key
                    lock.withLock { if showKey == key { showKey = nil } }
                    continue attempts
                } catch let failure {
                    let outcome = Self.classify(failure)
                    error = outcome.error
                    interrupt = outcome.interrupted
                    break attempts
                }
                if Task.isCancelled {
                    error = .interrupted
                    interrupt = true
                    break attempts
                }
            }

            let referer = self.pageUrl(index: index, pToken: pToken)
            let (isDownload, quality, transport) = lock.withLock {
                (downloadReference > 0, downloadQuality,
                 downloadReference > 0 ? downloadTransport ?? readTransport : readTransport)
            }
            let wantsOriginal = isDownload ? quality.map { $0 == .original } ?? configuration.downloadOriginImage
                                           : configuration.downloadOriginImage
            let targetImageUrl: String
            if wantsOriginal, let origin = originImageUrl, !origin.isEmpty {
                targetImageUrl = origin
            } else if let imageUrl {
                targetImageUrl = imageUrl
            } else {
                error = .insufficientGP
                break attempts
            }
            guard let url = URL(string: targetImageUrl) else {
                error = .message("Invalid URL")
                break attempts
            }

            // Download image
            var request = URLRequest(url: url)
            request.timeoutInterval = transport.imageRequestTimeout
            request.setValue(referer, forHTTPHeaderField: "Referer")
            let throttle = ProgressThrottle()
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await transport.transferImage(
                    request, deadline: isDownload ? transport.imageTransferDeadline : nil
                ) { [weak self] contentLength, receivedSize, bytesRead in
                    self?.reportProgress(index: index, contentLength: contentLength, receivedSize: receivedSize,
                                         bytesRead: bytesRead, throttle: throttle)
                }
            } catch let failure {
                if Task.isCancelled || failure is CancellationError || (failure as? URLError)?.code == .cancelled {
                    error = .interrupted
                    interrupt = true
                    break attempts
                }
                error = .socket
                forceHtml = true
                continue attempts
            }

            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                // Maybe 404
                error = .badCode(http.statusCode)
                forceHtml = true
                continue attempts
            }
            // Check download size
            let contentLength = response.expectedContentLength
            if contentLength >= 0, Int64(data.count) < contentLength {
                error = .incomplete
                forceHtml = true
                continue attempts
            }
            // Check plain txt (Android) and an HTML page in place of the image (anti-hijack).
            if !data.contains(where: { $0 > 126 }) || Self.looksLikeHTML(data) {
                error = .readingFailed
                forceHtml = true
                continue attempts
            }
            if isDownload, let http = response as? HTTPURLResponse, !DownloadedImageIntegrity.accepts(data, response: http) {
                error = .readingFailed
                forceHtml = true
                continue attempts
            }
            if Task.isCancelled {
                error = .interrupted
                interrupt = true
                break attempts
            }
            if !SpiderDen.hasSufficientDiskSpace(bytes: Int64(data.count) + 10 * 1024 * 1024) {
                error = .diskFull
                break attempts
            }
            guard den.write(data: data, index: index,
                            extension: Self.imageExtension(url: url, response: response)) else {
                error = .writeFailed
                break attempts
            }

            // Download finished
            updatePageState(index, .finished)
            if configuration.downloadDelay > 0 {
                try? await Task.sleep(for: .milliseconds(configuration.downloadDelay))
            }
            return true
        }

        // Remove download failed image
        den.remove(index: index)
        updatePageState(index, .failed, error: error ?? .unknown)
        return !interrupt
    }

    private static func classify(_ failure: Error) -> (error: SpiderError, interrupted: Bool) {
        if Task.isCancelled || failure is CancellationError || (failure as? URLError)?.code == .cancelled {
            return (.interrupted, true)
        }
        if let failure = failure as? SpiderError { return (failure, false) }
        return (.message(failure.localizedDescription), false)
    }

    private static func appendingSkipHathKey(_ pageUrl: String, _ skipHathKey: String?) -> String {
        guard let skipHathKey else { return pageUrl }
        return pageUrl + (pageUrl.contains("?") ? "&nl=" : "?nl=") + skipHathKey
    }

    private static func looksLikeHTML(_ data: Data) -> Bool {
        guard data.count < 1000, let text = String(data: data, encoding: .utf8) else { return false }
        return text.contains("<html") || text.contains("<!DOCTYPE")
    }

    private static func imageExtension(url: URL, response: URLResponse) -> String {
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty, SpiderDen.supportedExtensions.contains(".\(ext)") { return ".\(ext)" }
        let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? response.mimeType ?? ""
        if type.contains("png") { return ".png" }
        if type.contains("gif") { return ".gif" }
        if type.contains("webp") { return ".webp" }
        return ".jpg"
    }

    // MARK: - Progress (Android notifyPageDownload, throttled)

    private final class ProgressThrottle: @unchecked Sendable {
        let lock = NSLock()
        var lastEmit: ContinuousClock.Instant?
        var pendingBytes = 0
    }

    private static let progressInterval: Duration = .milliseconds(100)

    private func reportProgress(index: Int, contentLength: Int64, receivedSize: Int64, bytesRead: Int,
                                throttle: ProgressThrottle) {
        let now = ContinuousClock.now
        let bytes: Int? = throttle.lock.withLock {
            throttle.pendingBytes += bytesRead
            let complete = contentLength > 0 && receivedSize >= contentLength
            if !complete, let last = throttle.lastEmit, now - last < Self.progressInterval { return nil }
            throttle.lastEmit = now
            defer { throttle.pendingBytes = 0 }
            return throttle.pendingBytes
        }
        lock.withLock {
            // Update page percent
            if contentLength > 0 { pagePercents[index] = Float(receivedSize) / Float(contentLength) }
            if let bytes {
                emitLocked(.pageDownload(index: index, contentLength: contentLength, receivedSize: receivedSize,
                                         bytesRead: bytes))
            }
        }
    }

    // MARK: - Requests (Android EhEngine.getGalleryPage / getGalleryPageApi)

    private static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"

    private func galleryDetailRequest(previewPage: Int) throws -> URLRequest {
        let site = configuration.site
        guard let url = URL(string: EhURL.galleryDetailUrl(gid: galleryInfo.gid, token: galleryInfo.token,
                                                           page: previewPage, site: site)) else {
            throw SpiderError.message("Invalid URL")
        }
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(EhURL.referer(for: site), forHTTPHeaderField: "Referer")
        request.timeoutInterval = 15
        return request
    }

    private func currentTransport() -> SpiderTransport {
        lock.withLock { downloadReference > 0 ? downloadTransport ?? readTransport : readTransport }
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await currentTransport().receive(request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 { throw SpiderError.badCode(http.statusCode) }
        return data
    }

    private func fetchText(_ request: URLRequest) async throws -> String {
        guard let text = String(data: try await fetch(request), encoding: .utf8) else { throw SpiderError.readingFailed }
        return text
    }

    private func fetchPageResultFromHtml(index: Int, pageUrl: String) async throws -> ImagePage {
        let site = configuration.site
        guard let url = URL(string: pageUrl) else { throw SpiderError.message("Invalid URL") }
        var request = URLRequest(url: url)
        request.setValue(EhURL.referer(for: site), forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let result = try GalleryPageParser.parse(try await fetchText(request))
        if Self.is509(result.imageUrl) {
            // Get 509
            emit(.get509(index: index))
            throw SpiderError.image509
        }
        return ImagePage(imageUrl: result.imageUrl, skipHathKey: result.skipHathKey,
                         originImageUrl: result.originImageUrl, showKey: result.showKey)
    }

    private func fetchPageResultFromApi(index: Int, pToken: String, showKey: String,
                                        previousPToken: String?) async throws -> ImagePage {
        let site = configuration.site
        guard let url = URL(string: EhURL.apiUrl(for: site)) else { throw SpiderError.message("Invalid URL") }
        let body: [String: Any] = [
            "method": "showpage", "gid": galleryInfo.gid, "page": index + 1, "imgkey": pToken, "showkey": showKey,
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if index > 0, let previousPToken {
            request.setValue(self.pageUrl(index: index - 1, pToken: previousPToken), forHTTPHeaderField: "Referer")
        }
        request.setValue(EhURL.origin(for: site), forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        let data = try await fetch(request)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = json["error"] as? String {
            throw message == "Key mismatch" ? SpiderError.keyMismatch : SpiderError.message(message)
        }
        let result = try GalleryPageApiParser.parse(data)
        guard !result.imageUrl.isEmpty else { throw SpiderError.message("Parse image url and skip hath key error") }
        if Self.is509(result.imageUrl) {
            emit(.get509(index: index))
            throw SpiderError.image509
        }
        return ImagePage(imageUrl: result.imageUrl, skipHathKey: result.skipHathKey,
                         originImageUrl: result.originImageUrl, showKey: result.showKey)
    }

    // MARK: - Test inspection

    var workerCount: Int { lock.withLock { workerTasks.count } }
    var currentSpiderInfo: SpiderInfo? { lock.withLock { spiderInfo } }
}

// MARK: - Events (Android OnSpiderListener, minus the decoder callbacks)

public enum SpiderEvent: Sendable, Equatable {
    case getPages(Int)
    case get509(index: Int)
    /// `contentLength` is -1 when unknown; `bytesRead` counts the bytes since the previous event.
    case pageDownload(index: Int, contentLength: Int64, receivedSize: Int64, bytesRead: Int)
    case pageSuccess(index: Int, finished: Int, downloaded: Int, total: Int)
    case pageFailure(index: Int, error: SpiderError, finished: Int, downloaded: Int, total: Int)
    /// Every worker is idle (or the queen ended); `total` is -1 when the page count never arrived.
    case finish(finished: Int, downloaded: Int, total: Int)
}

// MARK: - Errors

public enum SpiderError: LocalizedError, Sendable, Equatable {
    case image509
    case showKey
    case keyMismatch
    case pTokenFailed
    case badCode(Int)
    case incomplete
    case socket
    case readingFailed
    case writeFailed
    case diskFull
    case insufficientGP
    case interrupted
    case unknown
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .image509: "509"
        case .showKey: "ShowKey error"
        case .keyMismatch: "Key mismatch"
        case .pTokenFailed: "Get pToken error"
        case .badCode(let code): "Bad code: \(code)"
        case .incomplete: "Incomplete"
        case .socket: "Network error"
        case .readingFailed: "Reading Failed"
        case .writeFailed: "Write failed"
        case .diskFull: "磁盘空间不足，无法保存图片"
        case .insufficientGP: "GP不足/Insufficient GP"
        case .interrupted: "Interrupted"
        case .unknown: "Weird"
        case .message(let message): message
        }
    }
}

// MARK: - Settings and dependencies

struct SpiderConfiguration: Sendable {
    var workers: Int
    var preload: Int
    var downloadDelay: Int
    var downloadOriginImage: Bool
    var site: EhSite

    init(workers: Int, preload: Int, downloadDelay: Int = 0, downloadOriginImage: Bool = false,
         site: EhSite = .eHentai) {
        // Android: MathUtils.clamp(Settings.getMultiThreadDownload(), 1, 10) / clamp(getPreloadImage(), 0, 100)
        self.workers = min(10, max(1, workers))
        self.preload = min(100, max(0, preload))
        self.downloadDelay = max(0, downloadDelay)
        self.downloadOriginImage = downloadOriginImage
        self.site = site
    }

    static func current() -> SpiderConfiguration {
        let settings = AppSettings.shared
        return SpiderConfiguration(workers: settings.multiThreadDownload, preload: settings.preloadImage,
                                   downloadDelay: settings.downloadDelay,
                                   downloadOriginImage: settings.downloadOriginImage, site: settings.gallerySite)
    }
}

struct SpiderEnvironment: Sendable {
    var configuration: @Sendable () -> SpiderConfiguration
    var makeTransport: @Sendable (SpiderQueen.Mode, DownloadQuality?) -> SpiderTransport
    var spiderInfoCache: SpiderInfoCache?
    var readerCache: SimpleDiskCache?

    static var live: SpiderEnvironment {
        SpiderEnvironment(configuration: { .current() },
                          makeTransport: { SpiderTransport.live(mode: $0, downloadQuality: $1) },
                          spiderInfoCache: SpiderInfoCache.shared, readerCache: nil)
    }
}

/// Android `synchronized (showKeyLock)` around a network fetch: an async mutex, FIFO.
private final class AsyncLock: @unchecked Sendable {
    private let mutex = NSLock()
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func lock() async {
        await withCheckedContinuation { continuation in
            mutex.withLock {
                if locked {
                    waiters.append(continuation)
                } else {
                    locked = true
                    continuation.resume()
                }
            }
        }
    }

    func unlock() {
        mutex.withLock {
            if waiters.isEmpty { locked = false } else { waiters.removeFirst().resume() }
        }
    }
}

/// The gallery-page fields Android's `GalleryDetailParser.parsePages` / `parsePreviewPages(String)` read.
enum SpiderPreviewPage {
    private static let pagesPattern = try! NSRegularExpression(
        pattern: #"<tr><td[^<>]*>Length:</td><td[^<>]*>([\d,]+) pages</td></tr>"#)
    private static let previewPagesPattern = try! NSRegularExpression(
        pattern: #"<td[^>]+><a[^>]+>([\d,]+)</a></td><td[^>]+>(?:<a[^>]+>)?&gt;(?:</a>)?</td>"#)

    static func pages(in body: String) -> Int? { firstNumber(pagesPattern, in: body) }
    static func previewPages(in body: String) -> Int? { firstNumber(previewPagesPattern, in: body) }

    private static func firstNumber(_ pattern: NSRegularExpression, in body: String) -> Int? {
        guard let match = pattern.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let range = Range(match.range(at: 1), in: body),
              let value = Int(body[range].replacingOccurrences(of: ",", with: "")), value > 0 else { return nil }
        return value
    }
}
