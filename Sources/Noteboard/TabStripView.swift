import AppKit
import NoteboardCore

protocol TabStripViewDelegate: AnyObject {
    func tabStrip(_ strip: TabStripView, select index: Int)
    func tabStrip(_ strip: TabStripView, close index: Int)
    func tabStripNewTab(_ strip: TabStripView)
    func tabStrip(_ strip: TabStripView, move index: Int, to target: Int)
    func tabStrip(_ strip: TabStripView, toggleGroup group: Int)
    /// 끌어다 놓은 탭의 묶음(nil 이면 묶음 밖).
    func tabStrip(_ strip: TabStripView, assign index: Int, toGroup group: Int?)
    func tabStrip(_ strip: TabStripView, menuForTab index: Int) -> NSMenu?
    func tabStrip(_ strip: TabStripView, menuForGroup group: Int) -> NSMenu?
}

/// 제목 표시줄 가운데에 그리는 크롬식 탭 막대. 탭이 하나면 제목만 가운데에 보인다.
/// 제목 표시줄 자리에서는 macOS 가 앱보다 먼저 창 끌기를 시작한다. 단추 같은 컨트롤(NSControl) 자리만 끌기에서 빠지므로
/// 탭 막대도 NSControl 로 만든다. 빈 자리를 끌면 직접 창을 끈다(performDrag).
final class TabStripView: NSControl, NSViewToolTipOwner {
    struct Tab: Equatable {
        var title: String
        var group: Int? = nil
    }

    struct Group: Equatable {
        var name: String
        var color: NSColor
        var collapsed = false
    }

    /// 묶음 색(크롬과 비슷한 8가지, 어두운 배경용).
    static let groupColors: [(name: String, color: NSColor)] = [
        ("회색", NSColor(srgbRed: 0.60, green: 0.63, blue: 0.65, alpha: 1)),
        ("파랑", NSColor(srgbRed: 0.54, green: 0.71, blue: 0.97, alpha: 1)),
        ("빨강", NSColor(srgbRed: 0.95, green: 0.55, blue: 0.51, alpha: 1)),
        ("노랑", NSColor(srgbRed: 0.99, green: 0.84, blue: 0.39, alpha: 1)),
        ("초록", NSColor(srgbRed: 0.51, green: 0.79, blue: 0.58, alpha: 1)),
        ("분홍", NSColor(srgbRed: 1.00, green: 0.55, blue: 0.80, alpha: 1)),
        ("보라", NSColor(srgbRed: 0.77, green: 0.54, blue: 0.98, alpha: 1)),
        ("청록", NSColor(srgbRed: 0.47, green: 0.85, blue: 0.93, alpha: 1)),
    ]

    static func groupColor(_ index: Int) -> NSColor {
        groupColors[((index % groupColors.count) + groupColors.count) % groupColors.count].color
    }

    weak var delegate: TabStripViewDelegate?

    var tabs: [Tab] = [] { didSet { if tabs != oldValue { changed() } } }
    var groups: [Int: Group] = [:] { didSet { if groups != oldValue { changed() } } }
    var selected = 0 { didSet { if selected != oldValue { changed() } } }
    var isKey = true { didSet { if isKey != oldValue { needsDisplay = true } } }

    private let tabHeight: CGFloat = 22
    private let maxTabWidth: CGFloat = 150
    private let minTabWidth: CGFloat = 48
    private let plusWidth: CGFloat = 22
    private let gap: CGFloat = 2

    private var hover: Hit = .none
    private var hoveringStrip = false
    /// 끌고 있는 탭과, 원래 자리에서 얼마나 옮겨 그릴지.
    private var dragging: (index: Int, offset: CGFloat)?
    /// 지금 놓으면 들어갈 묶음(끄는 동안 테두리로 보여 준다).
    private var dropGroup: Int?
    private var pressedClose: Int?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // 막대 밖(오른쪽 버튼 자리)에는 절대 그리지 않는다.
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// 제목 표시줄에서 창 끌기에서 빼 달라고 알리는 자리(AppKit 이 컨트롤에 묻는 비공개 질문). 막대 전체를 뺀다.
    @objc(_opaqueRectForWindowMoveWhenInTitlebar)
    func opaqueRectForWindowMoveWhenInTitlebar() -> NSRect { bounds }
    override var mouseDownCanMoveWindow: Bool { false }
    /// 눌러도 편집기의 입력 커서를 뺏지 않는다.
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func changed() {
        cachedLayout = nil
        needsDisplay = true
        needsLayout = true
    }

    // MARK: - 자리 계산

    enum Hit: Equatable {
        case tab(Int), close(Int), chip(Int), plus, none
    }

    struct Layout {
        var tabRects: [Int: NSRect] = [:]
        var chipRects: [Int: NSRect] = [:]
        var closeRects: [Int: NSRect] = [:]
        var plusRect: NSRect?
        /// 보이는 탭의 순서(접힌 묶음의 탭은 빠진다).
        var order: [Int] = []
        var chipOrder: [(group: Int, before: Int)] = []
        /// 묶음 하나(이름표 + 그 탭들)를 감싸는 색 테두리 자리.
        var groupSpans: [Int: NSRect] = [:]
    }

    /// 마우스가 움직일 때마다 글자 폭을 다시 재지 않게, 탭이나 막대 크기가 바뀔 때까지 둔다.
    private var cachedLayout: Layout?

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        cachedLayout = nil
    }

    func layoutRects() -> Layout {
        if let cachedLayout { return cachedLayout }
        let layout = makeLayout()
        cachedLayout = layout
        return layout
    }

    private func makeLayout() -> Layout {
        var layout = Layout()
        guard !tabs.isEmpty else { return layout }
        let y = (bounds.height - tabHeight) / 2
        if tabs.count == 1 {
            // 탭이 하나면 제목만. + 는 제목 표시줄에 마우스를 올렸을 때만 오른쪽 끝에.
            layout.tabRects[0] = bounds
            layout.order = [0]
            layout.plusRect = NSRect(x: bounds.maxX - plusWidth, y: y, width: plusWidth, height: tabHeight)
            return layout
        }

        enum Piece { case chip(Int), tab(Int) }
        var pieces: [Piece] = []
        var lastGroup: Int?
        for (i, tab) in tabs.enumerated() {
            if let g = tab.group, g != lastGroup, groups[g] != nil { pieces.append(.chip(g)) }
            lastGroup = tab.group
            if let g = tab.group, groups[g]?.collapsed == true { continue }
            pieces.append(.tab(i))
        }
        var chipWidths: [Int: CGFloat] = [:]
        for case .chip(let g) in pieces { chipWidths[g] = chipWidth(groups[g]!) }
        let chipsTotal = chipWidths.values.reduce(0) { $0 + $1 + gap }
        let visible = pieces.compactMap { if case .tab(let i) = $0 { return i }; return nil }
        let count = CGFloat(visible.count)
        // 묶음 테두리 안팎 여백(이름표마다 앞 3 + 안쪽 2 + 끝 5).
        let spanPadding = CGFloat(chipWidths.count) * 10
        let available = max(0, bounds.width - chipsTotal - spanPadding - plusWidth - gap * (count + 1))

        // 탭 하나에 24pt 도 안 돌아갈 만큼 좁으면 고른 탭 하나만 막대 전체에 보인다(나머지는 ⌃Tab 으로).
        if count > 0, available / count < 24 {
            layout = Layout()
            layout.tabRects[selected] = NSRect(x: 0, y: y, width: bounds.width, height: tabHeight)
            layout.order = [selected]
            return layout
        }

        // 탭 폭의 합은 언제나 남은 자리 안에 든다(창이 좁으면 탭이 줄어든다).
        // 고른 탭은 제목이 보일 만큼 먼저 자리를 받되(최대 절반), 다른 탭을 최소 폭 밑으로 밀어내지는 않는다.
        var widths: [Int: CGFloat] = [:]
        let even = min(maxTabWidth, floor(available / max(count, 1)))
        if visible.contains(selected), count > 1 {
            let need = textWidth(tabs[selected].title, selected: true) + 18 + 16
            var mine = min(maxTabWidth, max(even, min(need, floor(available * 0.5))))
            mine = max(even, min(mine, available - minTabWidth * (count - 1)))
            let rest = min(maxTabWidth, floor((available - mine) / (count - 1)))
            for i in visible { widths[i] = i == selected ? mine : rest }
        } else {
            for i in visible { widths[i] = even }
        }

        var x: CGFloat = 0
        var openGroup: Int?
        func closeSpan() {
            if openGroup != nil { x += 5; openGroup = nil }
        }
        for piece in pieces {
            switch piece {
            case .chip(let g):
                closeSpan()
                if x > 0 { x += 3 }
                x += 2
                openGroup = g
                let w = chipWidths[g] ?? 0
                layout.chipRects[g] = NSRect(x: x, y: y + 2, width: w, height: tabHeight - 4)
                layout.chipOrder.append((g, layout.order.count))
                x += w + gap
            case .tab(let i):
                if let open = openGroup, tabs[i].group != open { closeSpan() }
                let rect = NSRect(x: x, y: y, width: widths[i] ?? minTabWidth, height: tabHeight)
                layout.tabRects[i] = rect
                layout.order.append(i)
                if rect.width >= 84 {
                    layout.closeRects[i] = NSRect(x: rect.maxX - 20, y: rect.midY - 7, width: 14, height: 14)
                }
                x += rect.width + gap
            }
        }
        closeSpan()
        layout.plusRect = NSRect(x: min(x, bounds.maxX - plusWidth), y: y, width: plusWidth, height: tabHeight)
        for (g, chip) in layout.chipRects where groups[g]?.collapsed != true {
            var span = NSRect(x: chip.minX, y: y, width: chip.width, height: tabHeight)
            for i in layout.order where tabs[i].group == g { if let r = layout.tabRects[i] { span = span.union(r) } }
            layout.groupSpans[g] = span.insetBy(dx: -2, dy: -2)
        }
        return layout
    }

    func hit(at point: NSPoint) -> Hit {
        let layout = layoutRects()
        if let plus = layout.plusRect, plus.contains(point), tabs.count > 1 || hoveringStrip { return .plus }
        if tabs.count == 1 { return bounds.contains(point) ? .tab(0) : .none }
        for (g, rect) in layout.chipRects where rect.contains(point) { return .chip(g) }
        for (i, rect) in layout.tabRects where rect.contains(point) {
            if let close = layout.closeRects[i], close.insetBy(dx: -2, dy: -2).contains(point), showsClose(i) { return .close(i) }
            return .tab(i)
        }
        return .none
    }

    /// 화면 좌표의 묶음 이름표 자리(팝오버를 붙일 때).
    func chipRect(for group: Int) -> NSRect? { layoutRects().chipRects[group] }

    private func showsClose(_ i: Int) -> Bool {
        guard tabs.count > 1 else { return false }
        return i == selected || hover == .tab(i) || hover == .close(i)
    }

    // MARK: - 그리기

    override func draw(_ dirtyRect: NSRect) {
        guard !tabs.isEmpty else { return }
        let layout = layoutRects()
        if tabs.count == 1 {
            drawCenteredTitle(tabs[0].title)
            if hoveringStrip, let plus = layout.plusRect { drawPlus(in: plus) }
            return
        }
        // 크롬처럼: 이름표 밑에서 시작한 묶음 색 줄이 그 묶음 탭들 아래를 지나 끝에서 위로 살짝 감아 올라간다.
        for (g, span) in layout.groupSpans {
            guard let group = groups[g], let chip = layout.chipRects[g] else { continue }
            let lineY = span.maxY - 1
            let end = span.maxX - 1.5
            let r: CGFloat = 6
            let line = NSBezierPath()
            line.move(to: NSPoint(x: chip.minX + 5, y: lineY))
            line.line(to: NSPoint(x: end - r, y: lineY))
            line.curve(to: NSPoint(x: end, y: lineY - r), controlPoint1: NSPoint(x: end, y: lineY), controlPoint2: NSPoint(x: end, y: lineY))
            line.line(to: NSPoint(x: end, y: lineY - r - 3))
            line.lineWidth = 2
            line.lineCapStyle = .round
            group.color.setStroke()
            line.stroke()
        }
        for (g, rect) in layout.chipRects { if let group = groups[g] { drawChip(group, in: rect) } }

        // 고르지 않은 탭끼리 사이에만 가는 세로줄.
        for (n, i) in layout.order.enumerated() where n > 0 {
            let prev = layout.order[n - 1]
            guard let rect = layout.tabRects[i], let prevRect = layout.tabRects[prev],
                  i != selected, prev != selected, hover != .tab(i), hover != .tab(prev),
                  rect.minX - prevRect.maxX < gap + 1 else { continue }
            NSColor(white: 1, alpha: 0.10).setFill()
            NSRect(x: rect.minX - gap / 2 - 0.5, y: rect.minY + 5, width: 1, height: tabHeight - 10).fill()
        }
        for i in layout.order where dragging?.index != i {
            if let rect = layout.tabRects[i] { drawTab(i, in: rect, layout: layout) }
        }
        if let drag = dragging, let rect = layout.tabRects[drag.index] {
            drawTab(drag.index, in: rect.offsetBy(dx: drag.offset, dy: 0), layout: layout, lifted: true)
        }
        if let plus = layout.plusRect { drawPlus(in: plus) }
    }

    private func titleAttributes(_ color: NSColor, weight: NSFont.Weight = .regular, size: CGFloat = 11.5) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph]
    }

    private func drawCenteredTitle(_ title: String) {
        let attrs = titleAttributes(isKey ? .labelColor : .tertiaryLabelColor, weight: .semibold, size: NSFont.systemFontSize)
        let size = (title as NSString).size(withAttributes: attrs)
        let room = bounds.width - (plusWidth + 8) * 2
        let w = min(size.width, room)
        let rect = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - size.height) / 2, width: w, height: size.height)
        (title as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }

    private func drawTab(_ i: Int, in rect: NSRect, layout: Layout, lifted: Bool = false) {
        let tab = tabs[i]
        let isSelected = i == selected
        if lifted {
            // 끌고 있는 탭은 다른 탭 위를 지나가므로 바탕을 불투명하게 칠해 아래 글씨가 비치지 않게 한다.
            let shape = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.set()
            Theme.background.setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor(white: 1, alpha: 0.16).setFill()
            shape.fill()
            if let g = dropGroup, let group = groups[g] {
                group.color.withAlphaComponent(0.22).setFill()
                shape.fill()
                group.color.setStroke()
                shape.lineWidth = 1.5
                shape.stroke()
            }
        } else if isSelected, let g = tab.group, let group = groups[g], layout.groupSpans[g] != nil {
            // 묶음 안의 고른 탭: 아래 묶음 줄까지 내려오는 탭 모양에, 위와 양옆을 묶음 색으로 두른다.
            let bottom = rect.maxY + 1
            let r: CGFloat = 6
            let shape = NSBezierPath()
            shape.move(to: NSPoint(x: rect.minX, y: bottom))
            shape.line(to: NSPoint(x: rect.minX, y: rect.minY + r))
            shape.curve(to: NSPoint(x: rect.minX + r, y: rect.minY), controlPoint1: NSPoint(x: rect.minX, y: rect.minY), controlPoint2: NSPoint(x: rect.minX, y: rect.minY))
            shape.line(to: NSPoint(x: rect.maxX - r, y: rect.minY))
            shape.curve(to: NSPoint(x: rect.maxX, y: rect.minY + r), controlPoint1: NSPoint(x: rect.maxX, y: rect.minY), controlPoint2: NSPoint(x: rect.maxX, y: rect.minY))
            shape.line(to: NSPoint(x: rect.maxX, y: bottom))
            NSColor(white: 1, alpha: 0.11).setFill()
            shape.fill()
            shape.lineWidth = 1.5
            group.color.setStroke()
            shape.stroke()
        } else if isSelected {
            NSColor(white: 1, alpha: 0.11).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        } else if hover == .tab(i) || hover == .close(i) {
            NSColor(white: 1, alpha: 0.05).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        }
        let close = showsClose(i) ? layout.closeRects[i]?.offsetBy(dx: rect.minX - (layout.tabRects[i]?.minX ?? rect.minX), dy: 0) : nil
        let closeSpace: CGFloat = close == nil ? 0 : 16
        let color: NSColor = isSelected ? (isKey ? .labelColor : .secondaryLabelColor) : .secondaryLabelColor
        let attrs = titleAttributes(color, weight: isSelected ? .medium : .regular)
        let textHeight = (tab.title as NSString).size(withAttributes: attrs).height
        let textRect = NSRect(x: rect.minX + 9, y: rect.midY - textHeight / 2, width: rect.width - 18 - closeSpace, height: textHeight)
        (tab.title as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
        if let close {
            if hover == .close(i) || pressedClose == i {
                NSColor(white: 1, alpha: pressedClose == i ? 0.22 : 0.12).setFill()
                NSBezierPath(roundedRect: close, xRadius: 3, yRadius: 3).fill()
            }
            drawSymbol("xmark", size: 8, color: .secondaryLabelColor, in: close)
        }
    }

    private func textWidth(_ title: String, selected: Bool) -> CGFloat {
        ceil((title as NSString).size(withAttributes: titleAttributes(.white, weight: selected ? .medium : .regular)).width)
    }

    private func chipWidth(_ group: Group) -> CGFloat {
        if group.name.isEmpty { return 16 }
        let attrs = titleAttributes(.white, weight: .semibold)
        return min(110, ceil((group.name as NSString).size(withAttributes: attrs).width) + 14)
    }

    private func drawChip(_ group: Group, in rect: NSRect) {
        group.color.setFill()
        if group.name.isEmpty {
            NSBezierPath(ovalIn: NSRect(x: rect.midX - 5, y: rect.midY - 5, width: 10, height: 10)).fill()
            return
        }
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        let attrs = titleAttributes(NSColor(white: 0.08, alpha: 1), weight: .semibold)
        let h = (group.name as NSString).size(withAttributes: attrs).height
        (group.name as NSString).draw(with: NSRect(x: rect.minX + 7, y: rect.midY - h / 2, width: rect.width - 14, height: h),
                                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }

    private func drawPlus(in rect: NSRect) {
        if hover == .plus {
            NSColor(white: 1, alpha: 0.08).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        }
        drawSymbol("plus", size: 11, color: .secondaryLabelColor, in: rect)
    }

    private func drawSymbol(_ name: String, size: CGFloat, color: NSColor, in rect: NSRect) {
        guard let image = NSImage.symbol(name, size: size, weight: .medium, color: color) else { return }
        let s = image.size
        image.draw(in: NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height))
    }

    // MARK: - 말풍선(잘린 제목 전체)

    override func layout() {
        super.layout()
        removeAllToolTips()
        guard tabs.count > 1 else { return }
        let layout = layoutRects()
        for (i, rect) in layout.tabRects { addToolTip(rect, owner: self, userData: UnsafeMutableRawPointer(bitPattern: i + 1)) }
        for (g, rect) in layout.chipRects { addToolTip(rect, owner: self, userData: UnsafeMutableRawPointer(bitPattern: -(g + 1))) }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let n = Int(bitPattern: data)
        if n > 0, n - 1 < tabs.count { return tabs[n - 1].title }
        if n < 0, let group = groups[-n - 1] {
            let name = group.name.isEmpty ? "이름 없는 묶음" : group.name
            return group.collapsed ? "\(name) (눌러서 펴기)" : "\(name) (눌러서 접기)"
        }
        return ""
    }

    // MARK: - 마우스

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        // 탭이 하나일 때 + 는 마우스가 올라와 있는 동안만 보인다.
        if !hoveringStrip { hoveringStrip = true; needsDisplay = true }
        updateHover(event)
    }
    override func mouseExited(with event: NSEvent) {
        hoveringStrip = false
        hover = .none
        needsDisplay = true
    }

    private func updateHover(_ event: NSEvent) {
        let h = hit(at: convert(event.locationInWindow, from: nil))
        let newHover: Hit = tabs.count == 1 && h == .tab(0) ? .none : h
        if newHover != hover { hover = newHover; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch hit(at: point) {
        case .plus:
            delegate?.tabStripNewTab(self)
        case .chip(let g):
            delegate?.tabStrip(self, toggleGroup: g)
        case .close(let i):
            trackClose(i, event)
        case .tab(let i) where tabs.count > 1:
            if event.clickCount == 2 { return }
            // 탭마다 창이 따로라서, 누르자마자 탭을 바꾸면 끌기가 새로 뜬 창으로 넘어가 창이 끌려 간다.
            // 그래서 끌기가 끝나고(마우스를 뗀 뒤) 고른다.
            let (final, moved, group) = trackDrag(i, from: point, event)
            if moved { delegate?.tabStrip(self, assign: final, toGroup: group) }
            delegate?.tabStrip(self, select: final)
        default:
            if event.clickCount == 2 { titlebarDoubleClick() } else { window?.performDrag(with: event) }
        }
    }

    /// × 위에서 눌렀다 뗐을 때만 닫는다.
    private func trackClose(_ i: Int, _ event: NSEvent) {
        pressedClose = i
        needsDisplay = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let inside = hit(at: convert(next.locationInWindow, from: nil)) == .close(i)
            pressedClose = inside ? i : nil
            needsDisplay = true
            if next.type == .leftMouseUp {
                pressedClose = nil
                if inside { delegate?.tabStrip(self, close: i) }
                return
            }
        }
    }

    /// 탭을 옆으로 끌면 순서를 바꾼다.
    /// 끈 뒤의 자리, 실제로 끌었는지, 놓은 곳의 묶음.
    private func trackDrag(_ start: Int, from origin: NSPoint, _ event: NSEvent) -> (Int, Bool, Int?) {
        guard let startRect = layoutRects().tabRects[start] else { return (start, false, tabs[start].group) }
        let grab = origin.x - startRect.minX
        var index = start
        var began = false
        var lastX = origin.x
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            let point = convert(next.locationInWindow, from: nil)
            if !began, abs(point.x - origin.x) < 4 { continue }
            began = true
            var layout = layoutRects()
            guard var slot = layout.tabRects[index] else { break }
            let left = max(0, min(point.x - grab, bounds.width - slot.width))
            // 끄는 탭의 앞쪽 끝이 옆 탭의 가운데를 넘으면 자리를 바꾼다(막대 끝에서도 넘을 수 있게 가운데가 아니라 끝으로 잰다).
            if let pos = layout.order.firstIndex(of: index) {
                var target: Int?
                if pos + 1 < layout.order.count, let r = layout.tabRects[layout.order[pos + 1]], left + slot.width > r.midX, point.x > lastX {
                    target = layout.order[pos + 1]
                } else if pos > 0, let l = layout.tabRects[layout.order[pos - 1]], left < l.midX, point.x < lastX {
                    target = layout.order[pos - 1]
                }
                if let target {
                    delegate?.tabStrip(self, move: index, to: target)
                    index = target
                    layout = layoutRects()
                    slot = layout.tabRects[index] ?? slot
                }
            }
            dragging = (index, left - slot.minX)
            dropGroup = group(under: left + slot.width / 2, dragging: index, layout: layout)
            lastX = point.x
            needsDisplay = true
        }
        let group = began ? dropGroup : tabs[index].group
        dragging = nil
        dropGroup = nil
        needsDisplay = true
        return (index, began, group)
    }

    /// x(끄는 탭의 가운데)가 어느 묶음 자리 안에 있는지. 묶음 자리 = 이름표 + 끄는 탭을 뺀 그 묶음의 보이는 탭.
    func group(under x: CGFloat, dragging index: Int, layout: Layout) -> Int? {
        for (g, chip) in layout.chipRects {
            var span = chip
            if groups[g]?.collapsed != true {
                for i in layout.order where i != index && tabs[i].group == g {
                    if let r = layout.tabRects[i] { span = span.union(r) }
                }
            }
            if x >= span.minX - 2, x <= span.maxX + 2 { return g }
        }
        return nil
    }

    /// 스냅숏 도구용: 끌고 있는 모습을 그대로 그려 본다.
    func previewDrag(_ index: Int, offset: CGFloat) {
        dragging = (index, offset)
        let layout = layoutRects()
        if let slot = layout.tabRects[index] { dropGroup = group(under: slot.midX + offset, dragging: index, layout: layout) }
        needsDisplay = true
    }

    private func titlebarDoubleClick() {
        let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
        switch action {
        case "Minimize": window?.performMiniaturize(nil)
        case "None": break
        default: window?.performZoom(nil)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        switch hit(at: convert(event.locationInWindow, from: nil)) {
        case .tab(let i), .close(let i): return delegate?.tabStrip(self, menuForTab: i)
        case .chip(let g): return delegate?.tabStrip(self, menuForGroup: g)
        default: return nil
        }
    }
}
