import Foundation

/// 편집 중 마크다운 꾸밈. 기호(`#`, `**`, `` ` `` 등)는 흐리게 남기고 내용만 꾸민다.
public enum MarkdownStyle: Equatable, Sendable {
    /// 흐리게 보일 마크다운 기호.
    case syntax
    case heading(Int)
    case bold
    case italic
    case strikethrough
    case inlineCode
    case codeBlock
    case link
    /// 목록 기호(`-`, `1.`, 안쪽 단계의 `a.` `i.`). 강조색.
    case listMarker
    /// 완료된 체크박스 항목의 내용. 흐리게 + 취소선.
    case done
    case quote
    /// `#태그`
    case tag
    /// `[[노트 제목]]` 의 제목 부분.
    case wikiLink
    /// 체크리스트 상자 `[ ]` / `[x]`. 눌러서 체크한다.
    case checkbox(checked: Bool)
}

public struct MarkdownToken: Equatable, Sendable {
    public var style: MarkdownStyle
    /// NSString(UTF-16) 기준 범위.
    public var range: NSRange

    public init(_ style: MarkdownStyle, _ range: NSRange) {
        self.style = style
        self.range = range
    }
}

public enum MarkdownHighlighter {
    public static func tokens(in text: String) -> [MarkdownToken] {
        tokens(in: text, range: NSRange(location: 0, length: (text as NSString).length), inFence: false)
    }

    /// `range` 안의 줄만 본다. `range` 는 줄 맨 앞에서 시작해야 하고, `inFence` 는 그 첫 줄이 코드 블록 안인지.
    public static func tokens(in text: String, range: NSRange, inFence startsInFence: Bool) -> [MarkdownToken] {
        var inFence = startsInFence
        return tokens(in: text, range: range, inFence: &inFence)
    }

    /// 여러 토막으로 나눠 부를 때 쓴다. `inFence` 는 다음 토막의 첫 줄이 코드 블록 안인지로 바뀐다.
    public static func tokens(in text: String, range: NSRange, inFence: inout Bool) -> [MarkdownToken] {
        let ns = text as NSString
        var out: [MarkdownToken] = []
        var loc = range.location
        while loc < min(NSMaxRange(range), ns.length) {
            var lineEnd = 0
            var contentsEnd = 0
            ns.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: loc, length: 0))
            let lineRange = NSRange(location: loc, length: contentsEnd - loc)
            let line = ns.substring(with: lineRange)
            processLine(line, offset: loc, inFence: &inFence, into: &out)
            if lineEnd <= loc { break }
            loc = lineEnd
        }
        return out
    }

    /// 코드 블록을 열거나 닫는 줄(``` 또는 ~~~)의 시작 위치들.
    public static func fenceLineStarts(in text: String) -> [Int] {
        let ns = text as NSString
        // `fence` 정규식(^\s{0,3}(```|~~~))과 같은 뜻이다. 글자를 칠 때마다 부르므로 줄을 떼어 내지 않고 기호 앞만 되짚어 본다.
        return TextLines.fenceMarks(in: ns).compactMap { mark in
            var start = mark
            while start > 0 {
                let before = ns.character(at: start - 1)
                if TextLines.endsLine(before) { break }
                guard mark - start < 3, TextLines.isSpace(before) else { return nil }
                start -= 1
            }
            return start
        }
    }

    private static func processLine(_ line: String, offset: Int, inFence: inout Bool, into out: inout [MarkdownToken]) {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        func shifted(_ r: NSRange) -> NSRange { NSRange(location: r.location + offset, length: r.length) }

        let scan = LineScan(line)
        if scan.mayBeFence, fence.firstMatch(in: line, range: full) != nil {
            out.append(MarkdownToken(.syntax, shifted(full)))
            inFence.toggle()
            return
        }
        if inFence {
            if full.length > 0 { out.append(MarkdownToken(.codeBlock, shifted(full))) }
            return
        }
        if scan.mayBeHeading, let m = heading.firstMatch(in: line, range: full) {
            let level = m.range(at: 1).length
            let markerEnd = m.range(at: 2).location + m.range(at: 2).length
            out.append(MarkdownToken(.syntax, shifted(NSRange(location: 0, length: markerEnd))))
            let content = m.range(at: 3)
            if content.length > 0 {
                out.append(MarkdownToken(.heading(level), shifted(content)))
                inline(ns.substring(with: content), offset: offset + content.location, into: &out)
            }
            return
        }
        if scan.mayBeRule, hr.firstMatch(in: line, range: full) != nil {
            out.append(MarkdownToken(.syntax, shifted(full)))
            return
        }
        if scan.mayBeQuote, let m = quote.firstMatch(in: line, range: full) {
            out.append(MarkdownToken(.syntax, shifted(m.range(at: 1))))
            let content = m.range(at: 2)
            if content.length > 0 {
                out.append(MarkdownToken(.quote, shifted(content)))
                inline(ns.substring(with: content), offset: offset + content.location, into: &out)
            }
            return
        }
        if scan.mayBeBullet, let m = bullet.firstMatch(in: line, range: full) {
            out.append(MarkdownToken(.listMarker, shifted(m.range(at: 2))))
            let box = m.range(at: 4)
            let content = m.range(at: 5)
            if box.location != NSNotFound {
                let checked = ns.substring(with: box).lowercased().contains("x")
                let boxOnly = NSRange(location: box.location, length: 3)
                out.append(MarkdownToken(.checkbox(checked: checked), shifted(boxOnly)))
                if checked, content.length > 0 { out.append(MarkdownToken(.done, shifted(content))) }
            }
            if content.length > 0 { inline(ns.substring(with: content), offset: offset + content.location, into: &out) }
            return
        }
        if let m = (scan.mayBeOrdered ? ordered.firstMatch(in: line, range: full) : nil)
            ?? (scan.mayBeLettered ? lettered.firstMatch(in: line, range: full) : nil) {
            out.append(MarkdownToken(.listMarker, shifted(m.range(at: 2))))
            let content = m.range(at: 4)
            if content.length > 0 { inline(ns.substring(with: content), offset: offset + content.location, into: &out) }
            return
        }
        inline(line, offset: offset, into: &out)
    }

    private static func inline(_ text: String, offset: Int, into out: inout [MarkdownToken]) {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        if full.length == 0 { return }
        let scan = LineScan(text)
        func shifted(_ r: NSRange) -> NSRange { NSRange(location: r.location + offset, length: r.length) }
        var protected: [NSRange] = []
        func isFree(_ r: NSRange) -> Bool { !protected.contains { NSIntersectionRange($0, r).length > 0 } }

        if scan.hasBacktick { for m in code.matches(in: text, range: full) {
            let whole = m.range
            let ticks = m.range(at: 1).length
            out.append(MarkdownToken(.syntax, shifted(NSRange(location: whole.location, length: ticks))))
            out.append(MarkdownToken(.inlineCode, shifted(m.range(at: 2))))
            out.append(MarkdownToken(.syntax, shifted(NSRange(location: whole.location + whole.length - ticks, length: ticks))))
            protected.append(whole)
        } }
        if scan.hasBracket { for m in WikiLink.regex.matches(in: text, range: full) where isFree(m.range) {
            let title = m.range(at: 1)
            out.append(MarkdownToken(.syntax, shifted(NSRange(location: m.range.location, length: 2))))
            out.append(MarkdownToken(.wikiLink, shifted(title)))
            out.append(MarkdownToken(.syntax, shifted(NSRange(location: NSMaxRange(title), length: 2))))
            protected.append(m.range)
        } }
        if scan.hasBracket { for m in InlineMarks.links(in: text) where isFree(m.range) {
            let textRange = m.range(at: 1)
            out.append(MarkdownToken(.syntax, shifted(NSRange(location: m.range.location, length: 1))))
            out.append(MarkdownToken(.link, shifted(textRange)))
            let tailStart = textRange.location + textRange.length
            out.append(MarkdownToken(.syntax, shifted(NSRange(location: tailStart, length: m.range.location + m.range.length - tailStart))))
        } }
        func wrapped(_ found: [NSTextCheckingResult], markerLength: Int, style: MarkdownStyle) {
            for m in found where isFree(m.range) {
                let whole = m.range
                out.append(MarkdownToken(.syntax, shifted(NSRange(location: whole.location, length: markerLength))))
                out.append(MarkdownToken(style, shifted(NSRange(location: whole.location + markerLength, length: whole.length - markerLength * 2))))
                out.append(MarkdownToken(.syntax, shifted(NSRange(location: whole.location + whole.length - markerLength, length: markerLength))))
            }
        }
        if scan.hasStar || scan.hasUnderscore { wrapped(InlineMarks.bold(in: text), markerLength: 2, style: .bold) }
        if scan.hasStar { wrapped(InlineMarks.italicStar(in: text), markerLength: 1, style: .italic) }
        if scan.hasUnderscore { wrapped(InlineMarks.italicUnderscore(in: text), markerLength: 1, style: .italic) }
        if scan.hasTilde { wrapped(InlineMarks.strike(in: text), markerLength: 2, style: .strikethrough) }
        if scan.hasHash { for r in NoteTags.ranges(inLine: text) where isFree(r) {
            out.append(MarkdownToken(.tag, shifted(r)))
        } }
    }

    static let fence = try! NSRegularExpression(pattern: #"^\s{0,3}(```|~~~)"#)
    static let heading = try! NSRegularExpression(pattern: #"^(#{1,6})(\s+)(.*)$"#)
    static let hr = try! NSRegularExpression(pattern: #"^\s{0,3}([-*_])(\s*\1){2,}\s*$"#)
    static let quote = try! NSRegularExpression(pattern: #"^(\s*>\s?)(.*)$"#)
    static let bullet = try! NSRegularExpression(pattern: #"^(\s*)([-*+])(\s+)(\[[ xX]\]\s+)?(.*)$"#)
    static let ordered = try! NSRegularExpression(pattern: #"^(\s*)(\d{1,9}[.)])(\s+)(.*)$"#)
    static let lettered = try! NSRegularExpression(pattern: #"^([ \t]+)((?:[a-z]{1,2}|[ivxlc]{1,7})[.)])(\s+)(.*)$"#)
    static let code = try! NSRegularExpression(pattern: #"(`+)(.+?)\1"#)
    static let link = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(([^)\s]*)\)"#)
    static let bold = try! NSRegularExpression(pattern: #"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    static let italicStar = try! NSRegularExpression(pattern: #"(?<![*\w])\*(?![\s*])(.+?)(?<![\s*])\*(?![*\w])"#)
    static let italicUnderscore = try! NSRegularExpression(pattern: #"(?<![_\w])_(?![\s_])(.+?)(?<![\s_])_(?![_\w])"#)
    static let strike = try! NSRegularExpression(pattern: #"~~(?=\S)(.+?)(?<=\S)~~"#)
}
