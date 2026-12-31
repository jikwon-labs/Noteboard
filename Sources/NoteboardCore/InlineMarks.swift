import Foundation

/// 줄 안의 짝 기호(굵게·기울임·취소선·링크)를 찾는다. 결과는 정규식을 그대로 돌린 것과 같다.
/// 정규식만 돌리면 닫히지 않은 여는 기호마다 줄 끝까지 되짚어, 기호가 많은 긴 줄(붙여 넣은 JSON·로그)에서 몇 초씩 멈춘다.
/// 그래서 닫는 기호가 뒤에 남아 있는 여는 기호만 본다.
enum InlineMarks {
    static func italicStar(in text: String) -> [NSTextCheckingResult] {
        matches(MarkdownHighlighter.italicStar, closer: starCloser, closerLength: 1, in: text)
    }

    static func italicUnderscore(in text: String) -> [NSTextCheckingResult] {
        matches(MarkdownHighlighter.italicUnderscore, closer: underscoreCloser, closerLength: 1, in: text)
    }

    static func strike(in text: String) -> [NSTextCheckingResult] {
        matches(MarkdownHighlighter.strike, closer: strikeCloser, closerLength: 2, in: text)
    }

    /// 마지막 닫는 기호까지만 본다. 그 앞의 여는 기호는 모두 짝이 있어 되짚지 않는다.
    private static func matches(_ regex: NSRegularExpression, closer: NSRegularExpression, closerLength: Int,
                                in text: String) -> [NSTextCheckingResult] {
        let full = NSRange(location: 0, length: (text as NSString).length)
        guard let last = closer.matches(in: text, range: full).last else { return [] }
        // 범위 밖의 글자도 앞뒤 조건(바로 뒤에 글자가 없어야 한다 등)에는 보이게 한다.
        return regex.matches(in: text, options: [.withTransparentBounds, .withoutAnchoringBounds],
                             range: NSRange(location: 0, length: last.range.location + closerLength))
    }

    /// `**` 와 `__` 는 서로 다른 짝이라 닫는 기호의 마지막 자리도 따로 본다.
    static func bold(in text: String) -> [NSTextCheckingResult] {
        let ns = text as NSString
        var lastCloser: [unichar: Int] = [:]
        for m in boldCloser.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            lastCloser[ns.character(at: m.range.location)] = m.range.location
        }
        guard let end = lastCloser.values.max() else { return [] }
        var out: [NSTextCheckingResult] = []
        var at = 0
        while at < end, let open = boldOpener.firstMatch(in: text, range: NSRange(location: at, length: ns.length - at)) {
            let start = open.range.location
            if let close = lastCloser[ns.character(at: start)], close >= start + 3,
               let m = MarkdownHighlighter.bold.firstMatch(in: text, options: .anchored,
                                                           range: NSRange(location: start, length: ns.length - start)) {
                out.append(m)
                at = NSMaxRange(m.range)
            } else {
                at = start + 1
            }
        }
        return out
    }

    /// `[글](주소)`. 글에는 `]` 가 없으므로 `](` 마다 바로 앞 `]` 뒤의 첫 `[` 하나만 보면 된다.
    static func links(in text: String) -> [NSTextCheckingResult] {
        let ns = text as NSString
        var out: [NSTextCheckingResult] = []
        var at = 0
        /// 주소가 끝나는 자리(`)` 나 공백). 여러 `](` 가 같은 자리를 나눠 쓴다.
        var stop = 0
        var search = 0
        while search < ns.length {
            let tail = ns.range(of: "](", range: NSRange(location: search, length: ns.length - search))
            guard tail.location != NSNotFound else { break }
            search = NSMaxRange(tail)
            let before = ns.range(of: "]", options: .backwards, range: NSRange(location: at, length: tail.location - at))
            let from = before.location == NSNotFound ? at : NSMaxRange(before)
            let open = ns.range(of: "[", range: NSRange(location: from, length: tail.location - from))
            guard open.location != NSNotFound, NSMaxRange(open) < tail.location else { at = NSMaxRange(tail) - 1; continue }
            if stop < NSMaxRange(tail) {
                let found = urlEnd.firstMatch(in: text, range: NSRange(location: NSMaxRange(tail), length: ns.length - NSMaxRange(tail)))
                stop = found?.range.location ?? ns.length
            }
            guard stop < ns.length, ns.character(at: stop) == 41,
                  let m = MarkdownHighlighter.link.firstMatch(in: text, options: .anchored,
                                                              range: NSRange(location: open.location, length: ns.length - open.location))
            else { at = NSMaxRange(tail) - 1; continue }
            out.append(m)
            at = NSMaxRange(m.range)
            search = at
        }
        return out
    }

    private static let starCloser = try! NSRegularExpression(pattern: #"(?<![\s*])\*(?![*\w])"#)
    private static let underscoreCloser = try! NSRegularExpression(pattern: #"(?<![\s_])_(?![_\w])"#)
    private static let strikeCloser = try! NSRegularExpression(pattern: #"(?<=\S)~(?=~)"#)
    private static let boldCloser = try! NSRegularExpression(pattern: #"(?<=\S)([*_])(?=\1)"#)
    private static let boldOpener = try! NSRegularExpression(pattern: #"(\*\*|__)(?=\S)"#)
    private static let urlEnd = try! NSRegularExpression(pattern: #"[)\s]"#)
}
