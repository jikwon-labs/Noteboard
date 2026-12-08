import AppKit

/// 그림판 바탕. 그린 선은 비트맵 한 장에 쌓고, 그리는 중인 선만 따로 그린다.
/// 비트맵은 투명 바탕이고, 화면과 저장할 때 어두운 배경을 깐다. 지우개는 비트맵을 투명하게 지운다.
///
/// 좌표는 두 가지다. 보기 좌표(이 보기의 왼쪽 위가 0)와 그림 좌표(그림 전체의 기준점이 0).
/// 마우스 가운데 버튼으로 끌거나 두 손가락으로 쓸면 보기가 그림 위를 움직인다(`offset`).
/// 비트맵은 선을 그은 자리까지 늘어난다(왼쪽·위로도).
final class CanvasView: NSView {
    struct Pen: Equatable {
        var color: NSColor
        var width: CGFloat
    }

    static let colors: [(name: String, color: NSColor)] = [
        ("흰색", NSColor(hex: 0xE6E6E8)),
        ("주황", NSColor(hex: 0xE2A658)),
        ("빨강", NSColor(hex: 0xFF6B6B)),
        ("파랑", NSColor(hex: 0x8AB4F8)),
        ("초록", NSColor(hex: 0x7DD3A0)),
    ]
    static let widths: [(name: String, width: CGFloat)] = [("가늘게", 2), ("보통", 4), ("굵게", 9)]
    static let eraserScale: CGFloat = 4

    var pen = Pen(color: CanvasView.colors[0].color, width: 4) {
        didSet { if pen != oldValue { penChanged() } }
    }
    var isErasing = false {
        didSet { if isErasing != oldValue { penChanged() } }
    }
    /// 선을 하나 그리거나 지울 때마다.
    var onChange: (() -> Void)?
    /// 펜(색·굵기·지우개)이 바뀔 때마다. 도구 막대가 표시를 맞춘다.
    var onPenChange: (() -> Void)?
    /// 그린 적이 있거나 파일에서 읽었는지. 아무것도 안 그린 새 그림은 저장하지 않는다.
    private(set) var hasContent = false

    private var bitmap: CGContext?
    /// 비트맵이 덮는 영역(그림 좌표, pt).
    private var bitmapRect: CGRect = .zero
    /// 보기 왼쪽 위가 그림 좌표의 어디인지. 화면을 움직이면 바뀐다.
    private(set) var offset: CGPoint = .zero
    /// 비트맵 1pt 당 픽셀 수.
    private var scale: CGFloat = 2
    /// 그리는 중인 선(보기 좌표).
    private var points: [NSPoint] = []
    private var isPanning = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var strokeWidth: CGFloat { isErasing ? pen.width * Self.eraserScale : pen.width }

    // MARK: - 비트맵

    private var visibleCanvasRect: CGRect { CGRect(origin: offset, size: bounds.size) }

    private static func makeContext(pixelWidth: Int, pixelHeight: Int) -> CGContext? {
        let ctx = CGContext(data: nil, width: max(pixelWidth, 1), height: max(pixelHeight, 1), bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.setLineCap(.round)
        ctx?.setLineJoin(.round)
        ctx?.interpolationQuality = .high
        return ctx
    }

    /// 지금 보이는 영역까지 비트맵을 늘린다(창 크기를 키웠을 때).
    func ensureCanvas(covering size: NSSize) {
        ensureCanvas(covering: CGRect(origin: offset, size: size))
    }

    /// 비트맵이 이 영역(그림 좌표)을 덮게 늘린다. 줄이지는 않고, 있던 그림은 제자리에 둔다.
    private func ensureCanvas(covering rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        if bitmap == nil { scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
        let wanted = (bitmap == nil ? rect : bitmapRect.union(rect)).integral
        if bitmap != nil, wanted == bitmapRect { return }
        guard let ctx = Self.makeContext(pixelWidth: Int((wanted.width * scale).rounded(.up)),
                                         pixelHeight: Int((wanted.height * scale).rounded(.up))) else { return }
        if let old = bitmap?.makeImage() {
            // CG 픽셀 좌표는 아래가 0 이다.
            let x = (bitmapRect.minX - wanted.minX) * scale
            let y = (wanted.maxY - bitmapRect.maxY) * scale
            ctx.draw(old, in: CGRect(x: x, y: y, width: CGFloat(old.width), height: CGFloat(old.height)))
        }
        bitmap = ctx
        bitmapRect = wanted
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if newSize.width > 0, newSize.height > 0 { ensureCanvas(covering: newSize) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if bounds.width > 0 { ensureCanvas(covering: bounds.size) }
    }

    /// 그림 좌표(pt, 위가 0)로 비트맵에 그리도록 좌표를 맞춘다.
    private func withCanvasCoordinates(_ body: (CGContext) -> Void) {
        guard let ctx = bitmap else { return }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(ctx.height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -bitmapRect.minX, y: -bitmapRect.minY)
        body(ctx)
        ctx.restoreGState()
    }

    // MARK: - 화면 움직이기

    /// 보기를 그림 위에서 움직인다(오른쪽으로 끌면 그림이 오른쪽으로 따라온다).
    func pan(by delta: CGSize) {
        offset.x -= delta.width
        offset.y -= delta.height
        needsDisplay = true
    }

    /// 처음 자리로(0 키).
    func resetPan() {
        offset = .zero
        needsDisplay = true
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return super.otherMouseDown(with: event) }
        isPanning = true
        NSCursor.closedHand.push()
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard isPanning else { return super.otherMouseDragged(with: event) }
        pan(by: CGSize(width: event.deltaX, height: event.deltaY))
    }

    override func otherMouseUp(with event: NSEvent) {
        guard isPanning else { return super.otherMouseUp(with: event) }
        isPanning = false
        NSCursor.pop()
        window?.invalidateCursorRects(for: self)
    }

    /// 트랙패드 두 손가락 쓸기·마우스 휠도 화면을 움직인다.
    override func scrollWheel(with event: NSEvent) {
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        pan(by: CGSize(width: event.scrollingDeltaX * factor, height: event.scrollingDeltaY * factor))
    }

    // MARK: - 읽기·저장

    func load(png data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        bitmap = nil
        offset = .zero
        history.removeAllActions()
        ensureCanvas(covering: CGRect(origin: .zero, size: size).union(CGRect(origin: .zero, size: bounds.size)))
        guard let ctx = bitmap else { return }
        ctx.draw(image, in: CGRect(x: 0, y: CGFloat(ctx.height - image.height), width: CGFloat(image.width), height: CGFloat(image.height)))
        hasContent = true
        needsDisplay = true
    }

    /// 어두운 배경을 깐 PNG. 화면 배율에 맞춰 PNG 에 해상도(DPI)도 적어 둔다.
    func pngData() -> Data? {
        guard let ctx = bitmap, let image = ctx.makeImage(),
              let out = Self.makeContext(pixelWidth: ctx.width, pixelHeight: ctx.height) else { return nil }
        out.setFillColor(Theme.background.cgColor)
        out.fill(CGRect(x: 0, y: 0, width: out.width, height: out.height))
        out.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flat = out.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: flat)
        rep.size = bitmapRect.size
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - 실행 취소

    /// 그림판만의 실행 취소 기록. 노트 창에 붙어 있어도 글 편집과 섞이지 않는다.
    private let history: UndoManager = {
        let manager = UndoManager()
        manager.levelsOfUndo = 40
        return manager
    }()

    override var undoManager: UndoManager? { history }

    @objc func undo(_ sender: Any?) { history.undo() }
    @objc func redo(_ sender: Any?) { history.redo() }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return history.canUndo
        case #selector(redo(_:)): return history.canRedo
        default: return true
        }
    }

    /// 빈 그림판으로 되돌린다(다른 노트를 열 때). 실행 취소 기록도 지운다.
    func reset() {
        bitmap = nil
        bitmapRect = .zero
        offset = .zero
        hasContent = false
        points = []
        history.removeAllActions()
        if bounds.width > 0 { ensureCanvas(covering: bounds.size) }
        needsDisplay = true
    }

    private struct Snapshot {
        var image: CGImage?
        var rect: CGRect
        var hadContent: Bool
    }

    private func snapshot() -> Snapshot { Snapshot(image: bitmap?.makeImage(), rect: bitmapRect, hadContent: hasContent) }

    private func restore(_ state: Snapshot) {
        let current = snapshot()
        undoManager?.registerUndo(withTarget: self) { $0.restore(current) }
        if let image = state.image, let ctx = Self.makeContext(pixelWidth: image.width, pixelHeight: image.height) {
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            bitmap = ctx
            bitmapRect = state.rect
        }
        hasContent = state.hadContent
        needsDisplay = true
        onChange?()
    }

    private func registerUndo(_ name: String) {
        let before = snapshot()
        undoManager?.registerUndo(withTarget: self) { $0.restore(before) }
        undoManager?.setActionName(name)
    }

    /// 전부 지운다(실행 취소 가능).
    func clear() {
        guard let ctx = bitmap else { return }
        registerUndo("모두 지우기")
        ctx.clear(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        needsDisplay = true
        onChange?()
    }

    // MARK: - 그리기

    /// 점들(보기 좌표)을 이어 선 하나를 비트맵에 그린다. 마우스로 그릴 때와 시험에서 같이 쓴다.
    func commitStroke(_ viewPoints: [NSPoint]) {
        guard !viewPoints.isEmpty else { return }
        let pts = viewPoints.map { NSPoint(x: $0.x + offset.x, y: $0.y + offset.y) }
        let width = strokeWidth
        registerUndo(isErasing ? "지우기" : "그리기")
        if !isErasing {
            // 화면을 움직여 비트맵 밖에 그었으면 그 자리까지 늘린다.
            let xs = pts.map(\.x), ys = pts.map(\.y)
            let bounds = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            ensureCanvas(covering: bounds.insetBy(dx: -width, dy: -width))
        }
        withCanvasCoordinates { ctx in
            ctx.setBlendMode(isErasing ? .clear : .normal)
            ctx.setStrokeColor(pen.color.cgColor)
            ctx.setFillColor(pen.color.cgColor)
            ctx.setLineWidth(width)
            if pts.count == 1 {
                let p = pts[0]
                ctx.fillEllipse(in: CGRect(x: p.x - width / 2, y: p.y - width / 2, width: width, height: width))
            } else {
                ctx.addPath(Self.smoothPath(pts))
                ctx.strokePath()
            }
        }
        if !isErasing { hasContent = true }
        needsDisplay = true
        onChange?()
    }

    /// 점 사이 가운데를 지나는 2차 곡선으로 부드럽게 잇는다.
    private static func smoothPath(_ pts: [NSPoint]) -> CGPath {
        let path = CGMutablePath()
        path.move(to: pts[0])
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        for i in 1..<pts.count - 1 {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: pts[i])
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        points = [convert(event.locationInWindow, from: nil)]
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let last = points.last, hypot(p.x - last.x, p.y - last.y) < 0.8 { return }
        points.append(p)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let stroke = points
        points = []
        commitStroke(stroke)
    }

    /// 단축 키(E, 1~5). 처리했으면 true.
    var onKey: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.performClose(nil); return }
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty, event.charactersIgnoringModifiers == "0" {
            resetPan()
            return
        }
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    // MARK: - 커서: 붓 크기만 한 동그라미

    private func penChanged() {
        window?.invalidateCursorRects(for: self)
        onPenChange?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: Self.brushCursor(diameter: strokeWidth, erasing: isErasing))
    }

    /// 지금 굵기를 그대로 보여 주는 동그라미 커서. 어떤 바탕에서도 보이게 밝은 테두리 + 어두운 외곽선.
    static func brushCursor(diameter: CGFloat, erasing: Bool) -> NSCursor {
        let d = max(diameter, 4)
        let side = ceil(d + 6)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let circle = NSRect(x: (side - d) / 2, y: (side - d) / 2, width: d, height: d)
            let outer = NSBezierPath(ovalIn: circle.insetBy(dx: -1, dy: -1))
            outer.lineWidth = 1
            NSColor.black.withAlphaComponent(0.6).setStroke()
            outer.stroke()
            let inner = NSBezierPath(ovalIn: circle)
            inner.lineWidth = 1
            NSColor.white.withAlphaComponent(0.9).setStroke()
            if erasing { inner.setLineDash([2, 2], count: 2, phase: 0) }
            inner.stroke()
            // 가는 붓은 동그라미가 작아서 가운데 점으로 끝을 보여 준다.
            if d < 8 {
                NSColor.white.setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.midX - 0.75, y: rect.midY - 0.75, width: 1.5, height: 1.5)).fill()
            }
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: side / 2, y: side / 2))
    }

    // MARK: - 화면에 그리기

    override func draw(_ dirtyRect: NSRect) {
        Theme.background.setFill()
        bounds.intersection(dirtyRect).fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if let image = bitmap?.makeImage() {
            let rect = bitmapRect.offsetBy(dx: -offset.x, dy: -offset.y)
            ctx.saveGState()
            ctx.clip(to: bounds)
            // 뒤집힌(위가 0) 보기라 이미지를 한 번 더 뒤집어 바로 세운다.
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
            ctx.restoreGState()
        }
        guard !points.isEmpty else {
            if !hasContent { drawPlaceholder() }
            return
        }
        // 그리는 중인 선. 지우개는 배경색으로 미리 보여 준다.
        let width = strokeWidth
        let color = isErasing ? Theme.background : pen.color
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(width)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        if points.count == 1 {
            let p = points[0]
            ctx.fillEllipse(in: CGRect(x: p.x - width / 2, y: p.y - width / 2, width: width, height: width))
        } else {
            ctx.addPath(Self.smoothPath(points))
            ctx.strokePath()
        }
    }

    private func drawPlaceholder() {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.syntax]
        let lines = ["마우스나 트랙패드로 그려 보세요", "가운데 버튼·두 손가락으로 화면 이동"]
        var y = bounds.height / 2 - 16
        for line in lines {
            let text = line as NSString
            let size = text.size(withAttributes: attrs)
            text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: y), withAttributes: attrs)
            y += size.height + 4
        }
    }
}
