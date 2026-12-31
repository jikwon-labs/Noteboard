import AppKit
import NoteboardCore

/// 왼쪽 줄 번호. 자동 줄바꿈된 긴 줄도 번호는 하나로 센다. 커서가 있는 줄 번호는 밝게.
/// 번호를 누르면 그 줄 전체를, 끌면 여러 줄을 고른다. ⌥ 를 누르고 누르면 북마크.
final class LineNumberRulerView: NSRulerView {
    private weak var textView: EditorTextView?
    var textFont: NSFont = Theme.editorFont(13) {
        didSet {
            guard textFont != oldValue else { return }
            numberFont = .monospacedDigitSystemFont(ofSize: max(9, textFont.pointSize - 1.5), weight: .regular)
            digitWidth = Self.digitWidth(numberFont)
            linesChanged()
        }
    }
    private var numberFont: NSFont = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
    /// 숫자 하나의 폭(고정폭 숫자라 모두 같다).
    private lazy var digitWidth = Self.digitWidth(numberFont)

    private static func digitWidth(_ font: NSFont) -> CGFloat {
        ("8" as NSString).size(withAttributes: [.font: font]).width
    }

    init(textView: EditorTextView, scrollView: NSScrollView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 34
        // 스크롤하면 위로 반쯤 나간 번호가 제목 표시줄(신호등 자리)에 그려지지 않게 자른다.
        clipsToBounds = true
    }

    required init(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var requiredThickness: CGFloat { ruleThickness }

    /// 글이나 글자 크기가 바뀐 뒤에 부른다. 줄 수 자릿수에 폭을 맞추고 다시 그린다.
    func linesChanged() {
        let digits = max(2, String(textView?.lineIndex.count ?? 1).count)
        let thickness = ceil(CGFloat(digits) * digitWidth + 20)
        if abs(thickness - ruleThickness) > 0.5 { ruleThickness = thickness }
        needsDisplay = true
    }

    // MARK: 줄 번호를 눌러 줄 고르기

    /// 끌기 시작한 줄(들). 끄는 동안 여기서부터 지금 줄까지 고른다.
    private var dragAnchor: NSRange?

    /// 자 안의 높이 y 에 있는 줄 전체(줄바꿈 포함)의 글자 범위.
    func lineRange(atRulerY y: CGFloat) -> NSRange? {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return nil }
        let ns = tv.liveText
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        let containerY = convert(NSPoint(x: 0, y: y), to: tv).y - tv.textContainerOrigin.y
        // 줄바꿈으로 끝난 글의 마지막 빈 줄.
        let extra = lm.extraLineFragmentRect
        if !extra.isEmpty, containerY >= extra.minY { return NSRange(location: ns.length, length: 0) }
        let glyph = lm.glyphIndex(for: NSPoint(x: 0, y: max(0, containerY)), in: tc)
        return ns.lineRange(for: NSRange(location: lm.characterIndexForGlyph(at: glyph), length: 0))
    }

    override func mouseDown(with event: NSEvent) {
        guard let tv = textView, !tv.hasMarkedText(),
              let line = lineRange(atRulerY: convert(event.locationInWindow, from: nil).y) else { return }
        window?.makeFirstResponder(tv)
        // ⌥ 를 누르고 누르면 그 줄에 북마크를 붙이거나 뗀다.
        if event.modifierFlags.contains(.option) {
            dragAnchor = nil
            tv.toggleBookmark(line: tv.lineIndex.line(at: line.location))
            return
        }
        // ⇧ 를 누르고 누르면 지금 고른 곳에서 이 줄까지.
        let anchor = event.modifierFlags.contains(.shift) ? NSUnionRange(tv.selectedRange(), line) : line
        dragAnchor = event.modifierFlags.contains(.shift) ? tv.selectedRange() : line
        tv.setSelectedRange(anchor)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let tv = textView, let anchor = dragAnchor else { return }
        tv.autoscroll(with: event)
        guard let line = lineRange(atRulerY: convert(event.locationInWindow, from: nil).y) else { return }
        tv.setSelectedRange(NSUnionRange(anchor, line))
    }

    override func mouseUp(with event: NSEvent) {
        dragAnchor = nil
    }

    // 기본 구현이 그리는 경계선(제목 표시줄까지 비친다)을 빼고 번호만 그린다.
    override func draw(_ dirtyRect: NSRect) {
        drawHashMarksAndLabels(in: dirtyRect)
    }

    /// 북마크한 줄 번호 왼쪽에 그리는 작은 리본.
    private func drawBookmark(top: CGFloat) {
        let width: CGFloat = 5
        let height = max(7, numberFont.capHeight + 1)
        let x: CGFloat = 3
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: top))
        path.line(to: NSPoint(x: x + width, y: top))
        path.line(to: NSPoint(x: x + width, y: top + height))
        path.line(to: NSPoint(x: x + width / 2, y: top + height - 2.5))
        path.line(to: NSPoint(x: x, y: top + height))
        path.close()
        Theme.accent.setFill()
        path.fill()
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        Theme.background.setFill()
        bounds.fill()
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer,
              let clip = scrollView?.contentView else { return }

        let text = tv.liveText
        let length = text.length
        let lineStarts = tv.lineIndex.starts
        let visible = clip.bounds
        let yOffset = convert(NSPoint.zero, from: tv).y
        let containerY = tv.textContainerOrigin.y
        let caretLine = tv.lineIndex.line(at: min(tv.selectedRange().location, length))
        let glyphs = lm.glyphRange(forBoundingRect: visible, in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let ascender = numberFont.ascender

        let editorAscender = tv.textFont.ascender
        let attributes = [Theme.lineNumber, Theme.currentLineNumber, Theme.accent].map {
            [NSAttributedString.Key.font: numberFont, .foregroundColor: $0] as [NSAttributedString.Key: Any]
        }

        var line = tv.lineIndex.line(at: chars.location)
        while line < lineStarts.count {
            let start = lineStarts[line]
            if start > NSMaxRange(chars) && start < length { break }
            var baseline: CGFloat
            if start >= length {
                // 마지막 빈 줄(줄바꿈 뒤)이나 아예 빈 노트.
                let extra = lm.extraLineFragmentRect
                if extra.isEmpty && length > 0 { break }
                baseline = extra.minY + editorAscender
            } else {
                let glyph = lm.glyphIndexForCharacter(at: start)
                let fragment = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
                let isEmptyLine = text.character(at: start) == 10
                // 빈 줄은 줄바꿈 글리프 위치가 엉뚱하게 나와서 글꼴 기준으로 잡는다.
                baseline = fragment.minY + (isEmptyLine ? editorAscender : lm.location(forGlyphAt: glyph).y)
            }
            let y = baseline + containerY + yOffset - ascender
            if y > bounds.maxY { break }
            let label = String(line + 1)
            let marked = tv.bookmarks.contains(line)
            let attrs = attributes[marked ? 2 : (line == caretLine ? 1 : 0)]
            if marked { drawBookmark(top: y + (numberFont.ascender - numberFont.capHeight)) }
            let width = CGFloat(label.count) * digitWidth
            (label as NSString).draw(at: NSPoint(x: ruleThickness - 10 - width, y: y), withAttributes: attrs)
            line += 1
            if start >= length { break }
        }
    }
}

private extension NSTextView {
    var textFont: NSFont { font ?? Theme.editorFont(13) }
}
