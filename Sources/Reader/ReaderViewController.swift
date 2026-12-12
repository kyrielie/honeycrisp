// ReaderViewController.swift
// Core reading experience: WebKit rendering, scrolling, toolbar, keyboard nav,
// TOC sidebar, in-book search, reading-progress tracking, dynamic title.
//
// CHANGES vs original:
//  • Toolbar: centered book title plus customizable Search and Contents controls
//  • Title: always shown centered in toolbar (truncated); window.title is also
//    set (setToolbarTitle) so the Window menu/Mission Control/VoiceOver still
//    read the real title even though titleVisibility hides it from the titlebar
//  • TOC: available from a centered popup and the menu bar "Show Table of Contents" (⌘T)
//  • Search: available from the toolbar and menu bar (⌘F); debounced via a 0.3 s Timer
//  • Search highlighting: window.searchText() now returns count AND highlights via
//    CSS mark elements injected by the JS embedded in the HTML template
//  • Settings gear button back in the toolbar (replaces the old paged/scroll
//    toggle button); reading-mode toggle itself moved into Settings' General tab
//  • Page-count display added to the toolbar: "page/pages · chapter/chapters",
//    scoped per spine item (see EPUBParser.honeycrispPageInfo, PaginationEngine.spineDidLoad)
//  • "Format for AO3" rename propagated; EPUBParser receives updated flag name

// swiftlint:disable file_length
import AppKit
import AVFoundation
import os
import WebKit

// swiftlint:disable:next type_body_length
final class ReaderViewController: NSViewController {

    // MARK: - State

    private var webView: ReaderWebView!
    private var loadingIndicator: NSProgressIndicator!
    private var emptyStateView: NSView!
    private var emptyStateHintLabel: NSTextField?
    private var didScheduleEmptyStateHintFade = false

    fileprivate var currentPackage: EPUBPackage?
    /// AO3 preface metadata for the open EPUB, read once at load for Book Info. Not persisted.
    private var currentAO3Metadata: AO3MetadataRecord?
    private var currentEPUBURL: URL?
    /// The active flowing surface implementation (FRAMEWORK contract C5).
    private var surface: FlowingSurface!
    private var extractionWorkDirectories: [URL] = []

    // MARK: - Pagination state (Patch 0007)

    /// Initialized from SettingsManager.shared.defaultReadingMode when a book is
    /// loaded — deliberately not read from or written to HistoryEntry. Every
    /// window opens in whatever the current global default is.
    private(set) var currentMode: ReadingMode = .scroll
    private var paginationEngine: PaginationEngine?
    private var currentSpineIndex: Int = 0
    private var activeScrollSpineIndex: Int = 0
    private var currentFlowOffset: Int = 0
    /// Cached latest reading position so window close can persist synchronously before tearing down WKWebView.
    private var lastKnownPosition: (resource: Int, offset: Int, fraction: Double)?
    private var navigationHistory = NavigationHistoryStack<NavigationLocation>()
    private var tocEntries: [TOCEntry] = []
    private(set) var currentChapterTitle: String?
    var currentBookTitle: String? { currentPackage?.title }
    private var pendingSearchTerm: String?
    private var pendingFragment: String?
    // MARK: - Page count (menu bar display)
    //
    // "Page" is scoped per spine item / chapter for PAGINATED mode only (see
    // PaginationEngine.spineDidLoad's totalCols): paginated mode only ever
    // knows the column count of the currently loaded spine item (see
    // loadSpineItem), since column CSS is baked into one spine item's HTML at
    // a time and a whole-book column count would need a separate offscreen
    // pre-pagination pass across every spine item.
    //
    // Scroll mode does NOT share this limitation: its merged document (see
    // buildScrollHTML) makes scrollHeight the whole book's rendered height,
    // so EPUBParser.honeycrispPageInfo already computes a true whole-book
    // page/totalPages via ceil(scrollHeight/innerHeight) — see
    // didReceiveScrollPageInfo below, which displays that value directly.
    // Displayed as "page/pages · chapter/chapters".
    private var paginatedCurrentColumn: Int = 0
    private var paginatedTotalColumns: Int = 1
    private weak var pageCountLabel: NSTextField?
    private weak var bookmarkButton: NSButton?
    private var bookmarkRefreshGeneration = 0
    private var currentPositionBookmarkID: UUID?
    /// Flips true the first time `viewDidLayout()` runs with the view attached to
    /// a real window — guards the first paginated load against racing the
    /// window's first layout pass, ported from Ambrosia's `isLayoutReady`/
    /// `pendingSpineLoad` pattern (see `loadSpineItem`'s guard below).
    private var isLayoutReady = false
    private var pendingSpineLoad: (index: Int, restorePosition: RestorePosition)?
    private var scrollWheelMonitor: Any?
    /// Accumulated horizontal delta for the swipe currently in progress. Reset on
    /// `.began`, summed on `.changed`, consumed on `.ended`. See
    /// `installScrollWheelMonitorIfNeeded` for why this replaces the old
    /// per-event deadzone check.
    private var swipeAccumulatedDeltaX: CGFloat = 0
    private var overscrollDetector = FlowOverscrollDetector()
    /// Local NSEvent monitor for Left/Right/Page Up/Page Down in paginated mode.
    /// See `installKeyDownMonitor` for why a subclass `keyDown` override alone
    /// isn't sufficient here.
    private var keyDownMonitor: Any?
    private var resizeDebounceTimer: Timer?
    /// Flag mode: the column geometry of the paged chapter on screen, so a layout pass that changed nothing
    /// does not reload it.
    private var lastHostedPagedGeometry: FlowPagedGeometry?
    private var pendingPaginatedRestorePosition: RestorePosition = .start

    /// Set just before switching from paginated mode to scroll mode, so
    /// scrollRestoreBootstrapJS (baked into buildScrollHTML) can seek to the
    /// live paginated position instead of falling back to the possibly-stale
    /// persisted HistoryEntry offset. Consumed and cleared on use.
    /// Initial scroll-mode landing point when the user opted to skip an
    /// explicitly identified EPUB cover. Consumed once during first render.
    private var pendingInitialScrollSpineIndex: Int?
    /// Snapshot of the cosmetics actually baked into whatever HTML is
    /// currently loading/loaded. Compared against current settings in
    /// webView(_:didFinish:) so the post-load cosmetic re-sync only fires on
    /// genuine drift — see applyCosmeticCSSUpdate's call site.
    private var lastBuiltCosmetics: ReaderCosmeticSettings?
    private var securityScopedURL: URL?

    private var fontSizePercent: Int {
        get { SettingsManager.shared.fontSizePercent }
        set { SettingsManager.shared.fontSizePercent = newValue }
    }

    // MARK: - Child VCs

    private var searchBarVC: SearchBarViewController!

    // MARK: - Layout

    private var contentContainer: NSView!
    private var searchOverlay: NSView!
    private var searchBarVisible = false
    private var searchOverlayHeightConstraint: NSLayoutConstraint!
    private var tocPopup: NSPanel?
    private var tocModel: TOCModel?
    private var tocPopupClosedAt: Date?

    // MARK: - Toolbar

    /// Weak refs to toolbar controls that need state updates
    private weak var floatButton: NSButton?
    private var isFloatingWindow = false
    private weak var historyButton: NSButton?
    private weak var bookInfoButton: NSButton?
    private weak var searchButton: NSButton?
    private weak var tocButton: NSButton?
    private weak var titleLabel: NSTextField?  // centered title in toolbar
    private weak var authorLabel: NSTextField? // author in toolbar
    /// Last values shown in the title and page-count labels. A toolbar item removed
    /// through Customize Toolbar is destroyed, and re-adding it builds a brand-new
    /// label; these let that label start with the current text instead of blank.
    private var toolbarTitleText = ""
    private var toolbarTitleTooltip: String?
    private var toolbarAuthorText = ""
    private var pageCountText = ""
    private var appearanceObservation: NSKeyValueObservation?

    /// Debounce timer for search input
    private var searchDebounceTimer: Timer?
    private var activeSearchCancelFlag: SearchCancellationFlag?

    /// Debounce timer for structural settings changes (avoids re-rendering on every
    /// intermediate value while a slider/stepper is being dragged).
    private var structuralSettingsDebounceTimer: Timer?

    /// Periodic position save while a book is open (mirrors Ambrosia's saveTimer) —
    /// belt-and-suspenders alongside the debounced-scroll save, so a reader who
    /// stops scrolling and just sits reading still gets saved periodically.
    private var positionSaveTimer: Timer?
    let speechCoordinator = SpeechCoordinator()
    private var speechLoadGeneration = 0
    private var prefetchedSpeechMaps: [Int: SpeechTextMap] = [:]
    private var lastSpeechProgress: SpeechProgress?
    private var speechHighlightInFlight = false
    private var pendingSpeechProgress: SpeechProgress?
    private weak var speechButton: NSButton?
    private var autoScrollSpeed: Double { SettingsManager.shared.autoScrollSpeed }
    private var isAutoScrolling = false
    private var isAdjustingAutoScrollSpeed = false
    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Honeycrisp",
        category: "Reader"
    )
    private var webContentRecoveryAttempts = 0
    private static let maxWebContentRecoveryAttempts = 2
    private var renderGeneration = 0
    private var webLoadStartedAt: CFAbsoluteTime?

    // MARK: - View Lifecycle

    // swiftlint:disable:next function_body_length
    override func loadView() {
        // ── WebView ───────────────────────────────────────────────────────────
        let activeKind = FlowEngineKind.resolved(settingsValue: SettingsManager.shared.flowEngine)
        webView = buildWebView(for: activeKind)
        speechCoordinator.delegate = self
        speechCoordinator.rate = SettingsManager.shared.speechRate
        if let id = SettingsManager.shared.speechVoiceIdentifier {
            speechCoordinator.voiceIdentifier = id
        }

        loadingIndicator = NSProgressIndicator()
        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .small
        loadingIndicator.isHidden = true
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false

        // ── Content (webView + search overlay) ───────────────────────────────
        contentContainer = NSView()
        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        contentContainer.addSubview(webView)
        webView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            webView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            webView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
        // enclosingScrollView is nil until now that webView is in the hierarchy.
        // Scrollbar visibility itself is set per-mode by applyScrollbarVisibility,
        // called once currentMode is known (loadEPUB / toggleReadingMode).

        // Search bar overlay (hidden initially)
        searchBarVC = SearchBarViewController()
        searchBarVC.delegate = self
        searchBarVC.onExpandedChange = { [weak self] expanded in
            self?.searchOverlayHeightConstraint.constant = expanded ? 340 : 48
        }
        addChild(searchBarVC)
        searchOverlay = searchBarVC.view
        searchOverlay.translatesAutoresizingMaskIntoConstraints = false
        searchOverlay.isHidden = true
        contentContainer.addSubview(searchOverlay)
        NSLayoutConstraint.activate([
            searchOverlay.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 12),
            searchOverlay.centerXAnchor.constraint(equalTo: contentContainer.centerXAnchor),
            searchOverlay.widthAnchor.constraint(equalToConstant: 410),
        ])
        searchOverlayHeightConstraint = searchOverlay.heightAnchor.constraint(equalToConstant: 48)
        searchOverlayHeightConstraint.isActive = true

        contentContainer.addSubview(loadingIndicator)
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: contentContainer.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: contentContainer.centerYAnchor),
        ])

        let empty = EPUBDropTargetView()
        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.onDrop = { [weak self] url in
            guard let self else { return }
            if self.currentEPUBURL != nil || self.currentPackage != nil {
                // If a book is already open in this window, open dropped file in a new window/tab
                if let appDelegate = NSApp.delegate as? AppDelegate {
                    appDelegate.application(NSApp, open: [url])
                }
            } else {
                (self.view.window?.windowController as? ReaderWindowController)?.loadEPUB(at: url)
            }
        }
        let dropSymbolImage = NSImage(
            systemSymbolName: "tray.and.arrow.down",
            accessibilityDescription: "Drop EPUB here"
        )
        let dropSymbol = NSImageView(image: dropSymbolImage ?? NSImage())
        dropSymbol.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 72, weight: .regular)
        dropSymbol.contentTintColor = .tertiaryLabelColor
        dropSymbol.imageScaling = .scaleProportionallyDown
        dropSymbol.translatesAutoresizingMaskIntoConstraints = false
        dropSymbol.setAccessibilityLabel("Drop files here")
        let hint = NSTextField(labelWithString: "Drag and drop EPUB, HTML, Markdown, or Plain Text files")
        hint.textColor = .secondaryLabelColor
        emptyStateHintLabel = hint
        hint.translatesAutoresizingMaskIntoConstraints = false
        empty.addSubview(dropSymbol)
        empty.addSubview(hint)
        contentContainer.addSubview(empty)
        NSLayoutConstraint.activate([
            empty.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            empty.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            empty.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            dropSymbol.centerXAnchor.constraint(equalTo: empty.centerXAnchor),
            dropSymbol.centerYAnchor.constraint(equalTo: empty.centerYAnchor, constant: -32),
            hint.centerXAnchor.constraint(equalTo: empty.centerXAnchor),
            hint.topAnchor.constraint(equalTo: dropSymbol.bottomAnchor, constant: 28),
        ])
        emptyStateView = empty
        webView.isHidden = true

        // ── Root ─────────────────────────────────────────────────────────────
        let root = NSVisualEffectView()
        root.material = .contentBackground
        root.blendingMode = .behindWindow
        root.state = .active

        root.addSubview(contentContainer)
        NSLayoutConstraint.activate([
            contentContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: root.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyCosmeticCSSUpdate),
            name: .readerCosmeticSettingsChanged, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scheduleStructuralReload),
            name: .readerStructuralSettingsChanged, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsChanged),
            name: SettingsManager.settingsChangedNotification, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleFlowEngineChanged),
            name: SettingsManager.flowEngineChangedNotification, object: nil)
        applyDynamicSettings()
        // Every theme now carries both a light and dark ThemeColorSet (see
        // SettingsManager.effectiveColorSet), so a system appearance flip changes
        // the active theme's actual colors, not just the .system special case.
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: []) { [weak self] _, _ in
            self?.applyCosmeticCSSUpdate()
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(webView)
        updateWindowChromeForTheme()
        updateScrollWheelMonitor()
        if currentMode == .paginated {
            installKeyDownMonitor()
        }
        fadeOutEmptyStateHintOnce()
    }

    /// Shows the supported-format reminder for a few seconds the first time an empty window
    /// appears, then fades it out. The drop icon stays.
    private func fadeOutEmptyStateHintOnce() {
        guard !didScheduleEmptyStateHintFade, emptyStateView?.isHidden == false,
            let hint = emptyStateHintLabel
        else { return }
        didScheduleEmptyStateHintFade = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak hint] in
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 1.2
                hint?.animator().alphaValue = 0
            }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        flushPositionSave()
        removeScrollWheelMonitor()
        removeKeyDownMonitor()
    }

    deinit {
        let coordinator = speechCoordinator
        Task { @MainActor in
            coordinator.stop()
        }
        searchDebounceTimer?.invalidate()
        structuralSettingsDebounceTimer?.invalidate()
        positionSaveTimer?.invalidate()
        resizeDebounceTimer?.invalidate()
        if let monitor = scrollWheelMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = keyDownMonitor { NSEvent.removeMonitor(monitor) }
        securityScopedURL?.stopAccessingSecurityScopedResource()
        for directory in extractionWorkDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        NotificationCenter.default.removeObserver(self)
        appearanceObservation?.invalidate()
    }

    // MARK: - Security

    private func makeSurface(for kind: FlowEngineKind, into configuration: WKWebViewConfiguration) -> FlowingSurface {
        let controller = FlowSurfaceController(engineKind: kind)
        controller.install(into: configuration)
        controller.onPositionChange = { [weak self] position, page, pages in
            self?.didReceiveHostPosition(position, chapterPage: page, chapterPages: pages)
        }
        controller.onPageAction = { [weak self] forward in self?.navigateSpine(forward: forward) }
        controller.onPagerPosition = { [weak self] column, total in
            self?.didReceivePositionUpdate(column: column, totalColumns: total)
        }
        controller.onLargeBookNotice = { notice in
            Self.log.notice("\(notice, privacy: .public)")
        }
        return controller
    }

    private func buildWebView(for kind: FlowEngineKind) -> ReaderWebView {
        let prefs = WKPreferences()
        prefs.javaScriptCanOpenWindowsAutomatically = false
        let cfg = WKWebViewConfiguration()
        cfg.preferences = prefs
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController = WKUserContentController()
        surface = makeSurface(for: kind, into: cfg)

        let view = ReaderWebView(frame: NSRect(x: 0, y: 0, width: 780, height: 920), configuration: cfg)
        view.navigationDelegate = self
        view.allowsMagnification = true
        view.setValue(false, forKey: "drawsBackground")
        view.readerViewController = self

        paginationEngine = PaginationEngine(webView: view, contentWorld: .defaultClient)
        paginationEngine?.spineDidLoad = { [weak self] totalCols in
            guard let self else { return }
            self.paginatedTotalColumns = totalCols
            self.updatePageCountLabel()
            if self.speechCoordinator.playbackState.isPlaying {
                self.pushSpeechHighlight()
            }
        }
        paginationEngine?.positionDidChange = { [weak self] column, total in
            self?.didReceivePositionUpdate(column: column, totalColumns: total)
        }
        paginationEngine?.spineNavigationHandler = { [weak self] forward in
            self?.navigateSpine(forward: forward)
        }
        return view
    }

    @objc private func handleFlowEngineChanged() {
        let targetKind = FlowEngineKind.resolved(settingsValue: SettingsManager.shared.flowEngine)
        guard targetKind != surface.engineKind else { return }
        surface.engineKind = targetKind
        // Paginated mode unconditionally uses ChapterDocumentStrategy(.columns); no reload needed.
        guard currentMode == .scroll else { return }
        stopAutoScroll()
        stopSpeech()
        let savedResource = activeScrollSpineIndex
        let savedOffset = currentFlowOffset
        let savedFraction = lastKnownPosition?.fraction ?? 0
        updateScrollWheelMonitor()
        guard currentPackage != nil else { return }
        surface.pendingRestore = savedOffset > 0
            ? .position(FlowPosition(resource: savedResource, offset: savedOffset))
            : .fraction(resource: savedResource, fraction: savedFraction)
        renderCurrentContent()
    }

    private func beginSecurityAccess(for url: URL) {
        securityScopedURL?.stopAccessingSecurityScopedResource()
        securityScopedURL = nil
        if url.startAccessingSecurityScopedResource() { securityScopedURL = url }
    }

    // MARK: - Document Loading

    func loadDocument(at url: URL) {
        loadEPUB(at: url)
    }

    func loadEPUB(at url: URL) {
        emptyStateView?.isHidden = true
        webView?.isHidden = false
        updateWindowChromeForTheme()
        pendingInitialScrollSpineIndex = nil
        webContentRecoveryAttempts = 0
        renderGeneration += 1
        let generation = renderGeneration
        speechLoadGeneration += 1
        prefetchedSpeechMaps.removeAll()
        navigationHistory.clear()
        currentEPUBURL = url
        showLoading(true)
        beginSecurityAccess(for: url)

        let loadStart = CFAbsoluteTimeGetCurrent()
        let fileBytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
        let formatLabel = BookFormat.detect(url: url)?.displayName ?? "unknown"
        Self.log.info("loadEPUB start: bytes=\(fileBytes) format=\(formatLabel, privacy: .public)")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var workDir: URL?
            do {
                let createdWorkDir = try Self.makeWorkDirectory()
                workDir = createdWorkDir
                let loaded = try Self.importDocument(at: url, workDir: createdWorkDir, loadStart: loadStart)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.renderGeneration == generation else {
                        try? FileManager.default.removeItem(at: createdWorkDir)
                        return
                    }
                    self.finishLoading(loaded)
                }
            } catch {
                Self.log.error("loadEPUB failed: \(error.localizedDescription, privacy: .public)")
                if let workDir { try? FileManager.default.removeItem(at: workDir) }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.renderGeneration == generation else { return }
                    self.showLoading(false)
                    self.showError(error)
                }
            }
        }
    }

    private struct LoadedDocument {
        let package: EPUBPackage
        let tocEntries: [TOCEntry]
        let tocParser: TOCParser
        let ao3Metadata: AO3MetadataRecord?
        let workDir: URL
        let url: URL
    }

    private static func makeWorkDirectory() throws -> URL {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return applicationSupport
            .appendingPathComponent("Honeycrisp/EPUBReader_\(UUID().uuidString)", isDirectory: true)
    }

    private static func importDocument(at url: URL, workDir: URL, loadStart: CFAbsoluteTime) throws -> LoadedDocument {
        let pkg = try DocumentImporter.importDocument(at: url, to: workDir)
        let tocParser = TOCParser()
        let tocEntries = tocParser.parseTOC(for: pkg)
        let ao3Metadata = BookFormat.detect(url: url) == .epub ? pkg.ao3Metadata : nil
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - loadStart) * 1000)
        Self.log.info(
            "loadEPUB imported: spines=\(pkg.spineURLs.count) toc=\(tocEntries.count) fixed=\(pkg.isFixedLayout) elapsedMs=\(elapsedMs)"
        )
        return LoadedDocument(
            package: pkg, tocEntries: tocEntries, tocParser: tocParser,
            ao3Metadata: ao3Metadata, workDir: workDir, url: url
        )
    }

    /// Main-thread half of `loadEPUB`: publishes the parsed package, works out where to open (saved position, or
    /// past the cover) and renders.
    private func finishLoading(_ loaded: LoadedDocument) {
        let pkg = loaded.package
        let tocEntries = loaded.tocEntries
        let tocParser = loaded.tocParser
        let ao3Metadata = loaded.ao3Metadata
        let workDir = loaded.workDir
        let url = loaded.url
        currentPackage = pkg
        currentAO3Metadata = ao3Metadata
        bookInfoButton?.isEnabled = true
        extractionWorkDirectories.append(workDir)
        // Always show title centered in toolbar; never in window chrome
        let title =
            pkg.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? url.deletingPathExtension().lastPathComponent
            : pkg.title
        setToolbarTitle(title, author: pkg.author)
        HistoryManager.shared.record(url: url, title: title)
        self.tocEntries = tocEntries
        self.tocModel = TOCModel(entries: tocEntries, spineURLs: pkg.spineURLs)

        currentMode = SettingsManager.shared.defaultReadingMode
        applyScrollbarVisibility()
        let savedPosition = HistoryManager.shared.savedLocator(for: url)?.flowRestoreTarget
        let start = initialSpineIndex(in: pkg, saved: savedPosition, tocParser: tocParser)
        currentSpineIndex = start.index
        activeScrollSpineIndex = start.index
        if currentMode == .scroll && start.skippedCover {
            pendingInitialScrollSpineIndex = start.index
        }
        if currentMode == .paginated {
            installScrollWheelMonitorIfNeeded()
            installKeyDownMonitor()
        }
        applyRestoreTarget(savedPosition)

        let surfaceName = surface.map { String(describing: type(of: $0)) } ?? "nil"
        let modeLabel = currentMode == .scroll ? "scroll" : "paginated"
        Self.log.info(
            "finishLoading: mode=\(modeLabel, privacy: .public) surface=\(surfaceName, privacy: .public) spine=\(start.index)/\(pkg.spineURLs.count)"
        )
        renderCurrentContent()
        if pkg.isFixedLayout {
            showFixedLayoutWarning()
        }
        startPositionSaveTimer()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.view.window?.makeFirstResponder(self.webView)
        }
    }

    /// The spine index to open at, and whether that skips the cover. A saved position past the start always wins
    /// over the cover skip.
    private func initialSpineIndex(
        in pkg: EPUBPackage, saved: Locator.FlowRestoreTarget?, tocParser: TOCParser
    ) -> (index: Int, skippedCover: Bool) {
        let savedResource: Int
        let hasMeaningfulSavedPosition: Bool
        switch saved {
        case let .some(.offset(resource, offset)):
            savedResource = resource
            hasMeaningfulSavedPosition = resource > 0 || offset > 0
        case let .some(.fraction(resource, fraction)):
            savedResource = resource
            hasMeaningfulSavedPosition = resource > 0 || fraction > 0
        case .none:
            savedResource = 0
            hasMeaningfulSavedPosition = false
        }
        let coverStartIndex =
            SettingsManager.shared.skipCoverWhenOpening
            ? tocParser.firstSpineIndex(afterCoverIn: pkg)
            : nil
        if !hasMeaningfulSavedPosition, let coverStartIndex {
            return (coverStartIndex, true)
        }
        return (min(savedResource, max(0, pkg.spineURLs.count - 1)), false)
    }

    /// Seeds `pendingPaginatedRestorePosition` from the saved position. An offset of 0 restores to the start in
    /// paged mode and leaves the default in scroll mode.
    private func applyRestoreTarget(_ saved: Locator.FlowRestoreTarget?) {
        guard let saved else { return }
        switch saved {
        case .offset(let resource, let offset):
            if offset > 0 {
                pendingPaginatedRestorePosition = .characterOffset(offset)
                surface.pendingRestore = .position(FlowPosition(resource: resource, offset: offset))
            } else if currentMode == .paginated {
                pendingPaginatedRestorePosition = .start
            } else {
                surface.pendingRestore = .start
            }
        case .fraction(let resource, let fraction):
            pendingPaginatedRestorePosition = .fraction(fraction)
            surface.pendingRestore = .fraction(resource: resource, fraction: fraction)
        }
    }

    private func renderCurrentContent() {
        guard let pkg = currentPackage else { return }
        switch currentMode {
        case .scroll:
            renderScrollContent(pkg: pkg)
        case .paginated:
            let target = ReaderPaging.pagedTarget(
                for: surface.pendingRestore, fallbackIndex: currentSpineIndex, count: pkg.spineURLs.count)
            surface.pendingRestore = nil
            loadSpineItem(index: target.index, restorePosition: target.restore, pkg: pkg)
        }
    }

    private func renderScrollContent(pkg: EPUBPackage) {
        let cosmetics = ReaderCosmeticSettings.current(from: SettingsManager.shared, language: pkg.language)
        lastBuiltCosmetics = cosmetics
        if surface.engineKind == .flowSurface { showLoading(true) }
        surface.attach(
            package: pkg,
            cosmetics: cosmetics,
            options: ChapterTransformOptions.current(from: SettingsManager.shared),
            hideImages: SettingsManager.shared.hideImages
        )
        let index = min(max(activeScrollSpineIndex, 0), max(0, pkg.spineURLs.count - 1))
        do {
            let restore = surface.pendingRestore ?? .start
            surface.pendingRestore = nil
            webLoadStartedAt = CFAbsoluteTimeGetCurrent()
            try surface.loadWindow(around: index, in: pkg, into: webView, restoring: restore)
        } catch {
            showLoading(false)
            showError(error)
        }
    }

    /// Loads a single spine item in paginated mode, with column layout CSS
    /// applied in the HTML. The restore position is applied before first paint
    /// via the client-world pager bootstrap; `PaginationEngine.applyLayout` (from
    /// `webView(_:didFinish:)`) just reads back the result.
    private func loadSpineItem(index: Int, restorePosition: RestorePosition, pkg: EPUBPackage) {
        guard index >= 0 && index < pkg.spineURLs.count else { return }
        // Column CSS is computed from webView.bounds; before the window's first
        // real layout pass that bounds is whatever loadView's fixed placeholder
        // frame was, not the real viewport. Defer until viewDidLayout() has fired
        // at least once with the view attached to a real window.
        guard isLayoutReady, view.window != nil else {
            pendingSpineLoad = (index, restorePosition)
            return
        }
        currentSpineIndex = index
        pendingPaginatedRestorePosition = restorePosition
        updateCurrentChapter(spineIndex: index)
        let cosmetics = ReaderCosmeticSettings.current(from: SettingsManager.shared, language: pkg.language)
        lastBuiltCosmetics = cosmetics
        surface.attach(
            package: pkg,
            cosmetics: cosmetics,
            options: ChapterTransformOptions.current(from: SettingsManager.shared),
            hideImages: SettingsManager.shared.hideImages
        )
        let geometry = hostedPagedGeometry()
        lastHostedPagedGeometry = geometry
        paginationEngine?.invalidate()
        do {
            webLoadStartedAt = CFAbsoluteTimeGetCurrent()
            try surface.loadPaged(
                resource: index, in: pkg, into: webView, geometry: geometry, restore: restorePosition)
        } catch {
            showError(error)
        }
    }

    private func hostedPagedGeometry() -> FlowPagedGeometry {
        ReaderPaging.geometry(
            viewport: webView.bounds.size, cols: SettingsManager.shared.colsPerScreen,
            paddingH: SettingsManager.shared.paddingH, paddingV: SettingsManager.shared.paddingV,
            maxWidth: SettingsManager.shared.maxWidth)
    }

    /// Paged mode: reopen the current chapter at the offset of the first text on the page, so a resize or
    /// a structural setting change keeps the text being read on screen (roadmap M4 decision).
    private func reloadPagedAtCurrentOffset() {
        guard let engine = paginationEngine, engine.isReady, currentPackage != nil else {
            renderCurrentContent()
            return
        }
        engine.currentOffset { [weak self] offset in
            guard let self else { return }
            if let offset {
                self.surface.pendingRestore = .position(
                    FlowPosition(resource: self.currentSpineIndex, offset: offset))
            }
            self.renderCurrentContent()
        }
    }

    private func updateCurrentChapter(spineIndex: Int, fragment: String? = nil) {
        currentChapterTitle = tocModel?.title(forSpineIndex: spineIndex)
        tocModel?.setCurrent(TOCLocation(spineIndex: spineIndex, fragment: fragment))
    }

    private func navigate(to spineIndex: Int, offset: Int = 0, chapterLocalOffset: Bool = false) {
        guard let pkg = currentPackage, !pkg.spineURLs.isEmpty else { return }
        let spineIndex = min(max(0, spineIndex), pkg.spineURLs.count - 1)
        let offset = max(0, offset)
        stopAutoScroll()
        stopSpeech()
        if currentMode == .paginated {
            currentSpineIndex = spineIndex
        } else {
            activeScrollSpineIndex = spineIndex
            currentFlowOffset = offset
        }
        updateCurrentChapter(spineIndex: spineIndex)
        if currentMode == .paginated {
            loadSpineItem(index: spineIndex, restorePosition: offset > 0 ? .characterOffset(offset) : .start, pkg: pkg)
        } else {
            let targetOffset = offset > 0 ? offset : nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = try? await self.surface.navigateTo(resource: spineIndex, offset: targetOffset, in: self.webView)
            }
        }
    }

    // MARK: - Navigation History (Decision R13)

    var canGoBack: Bool { navigationHistory.canGoBack }
    var canGoForward: Bool { navigationHistory.canGoForward }

    func currentNavigationLocation() -> NavigationLocation {
        if currentMode == .paginated {
            let savedOffset = lastKnownPosition?.resource == currentSpineIndex ? (lastKnownPosition?.offset ?? 0) : 0
            return NavigationLocation(resource: currentSpineIndex, offset: savedOffset, column: paginatedCurrentColumn)
        }
        return NavigationLocation(resource: activeScrollSpineIndex, offset: currentFlowOffset)
    }

    func pushCurrentNavigationLocation() {
        guard currentEPUBURL != nil else { return }
        navigationHistory.push(currentNavigationLocation())
    }

    private func navigateToHistoryLocation(_ target: NavigationLocation) {
        if currentMode == .paginated, let col = target.column, target.resource == currentSpineIndex {
            paginationEngine?.scrollToColumn(col)
            return
        }
        navigate(to: target.resource, offset: target.offset, chapterLocalOffset: currentMode == .scroll)
    }

    @objc func goBack(_ sender: Any? = nil) {
        let current = currentNavigationLocation()
        guard let target = navigationHistory.goBack(current: current) else { return }
        navigateToHistoryLocation(target)
    }

    @objc func goForward(_ sender: Any? = nil) {
        let current = currentNavigationLocation()
        guard let target = navigationHistory.goForward(current: current) else { return }
        navigateToHistoryLocation(target)
    }

    private func evaluateInSurfaceWorld(_ script: String, completion: ((Any?, (any Error)?) -> Void)? = nil) {
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
            switch result {
            case .success(let value): completion?(value, nil)
            case .failure(let error): completion?(nil, error)
            }
        }
    }

    /// Where the reader is right now: the offset used when a bookmark is created,
    /// plus the character range currently on screen used to decide whether this
    /// page already has one.
    private struct PageLocation {
        let offset: Int
        let visibleRange: ClosedRange<Int>?
        let snippet: String?

        init(offset: Int, visibleRange: ClosedRange<Int>?, snippet: String? = nil) {
            self.offset = offset
            self.visibleRange = visibleRange
            self.snippet = snippet
        }
    }

    /// Reads the current page location from the web view. The visible range is
    /// what makes "is this page bookmarked" reliable: the offset read at a fixed
    /// screen point rarely equals the offset saved earlier, so equality (or a small
    /// tolerance) cannot recognise a bookmark after navigating back to its page.
    private func readPageLocation(spineIndex: Int, completion: @escaping (PageLocation) -> Void) {
        let isPaged = currentMode == .paginated
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.surface.readPageLocation(resource: spineIndex, isPaged: isPaged, in: self.webView)
            completion(PageLocation(offset: result.offset, visibleRange: result.visibleRange, snippet: result.snippet))
        }
    }

    /// Bookmarks that belong to the page at `location`. Falls back to the old
    /// proximity test only when the visible range could not be measured.
    private func bookmarks(
        in all: [ReadingBookmark], spineIndex: Int, location: PageLocation
    ) -> [ReadingBookmark] {
        all.filter { bookmark in
            guard bookmark.spineIndex == spineIndex else { return false }
            if let range = location.visibleRange { return range.contains(bookmark.characterOffset) }
            return abs(bookmark.characterOffset - location.offset) <= 64
        }
    }

    private var currentBookmarkSpineIndex: Int {
        currentMode == .scroll ? activeScrollSpineIndex : currentSpineIndex
    }

    /// True when the page on screen already carries a bookmark.
    var isCurrentPositionBookmarked: Bool { currentPositionBookmarkID != nil }

    /// Adds a bookmark for the visible page, or removes the one that is already there.
    func toggleBookmarkAtCurrentPosition() {
        // Surfaces without page scripts (e.g. chapter host) cannot read location and would store offset 0.
        guard let url = currentEPUBURL else { return }
        let spineIndex = currentBookmarkSpineIndex
        readPageLocation(spineIndex: spineIndex) { [weak self] location in
            guard let self else { return }
            let onPage = self.bookmarks(
                in: BookmarkManager.shared.bookmarks(for: url), spineIndex: spineIndex, location: location)
            if onPage.isEmpty {
                let ordinal = spineIndex + 1
                let label = self.currentChapterTitle.map { "\($0) · \(ordinal)" } ?? "Bookmark · \(ordinal)"
                let bookmark = BookmarkManager.shared.add(
                    bookURL: url, label: label, spineIndex: spineIndex,
                    characterOffset: location.offset, chapterTitle: self.currentChapterTitle,
                    snippet: location.snippet)
                self.currentPositionBookmarkID = bookmark.id
            } else {
                // Removes every bookmark on this page, including duplicates created
                // before the page-range check existed, so the icon always clears.
                onPage.forEach { BookmarkManager.shared.remove(id: $0.id) }
                self.currentPositionBookmarkID = nil
            }
            self.updateBookmarkButton()
            NSApp.mainMenu?.item(withTitle: "Bookmarks")?.submenu?.update()
        }
    }

    private func refreshBookmarkButton() {
        guard let url = currentEPUBURL else {
            currentPositionBookmarkID = nil
            updateBookmarkButton()
            return
        }
        bookmarkRefreshGeneration += 1
        let generation = bookmarkRefreshGeneration
        let spineIndex = currentBookmarkSpineIndex
        readPageLocation(spineIndex: spineIndex) { [weak self] location in
            guard let self, self.bookmarkRefreshGeneration == generation else { return }
            self.currentPositionBookmarkID =
                self.bookmarks(
                    in: BookmarkManager.shared.bookmarks(for: url), spineIndex: spineIndex, location: location
                ).first?.id
            self.updateBookmarkButton()
        }
    }

    private func updateBookmarkButton() {
        let isBookmarked = currentPositionBookmarkID != nil
        let title = isBookmarked ? "Remove Bookmark" : "Add Bookmark"
        bookmarkButton?.image = NSImage(
            systemSymbolName: isBookmarked ? "bookmark.fill" : "bookmark",
            accessibilityDescription: title
        )
        // Foreground tint in both states so bookmark.fill renders crisp white in dark mode and black in light mode.
        bookmarkButton?.contentTintColor = .labelColor
        bookmarkButton?.toolTip = title
        bookmarkButton?.setAccessibilityLabel(title)
    }

    func navigate(to bookmark: ReadingBookmark) {
        pushCurrentNavigationLocation()
        navigate(to: bookmark.spineIndex, offset: bookmark.characterOffset, chapterLocalOffset: currentMode == .scroll)
    }

    func canPerformStartReading() -> Bool {
        guard let pkg = currentPackage else { return false }
        let parser = TOCParser()
        guard let node = parser.startReadingNode(in: pkg, toc: tocEntries), let index = node.spineIndex else { return false }
        let currentIdx = currentMode == .scroll ? activeScrollSpineIndex : currentSpineIndex
        if currentIdx != index { return true }
        if let fragment = node.url.fragment, !fragment.isEmpty { return true }
        // If already at index and at start
        let offset = currentMode == .scroll ? currentFlowOffset : paginatedCurrentColumn
        return offset > 0
    }

    func startReading() {
        guard let pkg = currentPackage else { return }
        let parser = TOCParser()
        if let node = parser.startReadingNode(in: pkg, toc: tocEntries), let index = node.spineIndex {
            pushCurrentNavigationLocation()
            let fragment = node.url.fragment ?? URLComponents(url: node.url, resolvingAgainstBaseURL: false)?.fragment
            if let fragment, !fragment.isEmpty {
                pendingFragment = fragment
                if currentMode == .scroll {
                    stopAutoScroll()
                    stopSpeech()
                    activeScrollSpineIndex = index
                    updateCurrentChapter(spineIndex: index, fragment: fragment)
                    pendingFragment = nil
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        _ = try? await self.surface.scrollToFragment(resource: index, fragment: fragment, in: self.webView)
                    }
                } else {
                    navigate(to: index)
                }
            } else {
                navigate(to: index)
            }
        }
    }

    func goToBeginning() {
        pushCurrentNavigationLocation()
        navigate(to: 0)
    }

    func goToEnd() {
        guard let pkg = currentPackage, !pkg.spineURLs.isEmpty else { return }
        pushCurrentNavigationLocation()
        let lastIndex = pkg.spineURLs.count - 1
        if currentMode == .paginated {
            loadSpineItem(index: lastIndex, restorePosition: .end, pkg: pkg)
        } else {
            stopAutoScroll()
            stopSpeech()
            activeScrollSpineIndex = lastIndex
            updateCurrentChapter(spineIndex: lastIndex)
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = try? await self.surface.scrollToChapterEnd(resource: lastIndex, in: self.webView)
            }
        }
    }

    func navigateChapter(forward: Bool) {
        guard let pkg = currentPackage else { return }
        let index = currentMode == .scroll ? activeScrollSpineIndex : currentSpineIndex
        let next = index + (forward ? 1 : -1)
        guard pkg.spineURLs.indices.contains(next) else { return }
        navigate(to: next)
    }

    func goToChapterBeginning() {
        stopAutoScroll()
        let index = currentMode == .scroll ? activeScrollSpineIndex : currentSpineIndex
        if currentMode == .paginated, let pkg = currentPackage {
            loadSpineItem(index: index, restorePosition: .start, pkg: pkg)
        } else {
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = try? await self.surface.navigateTo(resource: index, offset: nil, in: self.webView)
            }
        }
    }

    func goToChapterEnd() {
        stopAutoScroll()
        let index = currentMode == .scroll ? activeScrollSpineIndex : currentSpineIndex
        if currentMode == .paginated, let pkg = currentPackage {
            loadSpineItem(index: index, restorePosition: .end, pkg: pkg)
        } else {
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = try? await self.surface.scrollToChapterEnd(resource: index, in: self.webView)
            }
        }
    }

    func setAutoScrollSpeed(_ speed: Double) {
        SettingsManager.shared.autoScrollSpeed = speed
        if isAutoScrolling { startAutoScroll() }
    }

    func startAutoScroll() {
        guard currentMode == .scroll else { return }
        isAutoScrolling = true
        let speed = autoScrollSpeed
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.surface.startAutoScroll(speed: speed, in: self.webView)
        }
    }

    func stopAutoScroll() {
        isAutoScrolling = false
        isAdjustingAutoScrollSpeed = false
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.surface.stopAutoScroll(in: self.webView)
        }
    }

    func speak(mode: String = "auto", point: NSPoint? = nil) {
        guard currentPackage != nil else { return }
        let index = currentMode == .scroll ? activeScrollSpineIndex : currentSpineIndex
        let handleStart: (String?) -> Void = { [weak self] jsonString in
            guard let self, let jsonString,
                  let data = jsonString.data(using: .utf8),
                  let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let res = dict["resource"] as? Int,
                  let offset = dict["offset"] as? Int,
                  let pkg = self.currentPackage else { return }

            let sourceStr = dict["source"] as? String ?? "start"
            let source = SpeechStartSource(rawValue: sourceStr) ?? .start

            self.speechLoadGeneration += 1
            let generation = self.speechLoadGeneration
            let options = ChapterTransformOptions.current(from: SettingsManager.shared)
            if let cachedMap = self.prefetchedSpeechMaps[res] {
                self.startSpeechPlayback(map: cachedMap, chapterIndex: res, offset: offset, source: source)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let map = EPUBParser().speechMap(in: pkg, at: res, options: options)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.speechLoadGeneration == generation, let map else { return }
                    self.prefetchedSpeechMaps[res] = map
                    self.startSpeechPlayback(map: map, chapterIndex: res, offset: offset, source: source)
                }
            }
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let json = await self.surface.speechStartOffset(resource: index, mode: mode, point: point, in: self.webView)
            handleStart(json)
        }
    }

    func speakCurrentLocation() {
        speak(mode: "auto")
    }

    @objc func speakFromContextMenu(_ sender: NSMenuItem) {
        if let val = sender.representedObject as? NSValue {
            speak(mode: "point", point: val.pointValue)
        } else {
            speak(mode: "auto")
        }
    }

    func toggleSpeechPause() {
        speechCoordinator.togglePlayPause { [weak self] in
            self?.speak(mode: "auto")
        }
    }

    @objc func speechToolbarAction(_ sender: Any?) {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            toggleSpeechPause()
        } else if speechCoordinator.playbackState.isPlaying {
            stopSpeech()
        } else {
            speak(mode: "auto")
        }
    }

    private func updateSpeechButton() {
        guard let btn = speechButton else { return }
        let state = SpeechToolbarState(playback: speechCoordinator.playbackState, hasBook: currentPackage != nil)
        btn.image = NSImage(systemSymbolName: state.symbolName, accessibilityDescription: state.tooltip)
        btn.toolTip = state.tooltip
        btn.setAccessibilityLabel(state.tooltip)
        btn.isEnabled = state.isEnabled
    }

    private func pushSpeechHighlight() {
        guard SettingsManager.shared.speechHighlight, let progress = lastSpeechProgress else { return }
        if speechHighlightInFlight {
            pendingSpeechProgress = progress
            return
        }
        speechHighlightInFlight = true
        let includeWord = SettingsManager.shared.speechHighlightWord
        let follow = SettingsManager.shared.speechFollow
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.surface.speechHighlight(
                progress: progress, includeWord: includeWord, follow: follow, in: self.webView)
            self.speechHighlightInFlight = false
            if self.pendingSpeechProgress != nil {
                self.pendingSpeechProgress = nil
                self.pushSpeechHighlight()
            }
        }
    }

    func adjustSpeechRate(by delta: Float) {
        speechCoordinator.adjustRate(by: delta)
        SettingsManager.shared.speechRate = speechCoordinator.rate
    }

    func setSpeechRate(_ rate: Float) {
        speechCoordinator.rate = rate
        SettingsManager.shared.speechRate = rate
    }

    private func startSpeechPlayback(map: SpeechTextMap, chapterIndex: Int, offset: Int, source: SpeechStartSource) {
        let sentences = map.sentences()
        guard !sentences.isEmpty else { return }
        let targetIdx = SpeechStartResolver.sentenceIndex(
            in: sentences,
            caretOffset: offset,
            source: source,
            nextStartIsOnScreen: true
        ) ?? 0
        let startOffset = sentences[targetIdx].chapterStart
        speechCoordinator.start(chapterIndex: chapterIndex, map: map, fromChapterOffset: startOffset)
    }

    private func prefetchAdjacentSpeechMaps(around chapterIndex: Int) {
        guard let pkg = currentPackage else { return }
        let options = ChapterTransformOptions.current(from: SettingsManager.shared)
        let generation = speechLoadGeneration
        let candidates = [chapterIndex + 1, chapterIndex - 1].filter {
            pkg.spineURLs.indices.contains($0) && prefetchedSpeechMaps[$0] == nil
        }
        guard !candidates.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let parser = EPUBParser()
            var loaded: [Int: SpeechTextMap] = [:]
            for idx in candidates {
                if let map = parser.speechMap(in: pkg, at: idx, options: options) {
                    loaded[idx] = map
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.speechLoadGeneration == generation else { return }
                for (idx, map) in loaded {
                    self.prefetchedSpeechMaps[idx] = map
                }
            }
        }
    }

    func stopSpeech() {
        speechLoadGeneration += 1
        speechCoordinator.stop()
    }

    private func clearSpeechHighlight() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.surface.speechClear(in: self.webView)
        }
    }

    func setSpeechVoice(identifier: String?) {
        SettingsManager.shared.speechVoiceIdentifier = identifier
        speechCoordinator.setVoice(identifier: identifier)
    }

    func currentBookURL() -> URL? { currentEPUBURL }

    func currentChapterBookmarkLabel() -> String? { currentChapterTitle }

    /// Called from PaginationEngine.spineNavigationHandler when a page turn runs
    /// past the current spine item's last/first column.
    private func navigateSpine(forward: Bool) {
        guard let pkg = currentPackage else { return }
        if currentMode == .scroll, surface.supportsOverscrollChapterHandoff {
            guard let target = ReaderPaging.handoff(
                from: activeScrollSpineIndex, forward: forward, count: pkg.spineURLs.count)
            else { return }
            activeScrollSpineIndex = target.index
            currentSpineIndex = target.index
            overscrollDetector.reset()
            let restore: FlowRestore = forward
                ? .start : .fraction(resource: target.index, fraction: 1.0)
            try? surface.loadWindow(around: target.index, in: pkg, into: webView, restoring: restore)
            return
        }
        guard let target = ReaderPaging.handoff(
            from: currentSpineIndex, forward: forward, count: pkg.spineURLs.count)
        else { return }
        if paginationEngine?.isReady != true { return }
        loadSpineItem(index: target.index, restorePosition: target.restore, pkg: pkg)
    }

    // Paginated-mode position saves are unified with scroll mode's — see
    // flushPositionSave and didReceivePositionUpdate, called after every column
    // navigation, rather than a separate paginated-only scheme.

    private func applyScrollbarVisibility() {
        let scrollView = webView.enclosingScrollView
        switch currentMode {
        case .scroll:
            scrollView?.hasVerticalScroller = true
            scrollView?.hasHorizontalScroller = false
            scrollView?.verticalScrollElasticity = .automatic
            scrollView?.horizontalScrollElasticity = .none
        case .paginated:
            scrollView?.hasVerticalScroller = false
            scrollView?.hasHorizontalScroller = false
            scrollView?.verticalScrollElasticity = .none
            scrollView?.horizontalScrollElasticity = .none
        }
    }

    /// Wired to the View-menu "Paginated Mode" item (⇧⌘P) and the "Paginated Mode"
    /// checkbox in Settings' General tab. Reloads the current content in the new mode at the
    /// equivalent fraction-based position. Mode isn't persisted per-file — nothing
    /// is written back to HistoryEntry here — but it IS written back to
    /// SettingsManager.defaultReadingMode, the global default, so the next book
    /// (and the next window) opens in whatever mode the user last chose. Written
    /// immediately, at the moment the toggle fires, rather than waiting for the
    /// async mode-switch below to complete: the user's intent is decided the
    /// moment they click, and this keeps the new global default consistent with
    /// currentMode even if the window is closed mid-transition.
    @objc func toggleReadingMode(_ sender: Any?) {
        guard let pkg = currentPackage else { return }
        structuralSettingsDebounceTimer?.invalidate()
        structuralSettingsDebounceTimer = nil
        stopAutoScroll()
        let goingTo: ReadingMode = currentMode == .scroll ? .paginated : .scroll
        SettingsManager.shared.defaultReadingMode = goingTo

        let count = pkg.spineURLs.count
        if goingTo == .paginated {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let position = try? await self.surface.firstVisiblePosition(in: self.webView)
                guard self.currentMode == .scroll else { return }
                let target = ReaderPaging.toPaged(from: position, activeIndex: self.activeScrollSpineIndex, count: count)
                self.currentSpineIndex = target.index
                self.surface.pendingRestore = target.restore
                self.currentMode = .paginated
                self.applyScrollbarVisibility()
                self.installScrollWheelMonitorIfNeeded()
                self.installKeyDownMonitor()
                self.renderCurrentContent()
            }
            return
        }
        let finish: (Int?) -> Void = { [weak self] offset in
            guard let self, self.currentMode == .paginated else { return }
            let target = ReaderPaging.toScroll(index: self.currentSpineIndex, offset: offset, count: count)
            self.activeScrollSpineIndex = target.index
            self.surface.pendingRestore = target.restore
            self.currentMode = .scroll
            self.applyScrollbarVisibility()
            self.updateScrollWheelMonitor()
            self.removeKeyDownMonitor()
            self.renderCurrentContent()
        }
        if let engine = paginationEngine { engine.currentOffset(completion: finish) } else { finish(nil) }
    }

    // MARK: - Toolbar Title

    /// Sets the centered title label in the toolbar (truncated to a reasonable length)
    /// and the window's real title. The titlebar itself still doesn't show text --
    /// ReaderWindowController.setupWindow sets titleVisibility = .hidden -- but
    /// NSWindow.title as a model value is read independently of that by the Window
    /// menu, Mission Control, and VoiceOver, so it needs to be the real title, not
    /// permanently blank.
    private func setToolbarTitle(_ title: String, author: String = "") {
        let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        view.window?.title = cleanAuthor.isEmpty ? title : "\(title) — \(cleanAuthor)"
        toolbarTitleText = title
        toolbarTitleTooltip = cleanAuthor.isEmpty ? title : "\(title) by \(cleanAuthor)"
        toolbarAuthorText = cleanAuthor
        titleLabel?.stringValue = toolbarTitleText
        titleLabel?.toolTip = toolbarTitleTooltip
        authorLabel?.stringValue = toolbarAuthorText
        authorLabel?.toolTip = cleanAuthor.isEmpty ? nil : "By \(cleanAuthor)"
    }

    // MARK: - Table of Contents

    /// Called from AppDelegate menu action and keyboard shortcut (⌘T).
    @objc func toggleTOC(_ sender: Any?) {
        if tocPopup != nil {
            closeTOCPopup()
            return
        }
        if sender as? NSButton === tocButton,
           let closedAt = tocPopupClosedAt,
           Date().timeIntervalSince(closedAt) < 0.25 {
            tocButton?.state = .off
            tocPopupClosedAt = nil
            return
        }
        guard currentPackage != nil, let model = tocModel else { return }
        guard let window = view.window else { return }

        let popupVC = TOCPopupViewController(model: model)
        let popupHeight = min(520, max(300, window.frame.height - 140))
        popupVC.view.setFrameSize(NSSize(width: 440, height: popupHeight))

        let panel = TOCPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: popupHeight),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // No system shadow: it is rectangular, and the search overlay (same rounded blur view) has none.
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.contentViewController = popupVC
        panel.delegate = self

        let windowFrame = window.frame
        let panelOrigin = NSPoint(
            x: windowFrame.midX - 220,
            y: windowFrame.midY - popupHeight / 2
        )
        panel.setFrameOrigin(panelOrigin)

        popupVC.onSelect = { [weak self] entry in
            self?.closeTOCPopup()
            self?.goToTOCEntry(entry)
        }
        popupVC.onDismiss = { [weak self] in
            self?.closeTOCPopup()
        }

        tocPopup = panel
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        popupVC.prepareForDisplay()
        tocButton?.state = .on
    }

    func closeTOCPopup(restoreFocus: Bool = true) {
        guard let panel = tocPopup else { return }
        tocPopup = nil
        tocPopupClosedAt = Date()
        tocButton?.state = .off
        if let parent = panel.parent {
            parent.removeChildWindow(panel)
        }
        panel.close()
        if restoreFocus {
            view.window?.makeKey()
            view.window?.makeFirstResponder(webView)
        }
    }

    // MARK: - Search

    /// Called from AppDelegate menu action and keyboard shortcut (⌘F).
    @objc func toggleSearch(_ sender: Any?) {
        toggleSearch(with: nil)
    }

    func toggleSearch(with initialText: String?) {
        if !searchBarVisible {
            searchBarVisible = true
            searchOverlay.isHidden = false
            searchButton?.state = .on
            searchBarVC.beginSearch(with: initialText)
        } else {
            searchBarVisible = false
            searchOverlay.isHidden = true
            searchButton?.state = .off
            searchDebounceTimer?.invalidate()
            evaluateInSurfaceWorld("window.searchText('')")
            searchBarVC.clear()
            view.window?.makeFirstResponder(webView)
        }
    }

    // MARK: - Context menu

    /// Wired to the "Search in Browser" context-menu item added by
    /// `ReaderWebView.willOpenMenu`. `NSWorkspace.shared.open(url)` resolves through
    /// default-app resolution — i.e. whatever the user has set as their default
    /// browser, not Safari specifically (which is what WKWebView's own built-in
    /// web-search menu action does internally).
    @objc func searchSelectionInBrowser() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let text = await self.surface.selectedText(in: self.webView)
            guard !text.isEmpty else { return }
            var comps = URLComponents(string: "https://www.google.com/search")!
            comps.queryItems = [URLQueryItem(name: "q", value: text)]
            if let url = comps.url { NSWorkspace.shared.open(url) }
        }
    }

    @objc func searchSelectionInBook() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let text = await self.surface.selectedText(in: self.webView)
            self.toggleSearch(with: text.isEmpty ? nil : text)
        }
    }

    // MARK: - Book Info Sheet (Milestone M9)

    @objc func showBookInfo(_ sender: Any?) {
        guard let pkg = currentPackage else { return }
        let infoVC = BookInfoViewController(package: pkg, sourceURL: currentEPUBURL, ao3: currentAO3Metadata)
        presentAsSheet(infoVC)
    }

    // MARK: - Display Settings

    /// Full initial apply on load: sets every CSS var. Window appearance is owned by
    /// `SettingsManager.appearanceMode` (applied at launch and on change), not here.
    /// Subsequent changes go through `applyCosmeticCSSUpdate` or
    /// `scheduleStructuralReload` instead, not this.
    @objc func applyDynamicSettings() {
        applyCosmeticCSSUpdate()
    }

    @objc private func handleSettingsChanged() {
        if !SettingsManager.shared.speechHighlight {
            clearSpeechHighlight()
        } else if speechCoordinator.playbackState.isPlaying {
            pushSpeechHighlight()
        }
        updateSpeechButton()
    }

    /// JS-only live patch of the `#honeycrisp-vars` `<style>` element's textContent —
    /// no reload, so scroll position and any other DOM state survive a font/theme/
    /// line-height tweak. Builds the replacement CSS with the exact same
    /// `EPUBParser.readerVarsCSS` function used for the
    /// initial paint, so this can't drift from what a fresh load would produce.
    @objc private func applyCosmeticCSSUpdate() {
        let cosmetics = ReaderCosmeticSettings.current(from: SettingsManager.shared, language: currentPackage?.language)
        lastBuiltCosmetics = cosmetics
        updateWindowChromeForTheme()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.surface.applyCosmetics(cosmetics, to: self.webView, mode: self.currentMode)
            } catch {
                self.showError(error)
            }
        }
    }

    /// Applies the active theme's custom toolbar/UI color (when configured) so
    /// any theme can style its window chrome or blend seamlessly with page background.
    func updateWindowChromeForTheme() {
        guard let window = view.window else { return }
        let isBookOpen = (currentPackage != nil)
        if isBookOpen, let toolbarHex = SettingsManager.shared.effectiveToolbarCSS {
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = SettingsManager.color(fromCSS: toolbarHex)
        } else {
            window.titlebarAppearsTransparent = false
            window.titlebarSeparatorStyle = .automatic
            window.backgroundColor = NSColor.windowBackgroundColor
        }
    }

    /// Debounced (~0.15s) full reload for structural settings changes (formatting
    /// flags, pagination layout). A plain Timer, matching the rest of the codebase's
    /// style rather than introducing a dedicated debounce utility for one call site.
    @objc private func scheduleStructuralReload() {
        prefetchedSpeechMaps.removeAll()
        structuralSettingsDebounceTimer?.invalidate()
        structuralSettingsDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if case .paged = self.surface.presentation {
                    self.reloadPagedAtCurrentOffset()
                    return
                }
                if let position = try? await self.surface.firstVisiblePosition(in: self.webView) {
                    self.surface.pendingRestore = .position(position)
                }
                self.renderCurrentContent()
            }
        }
    }

    @objc private func adjustFontSize(_ sender: NSSegmentedControl) {
        let segment = sender.selectedSegment
        if segment == 0 {
            fontSizePercent = max(50, fontSizePercent - 10)
        } else if segment == 1 {
            fontSizePercent = min(300, fontSizePercent + 10)
        }
        DispatchQueue.main.async {
            if segment != -1 { sender.setSelected(false, forSegment: segment) }
        }
        // fontSizePercent's setter already posts .readerCosmeticSettingsChanged,
        // which drives applyCosmeticCSSUpdate — no separate call needed here.
    }

    // MARK: - Progress reporting

    func didReceiveProgress(_ percent: Int) {
        guard let url = currentEPUBURL else { return }
        HistoryManager.shared.updateProgress(url: url, percent: percent)
    }

    // MARK: - Position save/restore

    private func startPositionSaveTimer() {
        positionSaveTimer?.invalidate()
        positionSaveTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.flushPositionSave()
        }
    }

    /// Best-effort synchronous-as-possible flush: queries the current offset via JS
    /// and saves it immediately, rather than waiting for the next debounced-scroll or
    /// periodic tick. Called when a reader closes the window or navigates away -
    /// without this, quitting mid-page loses however much time elapsed since the
    /// last periodic tick. Also called after every paginated column navigation
    /// (via didReceivePositionUpdate), since PaginationJS's own scroll events don't
    /// drive readerJS's debounced-scroll save path the way scroll mode's do.
    func flushPositionSave() {
        guard let url = currentEPUBURL else { return }
        if currentMode == .scroll {
            flushPositionSaveSync()
            return
        }
        flushPaginatedPositionSave(url: url)
    }

    private func flushPaginatedPositionSave(url: URL) {
        let spineIndex = currentSpineIndex
        let js = """
            (function() {
              var o = window.qlOffsetAtCurrentColumn ? window.qlOffsetAtCurrentColumn() : 0;
              var f = window.qlProgressFraction ? window.qlProgressFraction() : 0;
              return { resource: \(spineIndex), offset: o, fraction: f };
            })()
            """
        webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, case let .success(val) = result,
                let pos = val as? [String: Any],
                let offset = (pos["offset"] as? NSNumber)?.intValue,
                let fraction = (pos["fraction"] as? NSNumber)?.doubleValue
            else { return }
            self.lastKnownPosition = (spineIndex, offset, fraction)
            HistoryManager.shared.updatePosition(
                url: url, spineIndex: spineIndex, characterOffset: offset, fraction: fraction)
            if let pkg = self.currentPackage {
                self.didReceiveProgress(pkg.progressPercent(resource: spineIndex, chapterFraction: fraction))
            }
        }
    }

    /// Synchronously persists the last known reading position without waiting on async WebKit JS evaluation.
    /// Call before `teardownWebView()` during window close so closing a window never races position persistence.
    func flushPositionSaveSync() {
        guard let url = currentEPUBURL, let pos = lastKnownPosition else { return }
        HistoryManager.shared.updatePosition(
            url: url,
            spineIndex: pos.resource,
            characterOffset: pos.offset,
            fraction: pos.fraction
        )
    }

    /// Explicitly tears down the WKWebView and timers on window close (adapted from Ambrosia's `teardownWebView`).
    func teardownWebView() {
        searchDebounceTimer?.invalidate()
        searchDebounceTimer = nil
        structuralSettingsDebounceTimer?.invalidate()
        structuralSettingsDebounceTimer = nil
        positionSaveTimer?.invalidate()
        positionSaveTimer = nil
        resizeDebounceTimer?.invalidate()
        resizeDebounceTimer = nil
        paginationEngine?.invalidate()
        guard isViewLoaded else { return }
        webView.stopLoading()
        webView.navigationDelegate = nil
        let controller = webView.configuration.userContentController
        controller.removeAllScriptMessageHandlers(from: .defaultClient)
        controller.removeAllScriptMessageHandlers(from: .page)
        controller.removeAllUserScripts()
        webView.load(URLRequest(url: URL(string: "about:blank")!))
    }

    /// PaginationJS's qlNextPage/qlPrevPage post this when a page turn runs past
    /// the current spine item's last/first column.
    func didReceivePageAction(forward: Bool) {
        navigateSpine(forward: forward)
    }

    /// PaginationJS posts this after every column navigation (page turn or
    /// restore). Reuses the same flushPositionSave path scroll mode's debounced
    /// scroll listener drives, rather than a separate paginated-only scheme.
    /// `column`/`totalColumns` (0-based column, total columns in the current
    /// spine item) update the page-count display; nil if the JS payload
    /// couldn't be parsed, in which case the label is simply left as-is.
    func didReceivePositionUpdate(column: Int?, totalColumns: Int?) {
        if let column { paginatedCurrentColumn = column }
        if let totalColumns { paginatedTotalColumns = totalColumns }
        updatePageCountLabel()
        refreshBookmarkButton()
        flushPositionSave()
        reportPaginatedProgress(column: column, totalColumns: totalColumns)
    }

    /// Paginated-mode counterpart to scroll mode's reportProgress() JS. Scroll
    /// mode reports whole-document percent directly from the DOM; paginated
    /// mode only ever sees one spine item at a time, so whole-book percent is
    /// assembled from currentSpineIndex/spineCount (spine/totalspine) and this
    /// item's own column/totalColumns (page/totalpage).
    ///
    /// Deliberately NOT using PaginationJS's qlProgressFraction()/`fraction`
    /// field here: that value is viewport-relative, meant for page-turning
    /// ("is there another screen to page to"), and short-circuits to a flat
    /// 1.0 whenever a whole spine item fits on one screen -- which is most
    /// short chapters. Combined with currentSpineIndex, that pinned percent to
    /// 100% as soon as the last such spine item loaded, independent of actual
    /// read position. column/totalColumns is the raw, un-adjusted page count
    /// within the spine item and doesn't have that failure mode.
    ///
    /// Approximate by design -- spine items aren't equal length, so this
    /// treats each spine item as an equal-sized slice of the book -- matching
    /// the existing tolerance for imprecision when switching reading modes.
    ///
    /// Gated on "Format for AO3" (SettingsManager.formatFirstChapter): AO3's
    /// EPUB export brackets the actual story with a short title-page spine
    /// item and a short end-notes/afterword spine item. Weighing those as
    /// full "1 of N" slices like any real chapter skews percent noticeably on
    /// short works -- leaving the title page for the first real chapter
    /// already counts as finishing a whole spine-slice, and progress is
    /// pinned to 100% for however long the reader is on the end-notes page.
    /// With that setting on, the first and last spine items are excluded
    /// from the slice count entirely: the title page reads as 0% and the
    /// end-notes page reads as 100%, and every real chapter in between is
    /// weighed against the remaining spineCount - 2 items instead of the
    /// full spineCount. Not applied when there are 2 or fewer spine items
    /// (nothing would be left to weigh), and not applied at all with the
    /// setting off, since this bracketing convention is specific to AO3-style
    /// exports and would misread an ordinary EPUB's real first/last chapters.
    private func reportPaginatedProgress(column: Int?, totalColumns: Int?) {
        guard let column, let totalColumns, totalColumns > 0, let pkg = currentPackage else { return }
        let spineCount = max(1, pkg.spineURLs.count)
        let withinSpineFraction = min(1.0, Double(column + 1) / Double(totalColumns))
        let excludeBookends = SettingsManager.shared.formatFirstChapter && spineCount > 2

        let percent: Int
        if excludeBookends && currentSpineIndex == 0 {
            percent = 0
        } else if excludeBookends && currentSpineIndex == spineCount - 1 {
            percent = 100
        } else {
            let effectiveSpineCount = excludeBookends ? spineCount - 2 : spineCount
            let effectiveSpineIndex = excludeBookends ? currentSpineIndex - 1 : currentSpineIndex
            percent = Int(((Double(effectiveSpineIndex) + withinSpineFraction) / Double(effectiveSpineCount)) * 100)
        }
        didReceiveProgress(percent)
    }

    /// Scroll mode's counterpart to the paginated column-based page count —
    /// see EPUBParser.honeycrispPageInfo for how these values are derived.
    /// page/totalPages are whole-book (one "page" = one window-height of
    /// scroll across the merged document); spineIndex/spineCount are
    /// available but not shown here, matching paginated mode's leading
    /// fraction being column-within-chapter rather than book-wide.
    func didReceiveScrollPageInfo(page: Int, totalPages: Int, spineIndex: Int, spineCount: Int) {
        guard currentMode == .scroll else { return }
        activeScrollSpineIndex = min(max(0, spineIndex), max(0, spineCount - 1))
        if let pkg = currentPackage, pkg.spineURLs.indices.contains(activeScrollSpineIndex) {
            updateCurrentChapter(spineIndex: activeScrollSpineIndex)
        }
        setPageCountText("\(page)/\(totalPages)")
        refreshBookmarkButton()
    }

    /// Scroll position report from `FlowSurfaceController`: updates chapter label, persists position and progress.
    func didReceiveHostPosition(_ position: FlowPosition, chapterPage: Int, chapterPages: Int) {
        guard currentMode == .scroll, let pkg = currentPackage, !pkg.spineURLs.isEmpty else { return }
        let resource = min(max(0, position.resource), pkg.spineURLs.count - 1)
        activeScrollSpineIndex = resource
        currentFlowOffset = position.offset
        let fraction = surface.lastReportedFraction
        lastKnownPosition = (resource, position.offset, fraction)
        updateCurrentChapter(spineIndex: resource)
        setPageCountText("\(chapterPage)/\(chapterPages) \(resource + 1)/\(pkg.spineURLs.count)")
        if let url = currentEPUBURL {
            HistoryManager.shared.updatePosition(
                url: url, spineIndex: resource, characterOffset: position.offset, fraction: fraction)
        }
        didReceiveProgress(pkg.progressPercent(resource: resource, chapterFraction: fraction))
        refreshBookmarkButton()
    }

    /// Paginated-mode counterpart, driven by spineDidLoad/positionUpdate.
    /// Spine index/count come from the currently loaded book's spine, same
    /// values loadSpineItem/navigateSpine already track.
    private func updatePageCountLabel() {
        guard currentMode == .paginated else { return }
        let spineCount = currentPackage?.spineURLs.count ?? 1
        let page = paginatedCurrentColumn + 1
        setPageCountText("\(page)/\(paginatedTotalColumns) \(currentSpineIndex + 1)/\(spineCount)")
    }

    private func setPageCountText(_ text: String) {
        pageCountText = text
        pageCountLabel?.stringValue = text
    }

    // MARK: - Navigation

    /// Scroll-mode-only now: paginated-mode arrow/PageUp/PageDown handling moved
    /// to `installKeyDownMonitor`, which intercepts those keys before WebKit's
    /// own default keyboard-scroll action ever sees them (see that method's doc
    /// comment). This is only still reachable in scroll mode, where there's no
    /// competing native horizontal-scroll handler to race.
    ///
    /// Returns whether the event was actually handled, so callers (ReaderWindow.
    /// keyDown, ReaderWebView.keyDown) can fall back to `super.keyDown(with:)`
    /// for anything not in the switch below, instead of silently swallowing
    /// every other keystroke -- e.g. Tab, Space, or any future system key
    /// AppKit would otherwise handle (including the default "no responder
    /// handled this" beep).
    @discardableResult
    func handleKeyDown(_ event: NSEvent) -> Bool {
        if SettingsManager.shared.adjustScrollSpeedWhilePaging,
            isAutoScrolling,
            event.keyCode == 126 || event.keyCode == 125
        {
            isAdjustingAutoScrollSpeed = true
            let adjustment = event.keyCode == 126 ? 25.0 : -25.0
            setAutoScrollSpeed(autoScrollSpeed + adjustment)
            return true
        }
        stopAutoScroll()
        switch event.keyCode {
        case 123, 126, 116: scrollByPages(-1)
        case 124, 125, 121: scrollByPages(1)
        case 49:
            guard SettingsManager.shared.spacebarAdvancesPage else { return false }
            let direction = event.modifierFlags.contains(.shift) ? -1 : 1
            scrollByPages(direction)
        case 3 where event.modifierFlags.contains(.command):  // ⌘F
            toggleSearch(nil)
        default: return false
        }
        return true
    }

    func handleKeyUp(_ event: NSEvent) -> Bool {
        guard isAdjustingAutoScrollSpeed, event.keyCode == 126 || event.keyCode == 125 else { return false }
        isAdjustingAutoScrollSpeed = false
        return true
    }

    private func scrollByPages(_ pages: Int) {
        stopAutoScroll()
        if currentMode == .scroll, surface.supportsOverscrollChapterHandoff {
            let edges = surface.scrollEdgeState
            if pages > 0 && edges.atBottom {
                navigateSpine(forward: true)
                return
            }
            if pages < 0 && edges.atTop {
                navigateSpine(forward: false)
                return
            }
        }
        let js = "window.scrollBy({ top: \(pages) * window.innerHeight, behavior: 'smooth' });"
        evaluateInSurfaceWorld(js)
    }

    // MARK: - Trackpad/scroll-wheel (paginated mode only)
    //
    // WKWebView's internal scroll machinery bypasses a plain scrollWheel(with:)
    // override the same way it bypasses keyDown (see installKeyDownMonitor below)
    // — a local NSEvent monitor is the only reliable interception point.
    //
    // Trackpad input arrives as a stream of `.began`/`.changed`/`.ended` phase
    // events for one physical two-finger swipe, followed by a separate stream of
    // momentum-phase events once the user's fingers lift. The previous
    // implementation fired a page turn on every individual event whose delta
    // exceeded a small deadzone — which fires many times per swipe (once per
    // `.changed` sample) and keeps firing during momentum decay after the
    // fingers are already off the trackpad. This accumulates the swipe distance
    // instead and fires exactly one page turn on `.ended`, and swallows momentum
    // events outright rather than acting on them.
    //
    // Legacy scroll wheels (mice without inertial scrolling) report phase/
    // momentumPhase of `[]` on every event — never `.began`/`.changed`/`.ended` —
    // so they fall through to the `default` case below and keep the previous
    // per-event deadzone behavior, since there's no discrete gesture to
    // accumulate for that input type.

    private func updateScrollWheelMonitor() {
        if currentMode == .paginated || surface.supportsOverscrollChapterHandoff {
            installScrollWheelMonitorIfNeeded()
        } else {
            removeScrollWheelMonitor()
        }
    }

    private func handleScrollModeOverscroll(_ event: NSEvent) {
        guard surface.supportsOverscrollChapterHandoff else { return }
        let phase: FlowOverscrollDetector.GesturePhase
        switch event.phase {
        case .began: phase = .began
        case .changed: phase = .changed
        case .ended: phase = .ended
        case .cancelled: phase = .cancelled
        default: phase = .none
        }
        let edges = surface.scrollEdgeState
        if let direction = overscrollDetector.process(
            deltaY: event.scrollingDeltaY,
            phase: phase,
            isMomentum: !event.momentumPhase.isEmpty,
            edges: FlowOverscrollDetector.ScrollEdgeState(atTop: edges.atTop, atBottom: edges.atBottom),
            now: event.timestamp
        ) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
            navigateSpine(forward: direction == .nextChapter)
        }
    }

    private func handlePaginatedScrollWheel(_ event: NSEvent) -> NSEvent? {
        switch event.phase {
        case .began:
            swipeAccumulatedDeltaX = 0
            return nil
        case .changed:
            swipeAccumulatedDeltaX += event.scrollingDeltaX
            return nil
        case .ended:
            let dx = swipeAccumulatedDeltaX
            swipeAccumulatedDeltaX = 0
            if abs(dx) > 30 {
                paginationEngine?.handleKeyDown(dx > 0 ? .backward : .forward)
            }
            return nil
        default:
            guard event.momentumPhase.isEmpty else { return nil }
            let delta =
                abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                ? event.scrollingDeltaX : event.scrollingDeltaY
            guard abs(delta) > 2 else { return nil }
            paginationEngine?.handleKeyDown(delta > 0 ? .backward : .forward)
            return nil
        }
    }

    private func installScrollWheelMonitorIfNeeded() {
        guard scrollWheelMonitor == nil else { return }
        scrollWheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.view.window?.isKeyWindow == true else { return event }
            if let hitView = self.view.window?.contentView?.hitTest(event.locationInWindow),
                !hitView.isDescendant(of: self.webView)
            {
                return event
            }
            if self.currentMode == .scroll {
                self.handleScrollModeOverscroll(event)
                return event
            }
            guard self.currentMode == .paginated else { return event }
            return self.handlePaginatedScrollWheel(event)
        }
    }

    private func removeScrollWheelMonitor() {
        if let monitor = scrollWheelMonitor { NSEvent.removeMonitor(monitor) }
        scrollWheelMonitor = nil
        swipeAccumulatedDeltaX = 0
        overscrollDetector.reset()
    }

    // MARK: - Keyboard navigation monitor (paginated mode only)
    //
    // WebKit applies its own default keyboard-scroll action for Left/Right
    // directly in the web content process whenever :root has overflow-x: scroll
    // (required for column layout) — independent of the AppKit responder chain.
    // That native handling runs regardless of what ReaderWebView.keyDown (a
    // plain subclass override) does, producing a visible horizontal nudge on top
    // of — or instead of — the intended column snap. A local NSEvent monitor
    // sees the key event before it is ever dispatched to the web view, so
    // returning nil here reliably prevents WebKit's native handling from running
    // at all. ReaderWebView.keyDown still handles vertical paging in scroll mode
    // (no competing native horizontal-scroll handler there); this monitor only
    // acts in paginated mode.

    private func installKeyDownMonitor() {
        guard keyDownMonitor == nil else { return }
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.currentMode == .paginated, event.window === self.view.window else { return event }
            guard let responder = self.view.window?.firstResponder as? NSView,
                responder.isDescendant(of: self.view)
            else { return event }
            if responder is NSTextView || responder is NSTextField { return event }

            guard let direction = self.paginatedDirection(for: event) else { return event }
            guard !event.isARepeat else { return nil }
            self.paginationEngine?.handleKeyDown(direction)
            return nil
        }
    }

    private func paginatedDirection(for event: NSEvent) -> PaginationEngine.NavigationKey? {
        switch event.keyCode {
        case 123, 126, 116: return .backward  // ← ↑ Page Up
        case 124, 125, 121: return .forward   // → ↓ Page Down
        case 49:
            guard SettingsManager.shared.spacebarAdvancesPage else { return nil }
            return event.modifierFlags.contains(.shift) ? .backward : .forward  // Space / ⇧Space
        default: return nil
        }
    }

    private func removeKeyDownMonitor() {
        if let monitor = keyDownMonitor { NSEvent.removeMonitor(monitor) }
        keyDownMonitor = nil
    }

    // MARK: - Resize (paginated mode only)
    //
    // Column CSS is baked into the HTML, so a resize requires a full spine reload
    // with updated viewport geometry, not just re-running JS.

    override func viewDidLayout() {
        super.viewDidLayout()

        // First real layout pass: flip isLayoutReady and replay any load that was
        // deferred by loadSpineItem's guard while the window had no real geometry
        // yet. Return without also scheduling a resize-reload in this same pass —
        // this is the initial layout the deferred load was waiting for, not a
        // resize.
        if !isLayoutReady, view.window != nil {
            isLayoutReady = true
            if let pending = pendingSpineLoad, let pkg = currentPackage {
                pendingSpineLoad = nil
                loadSpineItem(index: pending.index, restorePosition: pending.restorePosition, pkg: pkg)
            }
            return
        }

        guard currentMode == .paginated, currentPackage != nil else { return }
        resizeDebounceTimer?.invalidate()
        resizeDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            guard let self, let pkg = self.currentPackage else { return }
            // Don't clobber a still-pending restore with .fraction(0) if this
            // layout pass fired before PaginationEngine.applyLayout finished its
            // own setup (isReady flips true only once that completes).
            guard self.paginationEngine?.isReady == true else { return }
            if self.hostedPagedGeometry() != self.lastHostedPagedGeometry {
                self.reloadPagedAtCurrentOffset()
            }
        }
    }

    // MARK: - Toolbar updates

    func updateFloatButton(isFloating: Bool) {
        isFloatingWindow = isFloating
        floatButton?.image = NSImage(
            systemSymbolName: isFloating ? "pin.fill" : "pin",
            accessibilityDescription: "Float on top"
        )
        floatButton?.state = .off
        floatButton?.contentTintColor = .labelColor
        floatButton?.toolTip = isFloating ? "Stop floating on top" : "Float on top"
    }

    // MARK: - Helpers

    private func showLoading(_ loading: Bool) {
        loadingIndicator.isHidden = !loading
        if loading {
            loadingIndicator.startAnimation(nil)
        } else {
            loadingIndicator.stopAnimation(nil)
        }
    }

    private func showFixedLayoutWarning() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "Fixed-Layout EPUB"
        alert.informativeText = "This book uses fixed-layout formatting, which is not fully supported in reflowable reading mode."
        alert.alertStyle = .informational
        alert.beginSheetModal(for: window)
    }

    private func showError(_ error: Error) {
        let html = """
            <!doctype html><html>
            <head><style>
            body { font: -apple-system-body; padding: 48px 40px; max-width: 500px; margin: auto; }
            pre { opacity: 0.6; white-space: pre-wrap; font-size: 13px; }
            </style></head>
            <body><h3>⚠ Could not open EPUB</h3><pre>\(DocumentImporter.escapeHTML(error.localizedDescription))</pre></body></html>
            """
        webView.loadHTMLString(html, baseURL: nil)
    }

    // MARK: - Toolbar Actions

    @objc func showHistory(_ sender: NSButton) {
        let historyVC = HistoryViewController { [weak self] url in
            self?.loadEPUB(at: url)
            self?.presentedViewControllers?.forEach { $0.dismiss(self) }
        }
        historyVC.reload()

        let popover = NSPopover()
        popover.contentViewController = historyVC
        popover.behavior = .transient
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    @objc func openFile(_ sender: Any?) {
        (view.window?.windowController as? ReaderWindowController)?.showOpenPanel()
    }

    @objc private func bookmarkAction(_ sender: Any?) {
        toggleBookmarkAtCurrentPosition()
    }

    /// Toolbar gear button — shows a quick Apple-Books-style theme popover
    /// rather than opening the full Settings window. The full Settings window
    /// (SettingsWindowController) is now reachable only from the App menu's
    /// "Settings…" (⌘,) item.
    ///
    /// This method is deliberately NOT named `openSettingsAction:`. AppDelegate
    /// already implements a method with that exact selector, and the App menu's
    /// "Settings…" item has a nil target, so it resolves its action by walking
    /// the responder chain by selector name starting at the key window's first
    /// responder. ReaderViewController sits in that chain (it's the reader
    /// window's contentViewController, and a reader window is key almost
    /// always), so a same-named method here would intercept the menu item
    /// before the chain ever reached AppDelegate -- which is exactly why
    /// "Ambrosia > Settings…" was a no-op even after the toolbar button itself
    /// was fixed.
    @objc private func showThemePopover(_ sender: NSButton) {
        let themeVC = ThemePopoverViewController()

        let popover = NSPopover()
        popover.contentViewController = themeVC
        popover.behavior = .transient
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    @objc private func floatAction(_ sender: Any?) {
        (view.window?.windowController as? ReaderWindowController)?.toggleFloat(sender)
    }
}

// MARK: - Table of Contents Navigation

extension ReaderViewController {

    func goToTOCEntry(_ entry: TOCEntry) {
        guard let pkg = currentPackage else { return }
        let target = entry.absoluteURL.standardizedFileURL
        guard let idx = pkg.spineURLs.firstIndex(where: { $0.standardizedFileURL.path == target.path }) else {
            NSSound.beep()
            return
        }
        pushCurrentNavigationLocation()
        let fragment = entry.absoluteURL.fragment ?? URLComponents(url: target, resolvingAgainstBaseURL: false)?.fragment
        updateCurrentChapter(spineIndex: idx, fragment: fragment)
        if currentMode == .paginated {
            if let fragment, !fragment.isEmpty {
                if currentSpineIndex != idx {
                    loadSpineItem(index: idx, restorePosition: .fragment(fragment), pkg: pkg)
                } else {
                    paginationEngine?.navigateToFragment(fragment)
                }
            } else {
                if currentSpineIndex != idx {
                    navigate(to: idx)
                } else {
                    paginationEngine?.scrollToColumn(0)
                }
            }
        } else {
            if let fragment, !fragment.isEmpty {
                stopAutoScroll()
                stopSpeech()
                activeScrollSpineIndex = idx
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = try? await self.surface.scrollToFragment(resource: idx, fragment: fragment, in: self.webView)
                }
            } else {
                navigate(to: idx)
            }
        }
    }
}

// MARK: - SearchBarDelegate

extension ReaderViewController: SearchBarDelegate {

    /// Debounce search so JS evaluation only fires 0.3 s after the user stops typing.
    func searchBar(_ bar: SearchBarViewController, didSearch term: String) {
        searchDebounceTimer?.invalidate()
        activeSearchCancelFlag?.cancel()
        activeSearchCancelFlag = nil
        pendingSearchTerm = term
        guard !term.isEmpty else {
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.surface.setSearchTerm("", in: self.webView)
            }
            bar.showResults([], chapterTitles: [:])
            return
        }
        searchDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self, weak bar] _ in
            guard let self, let bar, let package = self.currentPackage else { return }
            let titleMap = self.buildChapterTitleMap(for: package)
            let options = ChapterTransformOptions.current(from: SettingsManager.shared)
            let cancelFlag = SearchCancellationFlag()
            self.activeSearchCancelFlag?.cancel()
            self.activeSearchCancelFlag = cancelFlag
            DispatchQueue.global(qos: .userInitiated).async {
                let results = EPUBParser().searchResults(
                    for: term,
                    in: package,
                    options: options,
                    isCancelled: { cancelFlag.isCancelled }
                )
                DispatchQueue.main.async { [weak self, weak bar] in
                    guard let self, let bar, !cancelFlag.isCancelled, self.pendingSearchTerm == term else { return }
                    self.applySearchResults(results, term: term, titleMap: titleMap, to: bar)
                }
            }
        }
    }

    private func buildChapterTitleMap(for package: EPUBPackage) -> [Int: String] {
        var titleByPath: [String: String] = [:]
        for entry in flattenTOCEntries(tocEntries) {
            let path = entry.absoluteURL.standardizedFileURL.path
            if titleByPath[path] == nil {
                titleByPath[path] = entry.title
            }
        }
        return Dictionary(
            uniqueKeysWithValues: package.spineURLs.indices.map { index in
                let targetPath = package.spineURLs[index].standardizedFileURL.path
                return (index, titleByPath[targetPath] ?? "Chapter \(index + 1)")
            }
        )
    }

    private func applySearchResults(
        _ results: [BookSearchResult],
        term: String,
        titleMap: [Int: String],
        to bar: SearchBarViewController
    ) {
        bar.showResults(results, chapterTitles: titleMap)
        if !results.isEmpty { bar.selectResult(at: 0) }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.surface.setSearchTerm(term, in: self.webView)
            if let first = results.first {
                await self.surface.activateSearchHit(
                    resource: first.spineIndex, offset: first.characterOffset,
                    isPaged: self.currentMode == .paginated, in: self.webView)
            }
        }
    }

    private func flattenTOCEntries(_ entries: [TOCEntry]) -> [TOCEntry] {
        entries.flatMap { [$0] + flattenTOCEntries($0.children) }
    }

    func searchBar(_ bar: SearchBarViewController, didSelect result: BookSearchResult) {
        pushCurrentNavigationLocation()
        navigate(to: result.spineIndex, offset: result.characterOffset, chapterLocalOffset: currentMode == .scroll)
        if currentMode == .paginated { pendingSearchTerm = searchBarVC.searchFieldValue }
        let term = searchBarVC.searchFieldValue
        let isPaged = currentMode == .paginated
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.surface.setSearchTerm(term, in: self.webView)
            await self.surface.activateSearchHit(
                resource: result.spineIndex, offset: result.characterOffset,
                isPaged: isPaged, in: self.webView)
        }
    }

    func searchBarDidRequestNext(_ bar: SearchBarViewController) {
        bar.stepResult(by: 1)
    }

    func searchBarDidRequestPrevious(_ bar: SearchBarViewController) {
        bar.stepResult(by: -1)
    }

    func searchBarDidDismiss(_ bar: SearchBarViewController) {
        searchBarVisible = false
        searchOverlay.isHidden = true
        searchButton?.state = .off
        searchDebounceTimer?.invalidate()
        activeSearchCancelFlag?.cancel()
        activeSearchCancelFlag = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.surface.setSearchTerm("", in: self.webView)
        }
        pendingSearchTerm = nil
        bar.clear()
        view.window?.makeFirstResponder(webView)
    }
}

extension ReaderViewController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel, panel === tocPopup else { return }
        closeTOCPopup(restoreFocus: false)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel, panel === tocPopup else { return }
        closeTOCPopup(restoreFocus: false)
    }
}

extension ReaderViewController: SpeechCoordinatorDelegate {
    func speechCoordinator(_ coordinator: SpeechCoordinator, didChangeState state: SpeechCoordinator.PlaybackState) {
        updateSpeechButton()
        MediaKeyCoordinator.shared.updateNowPlaying(state: state, reader: self)
        if case .idle = state {
            lastSpeechProgress = nil
            pendingSpeechProgress = nil
            clearSpeechHighlight()
        }
    }

    func speechCoordinator(_ coordinator: SpeechCoordinator, didAdvanceTo progress: SpeechProgress) {
        lastSpeechProgress = progress
        if SettingsManager.shared.speechHighlight {
            pushSpeechHighlight()
        }
    }

    func speechCoordinator(_ coordinator: SpeechCoordinator, willBeginChapter chapterIndex: Int) {
        prefetchAdjacentSpeechMaps(around: chapterIndex)
        if currentMode == .paginated, chapterIndex != currentSpineIndex, let pkg = currentPackage {
            currentSpineIndex = chapterIndex
            updateCurrentChapter(spineIndex: chapterIndex)
            loadSpineItem(index: chapterIndex, restorePosition: .start, pkg: pkg)
        }
    }

    func speechCoordinatorRequestsNextChapter(
        _ coordinator: SpeechCoordinator,
        afterChapter chapterIndex: Int
    ) -> (chapterIndex: Int, map: SpeechTextMap)? {
        guard let package = currentPackage else { return nil }
        let parser = EPUBParser()
        let options = ChapterTransformOptions.current(from: SettingsManager.shared)
        var candidate = chapterIndex + 1
        while package.spineURLs.indices.contains(candidate) {
            let map = prefetchedSpeechMaps[candidate] ?? parser.speechMap(in: package, at: candidate, options: options)
            if let map {
                prefetchedSpeechMaps[candidate] = map
                if !map.text.isEmpty { return (candidate, map) }
            }
            candidate += 1
        }
        return nil
    }

    func speechCoordinatorRequestsPreviousChapter(
        _ coordinator: SpeechCoordinator,
        beforeChapter chapterIndex: Int
    ) -> (chapterIndex: Int, map: SpeechTextMap)? {
        guard let package = currentPackage else { return nil }
        let parser = EPUBParser()
        let options = ChapterTransformOptions.current(from: SettingsManager.shared)
        var candidate = chapterIndex - 1
        while candidate >= 0 {
            let map = prefetchedSpeechMaps[candidate] ?? parser.speechMap(in: package, at: candidate, options: options)
            if let map {
                prefetchedSpeechMaps[candidate] = map
                if !map.text.isEmpty { return (candidate, map) }
            }
            candidate -= 1
        }
        return nil
    }
}

// MARK: - WKNavigationDelegate

extension ReaderViewController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if action.navigationType == .linkActivated,
            let url = action.request.url,
            url.scheme == "https" || url.scheme == "http"
        {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        if action.navigationType == .linkActivated {
            pushCurrentNavigationLocation()
            if let url = action.request.url, handleHostedChapterLink(url) {
                decisionHandler(.cancel)
                return
            }
        }
        if let url = action.request.url, url.isFileURL {
            if let appDelegate = NSApp.delegate as? AppDelegate {
                appDelegate.application(NSApp, open: [url])
            }
            decisionHandler(.cancel)
            return
        }
        if !surface.allowsNavigation(action: action, currentURL: webView.url) {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        let elapsedMs = webLoadStartedAt.map { Int((CFAbsoluteTimeGetCurrent() - $0) * 1000) } ?? -1
        let modeLabel = currentMode == .scroll ? "scroll" : "paginated"
        Self.log.debug("webView didCommit: mode=\(modeLabel, privacy: .public) elapsedMs=\(elapsedMs)")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let elapsedMs = webLoadStartedAt.map { Int((CFAbsoluteTimeGetCurrent() - $0) * 1000) } ?? -1
        webLoadStartedAt = nil
        webContentRecoveryAttempts = 0
        showLoading(false)
        let modeLabel = currentMode == .scroll ? "scroll" : "paginated"
        Self.log.info(
            "webView didFinish: mode=\(modeLabel, privacy: .public) spine=\(self.currentSpineIndex) elapsedMs=\(elapsedMs)"
        )
        let currentCosmetics = ReaderCosmeticSettings.current(
            from: SettingsManager.shared, language: currentPackage?.language
        )
        if lastBuiltCosmetics != currentCosmetics {
            applyCosmeticCSSUpdate()
        }
        if currentMode == .paginated {
            paginationEngine?.setColsPerScreen(SettingsManager.shared.colsPerScreen)
            paginationEngine?.applyLayout(restorePosition: pendingPaginatedRestorePosition)
        }
        applyPendingPostLoadState()
        refreshBookmarkButton()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleWebNavigationFailure(error, provisional: false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleWebNavigationFailure(error, provisional: true)
    }

    private func handleWebNavigationFailure(_ error: Error, provisional: Bool) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            Self.log.debug("webView navigation cancelled (provisional=\(provisional))")
            return
        }
        let desc = error.localizedDescription
        Self.log.error(
            "webView navigation failed (provisional=\(provisional)): \(nsError.domain, privacy: .public) \(nsError.code) \(desc, privacy: .public)"
        )
        webLoadStartedAt = nil
        showLoading(false)
        showError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let modeLabel = currentMode == .scroll ? "scroll" : "paginated"
        let attempt = webContentRecoveryAttempts + 1
        Self.log.error(
            "webView WebContent terminated: attempt=\(attempt) mode=\(modeLabel, privacy: .public) spine=\(self.currentSpineIndex)"
        )
        guard currentPackage != nil else { return }
        guard webContentRecoveryAttempts < Self.maxWebContentRecoveryAttempts else {
            showLoading(false)
            showError(
                NSError(
                    domain: "HoneycrispWebKit",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "WebKit content process terminated repeatedly while rendering this book.",
                    ]
                )
            )
            return
        }
        webContentRecoveryAttempts += 1
        renderCurrentContent()
    }

    private func handleHostedChapterLink(_ url: URL) -> Bool {
        guard let pkg = currentPackage,
            let link = FlowUtilities.resolveChapterLink(url, in: pkg)
        else { return false }
        if currentMode == .paginated {
            navigatePagedChapterLink(resource: link.resource, fragment: link.fragment, pkg: pkg)
        } else {
            activeScrollSpineIndex = link.resource
            updateCurrentChapter(spineIndex: link.resource, fragment: link.fragment)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let frag = link.fragment {
                    _ = try? await self.surface.scrollToFragment(resource: link.resource, fragment: frag, in: self.webView)
                } else {
                    _ = try? await self.surface.navigateTo(resource: link.resource, offset: nil, in: self.webView)
                }
            }
        }
        return true
    }

    private func navigatePagedChapterLink(resource: Int, fragment: String?, pkg: EPUBPackage) {
        if let frag = fragment {
            if currentSpineIndex == resource {
                paginationEngine?.navigateToFragment(frag)
            } else {
                loadSpineItem(index: resource, restorePosition: .fragment(frag), pkg: pkg)
            }
        } else if currentSpineIndex != resource {
            loadSpineItem(index: resource, restorePosition: .start, pkg: pkg)
        } else {
            paginationEngine?.scrollToColumn(0)
        }
    }

    private func applyPendingPostLoadState() {
        if let term = pendingSearchTerm, !term.isEmpty {
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.surface.setSearchTerm(term, in: self.webView)
            }
        }
        guard let fragment = pendingFragment else { return }
        pendingFragment = nil
        if currentMode == .paginated {
            paginationEngine?.navigateToFragment(fragment)
        }
    }
}

// MARK: - NSToolbarDelegate
//
// Toolbar items are natively customizable; users can add/remove them from the
// toolbar context menu and restore the default set from Customize Toolbar.
//
// Search and Contents are direct controls; mode and reading preferences live
// in Settings.

extension ReaderViewController: NSToolbarDelegate {

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // Reading-first default: navigation on the left, title centered, the controls
        // used mid-read on the right. Open (Cmd-O), History, Float and Page Count stay
        // available through Customize Toolbar. Existing windows keep their saved layout
        // because the toolbar identifier carries a version (see ReaderWindowController).
        [
            .toc, .flexibleSpace, .titleLabel, .flexibleSpace, .search, .bookmark, .fontSize, .themePopover, .bookInfo,
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .openFile, .titleLabel, .authorLabel, .search, .toc, .pageCount, .fontSize, .themePopover, .history, .floatToggle,
            .bookmark, .speech, .bookInfo, .space, .flexibleSpace,
        ]
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch itemIdentifier {

        case .openFile:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.view = makeToolbarButton(symbol: "folder", tooltip: "Open EPUB…", action: #selector(openFile(_:)))
            item.label = "Open"
            return item

        case .search:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let button = makeToolbarButton(
                symbol: "magnifyingglass", tooltip: "Search in Book", action: #selector(toggleSearch(_:)))
            button.setButtonType(.toggle)
            searchButton = button
            item.view = button
            item.label = "Search"
            return item

        case .toc:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let button = makeToolbarButton(
                symbol: "list.bullet", tooltip: "Table of Contents", action: #selector(toggleTOC(_:)))
            button.setButtonType(.toggle)
            tocButton = button
            item.view = button
            item.label = "Contents"
            return item

        case .titleLabel:
            // A non-interactive, centered, truncating label showing the book title.
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let label = NSTextField(labelWithString: "")
            label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            label.textColor = .labelColor
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false
            // Fix a reasonable width so it truncates gracefully
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 340).isActive = true
            label.widthAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
            label.stringValue = toolbarTitleText
            label.toolTip = toolbarTitleTooltip
            titleLabel = label
            item.view = label
            // Non-empty so the item is visible and draggable in Customize Toolbar.
            item.label = "Title"
            item.paletteLabel = "Title"
            return item

        case .authorLabel:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let label = NSTextField(labelWithString: "")
            label.font = NSFont.systemFont(ofSize: 12, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
            label.widthAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
            label.stringValue = toolbarAuthorText
            label.toolTip = toolbarAuthorText.isEmpty ? nil : "By \(toolbarAuthorText)"
            authorLabel = label
            item.view = label
            item.label = "Author"
            item.paletteLabel = "Author"
            return item

        case .fontSize:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let seg = NSSegmentedControl(
                images: [
                    NSImage(systemSymbolName: "textformat.size.smaller", accessibilityDescription: "Decrease Font")!,
                    NSImage(systemSymbolName: "textformat.size.larger", accessibilityDescription: "Increase Font")!,
                ],
                trackingMode: .momentary, target: self, action: #selector(adjustFontSize(_:))
            )
            seg.setAccessibilityLabel("Font Size")
            // Per-segment tooltips so VoiceOver / hover can distinguish the
            // two icon-only segments individually, not just the control's
            // overall label -- same reasoning as makeToolbarButton's
            // setAccessibilityLabel below. setToolTip(forSegment:), not
            // setLabel(forSegment:), since these segments are icon-only and
            // setLabel would render visible text alongside the icons.
            seg.setToolTip("Decrease Font Size", forSegment: 0)
            seg.setToolTip("Increase Font Size", forSegment: 1)
            item.view = seg
            item.label = "Font Size"
            return item

        case .history:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let btn = makeToolbarButton(symbol: "clock", tooltip: "Recent files", action: #selector(showHistory(_:)))
            historyButton = btn
            item.view = btn
            item.label = "History"
            return item

        case .pageCount:
            // Non-interactive label, same pattern as .titleLabel: "3 of 12 · Ch 2 of 20".
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let label = NSTextField(labelWithString: "")
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 180).isActive = true
            label.widthAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
            label.stringValue = pageCountText
            pageCountLabel = label
            item.view = label
            // Non-empty so the item is visible and draggable in Customize Toolbar;
            // an empty label made it a blank, effectively unfindable palette entry.
            item.label = "Page Count"
            item.paletteLabel = "Page Count"
            // First to collapse into the overflow menu when the window gets narrow.
            item.visibilityPriority = .low
            return item

        case .themePopover:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let btn = makeToolbarButton(
                symbol: "circle.lefthalf.filled", tooltip: "Theme…", action: #selector(showThemePopover(_:)))
            item.view = btn
            item.label = "Theme"
            return item

        case .bookInfo:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let btn = makeToolbarButton(symbol: "info.circle", tooltip: "Book Info", action: #selector(showBookInfo(_:)))
            btn.isEnabled = currentPackage != nil
            bookInfoButton = btn
            item.view = btn
            item.label = "Book Info"
            item.paletteLabel = "Book Info"
            return item

        case .floatToggle:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let btn = makeToolbarButton(symbol: "pin", tooltip: "Float on top", action: #selector(floatAction(_:)))
            floatButton = btn
            updateFloatButton(isFloating: isFloatingWindow)
            item.view = btn
            item.label = "Float"
            return item

        case .bookmark:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let button = makeToolbarButton(
                symbol: "bookmark", tooltip: "Add Bookmark", action: #selector(bookmarkAction(_:)))
            bookmarkButton = button
            item.view = button
            item.label = "Bookmark"
            updateBookmarkButton()
            refreshBookmarkButton()
            return item

        case .speech:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let state = SpeechToolbarState(playback: speechCoordinator.playbackState, hasBook: currentPackage != nil)
            let button = makeToolbarButton(
                symbol: state.symbolName,
                tooltip: state.tooltip,
                action: #selector(speechToolbarAction(_:))
            )
            speechButton = button
            updateSpeechButton()
            item.view = button
            item.label = "Speech"
            item.paletteLabel = "Text to Speech"
            return item

        default: return nil
        }
    }

    private func makeToolbarButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
        let btn = NSButton(
            image: NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)!,
            target: self, action: action
        )
        btn.bezelStyle = .texturedRounded
        btn.toolTip = tooltip
        btn.isBordered = false
        btn.setButtonType(.momentaryLight)
        // Toolbar buttons never take keyboard focus. Without this the first button
        // (Open) can be drawn highlighted after the web view is dragged in, and the
        // system may tint a focused item with the accent color.
        btn.refusesFirstResponder = true
        btn.focusRingType = .none
        btn.showsBorderOnlyWhileMouseInside = false
        btn.contentTintColor = .labelColor
        // VoiceOver reads the control's own accessibility label over the
        // underlying NSImage's accessibilityDescription when both exist, and
        // an NSButton doesn't reliably inherit the image's description as its
        // own label -- set it explicitly, matching the pattern
        // SettingsWindowController already uses for its own controls.
        btn.setAccessibilityLabel(tooltip)
        return btn
    }
}

// MARK: - ReaderWebView

final class ReaderWebView: WKWebView {
    weak var readerViewController: ReaderViewController?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let urls = sender.droppedSupportedURLs(), !urls.isEmpty else {
            return []
        }
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.droppedSupportedURLs(), !urls.isEmpty else {
            return false
        }
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.droppedSupportedURLs(), !urls.isEmpty else {
            return false
        }
        if let appDelegate = NSApp.delegate as? AppDelegate {
            appDelegate.application(NSApp, open: urls)
            return true
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        let navigationKeys: Set<UInt16> = [123, 124, 125, 126, 116, 121]
        if navigationKeys.contains(event.keyCode), let vc = readerViewController {
            vc.handleKeyDown(event)
        } else if event.keyCode == 3 && event.modifierFlags.contains(.command) {
            // ⌘F — toggle search
            readerViewController?.toggleSearch(nil)
        } else {
            super.keyDown(with: event)
        }
    }
    override var acceptsFirstResponder: Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        return menu.items.isEmpty ? nil : menu
    }

    // swiftlint:disable:next function_body_length
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        // WKWebView tags its built-in items with a stable NSMenuItem.identifier
        // (e.g. "WKMenuItemIdentifierShareMenu"). These strings are undocumented
        // but have shipped unchanged across macOS releases and are commonly relied
        // on for exactly this. Reading NSMenuItem.identifier itself is ordinary
        // public AppKit API; no private header import needed.
        let idsToRemove: Set<String> = [
            "WKMenuItemIdentifierShareMenu",
            "WKMenuItemIdentifierSearchWeb",
            "WKMenuItemIdentifierSpeechMenu",
            "WKMenuItemIdentifierGoBack",
            "WKMenuItemIdentifierGoForward",
            "WKMenuItemIdentifierReload",
        ]
        // "Copy Link with Highlight" doesn't have a confirmed stable identifier;
        // match by title instead. Honeycrisp has no localization (no .lproj
        // folders in the project), so an English title match is safe here.
        // Also strip browser navigation ("Back", "Reload", "Forward") and native
        // Speech submenu (which conflicts with Honeycrisp's own SpeechCoordinator).
        let titlesToRemove: Set<String> = [
            "Copy Link with Highlight",
            "Speech",
            "Back",
            "Forward",
            "Reload",
        ]

        menu.items.removeAll { item in
            if let id = item.identifier?.rawValue, idsToRemove.contains(id) { return true }
            if titlesToRemove.contains(item.title) { return true }
            return false
        }

        // Only add "Search in Book" and "Search in Browser" when text is selected
        // or a word is targeted for lookup/copy. In blank areas, these search
        // actions make no sense.
        let hasSelection = menu.items.contains { item in
            item.identifier?.rawValue == "WKMenuItemIdentifierCopy"
                || item.identifier?.rawValue == "WKMenuItemIdentifierLookUp"
                || item.identifier?.rawValue == "WKMenuItemIdentifierTranslate"
                || item.title == "Copy"
                || item.action == #selector(NSText.copy(_:))
        }

        if hasSelection {
            let searchItem = NSMenuItem(
                title: "Search in Book",
                action: #selector(ReaderViewController.searchSelectionInBook),
                keyEquivalent: ""
            )
            searchItem.target = readerViewController
            menu.insertItem(searchItem, at: 0)

            let browserSearchItem = NSMenuItem(
                title: "Search in Browser",
                action: #selector(ReaderViewController.searchSelectionInBrowser),
                keyEquivalent: ""
            )
            browserSearchItem.target = readerViewController
            menu.insertItem(browserSearchItem, at: 1)
        }

        if let rvc = readerViewController, rvc.currentPackage != nil {
            let title = hasSelection ? "Speak from Selection" : "Speak from Here"
            let speakItem = NSMenuItem(
                title: title,
                action: #selector(ReaderViewController.speakFromContextMenu(_:)),
                keyEquivalent: ""
            )
            speakItem.target = rvc
            let pt = convert(event.locationInWindow, from: nil)
            let webPoint = NSPoint(x: pt.x, y: isFlipped ? pt.y : bounds.height - pt.y)
            speakItem.representedObject = NSValue(point: webPoint)
            menu.insertItem(speakItem, at: 0)
        }

        super.willOpenMenu(menu, with: event)
    }
}

// MARK: - Toolbar identifier extensions

extension NSToolbarItem.Identifier {
    static let openFile = NSToolbarItem.Identifier("openFile")
    static let search = NSToolbarItem.Identifier("search")
    static let toc = NSToolbarItem.Identifier("toc")
    static let titleLabel = NSToolbarItem.Identifier("titleLabel")  // NEW: centered title
    static let authorLabel = NSToolbarItem.Identifier("authorLabel") // author label
    static let pageCount = NSToolbarItem.Identifier("pageCount")  // NEW: "3 of 12 · Ch 2 of 20"
    static let fontSize = NSToolbarItem.Identifier("fontSize")
    static let history = NSToolbarItem.Identifier("history")
    static let bookmark = NSToolbarItem.Identifier("bookmark")
    static let speech = NSToolbarItem.Identifier("speech")
    static let floatToggle = NSToolbarItem.Identifier("floatToggle")
    static let bookInfo = NSToolbarItem.Identifier("bookInfo")
    // NEW: replaces readingModeToggle; Apple-Books-style theme quick switcher
    static let themePopover = NSToolbarItem.Identifier("themePopover")
    // .toc, .search, .settings removed — now in menu bar only
}

private final class SearchCancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
