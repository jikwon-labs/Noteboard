import AppKit
import NoteboardCore

/// 입력하면서 바로 마크다운 꾸밈을 입힌다. 일반 텍스트 모드에서는 기본 글꼴만.
/// 한글 조합 중에는 건드리지 않고, 조합이 끝나면 다시 칠한다.
/// 글자를 칠 때는 꾸밈이 달라질 수 있는 문단만 칠한다. 칠한 범위는 줄 자리를 다시 계산하므로 전체를 칠하면 긴 노트에서 입력이 느려진다.
final class MarkdownStyler: NSObject, NSTextStorageDelegate {
    weak var textView: NSTextView?
    var format: NoteFormat = .markdown
    var fontSize: CGFloat = 13
    private var isStyling = false
    private var tracker = RestyleTracker()
    /// 마지막으로 칠한 범위(시험용).
    private(set) var lastStyledRange = NSRange(location: 0, length: 0)

    var baseFont: NSFont { Theme.editorFont(fontSize) }

    var baseAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = (fontSize * 0.35).rounded()
        return [.font: baseFont, .foregroundColor: Theme.text, .paragraphStyle: paragraph]
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters), !isStyling else { return }
        tracker.recordEdit(editedRange, delta: delta)
        if let tv = textView, tv.hasMarkedText() { return }
        styleEdited(textStorage)
    }

    /// 전체를 다시 칠한다(포맷·글자 크기를 바꿨을 때).
    func restyle(_ storage: NSTextStorage) {
        storage.beginEditing()
        tracker.reset()
        styleEdited(storage)
        storage.endEditing()
    }

    /// 지난번에 칠한 뒤로 고친 문단들을 칠한다. 고친 기록이 없으면 전체.
    private func styleEdited(_ storage: NSTextStorage) {
        let text = storage.string
        let (range, inFence) = tracker.takeRange(in: text, tracksFences: format == .markdown)
        style(storage, text: text, range: range, inFence: inFence)
    }

    private func style(_ storage: NSTextStorage, text: String, range: NSRange, inFence: Bool) {
        isStyling = true
        defer { isStyling = false }
        lastStyledRange = range
        let base = baseAttributes
        storage.setAttributes(base, range: range)
        // 편집 처리 중에 typingAttributes 를 바꾸면 글이 비었을 때 AppKit 이 예외를 던진다. 처리가 끝난 뒤에 바꾼다.
        DispatchQueue.main.async { [weak textView] in
            guard let tv = textView, !tv.hasMarkedText() else { return }
            tv.typingAttributes = base
        }
        if format == .markdown, range.length > 0 {
            for token in MarkdownHighlighter.tokens(in: text, range: range, inFence: inFence) {
                guard NSMaxRange(token.range) <= storage.length, token.range.length > 0 else { continue }
                storage.addAttributes(attributes(for: token.style), range: token.range)
            }
            applyHangingIndents(to: storage, text: text, range: range, base: base)
        }
        // SF Mono 에 없는 한글 등은 대체 글꼴로 바꿔 줘야 보인다. 글꼴을 새로 칠했으니 다시 맞춘다.
        storage.fixAttributes(in: range)
    }

    /// 목록 항목·들여 쓴 줄이 길어 줄이 넘어가면 둘째 줄부터 내용이 시작한 자리에 맞춘다.
    private func applyHangingIndents(to storage: NSTextStorage, text: String, range: NSRange,
                                     base: [NSAttributedString.Key: Any]) {
        guard let baseParagraph = base[.paragraphStyle] as? NSParagraphStyle else { return }
        let ns = text as NSString
        let font = baseFont
        var styles: [String: NSParagraphStyle] = [:]
        for prefix in HangingIndent.prefixes(in: text, range: range) {
            let key = ns.substring(with: prefix)
            let style: NSParagraphStyle
            if let cached = styles[key] {
                style = cached
            } else {
                // 탭은 기본 탭 간격(28pt)의 다음 칸까지 간다.
                var width: CGFloat = 0
                for piece in key.split(separator: "\t", omittingEmptySubsequences: false).enumerated() {
                    if piece.offset > 0 { width = (floor(width / 28) + 1) * 28 }
                    width += (String(piece.element) as NSString).size(withAttributes: [.font: font]).width
                }
                let paragraph = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
                paragraph.headIndent = width
                style = paragraph
                styles[key] = paragraph
            }
            storage.addAttribute(.paragraphStyle, value: style, range: ns.paragraphRange(for: prefix))
        }
    }

    private func attributes(for style: MarkdownStyle) -> [NSAttributedString.Key: Any] {
        switch style {
        case .syntax:
            return [.foregroundColor: Theme.syntax]
        case .heading(let level):
            let bump: CGFloat = level == 1 ? 1 : (level == 2 ? 0.5 : 0)
            return [.font: Theme.editorFont(fontSize + bump, weight: .bold), .foregroundColor: Theme.strongText]
        case .bold:
            return [.font: Theme.editorFont(fontSize, weight: .bold), .foregroundColor: Theme.strongText]
        case .italic:
            return [.font: NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)]
        case .strikethrough:
            return [.strikethroughStyle: NSUnderlineStyle.single.rawValue]
        case .inlineCode:
            return [.foregroundColor: Theme.code, .backgroundColor: Theme.codeBackground]
        case .codeBlock:
            return [.foregroundColor: Theme.code]
        case .link:
            return [.foregroundColor: Theme.link]
        case .listMarker:
            return [.foregroundColor: Theme.accent]
        case .done:
            return [.foregroundColor: Theme.syntax, .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .strikethroughColor: Theme.syntax]
        case .quote:
            return [.foregroundColor: Theme.secondaryText]
        case .tag:
            return [.foregroundColor: Theme.tag, .backgroundColor: Theme.tagBackground]
        // 누를 수 있는 곳은 손가락 커서. 커서는 편집기가 이 속성을 보고 바꾼다(직접 바꾸면 I자 커서와 번갈아 깜빡인다).
        case .wikiLink:
            return [.foregroundColor: Theme.link, .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: Theme.link.withAlphaComponent(0.45), .cursor: NSCursor.pointingHand]
        case .checkbox(let checked):
            return [.foregroundColor: checked ? Theme.syntax : Theme.accent, .cursor: NSCursor.pointingHand]
        }
    }
}
