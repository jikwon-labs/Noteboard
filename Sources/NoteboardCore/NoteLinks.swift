import Foundation

/// 본문에 쓴 `#태그`. `#` 바로 뒤에 글자가 와야 하고(`# 제목` 은 제목), 숫자만 있으면(`#1`) 태그가 아니다.
/// `#할일/오늘` 처럼 `/` 로 단계를 나눌 수 있다. 코드 안의 `#` 은 세지 않는다.
public enum NoteTags {
    /// 줄 하나 안의 태그 범위들(`#` 포함).
    public static func ranges(inLine line: String) -> [NSRange] {
        let ns = line as NSString
        return regex.matches(in: line, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            var r = m.range
            // 끝에 붙은 `/` `-` 는 태그가 아니다(문장 부호처럼 쓴 경우).
            while r.length > 1, let last = ns.substring(with: NSRange(location: r.location + r.length - 1, length: 1)).first,
                  last == "/" || last == "-" {
                r.length -= 1
            }
            let name = ns.substring(with: NSRange(location: r.location + 1, length: r.length - 1))
            if name.isEmpty || name.allSatisfy(\.isNumber) { return nil }
            return r
        }
    }

    /// 본문의 태그(`#` 뺀 이름). 처음 나온 순서대로, 대소문자만 다른 것은 하나로.
    public static func tags(in text: String) -> [String] {
        guard text.utf8.contains(35) else { return [] } // '#' 이 없으면 태그도 없다.
        var seen = Set<String>()
        var out: [String] = []
        var inFence = false
        for raw in text.components(separatedBy: .newlines) {
            let scan = LineScan(raw)
            if scan.mayBeFence, MarkdownHighlighter.fence.firstMatch(in: raw, range: NSRange(location: 0, length: (raw as NSString).length)) != nil {
                inFence.toggle()
                continue
            }
            if inFence || !scan.hasHash { continue }
            let line = (scan.hasBacktick ? stripInlineCode(raw) : raw) as NSString
            for r in ranges(inLine: line as String) {
                let name = line.substring(with: NSRange(location: r.location + 1, length: r.length - 1))
                if seen.insert(name.lowercased()).inserted { out.append(name) }
            }
        }
        return out
    }

    /// 노트들에 쓰인 태그 전체. 많이 쓴 순, 같으면 이름 순.
    public static func allTags(in notes: [NoteSummary]) -> [(name: String, count: Int)] {
        var counts: [String: (name: String, count: Int)] = [:]
        for note in notes {
            for tag in note.tags {
                let key = tag.lowercased()
                counts[key] = (counts[key]?.name ?? tag, (counts[key]?.count ?? 0) + 1)
            }
        }
        return counts.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    /// 태그 하나가 검색어 태그와 맞는지. `#할일` 은 `#할일/오늘` 도 찾는다.
    public static func matches(_ tag: String, query: String) -> Bool {
        let t = tag.lowercased()
        let q = query.lowercased()
        return t == q || t.hasPrefix(q + "/")
    }

    /// 코드 조각(`` `...` ``)을 같은 길이의 공백으로 지운다(위치는 그대로).
    private static func stripInlineCode(_ line: String) -> String {
        let ns = NSMutableString(string: line)
        for m in MarkdownHighlighter.code.matches(in: line, range: NSRange(location: 0, length: ns.length)).reversed() {
            ns.replaceCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
        }
        return ns as String
    }

    static let regex = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_#/&;:])#[\p{L}\p{N}_][\p{L}\p{N}_/\-]*"#)
}

/// 노트끼리 잇는 `[[노트 제목]]` 링크.
public enum WikiLink {
    public struct Match: Equatable, Sendable {
        /// `[[` 부터 `]]` 까지.
        public var range: NSRange
        /// 괄호 안 제목의 범위.
        public var titleRange: NSRange
        public var title: String
    }

    public static func links(in text: String) -> [Match] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let titleRange = m.range(at: 1)
            let title = ns.substring(with: titleRange).trimmingCharacters(in: .whitespaces)
            return title.isEmpty ? nil : Match(range: m.range, titleRange: titleRange, title: title)
        }
    }

    /// `location` 위에 있는 링크.
    public static func link(at location: Int, in text: String) -> Match? {
        links(in: text).first { location >= $0.range.location && location < NSMaxRange($0.range) }
    }

    /// 커서 바로 앞이 아직 닫히지 않은 `[[제목` 이면 `[[` 뒤부터 커서까지의 범위. 자동완성에 쓴다.
    public static func completionRange(in text: String, caret: Int) -> NSRange? {
        completionRange(in: text as NSString, caret: caret)
    }

    public static func completionRange(in ns: NSString, caret: Int) -> NSRange? {
        guard caret >= 2, caret <= ns.length else { return nil }
        let lineStart = ns.lineRange(for: NSRange(location: caret, length: 0)).location
        let before = ns.substring(with: NSRange(location: lineStart, length: caret - lineStart)) as NSString
        let open = before.range(of: "[[", options: .backwards)
        guard open.location != NSNotFound else { return nil }
        let typed = before.substring(from: NSMaxRange(open))
        if typed.contains("]") || typed.contains("[") { return nil }
        return NSRange(location: lineStart + NSMaxRange(open), length: (typed as NSString).length)
    }

    /// 제목으로 노트를 찾는다. 파일 이름에 못 쓰는 글자(`/` `:`)는 바꿔서 비교하고, 대소문자는 가리지 않는다.
    /// 제목 없는 노트는 첫 줄로도 찾는다.
    public static func resolve(_ title: String, in notes: [NoteSummary]) -> NoteSummary? {
        let wanted = NoteNaming.sanitizedTitle(title).lowercased()
        guard !wanted.isEmpty else { return nil }
        if let exact = notes.first(where: { !$0.title.isEmpty && $0.title.lowercased() == wanted }) { return exact }
        return notes.first { $0.title.isEmpty && NoteNaming.sanitizedTitle($0.firstLine).lowercased() == wanted }
    }

    /// 자동완성 후보: 입력한 글자로 시작하는 제목 먼저, 그다음 글자가 들어 있는 제목. 제목 없는 노트는 뺀다.
    public static func completions(for partial: String, in notes: [NoteSummary], limit: Int = 20) -> [String] {
        let p = partial.lowercased()
        var prefixed: [String] = []
        var contained: [String] = []
        for title in notes.lazy.map(\.title) where !title.isEmpty {
            if prefixed.count == limit { break }
            let lower = p.isEmpty ? "" : title.lowercased()
            if lower.hasPrefix(p) {
                prefixed.append(title)
            } else if contained.count < limit, lower.contains(p) {
                contained.append(title)
            }
        }
        return Array((prefixed + contained).prefix(limit))
    }

    static let regex = try! NSRegularExpression(pattern: #"\[\[([^\[\]\n]+)\]\]"#)
}
