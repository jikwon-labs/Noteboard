import AppKit

/// 묶음 이름과 색을 바꾸는 작은 팝오버(크롬의 탭 그룹 편집 말풍선).
final class GroupEditorController: NSViewController, NSTextFieldDelegate {
    var onRename: ((String) -> Void)?
    var onColor: ((Int) -> Void)?
    var onDone: (() -> Void)?

    private let field = NSTextField()
    private var swatches: [NSButton] = []
    var editorField: NSTextField { field }
    private var color: Int

    init(name: String, color: Int) {
        self.color = color
        super.init(nibName: nil, bundle: nil)
        field.stringValue = name
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        field.placeholderString = "묶음 이름"
        field.delegate = self
        field.bezelStyle = .roundedBezel
        field.font = NSFont.systemFont(ofSize: 13)
        field.setAccessibilityLabel("묶음 이름")
        field.translatesAutoresizingMaskIntoConstraints = false

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        for (i, entry) in TabStripView.groupColors.enumerated() {
            let button = SwatchButton(color: entry.color, target: self, action: #selector(pickColor(_:)))
            button.tag = i
            button.setAccessibilityLabel(entry.name)
            button.toolTip = entry.name
            swatches.append(button)
            row.addArrangedSubview(button)
        }

        let container = NSView()
        container.addSubview(field)
        container.addSubview(row)
        let pad: CGFloat = 14
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: container.topAnchor, constant: pad),
            field.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: pad),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -pad),
            row.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: pad - 2),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -(pad - 2)),
            row.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -(pad - 2)),
        ])
        view = container
        container.layoutSubtreeIfNeeded()
        // 팝오버 크기를 내용에 맞춰 정해 둔다(안 하면 여백이 사라지고 끝 색이 잘린다).
        preferredContentSize = container.fittingSize
        markSelected()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(field)
    }

    private func markSelected() {
        for case let button as SwatchButton in swatches { button.isChosen = button.tag == color }
    }

    @objc private func pickColor(_ sender: NSButton) {
        color = sender.tag
        markSelected()
        onColor?(color)
    }

    func controlTextDidChange(_ obj: Notification) {
        onRename?(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.cancelOperation(_:)) {
            onDone?()
            return true
        }
        return false
    }
}

/// 묶음 색 고르기 단추: 동그란 색, 고른 색은 바깥에 고리.
final class SwatchButton: NSButton {
    private let swatchColor: NSColor
    var isChosen = false { didSet { needsDisplay = true; setAccessibilityValue(isChosen ? "선택됨" : nil) } }

    init(color: NSColor, target: AnyObject, action: Selector) {
        swatchColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        self.target = target
        self.action = action
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 24),
            heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 1, dy: 1) }
    override func drawFocusRingMask() { NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill() }

    override func draw(_ dirtyRect: NSRect) {
        swatchColor.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 5, dy: 5)).fill()
        if isChosen {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5))
            ring.lineWidth = 1.5
            NSColor(white: 1, alpha: 0.85).setStroke()
            ring.stroke()
        }
    }
}
