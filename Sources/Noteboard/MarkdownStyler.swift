import AppKit
import NoteboardCore

/// 입력하면서 바로 마크다운 꾸밈을 입힌다. 일반 텍스트 모드에서는 기본 글꼴만.
/// 한글 조합 중에는 건드리지 않고, 조합이 끝나면 다시 칠한다.
/// 글자를 칠 때는 꾸밈이 달라질 수 있는 문단만 칠한다. 칠한 범위는 줄 자리를 다시 계산하므로 전체를 칠하면 긴 노트에서 입력이 느려진다.
final class MarkdownStyler: NSObject, NSTextStorageDelegate {
    weak var textView: NSTextView?
    var format: NoteFormat = .markdown
    var fontSize: CGFloat = 13 {
        didSet { if fontSize != oldValue { look = Look(fontSize: fontSize) } }
    }
    /// 글이 바뀔 때마다(한글 조합 중에도) 바뀐 범위와 길이 변화를 알린다.
    var onEdit: ((NSRange, Int) -> Void)?
    private var look = Look(fontSize: 13)
    private var isStyling = false
    private var tracker = RestyleTracker()
    /// 마지막으로 칠한 범위(시험용).
    private(set) var lastStyledRange = NSRange(location: 0, length: 0)

    var baseAttributes: [NSAttributedString.Key: Any] { look.base }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters), !isStyling else { return }
        onEdit?(editedRange, delta)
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
        let base = look.base
        storage.setAttributes(base, range: range)
        // 편집 처리 중에 typingAttributes 를 바꾸면 글이 비었을 때 AppKit 이 예외를 던진다. 처리가 끝난 뒤에 바꾼다.
        DispatchQueue.main.async { [weak textView] in
            guard let tv = textView, !tv.hasMarkedText() else { return }
            tv.typingAttributes = base
        }
        // 토막마다 따로 꾸며서 완성한 뒤 앞에서부터 옮긴다. 글 전체에 바로 꾸미면 이미 나뉜 조각 사이에 끼워 넣느라
        // 줄 수의 제곱으로 느려진다(10만 줄을 붙이면 끝나지 않는다).
        let ns = text as NSString
        var inFence = inFence
        var at = range.location
        while at < NSMaxRange(range) {
            let part = ns.paragraphRange(for: NSRange(location: at, length: min(Self.partLength, NSMaxRange(range) - at)))
            styledPart(text, part, inFence: &inFence).enumerateAttributes(in: NSRange(location: 0, length: part.length)) { attributes, run, _ in
                storage.setAttributes(attributes, range: NSRange(location: part.location + run.location, length: run.length))
            }
            at = NSMaxRange(part)
        }
        // SF Mono 에 없는 한글 등은 대체 글꼴로 바꿔 줘야 보인다. 글꼴을 새로 칠했으니 다시 맞춘다.
        storage.fixAttributes(in: range)
    }

    private static let partLength = 8192

    /// 글의 한 토막(문단 단위)을 꾸민 것. 대체 글꼴까지 맞춰 둔다.
    private func styledPart(_ text: String, _ part: NSRange, inFence: inout Bool) -> NSAttributedString {
        let ns = text as NSString
        let out = NSMutableAttributedString(string: ns.substring(with: part), attributes: look.base)
        if format == .markdown {
            for token in MarkdownHighlighter.tokens(in: text, range: part, inFence: &inFence) where token.range.length > 0 {
                out.addAttributes(look.attributes(for: token.style),
                                  range: NSRange(location: token.range.location - part.location, length: token.range.length))
            }
            // 목록 항목·들여 쓴 줄이 길어 줄이 넘어가면 둘째 줄부터 내용이 시작한 자리에 맞춘다.
            for prefix in HangingIndent.prefixes(in: text, range: part) {
                let paragraph = ns.paragraphRange(for: prefix)
                out.addAttribute(.paragraphStyle, value: look.paragraphStyle(forPrefix: ns.substring(with: prefix)),
                                 range: NSRange(location: paragraph.location - part.location, length: paragraph.length))
            }
        }
        out.fixAttributes(in: NSRange(location: 0, length: out.length))
        return out
    }
}

/// 글자 크기 하나에 쓰는 글꼴·문단 모양·색 묶음. 글자를 칠 때마다 새로 만들지 않게 크기가 바뀔 때만 만든다.
private final class Look {
    let base: [NSAttributedString.Key: Any]
    private let fontSize: CGFloat
    private let baseFont: NSFont
    private let baseParagraph: NSParagraphStyle
    private let bold: [NSAttributedString.Key: Any]
    private lazy var italic: [NSAttributedString.Key: Any] =
        [.font: NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)]
    private var indented: [String: NSParagraphStyle] = [:]

    init(fontSize: CGFloat) {
        self.fontSize = fontSize
        baseFont = Theme.editorFont(fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = (fontSize * 0.35).rounded()
        baseParagraph = paragraph.copy() as! NSParagraphStyle
        base = [.font: baseFont, .foregroundColor: Theme.text, .paragraphStyle: baseParagraph]
        bold = [.font: Theme.editorFont(fontSize, weight: .bold), .foregroundColor: Theme.strongText]
    }

    /// 줄 앞머리(들여쓰기와 목록 기호) 폭만큼 둘째 줄부터 들인 문단 모양.
    func paragraphStyle(forPrefix prefix: String) -> NSParagraphStyle {
        if let cached = indented[prefix] { return cached }
        // 탭은 기본 탭 간격(28pt)의 다음 칸까지 간다.
        var width: CGFloat = 0
        for piece in prefix.split(separator: "\t", omittingEmptySubsequences: false).enumerated() {
            if piece.offset > 0 { width = (floor(width / 28) + 1) * 28 }
            width += (String(piece.element) as NSString).size(withAttributes: [.font: baseFont]).width
        }
        let paragraph = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
        paragraph.headIndent = width
        // 번호가 많은 목록이면 앞머리도 줄마다 다르다. 끝없이 쌓이지 않게 가끔 비운다.
        if indented.count > 2000 { indented.removeAll() }
        indented[prefix] = paragraph
        return paragraph
    }

    func attributes(for style: MarkdownStyle) -> [NSAttributedString.Key: Any] {
        switch style {
        case .syntax: return Self.syntax
        case .heading(let level):
            let bump: CGFloat = level == 1 ? 1 : (level == 2 ? 0.5 : 0)
            if bump == 0 { return bold }
            return [.font: Theme.editorFont(fontSize + bump, weight: .bold), .foregroundColor: Theme.strongText]
        case .bold: return bold
        case .italic: return italic
        case .strikethrough: return Self.strikethrough
        case .inlineCode: return Self.inlineCode
        case .codeBlock: return Self.codeBlock
        case .link: return Self.link
        case .listMarker: return Self.listMarker
        case .done: return Self.done
        case .quote: return Self.quote
        case .tag: return Self.tag
        case .wikiLink: return Self.wikiLink
        case .checkbox(let checked): return checked ? Self.checkedBox : Self.openBox
        }
    }

    private typealias Attributes = [NSAttributedString.Key: Any]
    private static let single = NSUnderlineStyle.single.rawValue
    private static let syntax: Attributes = [.foregroundColor: Theme.syntax]
    private static let strikethrough: Attributes = [.strikethroughStyle: single]
    private static let inlineCode: Attributes = [.foregroundColor: Theme.code, .backgroundColor: Theme.codeBackground]
    private static let codeBlock: Attributes = [.foregroundColor: Theme.code]
    private static let link: Attributes = [.foregroundColor: Theme.link]
    private static let listMarker: Attributes = [.foregroundColor: Theme.accent]
    private static let done: Attributes = [.foregroundColor: Theme.syntax, .strikethroughStyle: single, .strikethroughColor: Theme.syntax]
    private static let quote: Attributes = [.foregroundColor: Theme.secondaryText]
    private static let tag: Attributes = [.foregroundColor: Theme.accent, .backgroundColor: Theme.tagBackground]
    // 누를 수 있는 곳은 손가락 커서. 커서는 편집기가 이 속성을 보고 바꾼다(직접 바꾸면 I자 커서와 번갈아 깜빡인다).
    private static let wikiLink: Attributes = [.foregroundColor: Theme.link, .underlineStyle: single,
                                               .underlineColor: Theme.link.withAlphaComponent(0.45), .cursor: NSCursor.pointingHand]
    private static let checkedBox: Attributes = [.foregroundColor: Theme.syntax, .cursor: NSCursor.pointingHand]
    private static let openBox: Attributes = [.foregroundColor: Theme.accent, .cursor: NSCursor.pointingHand]
}
