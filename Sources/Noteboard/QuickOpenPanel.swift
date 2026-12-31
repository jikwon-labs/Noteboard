import AppKit
import NoteboardCore

/// 키를 받을 수 있는 떠 있는 창(제목 표시줄 없이 보이게 한다).
final class QuickOpenWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

/// ⌘O 빠른 열기. 제목을 몇 글자 치고 ↩ 로 연다. 같은 창으로 "붙일 노트 고르기"(⇧⌘↩)도 한다.
final class QuickOpenPanel: NSObject, NSWindowDelegate, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = QuickOpenPanel()

    enum Mode {
        case open
        /// 글을 붙일 노트를 고른다. 그림과 지금 노트는 뺀다.
        case pickTarget(exclude: URL?, (NoteSummary) -> Void)
    }

    private(set) var window: QuickOpenWindow!
    private let searchField = NSSearchField()
    private let tableView = SidebarTableView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var mode: Mode = .open
    private var items: [NoteSummary] = []
    /// 지금 목록을 만든 검색어. 글자 하나에 신호가 두 번 와도 한 번만 거른다.
    private var shownQuery: String?
    private var observer: NSObjectProtocol?

    private override init() {
        super.init()
        build()
        observer = NotificationCenter.default.addObserver(forName: .notesChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.window.isVisible else { return }
            self.reload()
        }
    }

    private func build() {
        let panel = QuickOpenWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
                                    styleMask: [.titled, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = true }
        panel.isMovableByWindowBackground = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = Theme.sidebarBackground
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        window = panel

        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.font = .systemFont(ofSize: 14)
        searchField.controlSize = .large
        searchField.setAccessibilityLabel("노트 빠르게 찾기")

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.rowHeight = 40
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.focusRingType = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.onReturn = { [weak self] in self?.chooseSelected() }

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byTruncatingMiddle

        guard let root = panel.contentView else { return }
        for v in [searchField, scroll, emptyLabel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -6),
            emptyLabel.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 22),
            emptyLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            emptyLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
        ])
    }

    // MARK: - 띄우기

    func show(mode: Mode) {
        self.mode = mode
        switch mode {
        case .open: searchField.placeholderString = "노트 열기: 제목, 내용, #태그"
        case .pickTarget: searchField.placeholderString = "이 글을 붙일 노트 고르기"
        }
        searchField.stringValue = ""
        reload()
        position()
        NSApp.activate()
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(searchField)
    }

    /// 마우스가 있는 화면의 위쪽 1/3 쯤, 가운데.
    private func position() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(x: (visible.midX - size.width / 2).rounded(),
                                      y: (visible.maxY - visible.height / 3 - size.height / 2).rounded()))
    }

    func close() {
        window.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    // MARK: - 목록

    private func reload() {
        var notes = NoteCenter.shared.summaries
        if case .pickTarget(let exclude, _) = mode {
            notes = notes.filter { $0.format.isText && $0.id != exclude?.path }
        }
        shownQuery = searchField.stringValue
        items = NoteSearch.filter(notes, query: searchField.stringValue, now: Date())
        tableView.reloadData()
        if !items.isEmpty { tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        if items.isEmpty {
            if case .open = mode, !query.isEmpty, !query.hasPrefix("#") {
                emptyLabel.stringValue = "↩ 를 누르면 '\(query)' 새 노트를 만듭니다"
            } else {
                emptyLabel.stringValue = query.isEmpty ? "노트가 없습니다" : "검색 결과 없음"
            }
        }
        emptyLabel.isHidden = !items.isEmpty
    }

    @objc private func searchChanged(_ sender: Any?) {
        if searchField.stringValue != shownQuery { reload() }
    }

    func controlTextDidChange(_ obj: Notification) { searchChanged(nil) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            if textView.hasMarkedText() { return false }
            close()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if textView.hasMarkedText() { return false }
            chooseSelected()
            return true
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(-1)
            return true
        default:
            return false
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        let row = min(max(tableView.selectedRow + delta, 0), items.count - 1)
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    @objc private func rowClicked() {
        guard tableView.clickedRow >= 0 else { return }
        tableView.selectRowIndexes(IndexSet(integer: tableView.clickedRow), byExtendingSelection: false)
        chooseSelected()
    }

    /// 고른 노트를 연다(또는 붙일 곳으로 넘긴다). 결과가 없으면 검색어 제목으로 새 노트를 만든다.
    func chooseSelected() {
        let row = tableView.selectedRow
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        let mode = self.mode
        if row < 0 || row >= items.count {
            guard case .open = mode, !query.isEmpty, !query.hasPrefix("#") else { NSSound.beep(); return }
            close()
            NoteCenter.shared.openNote(titled: query, from: nil)
            return
        }
        let summary = items[row]
        close()
        switch mode {
        case .open: NoteCenter.shared.open(summary, from: nil)
        case .pickTarget(_, let handler): handler(summary)
        }
    }

    // MARK: - 표

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SidebarRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("QuickOpenCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NoteRowCell) ?? NoteRowCell()
        cell.identifier = id
        cell.configure(items[row], now: Date())
        return cell
    }

    // 자가 시험용
    func setQuery(_ query: String) {
        searchField.stringValue = query
        reload()
    }

    var visibleTitles: [String] { items.map(\.displayTitle) }
}
