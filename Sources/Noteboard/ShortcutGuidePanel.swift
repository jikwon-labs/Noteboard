import AppKit
import NoteboardCore

/// ⎋ 나 ⌘/ 로 닫히는 떠 있는 창.
final class ShortcutGuideWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

/// ⌘/ 단축키 보기. 두 줄로 나눠 묶음별로 보여 준다. 설정에서 단축키를 바꾸면 다시 그린다.
final class ShortcutGuidePanel: NSObject {
    static let shared = ShortcutGuidePanel()

    private(set) var window: ShortcutGuideWindow!
    private var observer: NSObjectProtocol?

    private override init() {
        super.init()
        let panel = ShortcutGuideWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                                        styleMask: [.titled, .closable, .fullSizeContentView],
                                        backing: .buffered, defer: false)
        panel.title = "단축키"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for b in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = true }
        panel.isMovableByWindowBackground = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = Theme.sidebarBackground
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window = panel
        // 내용은 띄울 때 만든다. 떠 있는 동안 단축키가 바뀌면 다시 만든다.
        observer = NotificationCenter.default.addObserver(forName: .shortcutsChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.window.isVisible else { return }
            self.rebuild()
        }
    }

    /// 열려 있으면 닫고, 닫혀 있으면 마우스가 있는 화면 가운데에 띄운다.
    func toggle() {
        if window.isVisible { window.close(); return }
        rebuild()
        window.center()
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) {
            let size = window.frame.size
            let visible = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2 + visible.height / 10))
        }
        if NoteCenter.shared.activatesApp {
            NSApp.activate()
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        }
        window.makeKeyAndOrderFront(nil)
    }

    private func rebuild() {
        let sections = ShortcutGuide.sections { Preferences.shared.shortcut($0) }
        // 줄 수가 비슷하게 두 줄로 나눈다.
        let total = sections.reduce(0) { $0 + $1.rows.count + 2 }
        var left: [ShortcutGuide.Section] = []
        var count = 0
        for section in sections where count < total / 2 {
            left.append(section)
            count += section.rows.count + 2
        }
        let right = Array(sections.dropFirst(left.count))

        let columns = NSStackView(views: [column(left), column(right)])
        columns.orientation = .horizontal
        columns.alignment = .top
        columns.distribution = .fillEqually
        columns.spacing = 28

        let title = NSTextField(labelWithString: "단축키")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = Theme.strongText
        let hint = NSTextField(labelWithString: "⎋ 또는 ⌘/ 로 닫기")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = Theme.secondaryText
        let header = NSStackView(views: [title, NSView(), hint])
        header.orientation = .horizontal
        header.alignment = .firstBaseline

        let root = NSStackView(views: [header, columns])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 16
        root.edgeInsets = NSEdgeInsets(top: 34, left: 24, bottom: 22, right: 24)
        root.translatesAutoresizingMaskIntoConstraints = false
        header.widthAnchor.constraint(equalTo: columns.widthAnchor).isActive = true

        let content = NSView()
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            columns.widthAnchor.constraint(equalToConstant: 620),
        ])
        window.contentView = content
        window.setContentSize(content.fittingSize)
    }

    private func column(_ sections: [ShortcutGuide.Section]) -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        for section in sections {
            let heading = NSTextField(labelWithString: section.title)
            heading.font = .systemFont(ofSize: 11, weight: .semibold)
            heading.textColor = Theme.accent
            let grid = NSGridView(views: section.rows.map { row in
                let name = NSTextField(labelWithString: row.title)
                name.font = .systemFont(ofSize: 12.5)
                name.textColor = Theme.text
                name.lineBreakMode = .byTruncatingTail
                name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let keys = NSTextField(labelWithString: row.keys)
                keys.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
                keys.textColor = Theme.secondaryText
                keys.alignment = .right
                keys.setContentHuggingPriority(.required, for: .horizontal)
                return [name, keys]
            })
            grid.rowSpacing = 7
            grid.columnSpacing = 12
            grid.column(at: 1).xPlacement = .trailing
            let block = NSStackView(views: [heading, grid])
            block.orientation = .vertical
            block.alignment = .leading
            block.spacing = 8
            grid.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true
            stack.addArrangedSubview(block)
            block.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }
}
