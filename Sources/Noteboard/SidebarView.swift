import AppKit
import NoteboardCore

/// 사이드바: 검색창 + 노트 목록. 한 번 누르면 열고, 두 번 누르면 제목을 바꾼다.
final class SidebarView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSTextFieldDelegate, NSMenuDelegate {
    weak var controller: NoteWindowController?

    let searchField = NSSearchField()
    private let tagButton = NSButton()
    /// 오른쪽 가장자리: 끌어서 폭을 바꾼다(동작은 창이 붙인다).
    let resizeHandle = SidebarResizeHandle()
    private let tableView = SidebarTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var items: [NoteSummary] = []
    private var pendingOpen: DispatchWorkItem?
    private var renaming: (row: Int, url: URL)?
    private var reloadDeferred = false
    private var observer: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.sidebarBackground.cgColor

        let border = NSView()
        border.wantsLayer = true
        border.layer?.backgroundColor = Theme.separator.cgColor

        searchField.placeholderString = "제목, 날짜, 내용 검색"
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        // 키 입력 신호(controlTextDidChange) 외에 검색 동작으로도 목록을 갱신한다(지우기 버튼, 접근성 입력 등).
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.focusRingType = .default
        searchField.font = .systemFont(ofSize: 12)
        searchField.setAccessibilityLabel("노트 검색")

        // 태그 고르기: 누르면 쓰인 태그 목록이 뜨고, 고르면 검색창에 `#태그` 를 넣는다.
        let tagImage = NSImage(systemSymbolName: "number", accessibilityDescription: "태그")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        tagButton.image = tagImage
        tagButton.imagePosition = .imageOnly
        tagButton.isBordered = false
        tagButton.bezelStyle = .regularSquare
        tagButton.contentTintColor = Theme.buttonIdle
        tagButton.toolTip = "태그로 거르기"
        tagButton.setAccessibilityLabel("태그로 거르기")
        tagButton.target = self
        tagButton.action = #selector(showTagMenu(_:))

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
        tableView.doubleAction = #selector(rowDoubleClicked)
        tableView.onReturn = { [weak self] in self?.openSelected(forceNewWindow: false) }
        tableView.onDelete = { [weak self] in self?.trashSelected() }
        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 6, right: 0)

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.alignment = .center

        // 손잡이는 맨 위에 둬서 목록·스크롤 막대보다 먼저 마우스를 받는다.
        for v in [border, searchField, tagButton, scrollView, emptyLabel, resizeHandle] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            border.topAnchor.constraint(equalTo: topAnchor),
            border.bottomAnchor.constraint(equalTo: bottomAnchor),
            border.trailingAnchor.constraint(equalTo: trailingAnchor),
            border.widthAnchor.constraint(equalToConstant: 1),

            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: tagButton.leadingAnchor, constant: -4),
            tagButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            tagButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            tagButton.widthAnchor.constraint(equalToConstant: 22),
            tagButton.heightAnchor.constraint(equalToConstant: 22),

            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: border.leadingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            emptyLabel.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 18),
            emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            emptyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),

            resizeHandle.topAnchor.constraint(equalTo: topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
            resizeHandle.trailingAnchor.constraint(equalTo: trailingAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 6),
        ])

        observer = NotificationCenter.default.addObserver(forName: .notesChanged, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// 창에 붙인 뒤 부른다: 검색창을 제목 표시줄 바로 아래에 둔다.
    func attachSearchTop(to anchor: NSLayoutYAxisAnchor) {
        searchField.topAnchor.constraint(equalTo: anchor, constant: 4).isActive = true
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: - 목록

    func reload() {
        if renaming != nil {
            reloadDeferred = true
            return
        }
        guard !isHidden else { return }
        items = NoteSearch.filter(NoteCenter.shared.summaries, query: searchField.stringValue, now: Date())
        tableView.reloadData()
        highlightCurrent()
        let hasQuery = !searchField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        emptyLabel.stringValue = hasQuery ? "검색 결과 없음" : "노트가 없습니다"
        emptyLabel.isHidden = !items.isEmpty
    }

    func highlightCurrent() {
        guard let path = controller?.note.fileURL?.standardizedFileURL.path,
              let row = items.firstIndex(where: { $0.id == path }) else {
            tableView.deselectAll(nil)
            return
        }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    @objc private func searchChanged(_ sender: Any?) {
        reload()
    }

    @objc private func showTagMenu(_ sender: NSButton) {
        let menu = NSMenu()
        let tags = NoteTags.allTags(in: NoteCenter.shared.summaries)
        if tags.isEmpty {
            let none = menu.addItem(withTitle: "태그가 없습니다. 본문에 #태그 를 써 보세요", action: nil, keyEquivalent: "")
            none.isEnabled = false
        }
        for tag in tags {
            let item = menu.addItem(withTitle: "#\(tag.name)", action: #selector(pickTag(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tag.name
            let count = NSAttributedString(string: "  \(tag.count)", attributes: [.foregroundColor: Theme.secondaryText,
                                                                                .font: NSFont.systemFont(ofSize: 11)])
            let title = NSMutableAttributedString(string: "#\(tag.name)", attributes: [.font: NSFont.menuFont(ofSize: 0)])
            title.append(count)
            item.attributedTitle = title
        }
        if !searchField.stringValue.isEmpty {
            menu.addItem(.separator())
            menu.addItem(withTitle: "검색어 지우기", action: #selector(clearSearch(_:)), keyEquivalent: "").target = self
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    @objc private func pickTag(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        filter(byTag: name)
    }

    /// 검색창을 `#태그` 하나로 바꾼다.
    func filter(byTag name: String) {
        searchField.stringValue = "#\(name)"
        reload()
    }

    @objc private func clearSearch(_ sender: Any?) {
        searchField.stringValue = ""
        reload()
    }

    /// 자가 시험용: 지금 목록에 보이는 노트 제목들.
    var visibleTitles: [String] { items.map(\.displayTitle) }

    func focusSearch() {
        window?.makeFirstResponder(searchField)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        SidebarRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("NoteRowCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NoteRowCell) ?? NoteRowCell()
        cell.identifier = id
        cell.configure(items[row], now: Date())
        cell.titleField.delegate = self
        return cell
    }

    // MARK: - 누르기

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < items.count, renaming == nil else { return }
        pendingOpen?.cancel()
        let summary = items[row]
        // 두 번 누르기(제목 바꾸기)와 구분하려고 아주 잠깐 기다렸다가 연다.
        let work = DispatchWorkItem { [weak self] in
            self?.open(summary)
        }
        pendingOpen = work
        DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 0.28), execute: work)
    }

    @objc private func rowDoubleClicked() {
        pendingOpen?.cancel()
        pendingOpen = nil
        let row = tableView.clickedRow
        guard row >= 0, row < items.count else { return }
        beginRename(row: row)
    }

    private func openSelected(forceNewWindow: Bool) {
        let row = tableView.selectedRow
        guard row >= 0, row < items.count else { return }
        open(items[row], forceNewWindow: forceNewWindow)
    }

    /// 노트를 열고 사이드바를 닫는다(사이드바는 편집기를 덮고 있어서 고른 뒤에는 비켜 준다).
    private func open(_ summary: NoteSummary, forceNewWindow: Bool = false) {
        NoteCenter.shared.open(summary, from: controller, forceNewWindow: forceNewWindow)
        highlightCurrent()
        controller?.setSidebar(visible: false)
    }

    private func trashSelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < items.count else { return }
        NoteCenter.shared.trash(items[row].url)
    }

    // MARK: - 제목 바꾸기

    private func beginRename(row: Int) {
        guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NoteRowCell else { return }
        renaming = (row, items[row].url)
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        cell.beginEditing(title: items[row].title)
        window?.makeFirstResponder(cell.titleField)
        cell.titleField.currentEditor()?.selectAll(nil)
    }

    private func endRename(commit: Bool) {
        guard let current = renaming else { return }
        renaming = nil
        let cell = tableView.view(atColumn: 0, row: current.row, makeIfNecessary: false) as? NoteRowCell
        let newTitle = cell?.titleField.stringValue ?? ""
        cell?.endEditing()
        if commit, current.row < items.count, newTitle != items[current.row].title {
            NoteCenter.shared.rename(current.url, to: newTitle)
        } else {
            reload()
        }
        if reloadDeferred {
            reloadDeferred = false
            reload()
        }
        window?.makeFirstResponder(tableView)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field !== searchField, renaming != nil else { return }
        endRename(commit: true)
    }

    func controlTextDidChange(_ obj: Notification) {
        if (obj.object as? NSSearchField) === searchField { reload() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if control === searchField {
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)):
                if textView.hasMarkedText() { return false }
                if searchField.stringValue.isEmpty {
                    if let window = window as? NoteWindow { window.escapePressed(nil) } else { window?.performClose(nil) }
                } else {
                    searchField.stringValue = ""
                    reload()
                }
                return true
            case #selector(NSResponder.insertNewline(_:)):
                if !items.isEmpty { open(items[0]) }
                return true
            case #selector(NSResponder.moveDown(_:)):
                if !items.isEmpty {
                    window?.makeFirstResponder(tableView)
                    tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                }
                return true
            default:
                return false
            }
        }
        // 제목 바꾸는 칸
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            if textView.hasMarkedText() { return false }
            endRename(commit: false)
            return true
        }
        return false
    }

    // MARK: - 오른쪽 클릭 메뉴

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard row >= 0, row < items.count else { return }
        menu.addItem(withTitle: "열기", action: #selector(menuOpen(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "새 창에서 열기", action: #selector(menuOpenNewWindow(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "제목 바꾸기", action: #selector(menuRename(_:)), keyEquivalent: "").target = self
        let pinTitle = items[row].pinned ? "고정 풀기" : "맨 위에 고정"
        menu.addItem(withTitle: pinTitle, action: #selector(menuTogglePin(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Finder에서 보기", action: #selector(menuReveal(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "휴지통으로 이동", action: #selector(menuTrash(_:)), keyEquivalent: "").target = self
        for item in menu.items { item.tag = row }
    }

    @objc private func menuOpen(_ sender: NSMenuItem) {
        guard sender.tag < items.count else { return }
        open(items[sender.tag])
    }

    @objc private func menuOpenNewWindow(_ sender: NSMenuItem) {
        guard sender.tag < items.count else { return }
        open(items[sender.tag], forceNewWindow: true)
    }

    @objc private func menuRename(_ sender: NSMenuItem) {
        guard sender.tag < items.count else { return }
        beginRename(row: sender.tag)
    }

    @objc private func menuTogglePin(_ sender: NSMenuItem) {
        guard sender.tag < items.count else { return }
        NoteCenter.shared.setPinned(!items[sender.tag].pinned, for: items[sender.tag].url)
    }

    @objc private func menuReveal(_ sender: NSMenuItem) {
        guard sender.tag < items.count else { return }
        NoteCenter.shared.revealInFinder(items[sender.tag].url)
    }

    @objc private func menuTrash(_ sender: NSMenuItem) {
        guard sender.tag < items.count else { return }
        NoteCenter.shared.trash(items[sender.tag].url)
    }
}

/// Return 으로 열기, ⌘⌫ 로 휴지통.
final class SidebarTableView: NSTableView {
    var onReturn: (() -> Void)?
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
            return
        }
        if event.keyCode == 51, event.modifierFlags.contains(.command) {
            onDelete?()
            return
        }
        super.keyDown(with: event)
    }
}

final class SidebarRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        Theme.rowSelection.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 0), xRadius: 6, yRadius: 6).fill()
    }

    override var isEmphasized: Bool {
        get { false }
        set {}
    }
}

/// 목록 한 줄: 위는 제목(없으면 첫 줄), 아래는 날짜 · 첫 줄.
final class NoteRowCell: NSTableCellView {
    let titleField = NSTextField(labelWithString: "")
    private let subtitleField = NSTextField(labelWithString: "")
    /// 고정한 노트는 압정, 그림 노트는 붓 모양을 제목 오른쪽에 둔다.
    private let badge = NSImageView()
    private var isTitled = false

    init() {
        super.init(frame: .zero)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.cell?.truncatesLastVisibleLine = true
        titleField.maximumNumberOfLines = 1
        subtitleField.font = .systemFont(ofSize: 11)
        subtitleField.textColor = Theme.secondaryText
        subtitleField.lineBreakMode = .byTruncatingTail
        subtitleField.maximumNumberOfLines = 1
        let stack = NSStackView(views: [titleField, subtitleField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.contentTintColor = Theme.secondaryText
        addSubview(badge)
        NSLayoutConstraint.activate([
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            badge.centerYAnchor.constraint(equalTo: titleField.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 12),
            badge.heightAnchor.constraint(equalToConstant: 12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: badge.leadingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            subtitleField.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ summary: NoteSummary, now: Date) {
        isTitled = !summary.title.isEmpty
        titleField.stringValue = summary.displayTitle
        titleField.font = .systemFont(ofSize: 12.5, weight: isTitled ? .semibold : .regular)
        titleField.textColor = isTitled ? Theme.strongText : Theme.text
        subtitleField.stringValue = summary.subtitle(now: now)
        let symbol = summary.pinned ? "pin.fill" : (summary.format == .drawing ? "scribble" : nil)
        badge.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .regular))
        badge.contentTintColor = summary.pinned ? Theme.accent : Theme.secondaryText
        badge.isHidden = symbol == nil
        let pinned = summary.pinned ? "고정됨, " : ""
        setAccessibilityLabel("\(pinned)\(summary.displayTitle), \(summary.subtitle(now: now))")
    }

    func beginEditing(title: String) {
        titleField.isEditable = true
        titleField.isSelectable = true
        titleField.isBordered = false
        titleField.drawsBackground = true
        titleField.backgroundColor = NSColor(hex: 0x0F0F10)
        titleField.focusRingType = .default
        titleField.placeholderString = "제목 없음"
        titleField.stringValue = title
        titleField.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleField.textColor = Theme.strongText
    }

    func endEditing() {
        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.drawsBackground = false
        titleField.placeholderString = nil
    }
}

/// 사이드바 오른쪽 가장자리의 손잡이. 끌면 폭이 바뀌고, 두 번 누르면 기본 폭으로 돌아간다.
final class SidebarResizeHandle: NSView {
    /// 끄는 동안 계속 부른다: 누른 순간부터 가로로 움직인 거리.
    var onDrag: ((CGFloat) -> Void)?
    var onBegin: (() -> Void)?
    var onEnd: (() -> Void)?
    var onReset: (() -> Void)?

    private var startX: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel("사이드바 폭")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // 사이드바가 편집기 위에 겹쳐 있어서 커서 영역 대신 추적 영역으로 커서를 바꾼다(편집기의 I 자 커서에 지지 않게).
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }

    /// 다른 앱을 보다가 와서도 첫 클릭부터 바로 끌 수 있게.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.resizeLeftRight.set()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onReset?()
            return
        }
        startX = event.locationInWindow.x
        onBegin?()
    }

    override func mouseDragged(with event: NSEvent) {
        NSCursor.resizeLeftRight.set()
        onDrag?(event.locationInWindow.x - startX)
    }

    override func mouseUp(with event: NSEvent) {
        if event.clickCount < 2 { onEnd?() }
    }
}
