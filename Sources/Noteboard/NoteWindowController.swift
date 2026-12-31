import AppKit
import WebKit
import NoteboardCore

/// Esc 로 닫히는 노트 창. 사이드바가 열려 있으면 Esc 는 사이드바만 닫는다.
final class NoteWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        escapePressed(sender)
    }

    func escapePressed(_ sender: Any?) {
        if let controller = windowController as? NoteWindowController, controller.isSidebarVisible {
            controller.setSidebar(visible: false)
            return
        }
        performClose(sender)
    }
}

/// 노트 창 하나: 제목 표시줄 버튼, 사이드바, 편집기(줄 번호), 미리보기.
final class NoteWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate, TabStripViewDelegate {
    private(set) var note: NoteDocument

    private let sidebar: SidebarView
    private let editorContainer = NSView()
    private let scrollView = NSScrollView()
    private let textView: EditorTextView
    private let ruler: LineNumberRulerView
    private let styler = MarkdownStyler()
    private var preview: PreviewView?

    private(set) var isSidebarVisible = false
    private(set) var isPreviewing = false
    private(set) var isFloating = false
    private var discarded = false
    private var saveWork: DispatchWorkItem?
    private var sidebarLeading: NSLayoutConstraint!
    private var sidebarWidthConstraint: NSLayoutConstraint!
    private var dragStartWidth: CGFloat = 0
    private var outsideClickMonitor: Any?
    private var editorTrailingToRoot: NSLayoutConstraint!
    private var drawingConstraints: [NSLayoutConstraint] = []
    /// 그림판 폭 = 글 폭 × 비율. 경계선을 끌면 새로 만든다.
    private var drawingRatioConstraint: NSLayoutConstraint?
    private var splitHandle: SplitHandleView?
    /// 창 안에서 글과 반씩 나눠 쓰는 그림판. 처음 열 때 만든다.
    private(set) var drawingPanel: DrawingPanelView?
    private(set) var isDrawingVisible = false
    private var drawingSaver: DrawingAutosaver?
    /// 마지막으로 읽거나 쓴 그림 파일의 수정 시각(다른 프로그램이 고쳤는지 볼 때).
    private var drawingModified: Date?
    private var drawingButton: NSButton!
    private var observers: [NSObjectProtocol] = []

    private var sidebarButton: NSButton!
    private var formatButton: NSButton!
    private var previewButton: NSButton!
    private var pinButton: NSButton!
    private let tabStrip = TabStripView()
    private var tabStripHeight: NSLayoutConstraint!
    private var tabStripLeading: NSLayoutConstraint!
    /// 탭 막대 왼쪽 여백(신호등 + 사이드바 버튼).
    private static let tabStripInset: CGFloat = 106
    private var groupPopover: NSPopover?
    /// 이 노트가 들어 있는 창의 탭 묶음. 탭이 하나여도 있다. 창이 닫히면 nil.
    var tabSet: NoteTabSet?

    init(note: NoteDocument) {
        self.note = note

        let window = NoteWindow(contentRect: NSRect(x: 0, y: 0, width: 378, height: 245),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.background
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = WindowGeometry.minimumSize
        // 탭은 macOS 기본 탭(아래 줄 막대) 대신 제목 자리에 직접 그린다(TabStripView, NoteTabSet).
        window.tabbingMode = .disallowed
        window.titleVisibility = .hidden
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        // TextKit 1 로 직접 쌓는다(줄 번호 계산이 줄 조각 단위라서).
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 4
        layoutManager.addTextContainer(container)
        textView = EditorTextView(frame: .zero, textContainer: container)

        scrollView.documentView = textView
        ruler = LineNumberRulerView(textView: textView, scrollView: scrollView)
        sidebar = SidebarView()

        super.init(window: window)
        window.delegate = self
        sidebar.controller = self
        tabSet = NoteTabSet(first: self)

        buildEditor(storage: storage)
        buildLayout(in: window)
        buildTitlebar(in: window)

        setFloating(Preferences.shared.newWindowsFloat)
        applyFontSize()
        apply(note)

        observers.append(NotificationCenter.default.addObserver(forName: .preferencesChanged, object: nil, queue: .main) { [weak self] _ in
            // 글자 크기 말고 다른 설정이 바뀌었으면 다시 칠할 것이 없다.
            guard let self, self.styler.fontSize != CGFloat(Preferences.shared.fontSize) else { return }
            self.applyFontSize()
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                                object: scrollView.contentView, queue: .main) { [weak self] _ in
            self?.ruler.needsDisplay = true
        })
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
    }

    // MARK: - 화면 만들기

    private func buildEditor(storage: NSTextStorage) {
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.drawsBackground = true
        textView.backgroundColor = Theme.background
        textView.insertionPointColor = Theme.accent
        textView.textColor = Theme.text
        textView.selectedTextAttributes = [.backgroundColor: Theme.accent.withAlphaComponent(0.32)]
        textView.textContainerInset = NSSize(width: 4, height: 4)
        textView.delegate = self
        textView.lineNumberRuler = ruler
        textView.onBookmarksChanged = { [weak self] in self?.persistBookmarks() }
        textView.setAccessibilityLabel("노트 내용")
        textView.noteSummaries = { NoteCenter.shared.summaries }
        textView.onOpenWikiLink = { [weak self] title in NoteCenter.shared.openNote(titled: title, from: self) }

        styler.textView = textView
        styler.onEdit = { [weak textView] range, delta in textView?.textEdited(range, delta: delta) }
        storage.delegate = styler

        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Theme.background
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        scrollView.automaticallyAdjustsContentInsets = false
        // ⌘F 찾기 막대를 아래에 붙인다. 위에 두면 막대가 열리고 닫힐 때마다 글 전체가 아래위로 밀린다.
        scrollView.findBarPosition = .belowContent
    }

    private func buildLayout(in window: NSWindow) {
        guard let root = window.contentView else { return }
        let contentTop = (window.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? root.topAnchor
        // 사이드바는 편집기 위에 겹쳐 연다(창 크기·글 위치·줄바꿈이 그대로). 그래서 편집기보다 나중에 붙인다.
        sidebar.isHidden = true
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 2, height: 0)
        sidebar.shadow = shadow
        for v in [editorContainer, sidebar] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        editorContainer.addSubview(scrollView)

        // 탭 막대: 제목 표시줄 한 줄, 왼쪽 신호등·사이드바 버튼과 오른쪽 버튼 사이.
        tabStrip.delegate = self
        tabStrip.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tabStrip)
        tabStripHeight = tabStrip.heightAnchor.constraint(equalToConstant: 28)
        tabStripLeading = tabStrip.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.tabStripInset)
        // 창이 좁은데 사이드바까지 열리면 왼쪽 여백보다 막대 폭(0 이상)을 지킨다.
        tabStripLeading.priority = .defaultHigh
        tabStrip.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        NSLayoutConstraint.activate([
            tabStrip.topAnchor.constraint(equalTo: root.topAnchor),
            tabStripHeight,
            tabStripLeading,
            tabStrip.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -134),
        ])

        let width = Preferences.shared.sidebarWidth
        sidebarLeading = sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: -width)
        // 정한 폭은 지키되, 창이 좁으면 편집기가 조금은 보이게 줄인다.
        sidebarWidthConstraint = sidebar.widthAnchor.constraint(equalToConstant: width)
        sidebarWidthConstraint.priority = .defaultHigh
        editorTrailingToRoot = editorContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        NSLayoutConstraint.activate([
            sidebarLeading,
            // 제목 표시줄(탭 막대 포함) 아래에서 시작한다. 위로 올리면 경계선이 탭 막대를 가로지른다.
            sidebar.topAnchor.constraint(equalTo: contentTop),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebarWidthConstraint,
            sidebar.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -40),

            editorContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            editorContainer.topAnchor.constraint(equalTo: contentTop),
            editorTrailingToRoot,
            editorContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            scrollView.leadingAnchor.constraint(equalTo: editorContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: editorContainer.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: editorContainer.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: editorContainer.bottomAnchor),
        ])
        sidebar.attachSearchTop(to: contentTop)

        let handle = sidebar.resizeHandle
        handle.onBegin = { [weak self] in
            guard let self else { return }
            self.dragStartWidth = self.sidebar.frame.width
        }
        handle.onDrag = { [weak self] dx in
            guard let self, let root = self.window?.contentView else { return }
            // 창이 좁아 더 못 넓히는 만큼은 폭 값에 넣지 않는다(저장되는 폭이 화면과 같게).
            self.setSidebarWidth(min(self.dragStartWidth + dx, root.bounds.width - 40), save: false)
        }
        handle.onEnd = { [weak self] in
            guard let self else { return }
            Preferences.shared.sidebarWidth = self.sidebarWidthConstraint.constant
        }
        handle.onReset = { [weak self] in
            self?.setSidebarWidth(WindowGeometry.sidebarWidth, save: true)
        }
    }

    /// 사이드바 폭을 바꾼다(허용 범위로 자른다). save 면 다음 창에도 쓰게 저장한다.
    func setSidebarWidth(_ width: CGFloat, save: Bool) {
        let clamped = WindowGeometry.clampedSidebarWidth(width)
        sidebarWidthConstraint.constant = clamped
        if !isSidebarVisible { sidebarLeading.constant = -clamped }
        if save { Preferences.shared.sidebarWidth = clamped }
    }

    var sidebarWidth: CGFloat { sidebarWidthConstraint.constant }

    private func symbolButton(_ symbol: String, label: String, action: Selector) -> NSButton {
        .symbol(symbol, label: label, width: 24, target: self, action: action)
    }

    private func accessory(_ views: [NSView], attribute: NSLayoutConstraint.Attribute, width: CGFloat) -> NSTitlebarAccessoryViewController {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 4
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 0, left: attribute == .leading ? 2 : 0, bottom: 0, right: attribute == .trailing ? 6 : 0)
        stack.frame = NSRect(x: 0, y: 0, width: width, height: 28)
        let vc = NSTitlebarAccessoryViewController()
        vc.view = stack
        vc.layoutAttribute = attribute
        return vc
    }

    private func buildTitlebar(in window: NSWindow) {
        sidebarButton = symbolButton("sidebar.left", label: "사이드바", action: #selector(toggleNoteSidebar(_:)))
        previewButton = symbolButton("eye", label: "미리보기", action: #selector(toggleNotePreview(_:)))
        pinButton = symbolButton("pin", label: "항상 위에", action: #selector(toggleFloating(_:)))
        drawingButton = symbolButton("scribble", label: "그림판", action: #selector(toggleDrawingPanel(_:)))

        formatButton = NSButton(title: "MD", target: self, action: #selector(toggleNoteFormat(_:)))
        formatButton.isBordered = false
        formatButton.wantsLayer = true
        formatButton.layer?.cornerRadius = 4
        formatButton.layer?.borderWidth = 1
        formatButton.layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        formatButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            formatButton.widthAnchor.constraint(equalToConstant: 32),
            formatButton.heightAnchor.constraint(equalToConstant: 18),
        ])

        window.addTitlebarAccessoryViewController(accessory([sidebarButton], attribute: .leading, width: 30))
        window.addTitlebarAccessoryViewController(accessory([formatButton, previewButton, drawingButton, pinButton], attribute: .trailing, width: 126))
        updateToolTips()
        let barHeight = window.frame.height - window.contentLayoutRect.height
        if barHeight > 0 { tabStripHeight.constant = barHeight }
    }

    /// 제목 표시줄 버튼 말풍선에 단축키를 붙인다. 설정에서 단축키를 바꾸면 다시 부른다.
    func updateToolTips() {
        guard sidebarButton != nil else { return }
        let shortcut = { (action: ShortcutAction) in Preferences.shared.shortcut(action).display }
        sidebarButton.toolTip = ShortcutGuide.tip("사이드바", keys: shortcut(.toggleSidebar))
        previewButton.toolTip = ShortcutGuide.tip("미리보기", keys: shortcut(.togglePreview))
        pinButton.toolTip = ShortcutGuide.tip("항상 위에", keys: shortcut(.toggleFloating))
        drawingButton.toolTip = ShortcutGuide.tip("그림판", keys: ShortcutGuide.drawingKeys)
        formatButton.toolTip = ShortcutGuide.tip("포맷 바꾸기 (마크다운 / 텍스트)", keys: ShortcutGuide.formatKeys)
    }

    // MARK: - 노트 내용

    private func apply(_ doc: NoteDocument) {
        textView.format = doc.format
        styler.format = doc.format
        replaceText(with: doc.text)
        // 파일에서 연 노트는 맨 위부터 보여 준다. 끝으로 갔다 오면 글 전체의 줄 자리를 먼저 계산하느라 느리다.
        let caret = NSRange(location: doc.fileURL == nil ? textView.liveText.length : 0, length: 0)
        textView.setSelectedRange(caret)
        textView.scrollRangeToVisible(caret)
        loadBookmarks()
        updateTitle()
        updateButtons()
    }

    /// 글 전체를 바꾼다. 글이 바뀌면 꾸밈은 `styler` 가 바로 입힌다.
    private func replaceText(with text: String) {
        textView.string = text
        // 옛 글의 실행 취소 기록은 새 글과 자리가 맞지 않는다. 남겨 두면 되돌릴 때 글이 엉킨다.
        textView.breakUndoCoalescing()
        textView.undoManager?.removeAllActions()
        // 원래도 비어 있었으면 바뀐 글자가 없어 꾸미는 쪽이 불리지 않는다(포맷만 바뀐 경우).
        if text.isEmpty, let storage = textView.textStorage { styler.restyle(storage) }
        ruler.linesChanged()
    }

    // MARK: - 줄 북마크

    /// 파일 속성에 지금 적혀 있는 북마크. 바뀐 게 없으면 다시 쓰지 않으려고 기억해 둔다.
    private var storedBookmarks: Set<Int> = []

    private func loadBookmarks() {
        let lines = textView.lineIndex.count
        let stored = note.fileURL.map { NoteLibrary(folder: $0.deletingLastPathComponent()).bookmarks(for: $0) } ?? []
        storedBookmarks = stored
        textView.bookmarks = stored.filter { $0 < lines }
    }

    /// 북마크를 파일 속성에 적는다. 파일이 아직 없는 새 노트는 처음 저장할 때 적는다.
    private func persistBookmarks() {
        guard let url = note.fileURL, textView.bookmarks != storedBookmarks,
              FileManager.default.fileExists(atPath: url.path) else { return }
        NoteLibrary(folder: url.deletingLastPathComponent()).setBookmarks(textView.bookmarks, for: url)
        storedBookmarks = textView.bookmarks
    }

    /// 이 창에 다른 노트를 열어도 잃는 것이 없는지. 저장하지 못한 그림이 있으면 새로 열어야 한다.
    func canBeReused() -> Bool {
        saveDrawingNow()
        return note.isPristine && !hasUnsaved
    }

    /// 비어 있는 이 창에 사이드바에서 고른 노트를 연다(`canBeReused` 일 때만).
    func load(_ doc: NoteDocument) {
        saveWork?.cancel()
        // 그렸다 되돌린 것처럼 저장할 것 없이 남은 "고침" 표시를 지운다. 남으면 새 노트의 그림을 읽지 않고 빈 그림으로 덮어쓴다.
        drawingSaver?.discard()
        if isPreviewing { setPreview(false) }
        note = doc
        apply(doc)
        sidebar.highlightCurrent()
        // 그림이 붙은 노트면 그림판을 열고, 아니면 닫는다.
        let hasDrawing = attachedDrawingURL != nil
        if hasDrawing || isDrawingVisible {
            drawingPanel?.canvas.reset()
            drawingModified = nil
            setDrawingPanel(visible: hasDrawing)
            // 그림판이 이미 열려 있었으면 위에서 읽지 않는다.
            checkExternalDrawingChange()
        }
    }

    /// 다시 켤 때 되살릴 이 노트의 상태.
    var sessionTab: SessionState.Tab {
        .init(cursor: textView.selectedRange().location, previewing: isPreviewing, drawingVisible: isDrawingVisible)
    }

    /// 저장해 둔 상태로 되돌린다. 창 크기를 정한 다음에 부른다(커서 자리로 스크롤하려면 줄바꿈이 정해져야 한다).
    func restore(_ tab: SessionState.Tab) {
        if tab.drawingVisible { setDrawingPanel(visible: true) }
        window?.layoutIfNeeded()
        let cursor = NSRange(location: min(max(tab.cursor, 0), (textView.string as NSString).length), length: 0)
        textView.setSelectedRange(cursor)
        textView.scrollRangeToVisible(cursor)
        if tab.previewing, note.format == .markdown { setPreview(true) }
    }

    private func updateTitle() {
        let title = note.displayTitle
        guard window?.title != title || tabStrip.tabs.isEmpty else { return }
        window?.title = title
        if let tabSet { tabSet.refresh() } else { refreshTabStrip() }
    }

    private func updateButtons() {
        formatButton.attributedTitle = NSAttributedString(string: note.format.badge, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: Theme.buttonIdle,
            .kern: 0.3,
        ])
        formatButton.setAccessibilityLabel("포맷: \(note.format.displayName)")
        previewButton.isEnabled = note.format == .markdown
        previewButton.alphaValue = note.format == .markdown ? 1 : 0.3
        tint(previewButton, on: isPreviewing)
        tint(pinButton, on: isFloating)
        tint(drawingButton, on: isDrawingVisible)
        tint(sidebarButton, on: isSidebarVisible, color: Theme.currentLineNumber)
        pinButton.image = NSImage.symbol(isFloating ? "pin.fill" : "pin", size: 12, label: "항상 위에")
    }

    private func tint(_ button: NSButton, on: Bool, color: NSColor = Theme.accent) {
        button.contentTintColor = on ? color : Theme.buttonIdle
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.layer?.backgroundColor = on ? color.withAlphaComponent(0.13).cgColor : NSColor.clear.cgColor
    }

    private func applyFontSize() {
        let size = CGFloat(Preferences.shared.fontSize)
        styler.fontSize = size
        // 글이 있으면 아래에서 통째로 다시 칠하므로 글꼴을 두 번 입히지 않는다.
        if textView.liveText.length == 0 { textView.font = Theme.editorFont(size) }
        textView.placeholderFont = Theme.editorFont(size)
        ruler.textFont = Theme.editorFont(size)
        if let storage = textView.textStorage { styler.restyle(storage) }
        if isPreviewing { preview?.show(markdown: textView.string, fontSize: size) }
    }

    func textDidChange(_ notification: Notification) {
        note.text = textView.string
        ruler.linesChanged()
        updateTitle()
        scheduleSave()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.discarded else { return }
            NoteCenter.shared.save(self.note)
            self.window?.isDocumentEdited = self.note.hasUnsavedText
            self.updateTitle()
            if self.isSidebarVisible { self.sidebar.highlightCurrent() }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        guard !discarded else { return }
        if textView.hasMarkedText() { textView.unmarkText() }
        note.text = textView.string
        NoteCenter.shared.save(note)
        persistBookmarks()
        saveDrawingNow()
        // 저장하지 못했으면 닫기 단추에 점이 보인다(macOS 의 "저장 안 됨" 표시).
        window?.isDocumentEdited = hasUnsaved
    }

    /// 저장하지 않으면 사라질 글이나 그림이 있는지.
    var hasUnsaved: Bool { !discarded && (note.hasUnsavedText || drawingSaver?.hasUnsaved == true) }

    /// 마지막 내용을 저장한다. 저장하지 못했으면 알리고, 그래도 닫겠다고 할 때만 true.
    private func canClose() -> Bool {
        saveNow()
        guard hasUnsaved else { return true }
        guard NoteCenter.shared.confirmLosing(note.displayTitle) else { return false }
        discarded = true
        return true
    }

    /// 탭 닫기처럼 코드로 닫을 때. 저장하지 못한 글이 있어 닫지 않았으면 false.
    @discardableResult
    func closeUnlessUnsaved() -> Bool {
        guard canClose() else { return false }
        window?.close()
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { canClose() }

    // MARK: - 그림판 패널

    /// 이 노트에 붙은 그림 파일(있을 때만).
    var attachedDrawingURL: URL? {
        note.fileURL.flatMap { NoteLibrary(folder: $0.deletingLastPathComponent()).attachedDrawing(for: $0) }
    }

    /// 그림판을 열고 닫는다. 창 크기는 그대로 두고, 글 자리를 글과 그림판이 반씩 나눠 쓴다.
    func setDrawingPanel(visible: Bool) {
        guard let window, let root = window.contentView else { return }
        if visible == isDrawingVisible { return }
        if !visible { saveDrawingNow() }
        let panel = drawingPanel ?? makeDrawingPanel(in: root)
        isDrawingVisible = visible
        panel.isHidden = !visible
        splitHandle?.isHidden = !visible
        editorTrailingToRoot.isActive = !visible
        if visible { NSLayoutConstraint.activate(drawingConstraints) } else { NSLayoutConstraint.deactivate(drawingConstraints) }
        updateMinSize()
        // 글과 그림판의 최소 폭이 안 들어갈 만큼 좁게 줄여 둔 창만 그만큼 넓힌다(기본 크기에서는 그대로).
        if visible, window.frame.width < window.minSize.width {
            var frame = window.frame
            frame.size.width = window.minSize.width
            let screen = window.screen?.visibleFrame ?? frame
            if frame.maxX > screen.maxX { frame.origin.x = max(screen.minX, screen.maxX - frame.width) }
            window.setFrame(frame, display: true)
        }
        window.layoutIfNeeded()
        if visible {
            panel.canvas.ensureCanvas(covering: panel.canvas.bounds.size)
            checkExternalDrawingChange()
        } else if window.firstResponder === panel.canvas {
            window.makeFirstResponder(isPreviewing ? preview : textView)
        }
        updateButtons()
    }

    private func makeDrawingPanel(in root: NSView) -> DrawingPanelView {
        let panel = DrawingPanelView()
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.isHidden = true
        let border = NSView()
        border.wantsLayer = true
        border.layer?.backgroundColor = Theme.separator.cgColor
        border.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(border)
        // 사이드바는 겹쳐 열리므로 그림판보다 위에 있어야 한다.
        root.addSubview(panel, positioned: .below, relativeTo: sidebar)
        let contentTop = (window?.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? root.topAnchor
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: contentTop),
            panel.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            panel.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            border.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            border.topAnchor.constraint(equalTo: panel.topAnchor),
            border.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            border.widthAnchor.constraint(equalToConstant: 1),
        ])
        // 열려 있을 때만: 글 영역 오른쪽 = 그림판 왼쪽. 둘 다 최소 폭은 지키고, 그 안에서 비율대로 나눈다.
        drawingConstraints = [
            editorContainer.trailingAnchor.constraint(equalTo: panel.leadingAnchor),
            panel.widthAnchor.constraint(greaterThanOrEqualToConstant: WindowGeometry.drawingMinimumWidth),
            editorContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: WindowGeometry.textMinimumWidthBesideDrawing),
        ]
        // 경계선: 끌어서 그림판 폭을 바꾼다. 두 번 누르면 반반으로.
        let handle = SplitHandleView()
        handle.translatesAutoresizingMaskIntoConstraints = false
        handle.isHidden = true
        root.addSubview(handle, positioned: .below, relativeTo: sidebar)
        NSLayoutConstraint.activate([
            handle.centerXAnchor.constraint(equalTo: panel.leadingAnchor),
            handle.topAnchor.constraint(equalTo: panel.topAnchor),
            handle.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            handle.widthAnchor.constraint(equalToConstant: 8),
        ])
        handle.onDrag = { [weak self] x in self?.dragDivider(toX: x) }
        handle.onDoubleClick = { [weak self] in self?.setDrawingRatio(0.5) }
        splitHandle = handle
        drawingSaver = DrawingAutosaver(canvas: panel.canvas, canSave: { [weak self, weak canvas = panel.canvas] in
            guard let self, let canvas, !self.discarded else { return false }
            // 아무것도 안 그린 새 노트는 파일을 만들지 않는다.
            return self.note.fileURL != nil || canvas.hasContent
        }, store: { [weak self] in self?.storeDrawing($0) ?? false })
        drawingPanel = panel
        applyDrawingRatio(Preferences.shared.drawingRatio, panel: panel)
        return panel
    }

    /// 지금 그림판 비율(그림판 폭 / 글 + 그림판 폭).
    private(set) var drawingRatio: CGFloat = 0.5

    private func applyDrawingRatio(_ ratio: CGFloat, panel: DrawingPanelView) {
        drawingRatio = ratio
        drawingRatioConstraint?.isActive = false
        let c = panel.widthAnchor.constraint(equalTo: editorContainer.widthAnchor, multiplier: ratio / (1 - ratio))
        // 최소 폭보다는 약하게: 창이 좁으면 최소 폭이 이긴다.
        c.priority = .defaultHigh
        drawingRatioConstraint = c
        if let index = drawingConstraints.firstIndex(where: { $0.firstAttribute == .width && $0.relation == .equal }) {
            drawingConstraints.remove(at: index)
        }
        drawingConstraints.append(c)
        if isDrawingVisible { c.isActive = true }
    }

    /// 그림판 비율을 바꾸고 기억한다.
    func setDrawingRatio(_ ratio: CGFloat) {
        guard let panel = drawingPanel else { return }
        let area = editorContainer.frame.width + (isDrawingVisible ? panel.frame.width : 0)
        let clamped = area > 0 ? WindowGeometry.drawingRatio(drawingWidth: area * ratio, areaWidth: area) : ratio
        if abs(clamped - drawingRatio) > 0.0001 { applyDrawingRatio(clamped, panel: panel) }
        if Preferences.shared.drawingRatio != clamped { Preferences.shared.drawingRatio = clamped }
        window?.layoutIfNeeded()
        panel.canvas.ensureCanvas(covering: panel.canvas.bounds.size)
    }

    /// 경계선을 창 안의 x 위치(root 좌표)로 끌었을 때.
    private func dragDivider(toX x: CGFloat) {
        guard let root = window?.contentView else { return }
        let start = editorContainer.frame.minX
        let area = root.bounds.maxX - start
        setDrawingRatio(WindowGeometry.drawingRatio(drawingWidth: root.bounds.maxX - x, areaWidth: area))
    }

    private func updateMinSize() {
        window?.minSize = NSSize(
            width: (isDrawingVisible
                        ? max(WindowGeometry.minimumSize.width, WindowGeometry.drawingMinimumWidth + WindowGeometry.textMinimumWidthBesideDrawing)
                        : WindowGeometry.minimumSize.width),
            height: WindowGeometry.minimumSize.height)
    }

    /// 그림을 노트 옆 PNG 로 저장한다. 노트 파일이 아직 없으면 같이 만든다.
    private func storeDrawing(_ data: Data) -> Bool {
        guard let modified = NoteCenter.shared.saveAttachedDrawing(data, for: self) else { return false }
        drawingModified = modified
        updateTitle()
        return true
    }

    func saveDrawingNow() { drawingSaver?.saveNow() }

    /// 다른 편집기에서 파일을 고쳤으면(그리고 여기서 고친 게 없으면) 다시 읽는다.
    func checkExternalChange() {
        if NoteCenter.shared.followRename(note) { documentRenamed() }
        checkExternalDrawingChange()
        guard let url = note.fileURL, !note.isDirty, !textView.hasMarkedText(),
              FileManager.default.fileExists(atPath: url.path) else { return }
        let library = NoteLibrary(folder: url.deletingLastPathComponent())
        let modified = library.modificationDate(of: url)
        guard modified != note.knownModificationDate, let text = try? library.read(url) else { return }
        if text == note.text {
            // 내용은 같아도 파일을 새로 만들어 바꿔 넣었을 수 있어 파일 번호도 다시 적는다.
            note.markSaved(modificationDate: modified)
            return
        }
        let selection = textView.selectedRange()
        note.replaceFromDisk(text, modificationDate: modified)
        replaceText(with: text)
        textView.setSelectedRange(NSRange(location: min(selection.location, textView.liveText.length), length: 0))
        loadBookmarks()
        updateTitle()
        if isPreviewing { preview?.show(markdown: text, fontSize: CGFloat(Preferences.shared.fontSize)) }
    }

    /// 다른 노트에서 보낸 글을 끝에 붙이고 저장한다(실행 취소 가능). 저장하지 못하면 붙이기 전으로 돌려놓고 false.
    func appendAndSave(_ text: String) -> Bool {
        if textView.hasMarkedText() { textView.unmarkText() }
        // 먼저 저장하고 밖에서 바뀐 글을 읽어 둔다. 옛 글에 붙였다가 되돌리면 나중에 밖의 글을 덮어쓰게 된다.
        saveNow()
        checkExternalChange()
        guard !note.hasUnsavedText else { return false }
        let before = textView.string, bookmarks = textView.bookmarks
        setText(NoteText.appending(text, to: before))
        saveNow()
        guard note.hasUnsavedText else { return true }
        // 붙인 것을 남겨 두면 다음에 다시 붙일 때 같은 글이 두 번 들어간다.
        setText(before, renumbersLists: false)
        textView.bookmarks = bookmarks
        saveNow()
        return false
    }

    /// 글 전체를 바꾼다(실행 취소 가능).
    private func setText(_ text: String, renumbersLists: Bool = true) {
        let full = NSRange(location: 0, length: (textView.string as NSString).length)
        textView.apply(TextEdit(range: full, replacement: text), caret: min(full.length, (text as NSString).length), renumbersLists: renumbersLists)
        note.text = textView.string
    }

    /// 다른 프로그램이 붙은 그림을 바꿨으면(여기서 그린 게 없을 때) 다시 읽는다.
    private func checkExternalDrawingChange() {
        guard isDrawingVisible, let panel = drawingPanel else { return }
        guard let url = attachedDrawingURL else {
            if let url = note.fileURL, NoteLibrary.isMissing(NoteLibrary.attachedDrawingURL(for: url)) {
                panel.canvas.unreadableFileRemoved()
                // 뺐던 파일을 그대로 되돌려 놓으면 수정 시각이 같으므로, 다시 나타나면 꼭 읽게 한다.
                drawingModified = nil
            }
            return
        }
        guard drawingSaver?.isDirty != true else { return }
        let modified = NoteLibrary(folder: url.deletingLastPathComponent()).modificationDate(of: url)
        guard modified != drawingModified || !panel.canvas.hasContent || panel.canvas.isUnreadable else { return }
        if panel.canvas.load(contentsOf: url) { drawingModified = modified }
    }

    func documentRenamed() {
        updateTitle()
        sidebar.highlightCurrent()
    }

    /// 휴지통으로 보낸 노트의 창: 저장하지 않고 닫는다.
    func discardAndClose() {
        discarded = true
        saveWork?.cancel()
        drawingSaver?.discard()
        note.fileURL = nil
        note.text = ""
        window?.close()
    }

    // MARK: - 창

    func showAndFocus() {
        guard let window else { return }
        tabSet?.select(self)
        if NoteCenter.shared.activatesApp {
            NSApp.activate()
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        focusEditor()
    }

    func focusEditor() {
        if !isPreviewing { window?.makeFirstResponder(textView) }
    }

    // MARK: - 탭

    /// 같은 창에 탭으로 묶인 다른 노트들.
    var tabSiblings: [NoteWindowController] {
        tabSet?.controllers.filter { $0 !== self } ?? []
    }

    /// 탭으로 들어갈 때 그 창의 항상 위에 상태를 따른다(한 창이므로). 사이드바는 노트 위에 겹쳐 열리므로 탭마다 따로다.
    func matchWindowState(of host: NoteWindowController) {
        applyFloating(host.isFloating)
    }

    /// `model` 은 같은 창의 탭들이 나눠 쓰는 탭 막대 내용.
    func refreshTabStrip(_ model: NoteTabSet.StripModel? = nil) {
        if let model = model ?? tabSet?.stripModel() {
            tabStrip.tabs = model.tabs
            tabStrip.groups = model.groups
            tabStrip.selected = model.selected
        } else {
            tabStrip.tabs = [.init(title: note.displayTitle)]
            tabStrip.groups = [:]
            tabStrip.selected = 0
        }
        tabStrip.setAccessibilityLabel(note.displayTitle)
    }

    var tabStripView: TabStripView { tabStrip }

    /// ⌘T, 탭 막대의 +.
    @objc func newNoteTab(_ sender: Any?) {
        NoteCenter.shared.newTab(in: self)
    }

    @objc func selectNextNoteTab(_ sender: Any?) { tabSet?.selectNeighbor(1) }
    @objc func selectPreviousNoteTab(_ sender: Any?) { tabSet?.selectNeighbor(-1) }
    /// ⌘1~⌘9: 메뉴 항목의 tag 가 탭 번호.
    @objc func selectNoteTabByNumber(_ sender: NSMenuItem) { tabSet?.selectTab(number: sender.tag) }

    @objc func moveNoteTabToNewWindow(_ sender: Any?) {
        let target = (sender as? NSMenuItem)?.representedObject as? NoteWindowController ?? self
        target.tabSet?.detach(target)
    }

    @objc func mergeAllNoteWindows(_ sender: Any?) {
        NoteCenter.shared.mergeAllWindows(into: self)
    }

    private func tab(at index: Int) -> NoteWindowController? {
        guard let list = tabSet?.controllers, list.indices.contains(index) else { return nil }
        return list[index]
    }

    // 탭 막대에서 들어오는 동작
    func tabStrip(_ strip: TabStripView, select index: Int) {
        if let c = tab(at: index) { tabSet?.select(c) }
    }

    func tabStrip(_ strip: TabStripView, close index: Int) {
        tab(at: index)?.closeUnlessUnsaved()
    }

    func tabStripNewTab(_ strip: TabStripView) {
        newNoteTab(nil)
    }

    func tabStrip(_ strip: TabStripView, move index: Int, to target: Int) {
        if let c = tab(at: index) { tabSet?.move(c, to: target) }
    }

    func tabStrip(_ strip: TabStripView, assign index: Int, toGroup group: Int?) {
        if let c = tab(at: index) { tabSet?.assign(c, to: group) }
    }

    func tabStrip(_ strip: TabStripView, toggleGroup group: Int) {
        tabSet?.toggleCollapsed(group)
    }

    func tabStrip(_ strip: TabStripView, menuForTab index: Int) -> NSMenu? {
        guard let set = tabSet, let c = tab(at: index) else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ object: Any? = c, enabled: Bool = true) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = object
            item.isEnabled = enabled
            return item
        }
        menu.autoenablesItems = false
        _ = add("새 탭", #selector(newNoteTab(_:)))
        menu.addItem(.separator())
        let current = set.group(of: c)
        let others = set.strip.groups.keys.filter { $0 != current }.sorted()
        if others.isEmpty {
            _ = add("새 묶음에 추가", #selector(addTabToNewGroup(_:)))
        } else {
            let parent = menu.addItem(withTitle: "묶음에 추가", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let fresh = sub.addItem(withTitle: "새 묶음", action: #selector(addTabToNewGroup(_:)), keyEquivalent: "")
            fresh.target = self
            fresh.representedObject = c
            sub.addItem(.separator())
            for g in others {
                guard let info = set.strip.groups[g] else { continue }
                let item = sub.addItem(withTitle: info.name.isEmpty ? "이름 없는 묶음" : info.name,
                                       action: #selector(addTabToGroup(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = (c, g)
                item.image = Self.colorDot(info.color)
            }
            menu.setSubmenu(sub, for: parent)
        }
        if current != nil { _ = add("묶음에서 빼기", #selector(removeTabFromGroup(_:))) }
        menu.addItem(.separator())
        _ = add("새 창으로 옮기기", #selector(moveNoteTabToNewWindow(_:)), enabled: set.count > 1)
        menu.addItem(.separator())
        _ = add("탭 닫기", #selector(closeTab(_:)))
        _ = add("다른 탭 닫기", #selector(closeOtherTabs(_:)), enabled: set.count > 1)
        let right = set.controllers.firstIndex { $0 === c }.map { $0 < set.count - 1 } ?? false
        _ = add("오른쪽 탭 닫기", #selector(closeTabsToRight(_:)), enabled: right)
        return menu
    }

    func tabStrip(_ strip: TabStripView, menuForGroup group: Int) -> NSMenu? {
        guard let info = tabSet?.strip.groups[group] else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, action) in [("이름·색 바꾸기…", #selector(editGroupItem(_:))),
                                (info.collapsed ? "펴기" : "접기", #selector(toggleGroupItem(_:))),
                                ("묶음 풀기", #selector(ungroupItem(_:))),
                                ("묶음 닫기", #selector(closeGroupItem(_:)))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = group
        }
        menu.insertItem(.separator(), at: 2)
        return menu
    }

    static func colorDot(_ color: Int) -> NSImage {
        NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            TabStripView.groupColor(color).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }

    @objc private func addTabToNewGroup(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? NoteWindowController, let set = tabSet else { return }
        let g = set.addToNewGroup(c)
        editGroup(g)
    }

    @objc private func addTabToGroup(_ sender: NSMenuItem) {
        guard let (c, g) = sender.representedObject as? (NoteWindowController, Int) else { return }
        tabSet?.addToGroup(c, g)
    }

    @objc private func removeTabFromGroup(_ sender: NSMenuItem) {
        if let c = sender.representedObject as? NoteWindowController { tabSet?.removeFromGroup(c) }
    }

    @objc private func closeTab(_ sender: NSMenuItem) {
        (sender.representedObject as? NoteWindowController)?.closeUnlessUnsaved()
    }

    @objc private func closeOtherTabs(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? NoteWindowController, let set = tabSet else { return }
        set.select(c)
        for other in set.controllers where other !== c { if !other.closeUnlessUnsaved() { break } }
    }

    @objc private func closeTabsToRight(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? NoteWindowController, let set = tabSet,
              let index = set.controllers.firstIndex(where: { $0 === c }) else { return }
        for other in set.controllers[(index + 1)...] { if !other.closeUnlessUnsaved() { break } }
    }

    @objc private func editGroupItem(_ sender: NSMenuItem) { editGroup(sender.tag) }
    @objc private func toggleGroupItem(_ sender: NSMenuItem) { tabSet?.toggleCollapsed(sender.tag) }
    @objc private func ungroupItem(_ sender: NSMenuItem) { tabSet?.ungroup(sender.tag) }

    @objc private func closeGroupItem(_ sender: NSMenuItem) {
        guard let set = tabSet else { return }
        for c in set.controllers(in: sender.tag) { if !c.closeUnlessUnsaved() { break } }
    }

    /// 묶음 이름표 아래에 이름·색 팝오버를 띄운다.
    func editGroup(_ group: Int) {
        guard let set = tabSet, let info = set.strip.groups[group] else { return }
        tabStrip.layoutSubtreeIfNeeded()
        let editor = GroupEditorController(name: info.name, color: info.color)
        editor.onRename = { [weak set] name in set?.rename(group, to: name) }
        editor.onColor = { [weak set] color in set?.setColor(group, color) }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = editor
        popover.appearance = NSAppearance(named: .darkAqua)
        editor.onDone = { [weak popover] in popover?.close() }
        groupPopover = popover
        let anchor = tabStrip.chipRect(for: group) ?? tabStrip.bounds
        guard window?.isVisible == true else { return }
        popover.show(relativeTo: anchor, of: tabStrip, preferredEdge: .maxY)
    }

    func setSidebar(visible: Bool, focusSearch: Bool = false) {
        guard let window else { return }
        if visible == isSidebarVisible {
            if visible, focusSearch { sidebar.focusSearch() }
            return
        }
        isSidebarVisible = visible
        updateButtons()
        if visible {
            // 다른 창에서 폭을 바꿨을 수 있으니 열 때마다 저장된 폭을 따른다.
            setSidebarWidth(Preferences.shared.sidebarWidth, save: false)
            sidebarLeading.constant = -sidebarWidthConstraint.constant
            sidebar.isHidden = false
            sidebar.reload()
            if focusSearch { sidebar.focusSearch() }
            watchOutsideClicks()
        } else {
            stopWatchingOutsideClicks()
            if let responder = window.firstResponder as? NSView, responder.isDescendant(of: sidebar) {
                window.makeFirstResponder(isPreviewing ? preview : textView)
            }
        }
        slideSidebar(visible: visible)
    }

    /// 사이드바를 왼쪽에서 밀어 넣고 빼낸다. 동작 줄이기 설정이면 바로 바꾼다.
    private func slideSidebar(visible: Bool) {
        let target: CGFloat = visible ? 0 : -sidebar.frame.width
        let finish = { [weak self] in
            guard let self, !self.isSidebarVisible else { return }
            self.sidebar.isHidden = true
        }
        guard window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            sidebarLeading.constant = target
            finish()
            return
        }
        window?.contentView?.layoutSubtreeIfNeeded()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: visible ? .easeOut : .easeIn)
            context.allowsImplicitAnimation = true
            sidebarLeading.animator().constant = target
            window?.contentView?.layoutSubtreeIfNeeded()
        }, completionHandler: finish)
    }

    /// 사이드바 바깥(편집 영역)을 누르면 사이드바를 닫는다. 누른 동작은 그대로 편집기에 간다.
    /// 제목 표시줄은 빼다: 사이드바 버튼을 눌렀을 때 여기서 닫고 버튼이 다시 여는 일이 없게.
    private func watchOutsideClicks() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let window = self.window, event.window === window, self.isSidebarVisible else { return event }
            let point = event.locationInWindow
            let inContent = point.y < window.contentLayoutRect.maxY
            let inSidebar = self.sidebar.frame.contains(self.sidebar.superview?.convert(point, from: nil) ?? point)
            if inContent, !inSidebar { self.setSidebar(visible: false) }
            return event
        }
    }

    private func stopWatchingOutsideClicks() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    private func setPreview(_ on: Bool) {
        guard on != isPreviewing else { return }
        if on {
            guard note.format == .markdown else { NSSound.beep(); return }
            let view = preview ?? makePreview()
            view.show(markdown: textView.string, fontSize: CGFloat(Preferences.shared.fontSize))
            view.isHidden = false
            scrollView.isHidden = true
            isPreviewing = true
            window?.makeFirstResponder(view)
        } else {
            preview?.isHidden = true
            scrollView.isHidden = false
            isPreviewing = false
            window?.makeFirstResponder(textView)
        }
        updateButtons()
    }

    private func makePreview() -> PreviewView {
        let view = PreviewView(frame: .zero)
        view.onOpenWikiLink = { [weak self] title in NoteCenter.shared.openNote(titled: title, from: self) }
        view.translatesAutoresizingMaskIntoConstraints = false
        editorContainer.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: editorContainer.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: editorContainer.trailingAnchor),
            view.topAnchor.constraint(equalTo: editorContainer.topAnchor),
            view.bottomAnchor.constraint(equalTo: editorContainer.bottomAnchor),
        ])
        preview = view
        return view
    }

    /// 항상 위에. 탭으로 묶인 노트는 한 창이므로 같이 바꾼다.
    func setFloating(_ on: Bool) {
        applyFloating(on)
        for sibling in tabSiblings { sibling.applyFloating(on) }
    }

    private func applyFloating(_ on: Bool) {
        isFloating = on
        window?.level = on ? .floating : .normal
        if pinButton != nil { updateButtons() }
    }

    // MARK: - 메뉴 동작(응답자 사슬로 들어온다)

    /// `toggleSidebar(_:)` 라고 이름 지으면 NSWindow 의 같은 이름 동작이 메뉴 단축키를 먼저 받아 버린다.
    @objc func toggleNoteSidebar(_ sender: Any?) {
        setSidebar(visible: !isSidebarVisible)
    }

    @objc func showNoteSearch(_ sender: Any?) {
        setSidebar(visible: true, focusSearch: true)
    }

    @objc func toggleNotePreview(_ sender: Any?) {
        setPreview(!isPreviewing)
    }

    @objc func toggleFloating(_ sender: Any?) {
        setFloating(!isFloating)
    }

    @objc func toggleDrawingPanel(_ sender: Any?) {
        setDrawingPanel(visible: !isDrawingVisible)
        if isDrawingVisible, let canvas = drawingPanel?.canvas { window?.makeFirstResponder(canvas) }
    }

    @objc func toggleNoteFormat(_ sender: Any?) {
        saveNow()
        NoteCenter.shared.setFormat(note.format.toggled, for: self)
        textView.format = note.format
        styler.format = note.format
        if let storage = textView.textStorage { styler.restyle(storage) }
        if note.format == .plainText, isPreviewing { setPreview(false) }
        updateButtons()
    }

    @objc func copyAndClose(_ sender: Any?) {
        NoteCenter.shared.copyAndClose(self)
    }

    /// ⇧⌘↩: 붙일 노트를 고르는 창을 띄운다.
    @objc func appendToNoteAndClose(_ sender: Any?) {
        saveNow()
        guard !note.isBlank else { NSSound.beep(); return }
        let current = note.fileURL?.standardizedFileURL
        QuickOpenPanel.shared.show(mode: .pickTarget(exclude: current) { [weak self] summary in
            guard let self else { return }
            NoteCenter.shared.append(self, to: summary)
        })
    }

    @objc func togglePinNote(_ sender: Any?) {
        saveNow()
        guard let url = note.fileURL else { NSSound.beep(); return }
        NoteCenter.shared.setPinned(!NoteCenter.shared.isPinned(url), for: url)
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copyAndClose(_:)), #selector(appendToNoteAndClose(_:)):
            return !note.isBlank
        case #selector(togglePinNote(_:)):
            let pinned = note.fileURL.map { NoteCenter.shared.isPinned($0) } ?? false
            item.title = pinned ? "고정 풀기" : "사이드바에 고정"
            return note.fileURL != nil
        case #selector(toggleNoteSidebar(_:)):
            item.state = isSidebarVisible ? .on : .off
        case #selector(toggleNotePreview(_:)):
            item.state = isPreviewing ? .on : .off
            return note.format == .markdown
        case #selector(toggleFloating(_:)):
            item.state = isFloating ? .on : .off
        case #selector(toggleDrawingPanel(_:)):
            item.state = isDrawingVisible ? .on : .off
        case #selector(selectNextNoteTab(_:)), #selector(selectPreviousNoteTab(_:)), #selector(moveNoteTabToNewWindow(_:)):
            return (tabSet?.count ?? 1) > 1
        case #selector(selectNoteTabByNumber(_:)):
            guard let set = tabSet, set.count > 1 else { return false }
            return set.strip.tab(number: item.tag) != nil
        case #selector(mergeAllNoteWindows(_:)):
            return NoteCenter.shared.tabSets.count > 1
        case #selector(toggleNoteFormat(_:)):
            item.title = note.format == .markdown ? "일반 텍스트로 바꾸기" : "마크다운으로 바꾸기"
        default:
            break
        }
        return true
    }

    // MARK: - NSWindowDelegate

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window else { return }
        Preferences.shared.savedWindowSize = window.frame.size
    }

    func windowDidBecomeKey(_ notification: Notification) {
        tabStrip.isKey = true
    }

    func windowDidResignKey(_ notification: Notification) {
        tabStrip.isKey = false
        if note.isDirty { saveNow() }
    }

    func windowWillClose(_ notification: Notification) {
        stopWatchingOutsideClicks()
        groupPopover?.close()
        tabSet?.remove(self)
        NoteCenter.shared.windowWillClose(self)
    }

    // 스냅숏 도구·자체 시험용
    var previewWebView: WKWebView? { preview?.webView }
    var editorTextView: EditorTextView { textView }
    var sidebarView: SidebarView { sidebar }
    var editorAreaView: NSView { editorContainer }
}

/// 글과 그림판 사이의 경계선. 끌면 그림판 폭이 바뀐다.
final class SplitHandleView: NSView {
    /// 끄는 동안 마우스의 x(창 내용 좌표).
    var onDrag: ((CGFloat) -> Void)?
    var onDoubleClick: (() -> Void)?

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let root = window?.contentView else { return }
        onDrag?(root.convert(event.locationInWindow, from: nil).x)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .splitter }
    override func accessibilityLabel() -> String? { "글과 그림판 경계선" }
    override func isAccessibilityElement() -> Bool { true }
}
