import AppKit
import SwiftUI

// MARK: - Pane Sizing Protocol

/// Conformed to by settings panes so `SettingsTabViewController` can inspect
/// preferred sizing and resizability uniformly across AppKit and SwiftUI tabs.
protocol SettingsPaneSizing: AnyObject {
    var preferredPaneSize: NSSize? { get set }
    var isResizableView: Bool { get }
}

extension SettingsPaneSizing where Self: NSViewController {
    func resolvePreferredPaneSize() {
        view.layoutSubtreeIfNeeded()
        preferredPaneSize = view.frame.size
    }
}

// MARK: - Window Controller

enum SettingsPaneMetrics {
    static let size = NSSize(width: 700, height: 620)
    static let minSize = NSSize(width: 660, height: 520)
}

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let window = SettingsPanelWindow(
            contentRect: NSRect(origin: .zero, size: SettingsPaneMetrics.size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.center()
        window.isReleasedWhenClosed = false
        window.minSize = SettingsPaneMetrics.minSize
        window.toolbarStyle = .preference
        window.titlebarSeparatorStyle = .automatic
        window.setFrameAutosaveName("SettingsWindow")
        super.init(window: window)
        window.contentViewController = SettingsTabViewController()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Opens the Settings window and selects the tab matching `identifier`.
    func showTab(_ identifier: String) {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let tabs = window?.contentViewController as? SettingsTabViewController {
            tabs.selectTab(identifier: identifier)
        }
    }
}

// MARK: - Settings Window

final class SettingsPanelWindow: NSWindow {
    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        makeFirstResponder(nil)
    }
}

// MARK: - SwiftUI Pane Wrapper

private final class SwiftUISettingsPaneController<Content: View>: NSViewController, SettingsPaneSizing {
    var preferredPaneSize: NSSize? = SettingsPaneMetrics.size
    let isResizableView = true
    private let rootView: Content

    init(rootView: Content) {
        self.rootView = rootView
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let hosting = NSHostingController(rootView: rootView)
        addChild(hosting)
        let container = hosting.view
        container.frame = NSRect(origin: .zero, size: SettingsPaneMetrics.size)
        self.view = container
    }
}

// MARK: - Tab View Controller

final class SettingsTabViewController: NSTabViewController {
    private static let lastTabDefaultsKey = "settingsLastSelectedTab"
    private let sharedSettingsModel = ReaderSettingsObservable()

    override func viewDidLoad() {
        super.viewDidLoad()
        tabStyle = .toolbar

        struct TabSpec {
            let makeViewController: () -> NSViewController
            let label: String
            let symbol: String
        }
        let tabSpecs: [TabSpec] = [
            TabSpec(
                makeViewController: { SwiftUISettingsPaneController(rootView: GeneralSettingsSwiftUIView(model: self.sharedSettingsModel)) },
                label: "General",
                symbol: "gear"
            ),
            TabSpec(
                makeViewController: { SwiftUISettingsPaneController(rootView: ReadingSettingsSwiftUIView(model: self.sharedSettingsModel)) },
                label: "Reading",
                symbol: "text.book.closed"
            ),
            TabSpec(
                makeViewController: { SwiftUISettingsPaneController(rootView: FormattingSettingsSwiftUIView(model: self.sharedSettingsModel)) },
                label: "Formatting",
                symbol: "sparkles.rectangle.stack"
            ),
            TabSpec(
                makeViewController: { SwiftUISettingsPaneController(rootView: AppearanceSettingsSwiftUIView(model: self.sharedSettingsModel)) },
                label: "Appearance",
                symbol: "paintbrush"
            ),
            TabSpec(makeViewController: { HistorySettingsViewController() }, label: "History", symbol: "clock"),
            TabSpec(makeViewController: { ShortcutsSettingsViewController() }, label: "Shortcuts", symbol: "keyboard"),
        ]

        for spec in tabSpecs {
            let item = NSTabViewItem(viewController: spec.makeViewController())
            item.label = spec.label
            item.identifier = spec.label
            item.image = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil)
            addTabViewItem(item)
        }

        if let saved = AppStorageIsolation.userDefaults.string(forKey: Self.lastTabDefaultsKey) {
            selectTab(identifier: saved)
        }
    }

    func selectTab(identifier: String) {
        if let idx = tabViewItems.firstIndex(where: { ($0.identifier as? String) == identifier }) {
            selectedTabViewItemIndex = idx
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if let item = tabView.selectedTabViewItem {
            setWindowTitle(with: item)
        }
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        guard let tabViewItem else { return }
        if let identifier = tabViewItem.identifier as? String {
            AppStorageIsolation.userDefaults.set(identifier, forKey: Self.lastTabDefaultsKey)
        }
        setWindowTitle(with: tabViewItem)
        DispatchQueue.main.async { [weak window = view.window] in
            window?.makeFirstResponder(nil)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(nil)
    }

    private func setWindowTitle(with tabViewItem: NSTabViewItem?) {
        guard let window = view.window else { return }
        let defaultWindowTitle = "Settings"
        window.title = tabViewItem?.label ?? defaultWindowTitle

        let windowTitle = tabViewItem.map { "\(defaultWindowTitle) - \($0.label)" } ?? defaultWindowTitle
        if window.isVisible {
            NSApp.changeWindowsItem(window, title: windowTitle, filename: false)
        } else {
            NSApp.removeWindowsItem(window)
        }
        window.miniwindowTitle = windowTitle
    }
}

/// A plain NSView with AppKit's coordinate system flipped so (0, 0) is top-left.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - History Settings

final class HistorySettingsViewController: NSViewController, SettingsPaneSizing {
    var preferredPaneSize: NSSize?
    let isResizableView = true
    private var tableView: NSTableView!
    private var clearButton: NSButton!
    private var emptyLabel: NSTextField!
    private var historyEntries: [HistoryEntry] = []

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: SettingsPaneMetrics.size))

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        tableView = makeHistoryTableView()

        scrollView.documentView = tableView

        emptyLabel = NSTextField(labelWithString: "No recently opened books")
        emptyLabel.font = NSFont.systemFont(ofSize: 13)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        clearButton = NSButton(title: "Clear History", target: self, action: #selector(clearHistory(_:)))
        clearButton.bezelStyle = .rounded
        clearButton.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(scrollView)
        root.addSubview(emptyLabel)
        root.addSubview(clearButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: clearButton.topAnchor, constant: -12),
            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            clearButton.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            clearButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
        ])

        self.view = root
        resolvePreferredPaneSize()

        NotificationCenter.default.addObserver(
            self, selector: #selector(reload),
            name: SettingsManager.settingsChangedNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(reload),
            name: HistoryManager.entriesDidChangeNotification, object: nil
        )
        reload()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reload()
    }

    @objc private func reload() {
        historyEntries = HistoryManager.shared.entries
        tableView.reloadData()
        let isEmpty = historyEntries.isEmpty
        emptyLabel.isHidden = !isEmpty
        clearButton.isEnabled = !isEmpty
    }

    @objc private func clearHistory(_ sender: Any?) {
        guard !historyEntries.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear Reading History?"
        alert.informativeText = "This removes all recently opened books and saved reading positions."
        let clearAction = alert.addButton(withTitle: "Clear History")
        clearAction.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")

        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            HistoryManager.shared.clearAll()
            self?.reload()
        }

        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }

    @objc private func openSelectedHistoryRow(_ sender: Any?) {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard historyEntries.indices.contains(row) else { return }
        let entry = historyEntries[row]
        HistoryEntryOpener.open(
            entry,
            onOpen: { url in
                if let appDelegate = NSApp.delegate as? AppDelegate {
                    appDelegate.application(NSApp, open: [url])
                } else {
                    let wc = ReaderWindowController()
                    wc.showWindow(nil)
                    wc.loadEPUB(at: url)
                }
            },
            onRemoved: { [weak self] in
                self?.reload()
            }
        )
    }

    private func makeHistoryTableView() -> NSTableView {
        let table = NSTableView()
        table.headerView = nil
        table.rowHeight = 44
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.usesAlternatingRowBackgroundColors = true
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("history"))
        col.width = 620
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelectedHistoryRow(_:))
        return table
    }

    deinit { NotificationCenter.default.removeObserver(self) }
}

extension HistorySettingsViewController: NSTableViewDataSource, NSTableViewDelegate {
    private static let cellIdentifier = NSUserInterfaceItemIdentifier("HistorySettingsCellView")

    func numberOfRows(in tableView: NSTableView) -> Int {
        historyEntries.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard historyEntries.indices.contains(row) else { return nil }
        let entry = historyEntries[row]
        let cell =
            (tableView.makeView(withIdentifier: Self.cellIdentifier, owner: self) as? HistorySettingsCellView)
            ?? {
                let view = HistorySettingsCellView()
                view.identifier = Self.cellIdentifier
                return view
            }()
        cell.configure(with: entry)
        return cell
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { true }
}

final class HistorySettingsCellView: NSTableCellView {
    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let fmt = RelativeDateTimeFormatter()
        fmt.unitsStyle = .abbreviated
        return fmt
    }()

    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")

    override init(frame: NSRect) { super.init(frame: frame); setup() }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail

        detailLabel.font = NSFont.systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [titleLabel, detailLabel])
        stack.orientation = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func configure(with entry: HistoryEntry) {
        titleLabel.stringValue =
            entry.title.isEmpty
            ? entry.url.deletingPathExtension().lastPathComponent
            : entry.title

        let dateStr = Self.relativeDateFormatter.localizedString(for: entry.openedAt, relativeTo: Date())
        let pctStr = entry.readingProgressPercent > 0 ? "\(entry.readingProgressPercent)% read" : "Not started"
        detailLabel.stringValue = "\(dateStr) • \(pctStr)"
    }
}
