import AppKit
import NoteboardCore

/// 노트 편집기. 현재 줄 강조, 빈 노트 안내 문구, 목록 이어 쓰기, 줄 북마크, Esc 로 창 닫기.
final class EditorTextView: NSTextView {
    var format: NoteFormat = .markdown
    var placeholder = "메모를 입력하세요"
    /// 안내 문구 뒤에 더 흐리게 붙이는 단축키 보기 안내.
    var placeholderHint = "  ·  \(ShortcutGuide.showGuideKeys) 단축키"
    var placeholderFont: NSFont = Theme.editorFont(13)
    weak var lineNumberRuler: NSRulerView?
    /// `[[노트 제목]]` 을 눌렀을 때.
    var onOpenWikiLink: ((String) -> Void)?
    /// `[[` 자동완성 후보를 찾을 노트 목록.
    var noteSummaries: () -> [NoteSummary] = { [] }
    private var isCompletingLink = false
    /// 줄마다 시작하는 자리. 줄 번호와 북마크가 같이 쓴다.
    private(set) var lineIndex = LineIndex()

    /// 편집 중인 글 그대로(복사하지 않는다). `string` 은 부를 때마다 글 전체를 복사해서 긴 노트에서 느리다.
    /// 글이 바뀌면 이것도 바뀌므로 바로 쓰고 버린다.
    var liveText: NSString { textStorage?.mutableString ?? (string as NSString) }

    /// 글이 바뀔 때마다 꾸미는 쪽(MarkdownStyler)이 부른다.
    func textEdited(_ range: NSRange, delta: Int) {
        lineIndex.update(edited: range, delta: delta, in: liveText)
    }

    // MARK: 줄 북마크

    /// 북마크한 줄(0 부터 센 줄 번호). 글을 고치면 줄을 따라 움직인다.
    var bookmarks: Set<Int> = [] {
        didSet {
            guard bookmarks != oldValue else { return }
            lineNumberRuler?.needsDisplay = true
            onBookmarksChanged?()
        }
    }
    var onBookmarksChanged: (() -> Void)?
    /// 번호만 다시 매기는 편집처럼 줄이 그대로인 편집에서는 북마크를 옮기지 않는다.
    private var keepsBookmarks = false

    func toggleBookmark(line: Int) {
        guard line >= 0, line < lineIndex.count else { return }
        if bookmarks.contains(line) { bookmarks.remove(line) } else { bookmarks.insert(line) }
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard super.shouldChangeText(in: affectedCharRange, replacementString: replacementString) else { return false }
        if !bookmarks.isEmpty, !keepsBookmarks, let replacementString {
            bookmarks = LineBookmarks.shifted(bookmarks, in: liveText, index: lineIndex, replacing: affectedCharRange, with: replacementString)
        }
        return true
    }

    /// 한글 조합 중에 누른 Esc 는 조합만 끝내고 창은 닫지 않는다.
    private var escapeWhileComposing = false

    override func keyDown(with event: NSEvent) {
        let composing = hasMarkedText()
        escapeWhileComposing = composing && event.keyCode == 53
        super.keyDown(with: event)
        escapeWhileComposing = false
    }

    override func cancelOperation(_ sender: Any?) {
        if escapeWhileComposing || hasMarkedText() {
            if hasMarkedText() { unmarkText() }
            return
        }
        if let window = window as? NoteWindow { window.escapePressed(sender) } else { window?.performClose(sender) }
    }

    // MARK: 목록 이어 쓰기

    private func currentLineInfo() -> (lineStart: Int, contentsEnd: Int, text: String)? {
        let ns = liveText
        let sel = selectedRange()
        guard sel.length == 0, sel.location <= ns.length else { return nil }
        var start = 0
        var contentsEnd = 0
        ns.getLineStart(&start, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: sel.location, length: 0))
        return (start, contentsEnd, ns.substring(with: NSRange(location: start, length: contentsEnd - start)))
    }

    override func insertNewline(_ sender: Any?) {
        guard format == .markdown, !hasMarkedText(), let info = currentLineInfo(),
              selectedRange().location == info.contentsEnd else {
            super.insertNewline(sender)
            return
        }
        switch ListContinuation.onNewline(currentLine: info.text) {
        case .insert(let continuation):
            withoutAutoRenumber { insertText(continuation, replacementRange: selectedRange()) }
            renumberList()
        case .clearLine:
            let range = NSRange(location: info.lineStart, length: info.contentsEnd - info.lineStart)
            if shouldChangeText(in: range, replacementString: "") {
                replaceCharacters(in: range, with: "")
                didChangeText()
            }
        case nil:
            super.insertNewline(sender)
        }
    }

    override func insertTab(_ sender: Any?) {
        guard format == .markdown, !hasMarkedText(), let info = currentLineInfo(),
              ListContinuation.isListLine(info.text) else {
            super.insertTab(sender)
            return
        }
        let at = NSRange(location: info.lineStart, length: 0)
        let caret = selectedRange().location
        if shouldChangeText(in: at, replacementString: "  ") {
            replaceCharacters(in: at, with: "  ")
            withoutAutoRenumber { didChangeText() }
            setSelectedRange(NSRange(location: caret + 2, length: 0))
            renumberList()
        }
    }

    override func insertBacktab(_ sender: Any?) {
        guard format == .markdown, let info = currentLineInfo() else {
            super.insertBacktab(sender)
            return
        }
        let leading = info.text.prefix { $0 == " " }.count
        let remove = min(2, leading)
        guard remove > 0 else { return }
        // 맨 바깥으로 나오는 "a." 항목은 번호 항목으로 바꾼다. 번호는 바로 뒤에 다시 매긴다.
        let change = OrderedList.outdent(line: info.text, spaces: remove)
        let range = NSRange(location: info.lineStart, length: change.length)
        let caret = selectedRange().location
        if shouldChangeText(in: range, replacementString: change.replacement) {
            replaceCharacters(in: range, with: change.replacement)
            withoutAutoRenumber { didChangeText() }
            let shrink = change.length - (change.replacement as NSString).length
            setSelectedRange(NSRange(location: max(info.lineStart, caret - shrink), length: 0))
            renumberList()
        }
    }

    /// 글을 고칠 때마다 커서가 있는 목록의 번호를 다시 맞춘다. 항목을 지우거나, 사이에 줄을 직접 써넣거나,
    /// 빈칸을 쳐서 단계를 바꿔도 번호가 이어진다. 실행 취소 중이거나 한글 조합 중에는 하지 않는다.
    override func didChangeText() {
        super.didChangeText()
        guard !suppressAutoRenumber, format == .markdown, !hasMarkedText(),
              undoManager?.isUndoing != true, undoManager?.isRedoing != true,
              let info = currentLineInfo(), ListContinuation.isListLine(info.text) else { return }
        renumberList()
    }

    private var suppressAutoRenumber = false

    /// Enter·Tab 처럼 커서를 옮긴 뒤에 직접 번호를 다시 매기는 동작에서 쓴다.
    private func withoutAutoRenumber(_ body: () -> Void) {
        let was = suppressAutoRenumber
        suppressAutoRenumber = true
        body()
        suppressAutoRenumber = was
    }

    /// 커서가 있는 번호 목록을 단계별로 다시 번호 매긴다.
    private func renumberList() {
        let caret = selectedRange().location
        let edits = OrderedList.renumber(liveText, around: caret)
        guard let firstEdit = edits.first, let lastEdit = edits.last else { return }
        let span = NSRange(location: firstEdit.range.location, length: NSMaxRange(lastEdit.range) - firstEdit.range.location)
        let local = edits.reversed().reduce(liveText.substring(with: span)) { text, edit in
            TextEdit(range: NSRange(location: edit.range.location - span.location, length: edit.range.length),
                     replacement: edit.replacement).applied(to: text)
        }
        // 여러 줄을 한 번에 바꿔 넣지만 줄 수는 그대로다.
        keepsBookmarks = true
        defer { keepsBookmarks = false }
        guard shouldChangeText(in: span, replacementString: local) else { return }
        replaceCharacters(in: span, with: local)
        withoutAutoRenumber { didChangeText() }
        // 커서 앞에서 숫자 자릿수가 바뀐 만큼 커서를 옮긴다(9. → 10.).
        let shift = edits.filter { NSMaxRange($0.range) <= caret }
            .reduce(0) { $0 + ($1.replacement as NSString).length - $1.range.length }
        setSelectedRange(NSRange(location: caret + shift, length: 0))
    }

    // MARK: 체크리스트

    /// 편집 하나를 실행 취소할 수 있게 적용한다.
    func apply(_ edit: TextEdit, caret: Int? = nil) {
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        let keep = selectedRange()
        replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        let length = liveText.length
        setSelectedRange(NSRange(location: min(caret ?? keep.location, length), length: 0))
    }

    /// ⇧⌘L: 지금 줄을 체크리스트로 만들거나, 이미 체크리스트면 체크를 뒤집는다.
    @objc func toggleChecklist(_ sender: Any?) {
        guard format == .markdown, !hasMarkedText() else { NSSound.beep(); return }
        let caret = selectedRange().location
        guard let edit = Checklist.toggleLine(in: string, at: caret) else { return }
        let ns = liveText
        let lineEnd = ns.lineRange(for: NSRange(location: caret, length: 0))
        let wasPlain = Checklist.isChecked(line: ns.substring(with: lineEnd).trimmingCharacters(in: .newlines)) == nil
        // 줄을 체크리스트로 바꾸면 커서는 붙은 기호만큼 뒤로 민다.
        let shift = wasPlain ? (edit.replacement as NSString).length - edit.range.length : 0
        apply(edit, caret: wasPlain ? caret + shift : caret)
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleChecklist(_:)) { return format == .markdown }
        return super.validateMenuItem(item)
    }

    /// 화면 위치의 글자 번호. 글이 없는 곳이면 nil.
    private func characterIndex(at point: NSPoint) -> Int? {
        guard let lm = layoutManager, let tc = textContainer, liveText.length > 0 else { return nil }
        let origin = textContainerOrigin
        let p = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        var fraction: CGFloat = 0
        let glyph = lm.glyphIndex(for: p, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        let rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
        guard rect.insetBy(dx: -2, dy: 0).contains(p) else { return nil }
        return lm.characterIndexForGlyph(at: glyph)
    }

    private enum ClickTarget {
        case checkbox(Int)
        case wikiLink(String)
    }

    private func clickTarget(at point: NSPoint) -> ClickTarget? {
        guard format == .markdown, let index = characterIndex(at: point) else { return nil }
        let ns = liveText
        let lineRange = ns.lineRange(for: NSRange(location: index, length: 0))
        let line = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)
        if let box = Checklist.boxRange(inLine: line), NSLocationInRange(index - lineRange.location, box) {
            return .checkbox(index)
        }
        if let link = WikiLink.link(at: index - lineRange.location, in: line) {
            return .wikiLink(link.title)
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        // ⌥ 를 누르고 누르면 링크·상자도 보통 글처럼 커서를 놓는다.
        if event.clickCount == 1, !event.modifierFlags.contains(.option), !hasMarkedText(),
           let target = clickTarget(at: convert(event.locationInWindow, from: nil)) {
            switch target {
            case .checkbox(let index):
                if let edit = Checklist.toggle(in: string, at: index) { apply(edit) }
            case .wikiLink(let title):
                onOpenWikiLink?(title)
            }
            return
        }
        super.mouseDown(with: event)
    }

    // MARK: [[링크]] 자동완성

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        guard format == .markdown, !isCompletingLink, !hasMarkedText() else { return }
        if WikiLink.completionRange(in: self.liveText, caret: selectedRange().location) != nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.hasMarkedText(),
                      WikiLink.completionRange(in: self.liveText, caret: self.selectedRange().location) != nil else { return }
                self.complete(nil)
            }
        }
    }

    private var linkCompletionRange: NSRange? {
        guard format == .markdown else { return nil }
        return WikiLink.completionRange(in: liveText, caret: selectedRange().location)
    }

    override var rangeForUserCompletion: NSRange {
        linkCompletionRange ?? super.rangeForUserCompletion
    }

    override func completions(forPartialWordRange charRange: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        guard let range = linkCompletionRange, range == charRange else {
            return super.completions(forPartialWordRange: charRange, indexOfSelectedItem: index)
        }
        index.pointee = -1
        let partial = liveText.substring(with: range)
        let found = WikiLink.completions(for: partial, in: noteSummaries())
        return found.isEmpty ? nil : found
    }

    override func insertCompletion(_ word: String, forPartialWordRange charRange: NSRange, movement: Int, isFinal flag: Bool) {
        isCompletingLink = true
        defer { isCompletingLink = false }
        let inLink = WikiLink.completionRange(in: liveText, caret: NSMaxRange(charRange)) == charRange
        super.insertCompletion(word, forPartialWordRange: charRange, movement: movement, isFinal: flag)
        // 고르면 닫는 괄호까지 넣는다(Esc 로 취소한 경우는 빼고).
        guard flag, inLink, movement != NSCancelTextMovement, movement != NSOtherTextMovement else { return }
        let caret = selectedRange().location
        let ns = liveText
        let hasClose = caret + 2 <= ns.length && ns.substring(with: NSRange(location: caret, length: 2)) == "]]"
        if hasClose {
            setSelectedRange(NSRange(location: caret + 2, length: 0))
        } else {
            insertText("]]", replacementRange: selectedRange())
        }
    }

    // MARK: 그리기

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        needsDisplay = true
        // 줄 번호는 커서가 다른 줄로 갔을 때만 다시 그린다.
        let line = lineIndex.line(at: selectedRange().location)
        if line != shownCaretLine {
            shownCaretLine = line
            lineNumberRuler?.needsDisplay = true
        }
    }

    private var shownCaretLine = 0

    /// 커서가 있는 줄(자동 줄바꿈된 부분 포함) 사각형.
    func currentLineRect() -> NSRect? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        let ns = liveText
        let caret = min(selectedRange().location, ns.length)
        let origin = textContainerOrigin
        if ns.length == 0 || (caret == ns.length && (ns.length == 0 || ns.character(at: ns.length - 1) == 10)) {
            let extra = lm.extraLineFragmentRect
            if extra.isEmpty { return nil }
            return NSRect(x: 0, y: extra.minY + origin.y, width: bounds.width, height: extra.height)
        }
        let paragraph = ns.paragraphRange(for: NSRange(location: caret, length: 0))
        let glyphs = lm.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
        var rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
        rect.origin.x = 0
        rect.size.width = bounds.width
        rect.origin.y += origin.y
        return rect
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if selectedRange().length == 0, let line = currentLineRect(), line.intersects(rect) {
            Theme.currentLine.setFill()
            line.fill()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard liveText.length == 0, !hasMarkedText() else { return }
        let origin = textContainerOrigin
        let padding = textContainer?.lineFragmentPadding ?? 0
        let attrs: [NSAttributedString.Key: Any] = [.font: placeholderFont, .foregroundColor: Theme.syntax]
        let text = NSMutableAttributedString(string: placeholder, attributes: attrs)
        var hintAttrs = attrs
        hintAttrs[.foregroundColor] = Theme.syntax.withAlphaComponent(0.55)
        text.append(NSAttributedString(string: placeholderHint, attributes: hintAttrs))
        text.draw(at: NSPoint(x: origin.x + padding, y: origin.y))
    }

    // 커서를 2pt 로 조금 두껍게.
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        var r = rect
        r.size.width = 2
        super.drawInsertionPoint(in: r, color: color, turnedOn: flag)
    }

    override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
        var r = rect
        r.size.width += 1
        super.setNeedsDisplay(r, avoidAdditionalLayout: flag)
    }
}
