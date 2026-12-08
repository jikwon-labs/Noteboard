import AppKit

/// 그림판 하나: 위는 그림판, 아래는 색·굵기·지우개·모두 지우기 막대.
/// 노트 창 안(글과 반씩)과 따로 연 그림 창이 같이 쓴다.
final class DrawingPanelView: NSView {
    let canvas = CanvasView()
    private let toolbar = NSStackView()
    private var swatches: [NSButton] = []
    private var widthButton: NSButton!
    private var eraserButton: NSButton!

    override init(frame: NSRect) {
        super.init(frame: frame)
        build()
        canvas.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        canvas.onPenChange = { [weak self] in self?.updateTools() }
        updateTools()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.setAccessibilityLabel("그림판")

        for (index, entry) in CanvasView.colors.enumerated() {
            let b = NSButton(title: "", target: self, action: #selector(pickColor(_:)))
            b.tag = index
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.cornerRadius = 7
            b.layer?.backgroundColor = entry.color.cgColor
            b.toolTip = "\(entry.name) (\(index + 1))"
            b.setAccessibilityLabel("색: \(entry.name)")
            b.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([b.widthAnchor.constraint(equalToConstant: 14), b.heightAnchor.constraint(equalToConstant: 14)])
            swatches.append(b)
        }
        widthButton = Self.toolButton("lineweight", label: "굵기", target: self, action: #selector(showWidthMenu(_:)))
        eraserButton = Self.toolButton("eraser", label: "지우개 (E)", target: self, action: #selector(toggleEraser(_:)))
        let clearButton = Self.toolButton("trash", label: "모두 지우기", target: self, action: #selector(clearCanvas(_:)))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        toolbar.setViews(swatches + [spacer, widthButton, eraserButton, clearButton], in: .leading)
        toolbar.orientation = .horizontal
        toolbar.spacing = 4
        toolbar.alignment = .centerY
        toolbar.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 6)
        toolbar.wantsLayer = true
        toolbar.layer?.backgroundColor = Theme.sidebarBackground.cgColor
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        let border = NSView()
        border.wantsLayer = true
        border.layer?.backgroundColor = Theme.separator.cgColor
        border.translatesAutoresizingMaskIntoConstraints = false

        addSubview(canvas)
        addSubview(toolbar)
        addSubview(border)
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: topAnchor),
            canvas.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: toolbar.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbar.bottomAnchor.constraint(equalTo: bottomAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 30),
            border.leadingAnchor.constraint(equalTo: leadingAnchor),
            border.trailingAnchor.constraint(equalTo: trailingAnchor),
            border.bottomAnchor.constraint(equalTo: toolbar.topAnchor),
            border.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    static func toolButton(_ symbol: String, label: String, target: AnyObject, action: Selector) -> NSButton {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(config) ?? NSImage()
        let b = NSButton(image: image, target: target, action: action)
        b.isBordered = false
        b.bezelStyle = .regularSquare
        b.imagePosition = .imageOnly
        b.contentTintColor = Theme.buttonIdle
        b.toolTip = label
        b.setAccessibilityLabel(label)
        b.wantsLayer = true
        b.layer?.cornerRadius = 5
        b.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([b.widthAnchor.constraint(equalToConstant: 22), b.heightAnchor.constraint(equalToConstant: 22)])
        return b
    }

    private func updateTools() {
        for (i, b) in swatches.enumerated() {
            let selected = !canvas.isErasing && CanvasView.colors[i].color == canvas.pen.color
            b.layer?.borderWidth = selected ? 2 : 0
            b.layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
            b.alphaValue = canvas.isErasing ? 0.45 : 1
        }
        let widthName = CanvasView.widths.first { $0.width == canvas.pen.width }?.name ?? ""
        widthButton.toolTip = "굵기: \(widthName) (\(Int(canvas.pen.width))pt) — 눌러서 바꾸기"
        widthButton.setAccessibilityValue(widthName)
        // 버튼에 지금 굵기와 색을 그대로 그려 보여 준다.
        widthButton.image = Self.widthImage(canvas.pen.width, color: canvas.isErasing ? Theme.buttonIdle : canvas.pen.color,
                                            size: NSSize(width: 22, height: 22), length: 13)
        eraserButton.contentTintColor = canvas.isErasing ? Theme.accent : Theme.buttonIdle
        eraserButton.layer?.backgroundColor = canvas.isErasing ? Theme.accent.withAlphaComponent(0.13).cgColor : NSColor.clear.cgColor
    }

    @objc func pickColor(_ sender: NSButton) {
        canvas.pen.color = CanvasView.colors[sender.tag].color
        canvas.isErasing = false
        updateTools()
    }

    /// 굵기 고르기: 세 가지를 실제 선 모양으로 보여 주고, 지금 것에 체크.
    @objc func showWidthMenu(_ sender: NSButton) {
        let menu = NSMenu()
        var current: NSMenuItem?
        for entry in CanvasView.widths {
            let item = NSMenuItem(title: "\(entry.name)  \(Int(entry.width))pt", action: #selector(pickWidth(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.width
            item.image = Self.widthImage(entry.width, color: .labelColor, size: NSSize(width: 34, height: 16), length: 26)
            item.state = entry.width == canvas.pen.width ? .on : .off
            if item.state == .on { current = item }
            menu.addItem(item)
        }
        menu.popUp(positioning: current, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    @objc func pickWidth(_ sender: NSMenuItem) {
        guard let width = sender.representedObject as? CGFloat else { return }
        setWidth(width)
    }

    /// 굵기를 바꾸면 지우개는 끈다(그리려고 고른 것이므로).
    func setWidth(_ width: CGFloat) {
        canvas.pen.width = width
        canvas.isErasing = false
        updateTools()
    }

    /// 가로선 하나로 굵기를 보여 주는 그림.
    static func widthImage(_ width: CGFloat, color: NSColor, size: NSSize, length: CGFloat) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            let shown = min(width, rect.height - 4)
            let path = NSBezierPath()
            path.move(to: NSPoint(x: rect.midX - length / 2, y: rect.midY))
            path.line(to: NSPoint(x: rect.midX + length / 2, y: rect.midY))
            path.lineWidth = shown
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    @objc func toggleEraser(_ sender: Any?) {
        canvas.isErasing.toggle()
        updateTools()
    }

    @objc func clearCanvas(_ sender: Any?) {
        canvas.clear()
    }

    /// E 는 지우개, 1~5 는 색.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let ch = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if ch == "e" || event.keyCode == 14 { toggleEraser(nil); return true }
        if let n = Int(ch), (1...CanvasView.colors.count).contains(n) {
            canvas.pen.color = CanvasView.colors[n - 1].color
            canvas.isErasing = false
            updateTools()
            return true
        }
        return false
    }
}
