//
//  ReaderScreen.swift
//  ehviewer apple
//
//  The iOS reader, ported from Android GalleryActivity (docs/android-spec/reader.md).
//  It opens with nothing over the page. The info header (battery, N/M, clock) is always
//  on screen. The bottom-centre tap zone toggles the flat seek panel and the auto-turn
//  button, which hide again after 3 s; the top-centre zone opens the 菜单 dialog; the
//  side zones turn pages. Long press opens the page menu.
//
//  iOS substitutes for Android system UI: Back is the leading-edge swipe (and Escape);
//  the back arrow appears with the seek panel, where Android shows the navigation bar.
//

#if os(iOS)
import SwiftUI
import UIKit
import EhModels
import EhSettings
import EhDownload
#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
import CryptoKit
#endif

struct ImageReaderView: View {
    let gid: Int64
    let token: String
    let pages: Int
    let previewSet: PreviewSet?
    let previewHandoff: ReaderPreviewHandoff?
    let galleryHint: GalleryInfo?
    let onRequestClose: (() -> Void)?
    /// 0-based start page; nil resumes (GalleryActivity KEY_PAGE).
    let initialPage: Int?

    @Environment(\.ehAppearance) private var appearance
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    @State private var vm: ReaderViewModel
    @State private var failedToOpen = false
    /// The gallery opened and has no pages (an imported folder without images).
    @State private var openedEmpty = false
    @State private var viewport = ReaderViewportController()
    /// 固定缩放: the last pinch or double-tap scale of this reader (PLM mScaleValue).
    @State private var fixedScale: CGFloat = 1

    @State private var showsPanel = false
    @State private var panelCycle = UUID()
    @State private var seekPage: Int?
    @State private var showsMenu = false
    @State private var autoPageEnabled = false
    @State private var pressedPage: Int?
    @State private var pageExports = ReaderPageExportSession()
    @AppStorage("guide_gallery") private var showsGuide = true
    @State private var guideStep = 0

    @State private var readerInstanceID = UUID()
    @State private var readerWindow = WorkspaceNativeWindowSource()
    @State private var isReaderVisible = false
    @State private var keyboardRestoration: UInt64 = 0
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    @State private var fixtureInactive = false
    @State private var fixtureQueuedVolume: (() -> Void)?
    @State private var fixtureDigest = ""
    @State private var fixtureFileCancellations = 0
    #endif

    init(gid: Int64, token: String, pages: Int, previewSet: PreviewSet? = nil,
         previewHandoff: ReaderPreviewHandoff? = nil, initialPage: Int? = nil,
         galleryHint: GalleryInfo? = nil, onRequestClose: (() -> Void)? = nil) {
        self.gid = gid
        self.token = token
        self.pages = pages
        self.previewSet = previewSet
        self.previewHandoff = previewHandoff
        self.initialPage = initialPage
        self.galleryHint = galleryHint
        self.onRequestClose = onRequestClose
        let viewModel = ReaderViewModel(readingDirection: Self.initialDirection,
                                        saveReadingDirection: { $0.saveAsDefault() })
        viewModel.gid = gid
        viewModel.token = token
        _vm = State(initialValue: viewModel)
    }

    private var settings: AppSettings { .shared }
    private var direction: ReadingDirection { vm.readingDirection }
    private var isBlackTheme: Bool { appearance == .black }

    private var isSceneActive: Bool {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if fixtureInactive { return false }
        #endif
        return scenePhase == .active
    }

    private static var initialDirection: ReadingDirection {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if let fixture = EhOfflineUIFixture.readerLoadingMode {
            return fixture == "vertical" ? .topToBottom : (fixture.hasPrefix("spread-error") ? .rightToLeft : .leftToRight)
        }
        if EhOfflineUIFixture.readerGestureFixture {
            return EhOfflineUIFixture.verticalGestureFixture ? .topToBottom : .leftToRight
        }
        if EhOfflineUIFixture.tallVolumeFixture { return .topToBottom }
        if EhOfflineUIFixture.largeReaderPages || EhOfflineUIFixture.volumePagingFixture
            || EhOfflineUIFixture.autoPageFixture { return .leftToRight }
        #endif
        return .preferred
    }

    private var acceptsInput: Bool {
        isReaderVisible && isSceneActive && !showsMenu && pressedPage == nil && !showsGuide &&
            pageExports.file == nil && pageExports.share == nil
    }

    /// The pages and what lies over them, with the reader's dialog layer.
    @ViewBuilder private var surface: some View {
        let parts = EhReaderBisect.shared
        let stack = ZStack {
            if parts.has(.background) {
                (isBlackTheme ? Color.black : Color(ReaderPalette.background))
                    .ignoresSafeArea()
            }

            pagesLayer
                .ignoresSafeArea()

            if parts.has(.header) { ReaderInfoHeader(page: vm.currentPage, total: vm.totalPages) }

            if parts.has(.bottomControls) { bottomControls }

            if showsPanel { backButton }

            brightnessMask

            if showsGuide && vm.totalPages > 0 { guideOverlay }
        }
        if parts.has(.dialogs) {
            stack
                // GalleryMenuHelper's AlertDialog, 菜单.
                .ehWindowOverlay(isPresented: showsMenu) {
                    ReaderMenuDialog(direction: direction, onApply: applyMenu, onDismiss: { showsMenu = false })
                }
                // GalleryActivity.showPageDialog: 第 N 页 over its four items.
                .ehWindowOverlay(isPresented: pressedPage != nil) {
                    if let page = pressedPage { pageMenu(page) }
                }
                // The reader is a window of its own (a full-screen cover): its dialogs and the
                // menu's Spinner dropdowns take this layer.
                .ehWindowOverlayHost(replacing: true)
        } else {
            stack
        }
    }

    var body: some View {
        let _ = EhDiagnostics.count("ImageReaderView")
        let parts = EhReaderBisect.shared
        let fullscreen = parts.has(.systemBars) && settings.readingFullscreen && !showsPanel
        surface
        .animation(parts.has(.panelAnimation) ? .easeOut(duration: 0.15) : nil, value: showsPanel)
        .statusBarHidden(fullscreen)
        .persistentSystemOverlays(fullscreen ? .hidden : .automatic)
        .toolbar(parts.has(.systemBars) ? .hidden : .automatic, for: .navigationBar)
        .preferredColorScheme(parts.has(.darkScheme) ? .dark : nil)
        .background {
            if parts.has(.bridges) {
                WorkspaceNativeWindowProbe { window in
                    readerWindow.window = window
                    updateSystemOwnership()
                }
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
        }
        .background {
            if parts.has(.bridges) {
                KeyCommandCatcher(enabled: acceptsInput, restoration: keyboardRestoration, onKey: handleKey)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        }
        .background {
            EhDiagnosticsProbe(name: EhReaderBisect.probeName).ignoresSafeArea().allowsHitTesting(false)
        }
        .modifier(EhBisectOptional(installed: parts.has(.exports),
                                   modifier: ReaderPageExportPresentation(session: pageExports, onFileCancellation: {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            fixtureFileCancellations += 1
            #endif
        })))
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        // The probes step aside while 菜单 is open so they never cover its rows.
        .overlay(alignment: .trailing) { if !showsMenu { fixtureOverlay } }
        #endif
        .accessibilityAction(.escape, close)
        .modifier(EhBisectOptional(installed: parts.has(.edgeBack),
                                   modifier: ReaderInteractiveBack(enabled: !showsMenu && pressedPage == nil,
                                                                   onDismiss: close)))
        // After the two optional modifiers: leaving one of those out must not make the reader
        // disappear and appear again.
        .onReceive(WorkspaceNativeWindowSource.updates) { _ in updateSystemOwnership() }
        .onChange(of: systemRequests) { _, requests in
            EhDiagnostics.event("reader.requests", "\(requests)")
            updateSystemOwnership()
        }
        .onChange(of: scenePhase) { _, phase in EhDiagnostics.event("reader.scenePhase", "\(phase)") }
        .onChange(of: bisectPhase, initial: true) { _, phase in EhReaderBisect.shared.enter(phase: phase) }
        .onAppear(perform: setUp)
        .onDisappear(perform: tearDown)
        .task {
            EhDiagnostics.log("reader open: gid=\(gid) pages=\(pages) start=\(initialPage.map(String.init) ?? "resume")")
            await vm.openGallery(gid: gid, token: token, pageCount: pages,
                                 previewSet: previewSet, previewHandoff: previewHandoff,
                                 initialPage: initialPage, galleryHint: galleryHint)
            EhDiagnostics.log("reader opened: total=\(vm.totalPages) page=\(vm.currentPage) cancelled=\(Task.isCancelled)")
            guard !Task.isCancelled else { return }
            failedToOpen = vm.totalPages == 0
            openedEmpty = failedToOpen && OfflineGallery.isImported(gid: gid, token: token)
        }
        .task(id: autoPageRun) { await runAutoPage() }
        .task(id: panelDeadline) {
            guard panelDeadline != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !Task.isCancelled else { return }
            showsPanel = false
        }
    }

    // MARK: - Pages

    /// What the reader is showing, for `EhReaderBisect`: its stages start over with each.
    private var bisectPhase: String {
        vm.totalPages > 0 ? "pages" : (failedToOpen ? "failed" : "loading")
    }

    @ViewBuilder
    private var pagesLayer: some View {
        let parts = EhReaderBisect.shared
        if vm.totalPages > 0 {
            if parts.has(.viewport) {
            ZStack {
                ReaderViewport(
                    controller: viewport,
                    page: vm.currentPage,
                    pageCount: vm.totalPages,
                    direction: direction,
                    interval: settings.showPageInterval,
                    scaleMode: settings.readerScaleMode,
                    startPosition: settings.readerStartPosition,
                    fixedScale: fixedScale,
                    contents: boundContents,
                    acceptsTouches: !showsMenu && pressedPage == nil && !showsGuide,
                    onPageChanged: { vm.navigate(.viewport($0)) },
                    onTap: handleTap,
                    onLongPress: { pressedPage = $0 },
                    onRetry: { page in Task { await vm.retryLoadPage(page) } },
                    onFixedScaleChanged: { fixedScale = $0 })
                pageLoadTasks
            }
            }
        } else if failedToOpen {
            // Android shows the provider error in red, with no retry, or 空 for no pages (reader.md E.1).
            Text(openedEmpty ? "空" : "奇怪的错误")
                .font(.system(size: 24))
                .foregroundStyle(Color(ReaderPalette.error))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { location in tapWithoutPages(location) }
        } else if parts.has(.spinner) {
            ProgressView()
                .controlSize(.large)
                .tint(Color(ReaderPalette.ring))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("reader-gallery-loading")
        }
    }

    /// The pages the viewport may show: around the current page, more in scroll mode.
    private var boundRange: ClosedRange<Int> {
        let radius = direction == .topToBottom ? 4 : 1
        let lower = max(0, vm.currentPage - radius)
        let upper = max(lower, min(vm.totalPages - 1, vm.currentPage + radius))
        return lower...upper
    }

    private var boundContents: [Int: ReaderPageContent] {
        var contents: [Int: ReaderPageContent] = [:]
        for index in boundRange {
            if let image = vm.image(at: index) {
                contents[index] = .image(image)
            } else if vm.errorPages.contains(index) {
                // The provider's error, else error_unknown (GA:376 setDefaultErrorString).
                contents[index] = .failed(vm.errorMessages[index] ?? "奇怪的错误")
            } else {
                let progress = vm.downloadProgress[index].flatMap { $0.isFinite && $0 > 0 ? min(1, $0) : nil }
                contents[index] = .waiting(progress: progress)
            }
        }
        return contents
    }

    /// Each bound page keeps a loader alive until it shows an image or an error.
    private var pageLoadTasks: some View {
        ForEach(Array(boundRange), id: \.self) { page in
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .task(id: "\(vm.imageURLs[page] ?? "")_\(vm.retryGeneration[page, default: 0])") {
                    await vm.superviseLoading(of: page)
                }
        }
    }

    // MARK: - Taps, keys, auto-turn

    private func handleTap(_ zone: ReaderTapZone) {
        guard acceptsInput else { return }
        switch zone {
        case .left: viewport.pageLeft()
        case .right: viewport.pageRight()
        case .menu: showsMenu = true
        case .slider: togglePanel()
        }
    }

    private func tapWithoutPages(_ location: CGPoint) {
        // Tap zones still run without pages; the slider needs a page count (GA:1367).
        let bounds = readerWindow.window?.bounds.size ?? UIScreen.main.bounds.size
        if ReaderTapZone.at(location, in: bounds) == .menu { showsMenu = true }
    }

    private func togglePanel() {
        guard vm.totalPages > 0 else { return }
        showsPanel.toggle()
        panelCycle = UUID()
    }

    /// The panel hides 3 s after it shows or after the seek bar is released (GA:131, 770-777).
    private var panelDeadline: UUID? {
        guard showsPanel, seekPage == nil, isSceneActive else { return nil }
        return panelCycle
    }

    private func handleKey(_ action: ReaderKeyAction) {
        guard acceptsInput else { return }
        switch action {
        case .pageUp, .arrowUp: viewport.previous()
        case .pageDown, .arrowDown: viewport.next()
        case .arrowLeft: viewport.pageLeft()
        case .arrowRight: viewport.pageRight()
        // Space opens 菜单 on Android (GA:575-650), it does not turn the page.
        case .nextPage: showsMenu = true
        case .dismiss: close()
        case .firstPage, .lastPage: break
        }
    }

    private struct AutoPageRun: Equatable {
        let enabled: Bool
        let active: Bool
    }

    private var autoPageRun: AutoPageRun {
        AutoPageRun(enabled: autoPageEnabled && vm.totalPages > 0, active: isSceneActive)
    }

    /// First turn after t s, then every 2t s; stops at the end (reader.md D.6).
    @MainActor
    private func runAutoPage() async {
        guard autoPageRun.enabled, autoPageRun.active else { return }
        let interval = settings.autoPageInterval
        // An interval of 0 shows the pause icon but never turns, as on Android.
        guard interval > 0 else { return }
        var delay = Double(interval)
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled, autoPageEnabled else { return }
            if !viewport.next() {
                autoPageEnabled = false
                return
            }
            delay = Double(interval) * 2
        }
    }

    // MARK: - Seek panel and auto-turn button (reader.md B.4)

    private var bottomControls: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if showsPanel {
                autoPageButton
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 16)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                seekPanel
                    .transition(.move(edge: .bottom))
            }
        }
    }

    private var autoPageButton: some View {
        Button {
            autoPageEnabled.toggle()
            panelCycle = UUID()
        } label: {
            // ImageView 45dp: ic_start_play_24 / ic_pause_circle in textColorThemePrimary,
            // which the reader theme sets to textColorSecondary.
            EhDrawableIcon(autoPageEnabled ? "ic_pause_circle" : "ic_start_play_24", size: 45)
                .foregroundStyle(Color(ReaderPalette.secondaryText))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("reader-auto-page-toggle")
        .accessibilityLabel(autoPageEnabled ? "暂停自动翻页" : "自动翻页")
    }

    private var panelColor: Color {
        isBlackTheme ? Color(white: 0x21 / 255) : Color(white: 0x42 / 255)
    }

    private var seekPanel: some View {
        let total = max(1, vm.totalPages)
        let shown = (seekPage ?? vm.currentPage) + 1
        let rtl = direction == .rightToLeft
        return HStack(spacing: 0) {
            Text(verbatim: "\(rtl ? total : shown)")
                .frame(width: 32)
                .accessibilityIdentifier(rtl ? "reader-seek-last-page" : "reader-seek-current-page")
            // ReversibleSeekBar, mirrored right to left.
            EhSeekBar(range: 0...max(1, total - 1),
                      value: Binding(get: { seekPage ?? vm.currentPage }, set: { seekPage = $0 }),
                      reversed: rtl, tint: .reader, accessibilityLabel: "阅读进度",
                      accessibilityValue: "\(shown)",
                      onBegin: { seekPage = seekPage ?? vm.currentPage },
                      onEnd: { target in
                          // The page changes on release, with no slide (GA:775-782).
                          if let target { jump(to: target) }
                          seekPage = nil
                          panelCycle = UUID()
                      })
            .frame(height: 48)
            .accessibilityIdentifier("reader-seek-slider")
            Text(verbatim: "\(rtl ? shown : total)")
                .frame(width: 32)
                .accessibilityIdentifier(rtl ? "reader-seek-current-page" : "reader-seek-last-page")
        }
        // The labels are plain TextViews: 14sp in textColorSecondary.
        .font(.system(size: 14).monospacedDigit())
        .foregroundStyle(Color(ReaderPalette.secondaryText))
        .padding(.horizontal, 16)
        .background(panelColor.ignoresSafeArea(edges: .bottom))
    }

    private func jump(to page: Int) {
        guard vm.totalPages > 0 else { return }
        vm.navigate(.seek(min(max(0, page), vm.totalPages - 1)))
    }

    /// Android shows the navigation bar, with Back, together with the seek panel.
    private var backButton: some View {
        VStack {
            HStack {
                Button(action: close) {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(panelColor.opacity(0.85)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                .accessibilityIdentifier("reader-close")
                Spacer()
            }
            Spacer()
        }
        .padding(.leading, 12)
        // Below the info row (12 + one 14 pt line), so the arrow never covers the battery
        // and a tap on it never reaches the page's left third.
        .padding(.top, 36)
        .transition(.opacity)
    }

    // MARK: - Brightness (reader.md B.7)

    /// At 100 or below, Android drops the backlight to its minimum and darkens with a
    /// black mask; above 100 it raises the backlight.
    @ViewBuilder
    private var brightnessMask: some View {
        if settings.customScreenLightness, settings.screenLightness <= 100 {
            let value = Double(max(0, settings.screenLightness)) / 100
            Color.black
                .opacity((1 - value) * Double(0xDE) / 255)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var requestedBrightnessPercent: Int? {
        guard isReaderVisible, isSceneActive, settings.customScreenLightness else { return nil }
        let value = settings.screenLightness
        return value > 100 ? max(1, value - 100) : 1
    }

    // MARK: - Page menu (reader.md D.4)

    @ViewBuilder
    private func pageMenu(_ page: Int) -> some View {
        EhListDialog(title: "第 \(page + 1) 页", items: ["刷新", "分享", "保存", "保存到 …"],
                     identifier: "reader-page-menu",
                     onSelect: { index in
                         pressedPage = nil
                         switch index {
                         case 0: Task { await vm.retryLoadPage(page) }
                         case 1: export(page, to: .share)
                         case 2: export(page, to: .photos)
                         default: export(page, to: .file)
                         }
                     },
                     onCancel: { pressedPage = nil })
    }

    private func export(_ page: Int, to destination: ReaderPageExportSession.Destination) {
        pageExports.begin(page: page, destination: destination) { [vm] index in
            await vm.pageExport(index)
        }
    }

    // MARK: - Menu dialog

    private func applyMenu(_ draft: ReaderMenuDraft) {
        draft.apply(to: settings)
        if draft.readingDirection != direction {
            vm.selectReadingDirection(draft.readingDirection)
        }
        showsMenu = false
        keyboardRestoration &+= 1
    }

    // MARK: - Guide (reader.md B.8)

    private var guideOverlay: some View {
        ReaderGuideOverlay(step: guideStep, isBlackTheme: isBlackTheme) {
            if guideStep == 0 { guideStep = 1 } else { showsGuide = false }
        }
    }

    // MARK: - Lifecycle

    private struct SystemRequests: Equatable {
        let keepsScreenOn: Bool
        let monitorsBattery: Bool
        let brightness: Int?
        let volumePaging: Bool
        let isOpen: Bool
    }

    private var systemRequests: SystemRequests {
        let visible = isReaderVisible && isSceneActive
        return SystemRequests(keepsScreenOn: visible && settings.keepScreenOn,
                              monitorsBattery: visible && settings.showBattery,
                              brightness: requestedBrightnessPercent,
                              volumePaging: acceptsInput && settings.volumePage,
                              isOpen: isReaderVisible)
    }

    private func updateSystemOwnership() {
        EhDiagnostics.count("ReaderSystemOwnership")
        let requests = systemRequests
        ReaderSystemFlagOwnership.idleTimer.update(readerInstanceID, requested: requests.keepsScreenOn)
        ReaderBatteryStatus.shared.update(readerInstanceID, requested: requests.monitorsBattery)
        ReaderBrightnessOwnership.shared.update(
            readerInstanceID,
            endpoint: ReaderBrightnessOwnership.endpoint(for: readerWindow.window?.windowScene?.screen),
            percent: requests.brightness)
        VolumeKeyPageTurner.shared.update(readerInstanceID, host: readerWindow, enabled: requests.volumePaging) { forward in
            if forward { viewport.next() } else { viewport.previous() }
        }
        ReaderPresence.shared.setOpen(readerInstanceID, requests.isOpen)
    }

    private func setUp() {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        // UI tests see the first-run guide only when they ask for it.
        if EhOfflineUIFixture.enabled {
            showsGuide = ProcessInfo.processInfo.environment["EH_FIXTURE_READER_GUIDE"] == "1"
        }
        #endif
        EhDiagnostics.log("reader setUp: direction=\(direction) guide=\(showsGuide) fullscreen=\(settings.readingFullscreen) "
                          + "battery=\(settings.showBattery) clock=\(settings.showClock) progress=\(settings.showProgress) "
                          + "lightness=\(settings.customScreenLightness) volume=\(settings.volumePage) "
                          + "keepOn=\(settings.keepScreenOn) scale=\(settings.readerScaleMode)")
        vm.startPageInput()
        isReaderVisible = true
        updateSystemOwnership()
    }

    private func tearDown() {
        EhReaderBisect.shared.enter(phase: "closed")
        pageExports.retire()
        isReaderVisible = false
        ReaderSystemFlagOwnership.idleTimer.remove(readerInstanceID)
        ReaderBrightnessOwnership.shared.remove(readerInstanceID)
        ReaderBatteryStatus.shared.remove(readerInstanceID)
        VolumeKeyPageTurner.shared.remove(readerInstanceID)
        ReaderPresence.shared.setOpen(readerInstanceID, false)
        vm.stopPageInput()
    }

    private func close() {
        if let onRequestClose { onRequestClose() } else { dismiss() }
    }
}

#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
extension ImageReaderView {
    /// Probes for the reader data-layer UI tests (decode budget, disk cache, volume keys, export).
    @ViewBuilder var fixtureOverlay: some View {
        let environment = ProcessInfo.processInfo.environment
        if environment["EH_FIXTURE_RENDER_COUNT"] == "1" {
            // What the app has laid out and drawn since launch, read without causing any of it.
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text("Fixture renders").font(.caption2)
                    .accessibilityIdentifier("fixture-render-count")
                    .accessibilityValue(Text(verbatim: "\(EhDiagnostics.totalCount)"))
            }
            .padding(4).background(.black).foregroundStyle(.white).allowsHitTesting(false)
        } else if environment["EH_FIXTURE_NATIVE_EXPORT_TRACE"] == "1" {
            Text("Fixture Files cancellations: \(fixtureFileCancellations)").font(.caption2)
                .padding(4).background(.black).foregroundStyle(.white).allowsHitTesting(false)
        } else if EhOfflineUIFixture.autoPageFixture {
            Text("Fixture page \(vm.currentPage + 1)")
                .padding(6).background(.black).foregroundStyle(.white).allowsHitTesting(false)
        } else if EhOfflineUIFixture.diskReaderMode != nil {
            Text(verbatim: "\(EhOfflineUIFixture.diskReaderTrace.metadataRequests)")
                .accessibilityIdentifier("fixture-disk-metadata-requests")
                .padding(4).foregroundStyle(.white).background(.black).allowsHitTesting(false)
        } else if EhOfflineUIFixture.largeReaderPages {
            VStack {
                let index = vm.currentPage
                let bitmap = vm.image(at: index)?.cgImage
                Text("Fixture Reader Budget")
                    .accessibilityIdentifier("fixture-reader-budget")
                    .accessibilityValue(Text(verbatim: "\(index + 1)|\(bitmap?.width ?? 0)|\(bitmap?.height ?? 0)"))
                Button("Fixture Reader Next") { viewport.next() }
                Button("Fixture Reader Previous") { viewport.previous() }
                Button("Fixture Reader Digest") {
                    Task {
                        if let page = await vm.pageExport(index) {
                            fixtureDigest = SHA256.hash(data: page.bytes).map { String(format: "%02x", $0) }.joined()
                        }
                    }
                }
                Text(verbatim: fixtureDigest).accessibilityIdentifier("fixture-reader-digest")
            }
            .padding(8).foregroundStyle(.white).background(.black)
        } else if EhOfflineUIFixture.volumePagingFixture {
            VStack {
                Button("Fixture volume down") { VolumeKeyPageTurner.shared.sendFixtureVolume(0.4, owner: readerInstanceID) }
                Button("Fixture volume up") { VolumeKeyPageTurner.shared.sendFixtureVolume(0.6, owner: readerInstanceID) }
                Text("Fixture page \(vm.currentPage + 1)")
                if EhOfflineUIFixture.readerPhaseFixture {
                    Button(fixtureInactive ? "Fixture activate" : "Fixture deactivate") { fixtureInactive.toggle() }
                    Button("Fixture auto page") { autoPageEnabled.toggle() }
                    Button("Fixture queue volume") {
                        fixtureQueuedVolume = VolumeKeyPageTurner.shared.fixtureDelivery(0.4, owner: readerInstanceID)
                    }
                    Button("Fixture deliver queued") {
                        fixtureQueuedVolume?()
                        fixtureQueuedVolume = nil
                    }
                    let saved = ReaderProgressStore().savedPage(for: gid).map(String.init) ?? "none"
                    Text("Fixture saved").accessibilityValue(saved)
                }
                if EhOfflineUIFixture.tallVolumeFixture {
                    TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                        Text("Fixture scroll").accessibilityValue(String(Int(viewport.strip?.scrollOffsetY ?? 0)))
                    }
                    if environment["EH_FIXTURE_KEY_COMMANDS"] == "1" {
                        Button("Fixture PgDn") { KeyCommandView.sendToCurrentResponder(UIKeyCommand.inputPageDown) }
                        Button("Fixture PgUp") { KeyCommandView.sendToCurrentResponder(UIKeyCommand.inputPageUp) }
                        Button("Fixture Down") { KeyCommandView.sendToCurrentResponder(UIKeyCommand.inputDownArrow) }
                        Button("Fixture Up") { KeyCommandView.sendToCurrentResponder(UIKeyCommand.inputUpArrow) }
                    }
                }
            }
            .padding(8).foregroundStyle(.white).background(.black)
        }
    }
}
#endif

// MARK: - Viewport

/// Lets the reader send tap, key and auto-turn commands to whichever viewport is shown.
@MainActor
final class ReaderViewportController {
    weak var pager: ReaderPagerView?
    weak var strip: ReaderScrollModeView?
    var direction: ReadingDirection = .rightToLeft

    /// The left tap zone (reader.md C.1).
    @discardableResult func pageLeft() -> Bool {
        if direction == .topToBottom { return strip?.pageUp() ?? false }
        return pager?.turnLeft() ?? false
    }

    @discardableResult func pageRight() -> Bool {
        if direction == .topToBottom { return strip?.pageDown() ?? false }
        return pager?.turnRight() ?? false
    }

    /// The next page in reading order (keys, volume down, auto-turn).
    @discardableResult func next() -> Bool {
        direction == .rightToLeft ? pageLeft() : pageRight()
    }

    @discardableResult func previous() -> Bool {
        direction == .rightToLeft ? pageRight() : pageLeft()
    }
}

private struct ReaderViewport: UIViewRepresentable {
    let controller: ReaderViewportController
    let page: Int
    let pageCount: Int
    let direction: ReadingDirection
    let interval: Bool
    let scaleMode: ScaleMode
    let startPosition: StartPosition
    let fixedScale: CGFloat
    let contents: [Int: ReaderPageContent]
    /// Off while 菜单, the page menu or the guide is up: those dialogs are modal on Android, and
    /// a touch that starts on their scrim must not reach the pager (its single tap fires after
    /// the double-tap window, once the dialog is already gone).
    let acceptsTouches: Bool
    let onPageChanged: (Int) -> Void
    let onTap: (ReaderTapZone) -> Void
    let onLongPress: (Int) -> Void
    let onRetry: (Int) -> Void
    let onFixedScaleChanged: (CGFloat) -> Void

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .clear
        return host
    }

    func updateUIView(_ host: UIView, context: Context) {
        EhDiagnostics.count("ReaderViewport.update")
        host.isUserInteractionEnabled = acceptsTouches
        controller.direction = direction
        if direction == .topToBottom {
            controller.pager?.removeFromSuperview()
            controller.pager = nil
            let strip = controller.strip ?? install(ReaderScrollModeView(), in: host)
            controller.strip = strip
            strip.onPageChanged = onPageChanged
            strip.onTap = onTap
            strip.onLongPress = onLongPress
            strip.onRetry = onRetry
            strip.configure(pageCount: pageCount, interval: interval ? 28 : 0)
            strip.setContents(contents)
            if strip.currentIndex != page { strip.show(page: page) }
        } else {
            controller.strip?.removeFromSuperview()
            controller.strip = nil
            let pager = controller.pager ?? install(ReaderPagerView(), in: host)
            controller.pager = pager
            pager.onPageChanged = onPageChanged
            pager.onTap = onTap
            pager.onLongPress = onLongPress
            pager.onRetry = onRetry
            pager.onFixedScaleChanged = onFixedScaleChanged
            pager.configure(pageCount: pageCount, rightToLeft: direction == .rightToLeft,
                            interval: interval ? 48 : 0, scaleMode: scaleMode,
                            startPosition: startPosition, fixedScale: fixedScale)
            if pager.currentIndex != page { pager.show(page: page) }
            pager.setContents(contents)
        }
    }

    private func install<V: UIView>(_ view: V, in host: UIView) -> V {
        view.frame = host.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(view)
        return view
    }
}

// MARK: - Info header (reader.md B.3)

private struct ReaderInfoHeader: View {
    let page: Int
    let total: Int

    private var settings: AppSettings { .shared }

    var body: some View {
        let _ = EhDiagnostics.count("ReaderInfoHeader")
        ZStack(alignment: .top) {
            HStack(alignment: .top) {
                if settings.showBattery { battery }
                Spacer(minLength: 0)
                if settings.showClock { ReaderClock() }
            }
            if settings.showProgress, total > 0 {
                Text(verbatim: "\(page + 1)/\(total)")
                    .shadow(color: .black, radius: 0.5)
                    .shadow(color: .black, radius: 0.5)
                    .accessibilityIdentifier("reader-hud-progress")
            }
        }
        .font(.system(size: 14).monospacedDigit())
        .foregroundStyle(Color(ReaderPalette.secondaryText))
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }

    /// BatteryView: BatteryDrawable, 4dp drawable padding, then "N%". The text turns red_500 at
    /// 15 % or less unless charging; while charging below 100 % the drawable fills in a loop.
    @ViewBuilder private var battery: some View {
        if let sample = ReaderBatteryStatus.shared.sample {
            let low = sample.percentage <= ReaderBatteryDrawable.warnLimit && !sample.charging
            HStack(spacing: 4) {
                if sample.charging && sample.percentage < 100 {
                    ReaderChargingBattery()
                } else {
                    ReaderBatteryDrawable(level: sample.percentage,
                                          warns: sample.percentage <= ReaderBatteryDrawable.warnLimit)
                }
                Text(verbatim: "\(sample.percentage)%")
                    .foregroundStyle(low ? Color(ReaderPalette.error) : Color(ReaderPalette.secondaryText))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("reader-hud-battery")
        }
    }
}

/// com.hippo.drawable.BatteryDrawable at the header's text size (14 tall, 14 / 0.618 wide): top,
/// bottom and right strokes, a head, and a fill from the open left edge to the level.
private struct ReaderBatteryDrawable: View {
    static let warnLimit = 15
    let level: Int
    let warns: Bool

    var body: some View {
        let height: CGFloat = 14
        Canvas { context, size in
            let w = size.width, h = size.height
            let stroke = (sqrt(w * w + h * h) * 0.06).rounded(.down)
            let turn1 = w * 6 / 7
            let turn2 = h / 3
            let fill = stroke + (turn1 - 2 * stroke) * CGFloat(min(100, max(0, level))) / 100
            var path = Path()
            path.addRect(CGRect(x: 0, y: 0, width: turn1, height: stroke))
            path.addRect(CGRect(x: 0, y: h - stroke, width: turn1, height: stroke))
            path.addRect(CGRect(x: turn1 - stroke, y: stroke, width: stroke, height: h - 2 * stroke))
            path.addRect(CGRect(x: turn1, y: turn2, width: w - turn1, height: h - 2 * turn2))
            path.addRect(CGRect(x: 0, y: stroke, width: fill, height: h - 2 * stroke))
            context.fill(path, with: .color(warns ? Color(ReaderPalette.error) : Color(ReaderPalette.secondaryText)))
        }
        .frame(width: (height / 0.618).rounded(.down), height: height)
        .accessibilityHidden(true)
    }
}

/// TextClock: the time, redrawn when the minute changes (ACTION_TIME_TICK), by a task that
/// sleeps to the next minute.
private struct ReaderClock: View {
    @State private var now = Date()

    var body: some View {
        Text(verbatim: ReaderClockFormat.string(from: now))
            .accessibilityIdentifier("reader-hud-clock")
            .task {
                while !Task.isCancelled {
                    now = Date()
                    // Minutes turn on multiples of 60 s since the reference date in every time zone.
                    let untilNextMinute = 60 - now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
                    try? await Task.sleep(for: .seconds(untilNextMinute + 0.05))
                }
            }
    }
}

/// BatteryView's mCharger: while charging below 100 % the drawable fills in a loop, +2 every
/// 200 ms, never in the warning colour.
private struct ReaderChargingBattery: View {
    @State private var step = 0

    var body: some View {
        ReaderBatteryDrawable(level: step * 2, warns: false)
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    step = (step + 1) % 51
                }
            }
    }
}

/// TextClock: `hh:mm a`, or `HH:mm` when the system uses a 24-hour clock (TC:40-44, 108-118).
enum ReaderClockFormat {
    private static let twelveHour: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "hh:mm a"
        return formatter
    }()

    private static let twentyFourHour: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func string(from date: Date) -> String {
        let uses12Hour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
        return (uses12Hour ? twelveHour : twentyFourHour).string(from: date)
    }
}

// MARK: - Guide (reader.md B.8)

private struct ReaderGuideOverlay: View {
    let step: Int
    let isBlackTheme: Bool
    let advance: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width, h = geometry.size.height
            let _ = EhDiagnostics.count("ReaderGuide.geometry")
            ZStack {
                (isBlackTheme ? Color.black : Color(white: 0x30 / 255)).opacity(0xE5 / 255)
                if step == 0 {
                    Path { path in
                        path.move(to: CGPoint(x: w / 3, y: 0)); path.addLine(to: CGPoint(x: w / 3, y: h))
                        path.move(to: CGPoint(x: w * 2 / 3, y: 0)); path.addLine(to: CGPoint(x: w * 2 / 3, y: h))
                        path.move(to: CGPoint(x: w / 3, y: h / 2)); path.addLine(to: CGPoint(x: w * 2 / 3, y: h / 2))
                    }
                    .stroke(.white, lineWidth: 3)
                    guideLabel("翻页").position(x: w / 6, y: h / 2)
                    guideLabel("翻页").position(x: w * 5 / 6, y: h / 2)
                    guideLabel("菜单").position(x: w / 2, y: h / 4)
                    guideLabel("进度条").position(x: w / 2, y: h * 3 / 4)
                } else {
                    guideLabel("长按打开页面菜单").position(x: w / 2, y: h / 2)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: advance)
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("reader-guide")
    }

    private func guideLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 20, weight: .medium)).foregroundStyle(.white)
    }
}
#endif
