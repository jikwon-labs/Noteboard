import AppKit
import NoteboardCore

/// 그림 노트 하나. 파일은 처음 그릴 때 만든다(아무것도 안 그린 창은 파일이 없다).
final class DrawingDocument {
    var fileURL: URL?
    var title: String
    let created: Date
    var isDirty = false
    var knownModificationDate: Date?

    init() {
        title = ""
        created = Date()
    }

    init(url: URL, title: String, created: Date, modified: Date?) {
        fileURL = url
        self.title = title
        self.created = created
        knownModificationDate = modified
    }

    var displayTitle: String { title.isEmpty ? "그림" : title }
}

/// 따로 있는 그림 노트(글 노트에 붙지 않은 PNG)를 여는 창. 위는 제목 표시줄(항상 위에 버튼), 아래는 그림판.
final class DrawingWindowController: NSWindowController, NSWindowDelegate {
    private(set) var drawing: DrawingDocument
    let panel = DrawingPanelView()
    var canvas: CanvasView { panel.canvas }
    private var pinButton: NSButton!
    private(set) var isFloating = false
    private var discarded = false
    private var saveWork: DispatchWorkItem?

    init(drawing: DrawingDocument) {
        self.drawing = drawing
        let window = NoteWindow(contentRect: NSRect(x: 0, y: 0, width: 378, height: 245),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.background
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = WindowGeometry.minimumSize
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        window.delegate = self
        if let root = window.contentView {
            let contentTop = (window.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? root.topAnchor
            panel.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(panel)
            NSLayoutConstraint.activate([
                panel.topAnchor.constraint(equalTo: contentTop),
                panel.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                panel.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                panel.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            ])
        }
        pinButton = DrawingPanelView.toolButton("pin", label: "항상 위에", target: self, action: #selector(toggleFloating(_:)))
        let stack = NSStackView(views: [pinButton])
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 6)
        stack.frame = NSRect(x: 0, y: 0, width: 32, height: 28)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = stack
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
        updateToolTips()

        canvas.onChange = { [weak self] in self?.canvasChanged() }
        if let url = drawing.fileURL, let data = try? Data(contentsOf: url) {
            window.layoutIfNeeded()
            canvas.load(png: data)
        }
        setFloating(Preferences.shared.newWindowsFloat)
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func updateTitle() {
        window?.title = drawing.displayTitle
    }

    /// 항상 위에 버튼 말풍선에 단축키를 붙인다. 설정에서 단축키를 바꾸면 다시 부른다.
    func updateToolTips() {
        pinButton.toolTip = ShortcutGuide.tip("항상 위에", keys: Preferences.shared.shortcut(.toggleFloating).display)
    }

    private func updatePin() {
        pinButton.contentTintColor = isFloating ? Theme.accent : Theme.buttonIdle
        pinButton.layer?.backgroundColor = isFloating ? Theme.accent.withAlphaComponent(0.13).cgColor : NSColor.clear.cgColor
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        pinButton.image = NSImage(systemSymbolName: isFloating ? "pin.fill" : "pin", accessibilityDescription: "항상 위에")?
            .withSymbolConfiguration(config)
    }

    @objc func toggleFloating(_ sender: Any?) {
        setFloating(!isFloating)
    }

    func setFloating(_ on: Bool) {
        isFloating = on
        window?.level = on ? .floating : .normal
        if pinButton != nil { updatePin() }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleFloating(_:)) { item.state = isFloating ? .on : .off }
        return true
    }

    // MARK: - 저장

    private func canvasChanged() {
        drawing.isDirty = true
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        guard !discarded, drawing.isDirty else { return }
        // 아무것도 안 그린 새 그림은 파일을 만들지 않는다.
        if drawing.fileURL == nil, !canvas.hasContent { return }
        guard let data = canvas.pngData() else { return }
        NoteCenter.shared.save(drawing, data: data)
        updateTitle()
    }

    /// 다른 프로그램이 PNG 를 바꿨으면(여기서 고친 게 없을 때) 다시 읽는다.
    func checkExternalChange() {
        guard let url = drawing.fileURL, !drawing.isDirty, FileManager.default.fileExists(atPath: url.path) else { return }
        let modified = NoteLibrary(folder: url.deletingLastPathComponent()).modificationDate(of: url)
        guard modified != drawing.knownModificationDate, let data = try? Data(contentsOf: url) else { return }
        drawing.knownModificationDate = modified
        canvas.load(png: data)
    }

    func documentRenamed() {
        updateTitle()
    }

    func discardAndClose() {
        discarded = true
        saveWork?.cancel()
        drawing.fileURL = nil
        window?.close()
    }

    func showAndFocus() {
        guard let window else { return }
        NSApp.activate()
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    // MARK: - NSWindowDelegate

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window else { return }
        Preferences.shared.savedWindowSize = window.frame.size
    }

    func windowDidResignKey(_ notification: Notification) {
        saveNow()
    }

    func windowWillClose(_ notification: Notification) {
        NoteCenter.shared.drawingWindowWillClose(self)
    }
}
