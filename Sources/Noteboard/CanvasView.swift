import AppKit

/// 그림판 바탕. 그린 선은 비트맵 한 장에 쌓고, 그리는 중인 선만 따로 그린다.
/// 비트맵은 투명 바탕이고, 화면과 저장할 때 어두운 배경을 깐다. 지우개는 비트맵을 투명하게 지운다.
///
/// 좌표는 두 가지다. 보기 좌표(이 보기의 왼쪽 위가 0)와 그림 좌표(그림 전체의 기준점이 0).
/// 마우스 가운데 버튼으로 끌거나 두 손가락으로 쓸면 보기가 그림 위를 움직인다(`offset`).
/// 그림은 보이는 자리와 선을 그은 자리까지 늘어난다(왼쪽·위로도). 비트맵은 처음 그릴 때 만들고, 넓히는 일도 그리거나 저장할 때 한다.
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
    /// 지금 있는 그림 파일을 읽지 못했는지(깨졌거나 권한이 없는 파일). 다시 읽을 때까지 그리지도 저장하지도 않는다.
    private(set) var isUnreadable = false

    private var bitmap: CGContext?
    /// 비트맵이 덮는 영역(그림 좌표, pt).
    private var bitmapRect: CGRect = .zero
    /// 그림이 덮어야 하는 영역(그림 좌표, pt). 창을 넓히면 여기만 넓어지고 비트맵은 필요할 때 따라간다.
    private var canvasRect: CGRect = .zero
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

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func makeContext(pixelWidth: Int, pixelHeight: Int) -> CGContext? {
        let ctx = CGContext(data: nil, width: max(pixelWidth, 1), height: max(pixelHeight, 1), bitsPerComponent: 8,
                            bytesPerRow: 0, space: colorSpace,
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

    /// 그림이 이 영역(그림 좌표)을 덮게 넓힌다. 줄이지는 않는다.
    private func ensureCanvas(covering rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        canvasRect = (canvasRect.isEmpty ? rect : canvasRect.union(rect)).integral
    }

    /// 비트맵을 그림 크기에 맞춘다. 있던 그림은 제자리에 둔다.
    private func fitBitmap() {
        guard !canvasRect.isEmpty, bitmap == nil || bitmapRect != canvasRect else { return }
        if bitmap == nil { scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
        guard let ctx = Self.makeContext(pixelWidth: Int((canvasRect.width * scale).rounded(.up)),
                                         pixelHeight: Int((canvasRect.height * scale).rounded(.up))) else {
            // 메모리가 모자라 못 넓히면 있던 만큼만 쓴다.
            if bitmap != nil { canvasRect = bitmapRect }
            return
        }
        if let old = bitmap { copyRows(from: old, at: bitmapRect, to: ctx, at: canvasRect) }
        bitmap = ctx
        bitmapRect = canvasRect
    }

    /// 두 비트맵이 겹치는 자리의 픽셀을 그대로 옮긴다. 큰 그림을 넓힐 때 복사본을 하나 더 만들지 않게 줄 단위로 바로 옮긴다.
    private func copyRows(from old: CGContext, at oldRect: CGRect, to new: CGContext, at newRect: CGRect) {
        let area = oldRect.intersection(newRect)
        guard !area.isEmpty, let source = old.data, let target = new.data else { return }
        func pixel(_ value: CGFloat) -> Int { Int((value * scale).rounded()) }
        let sx = pixel(area.minX - oldRect.minX), sy = pixel(area.minY - oldRect.minY)
        let tx = pixel(area.minX - newRect.minX), ty = pixel(area.minY - newRect.minY)
        let width = min(pixel(area.width), old.width - sx, new.width - tx)
        let height = min(pixel(area.height), old.height - sy, new.height - ty)
        guard width > 0, height > 0 else { return }
        for row in 0..<height {
            memcpy(target + (ty + row) * new.bytesPerRow + tx * 4, source + (sy + row) * old.bytesPerRow + sx * 4, width * 4)
        }
    }

    /// 그림 하나가 쓸 수 있는 픽셀 수(메모리 320MB). 화면을 끝없이 옮겨 가며 그리면 비트맵이 컴퓨터 메모리를 다 쓴다.
    static let maxPixels: CGFloat = 80_000_000

    /// 보기를 이 자리로 옮겨 그렸을 때 그림이 차지할 픽셀 수.
    private func pixelCount(viewing offset: CGPoint) -> CGFloat {
        let view = CGRect(origin: offset, size: bounds.size)
        let area = (canvasRect.isEmpty ? view : canvasRect.union(view)).size
        return area.width * area.height * scale * scale
    }

    /// 그림의 네모난 한 조각(그림 좌표)과 그 픽셀.
    private struct Pixels {
        var rect: CGRect
        var width: Int
        var height: Int
        var data: Data

        var image: CGImage? {
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                           space: CanvasView.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// 비트맵에서 이 자리(그림 좌표)의 픽셀만 복사한다. 비트맵 밖이면 nil.
    /// 통째로 `makeImage()` 하면 다음 선을 그을 때마다 그림 전체가 복사된다.
    private func pixels(in rect: CGRect) -> Pixels? {
        guard let ctx = bitmap, let base = ctx.data else { return nil }
        let area = rect.integral.intersection(bitmapRect)
        guard !area.isNull, area.width >= 1, area.height >= 1 else { return nil }
        let x = Int(((area.minX - bitmapRect.minX) * scale).rounded()), y = Int(((area.minY - bitmapRect.minY) * scale).rounded())
        let width = min(Int((area.width * scale).rounded()), ctx.width - x)
        let height = min(Int((area.height * scale).rounded()), ctx.height - y)
        guard width > 0, height > 0 else { return nil }
        var data = Data(count: width * height * 4)
        data.withUnsafeMutableBytes { out in
            for row in 0..<height {
                memcpy(out.baseAddress! + row * width * 4, base + (y + row) * ctx.bytesPerRow + x * 4, width * 4)
            }
        }
        return Pixels(rect: area, width: width, height: height, data: data)
    }

    /// 복사해 둔 픽셀을 제자리에 그대로 덮어쓴다.
    private func put(_ pixels: Pixels) {
        guard let ctx = bitmap, let image = pixels.image else { return }
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        ctx.interpolationQuality = .none
        // CG 픽셀 좌표는 아래가 0 이다.
        ctx.draw(image, in: CGRect(x: (pixels.rect.minX - bitmapRect.minX) * scale,
                                   y: CGFloat(ctx.height - pixels.height) - (pixels.rect.minY - bitmapRect.minY) * scale,
                                   width: CGFloat(pixels.width), height: CGFloat(pixels.height)))
        ctx.restoreGState()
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
        // 그림이 너무 커질 자리로는 가지 않는다. 이미 큰 그림을 연 경우에는 그 안에서 움직일 수 있다.
        let limit = max(Self.maxPixels, pixelCount(viewing: offset))
        for step in [CGPoint(x: delta.width, y: 0), CGPoint(x: 0, y: delta.height)] {
            let moved = CGPoint(x: offset.x - step.x, y: offset.y - step.y)
            if pixelCount(viewing: moved) <= limit { offset = moved }
        }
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

    /// 읽었으면 true. 못 읽으면 보이던 그림은 그대로 두고 고치기만 막는다(다른 프로그램이 쓰는 도중이면 곧 다시 읽는다).
    @discardableResult
    func load(contentsOf url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            isUnreadable = true
            // 옛 그림으로 되돌리는 것도 고치기다. 다시 읽으면 어차피 새 그림과 맞지 않는 기록이다.
            history.removeAllActions()
            needsDisplay = true
            return false
        }
        isUnreadable = false
        scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        bitmap = nil
        canvasRect = .zero
        offset = .zero
        history.removeAllActions()
        ensureCanvas(covering: CGRect(origin: .zero, size: size).union(CGRect(origin: .zero, size: bounds.size)))
        fitBitmap()
        guard let ctx = bitmap else {
            hasContent = false
            isUnreadable = true
            return false
        }
        ctx.draw(image, in: CGRect(x: 0, y: CGFloat(ctx.height - image.height), width: CGFloat(image.width), height: CGFloat(image.height)))
        hasContent = true
        needsDisplay = true
        return true
    }

    /// 어두운 배경을 깐 PNG. 화면 배율에 맞춰 PNG 에 해상도(DPI)도 적어 둔다.
    func pngData() -> Data? { pngEncoder()?() }

    /// 지금 그림을 복사해 두고, 그것을 PNG 로 바꾸는 일을 돌려준다. 오래 걸리므로 자동 저장은 이 일을 다른 스레드에서 한다.
    func pngEncoder() -> (() -> Data?)? {
        fitBitmap()
        guard let copy = pixels(in: bitmapRect) else { return nil }
        let size = bitmapRect.size
        let background = Theme.background.cgColor
        return {
            guard let image = copy.image,
                  let out = Self.makeContext(pixelWidth: copy.width, pixelHeight: copy.height) else { return nil }
            let full = CGRect(x: 0, y: 0, width: copy.width, height: copy.height)
            out.setFillColor(background)
            out.fill(full)
            out.draw(image, in: full)
            guard let flat = out.makeImage() else { return nil }
            let rep = NSBitmapImageRep(cgImage: flat)
            rep.size = size
            return rep.representation(using: .png, properties: [:])
        }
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

    /// 읽지 못한 그림 파일을 덮어쓰게 될 고치기는 막고 소리로 알린다.
    private func canEdit() -> Bool {
        if isUnreadable { NSSound.beep() }
        return !isUnreadable
    }

    /// 읽지 못하던 파일이 없어졌다. 지킬 파일이 없으니 보이던 그림에 이어서 그릴 수 있다.
    func unreadableFileRemoved() {
        guard isUnreadable else { return }
        isUnreadable = false
        needsDisplay = true
    }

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
        canvasRect = .zero
        offset = .zero
        hasContent = false
        isUnreadable = false
        points = []
        history.removeAllActions()
        if bounds.width > 0 { ensureCanvas(covering: bounds.size) }
        needsDisplay = true
    }

    /// 실행 취소 하나. 그림 전체가 아니라 바뀐 네모만 들고 있는다(전체를 40번 들고 있으면 큰 창에서 메모리를 수백 MB 쓴다).
    private struct Change {
        var pixels: Pixels?
        var isCompressed = false
        /// 그때 그림이 덮던 영역.
        var canvasRect: CGRect
        var hadContent: Bool
    }

    private func change(in rect: CGRect, canvasRect: CGRect) -> Change {
        var out = Change(pixels: pixels(in: rect), canvasRect: canvasRect, hadContent: hasContent)
        // 큰 조각(모두 지우기 등)은 대부분 빈 자리라 눌러 담으면 아주 작아진다.
        // 누른 결과는 원래 크기만큼 자리를 잡고 있으므로 딱 맞게 옮겨 담는다.
        if let data = out.pixels?.data, data.count > 1 << 16, let small = try? (data as NSData).compressed(using: .lz4) {
            out.pixels?.data = Data(bytes: small.bytes, count: small.length)
            out.isCompressed = true
        }
        return out
    }

    private func restore(_ old: Change) {
        // 되돌릴 자리가 비트맵 밖이면(다시 실행) 먼저 넓히고, 다 되돌린 뒤 그때의 크기로 맞춘다.
        let before = canvasRect
        ensureCanvas(covering: old.canvasRect)
        fitBitmap()
        let current = change(in: old.pixels?.rect ?? .zero, canvasRect: before)
        undoManager?.registerUndo(withTarget: self) { $0.restore(current) }
        if var pixels = old.pixels {
            if old.isCompressed, let data = try? (pixels.data as NSData).decompressed(using: .lz4) { pixels.data = data as Data }
            put(pixels)
        }
        canvasRect = old.canvasRect
        fitBitmap()
        hasContent = old.hadContent
        needsDisplay = true
        onChange?()
    }

    /// `rect`(그림 좌표)를 고치기 직전에 부른다. `canvasRect` 는 이번에 넓히기 전의 그림 영역.
    private func registerUndo(_ name: String, changing rect: CGRect, canvasRect: CGRect) {
        let before = change(in: rect, canvasRect: canvasRect)
        undoManager?.registerUndo(withTarget: self) { $0.restore(before) }
        undoManager?.setActionName(name)
    }

    /// 전부 지운다(실행 취소 가능).
    func clear() {
        guard canEdit(), let ctx = bitmap else { return }
        registerUndo("모두 지우기", changing: bitmapRect, canvasRect: canvasRect)
        ctx.clear(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        needsDisplay = true
        onChange?()
    }

    // MARK: - 그리기

    /// 점들(보기 좌표)을 이어 선 하나를 비트맵에 그린다. 마우스로 그릴 때와 시험에서 같이 쓴다.
    func commitStroke(_ viewPoints: [NSPoint]) {
        guard !viewPoints.isEmpty, !isUnreadable else { return }
        let pts = viewPoints.map { NSPoint(x: $0.x + offset.x, y: $0.y + offset.y) }
        let width = strokeWidth
        let touched = Self.bounds(of: pts).insetBy(dx: -width, dy: -width)
        let before = canvasRect
        // 화면을 움직여 그림 밖에 그었으면 그 자리까지 늘린다.
        if !isErasing { ensureCanvas(covering: touched) }
        fitBitmap()
        registerUndo(isErasing ? "지우기" : "그리기", changing: touched, canvasRect: before)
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
        // 처음 그으면 안내 문구가 사라지므로 전체를, 아니면 선이 지나간 자리만 다시 그린다.
        if hasContent || isErasing { setNeedsDisplay(touched.offsetBy(dx: -offset.x, dy: -offset.y)) } else { needsDisplay = true }
        if !isErasing { hasContent = true }
        onChange?()
    }

    private static func bounds(of pts: ArraySlice<NSPoint>) -> CGRect {
        guard let first = pts.first else { return .null }
        return pts.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    private static func bounds(of pts: [NSPoint]) -> CGRect { bounds(of: pts[...]) }

    /// 점 사이 가운데를 지나는 2차 곡선으로 부드럽게 잇는다. `clip` 을 주면 그 안에 걸치는 토막만 잇는다(긴 선을 끄는 동안).
    private static func smoothPath(_ pts: [NSPoint], clip: CGRect? = nil) -> CGPath {
        let path = CGMutablePath()
        func middle(_ i: Int) -> CGPoint { CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2) }
        var pen: CGPoint?
        // 토막 i: 앞 가운데에서 점 i 를 끼고 뒤 가운데까지. 첫 토막과 끝 토막은 점에서 시작하고 끝난다.
        for i in 1..<pts.count {
            let isLast = i == pts.count - 1
            let start = i == 1 ? pts[0] : middle(i - 1)
            let end = isLast ? pts[i] : middle(i)
            if let clip {
                let p = pts[i]
                guard min(start.x, p.x, end.x) <= clip.maxX, max(start.x, p.x, end.x) >= clip.minX,
                      min(start.y, p.y, end.y) <= clip.maxY, max(start.y, p.y, end.y) >= clip.minY else { continue }
            }
            if pen != start { path.move(to: start) }
            if isLast { path.addLine(to: end) } else { path.addQuadCurve(to: end, control: pts[i]) }
            pen = end
        }
        return path
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard canEdit() else { return }
        points = [convert(event.locationInWindow, from: nil)]
        if hasContent { redrawStroke(from: 0) } else { needsDisplay = true }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !points.isEmpty else { return }
        let p = convert(event.locationInWindow, from: nil)
        if let last = points.last, hypot(p.x - last.x, p.y - last.y) < 0.8 { return }
        points.append(p)
        redrawStroke(from: points.count - 3)
    }

    /// 그리는 중인 선에서 이 점부터 끝까지의 자리만 다시 그린다.
    private func redrawStroke(from index: Int) {
        setNeedsDisplay(Self.bounds(of: points[max(0, index)...]).insetBy(dx: -strokeWidth, dy: -strokeWidth))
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
        // 다시 그릴 자리만 복사해서 그린다. 가장자리가 비치지 않게 조금 넉넉히(밖은 AppKit 이 잘라 낸다).
        let wanted = bounds.intersection(dirtyRect).insetBy(dx: -2, dy: -2).offsetBy(dx: offset.x, dy: offset.y)
        if let part = pixels(in: wanted), let image = part.image {
            let rect = part.rect.offsetBy(dx: -offset.x, dy: -offset.y)
            ctx.saveGState()
            ctx.clip(to: bounds.intersection(dirtyRect))
            // 뒤집힌(위가 0) 보기라 이미지를 한 번 더 뒤집어 바로 세운다.
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
            ctx.restoreGState()
        }
        guard !points.isEmpty else {
            if !hasContent || isUnreadable { drawPlaceholder() }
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
            ctx.addPath(Self.smoothPath(points, clip: dirtyRect.insetBy(dx: -width, dy: -width)))
            ctx.strokePath()
        }
    }

    private func drawPlaceholder() {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.syntax]
        let lines = isUnreadable ? ["그림 파일을 읽지 못했습니다", "원래 파일을 지키려고 그리기를 막았습니다"]
            : ["마우스나 트랙패드로 그려 보세요", "가운데 버튼·두 손가락으로 화면 이동"]
        var y = bounds.height / 2 - 16
        if hasContent {
            // 보이던 그림 위에서도 글이 읽히게 뒤를 가린다.
            let width = lines.map { ($0 as NSString).size(withAttributes: attrs).width }.max() ?? 0
            Theme.background.setFill()
            NSRect(x: (bounds.width - width) / 2 - 12, y: y - 10, width: width + 24, height: 56).fill()
        }
        for line in lines {
            let text = line as NSString
            let size = text.size(withAttributes: attrs)
            text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: y), withAttributes: attrs)
            y += size.height + 4
        }
    }
}
