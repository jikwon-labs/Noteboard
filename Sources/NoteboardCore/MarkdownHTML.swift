import Foundation

/// 미리보기용 마크다운 → HTML. 노트에 자주 쓰는 문법만 다룬다:
/// 제목, 목록(중첩·번호·체크박스), 인용, 표, 코드 블록, 가로줄, 굵게·기울임·취소선·코드·링크.
/// 문단 안의 줄바꿈은 그대로 줄바꿈으로 보여 준다(메모라서).
public enum MarkdownHTML {
    public static func render(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        return renderBlocks(lines[...])
    }

    private struct ListItem {
        var indent: Int
        var ordered: Bool
        var start: Int
        var content: String
        var task: Bool?
        /// 안쪽 단계의 a. b. c. / i. ii. iii. 목록.
        var lettered = false
    }

    /// 인용과 목록은 이만큼까지만 겹친다. 그보다 깊으면 겹치지 않고 그대로 보여 준다(끝없이 겹친 글을 열면 스택이 넘쳐 앱이 죽는다).
    private static let maxNesting = 100

    private static func renderBlocks(_ lines: ArraySlice<String>, level: Int = 0) -> String {
        var html = ""
        var i = lines.startIndex
        var paragraph: [String] = []

        func flushParagraph() {
            if paragraph.isEmpty { return }
            html += "<p>" + paragraph.map(inline).joined(separator: "<br>\n") + "</p>\n"
            paragraph.removeAll()
        }

        while i < lines.endIndex {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let scan = LineScan(line)

            if scan.mayBeFence, let fenceMatch = match(fenceRegex, line) {
                flushParagraph()
                let marker = fenceMatch[1]
                let lang = fenceMatch[2].trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                i += 1
                while i < lines.endIndex, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(marker) {
                    body.append(lines[i])
                    i += 1
                }
                i += 1 // 닫는 줄
                let cls = lang.isEmpty ? "" : " class=\"language-\(escape(lang))\""
                html += "<pre><code\(cls)>" + escape(body.joined(separator: "\n")) + "</code></pre>\n"
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }
            if scan.mayBeHeading, let h = match(headingRegex, line) {
                flushParagraph()
                let size = h[1].count
                html += "<h\(size)>" + inline(headingText(h[2])) + "</h\(size)>\n"
                i += 1
                continue
            }
            if scan.mayBeRule, MarkdownHighlighter.hr.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil {
                flushParagraph()
                html += "<hr>\n"
                i += 1
                continue
            }
            if scan.mayBeQuote, level < maxNesting, match(quoteRegex, line) != nil {
                flushParagraph()
                var inner: [String] = []
                while i < lines.endIndex, let q = match(quoteRegex, lines[i]) {
                    inner.append(q[2])
                    i += 1
                }
                html += "<blockquote>\n" + renderBlocks(inner[...], level: level + 1) + "</blockquote>\n"
                continue
            }
            if listItem(line) != nil {
                flushParagraph()
                var items: [ListItem] = []
                while i < lines.endIndex, let item = listItem(lines[i]) {
                    items.append(item)
                    i += 1
                }
                html += renderList(items[...])
                continue
            }
            if i + 1 < lines.endIndex, let aligns = tableAlignments(lines[i + 1]) {
                let header = tableCells(line)
                if header.count == aligns.count {
                    flushParagraph()
                    i += 2
                    var rows: [[String]] = []
                    while i < lines.endIndex, isTableRow(lines[i]) {
                        rows.append(tableCells(lines[i]))
                        i += 1
                    }
                    html += renderTable(header: header, aligns: aligns, rows: rows)
                    continue
                }
            }
            paragraph.append(trimmed)
            i += 1
        }
        flushParagraph()
        return html
    }

    private static func listItem(_ line: String) -> ListItem? {
        let scan = LineScan(line)
        if scan.mayBeBullet, let m = match(bulletRegex, line) {
            var task: Bool?
            if !m[3].isEmpty { task = m[3].lowercased().contains("x") }
            return ListItem(indent: indentWidth(m[1]), ordered: false, start: 1, content: m[4], task: task)
        }
        if scan.mayBeOrdered, let m = match(orderedRegex, line) {
            return ListItem(indent: indentWidth(m[1]), ordered: true, start: Int(m[2]) ?? 1, content: m[3], task: nil)
        }
        if scan.mayBeLettered, let m = match(letteredRegex, line) {
            return ListItem(indent: indentWidth(m[1]), ordered: true, start: 1,
                            content: m[3], task: nil, lettered: true)
        }
        return nil
    }

    private static func indentWidth(_ s: String) -> Int {
        s.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    /// `depth` 는 바깥에 있는 번호 목록이 몇 겹인지. 글자로 쓴 목록은 한 겹 안이면 a., 두 겹 안이면 i. 로 보인다.
    /// `level` 은 목록이 몇 겹 겹쳤는지.
    private static func renderList(_ items: ArraySlice<ListItem>, depth: Int = 0, level: Int = 0) -> String {
        var html = ""
        var idx = items.startIndex
        while idx < items.endIndex {
            let first = items[idx]
            let base = first.indent
            if first.ordered {
                html += "<ol" + (first.lettered ? " type=\"\(depth % 3 == 2 ? "i" : "a")\"" : "") + (first.start == 1 ? "" : " start=\"\(first.start)\"") + ">\n"
            } else {
                html += "<ul>\n"
            }
            while idx < items.endIndex {
                let item = items[idx]
                // 같은 단계에서 글머리표 ↔ 번호가 바뀌면 목록을 새로 연다.
                if item.indent <= base, item.ordered != first.ordered { break }
                var j = idx + 1
                if level < maxNesting { while j < items.endIndex, items[j].indent > base { j += 1 } }
                if let done = item.task {
                    html += "<li class=\"task\"><input type=\"checkbox\" disabled\(done ? " checked" : "")> "
                    html += done ? "<span class=\"done\">" + inline(item.content) + "</span>" : inline(item.content)
                } else {
                    html += "<li>" + inline(item.content)
                }
                if j > idx + 1 {
                    html += "\n" + renderList(items[(idx + 1)..<j], depth: depth + (first.ordered ? 1 : 0), level: level + 1)
                }
                html += "</li>\n"
                idx = j
            }
            html += first.ordered ? "</ol>\n" : "</ul>\n"
        }
        return html
    }

    /// 제목 끝의 공백과 닫는 `#` 을 뗀다(`## 제목 ##`).
    private static func headingText(_ raw: String) -> String {
        func trimmed(_ s: Substring, _ drop: (Character) -> Bool) -> Substring { s[..<(s.lastIndex { !drop($0) }.map(s.index(after:)) ?? s.startIndex)] }
        return String(trimmed(trimmed(trimmed(raw[...], \.isWhitespace)) { $0 == "#" }, \.isWhitespace))
    }

    // MARK: - 표

    /// 구분 줄(`| --- | :-: |`)이면 칸마다의 정렬("" 이면 기본 정렬). 구분 줄이 아니면 nil.
    private static func tableAlignments(_ line: String) -> [String]? {
        guard line.contains("|"), match(tableDelimiterRegex, line) != nil else { return nil }
        return tableCells(line).map { cell in
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): return "center"
            case (false, true): return "right"
            case (true, false): return "left"
            case (false, false): return ""
            }
        }
    }

    /// 표 본문은 `|` 가 있는 줄까지. 인용·목록·제목·코드 블록이 시작되면 표가 끝난다.
    private static func isTableRow(_ line: String) -> Bool {
        line.contains("|") && match(fenceRegex, line) == nil && match(headingRegex, line) == nil
            && match(quoteRegex, line) == nil && listItem(line) == nil
    }

    /// 줄을 `|` 로 나눈다. 양 끝의 `|` 는 테두리로 보고, `\|` 는 칸 안의 글자로 둔다.
    private static func tableCells(_ line: String) -> [String] {
        var cells: [String] = []
        var cell = ""
        var escaped = false
        for ch in line.trimmingCharacters(in: .whitespaces) {
            if ch == "|", !escaped {
                cells.append(cell)
                cell = ""
                continue
            }
            if ch == "|" { cell.removeLast() }
            cell.append(ch)
            escaped = ch == "\\" && !escaped
        }
        // 줄 끝이 `|` 면 남은 조각이 없다. 줄 앞이 `|` 면 첫 조각이 빈 칸이다.
        if !cell.isEmpty { cells.append(cell) }
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("|") { cells.removeFirst() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func renderTable(header: [String], aligns: [String], rows: [[String]]) -> String {
        func row(_ cells: [String], _ tag: String) -> String {
            // 칸이 모자라면 빈 칸으로 채우고, 넘치면 버린다.
            let columns = aligns.enumerated().map { n, align in
                let style = align.isEmpty ? "" : " style=\"text-align: \(align)\""
                return "<\(tag)\(style)>" + (n < cells.count ? inline(cells[n]) : "") + "</\(tag)>"
            }
            return "<tr>" + columns.joined() + "</tr>\n"
        }
        var html = "<div class=\"table\"><table>\n<thead>\n" + row(header, "th") + "</thead>\n"
        if !rows.isEmpty { html += "<tbody>\n" + rows.map { row($0, "td") }.joined() + "</tbody>\n" }
        return html + "</table></div>\n"
    }

    // MARK: - 줄 안의 꾸밈

    public static func escape(_ s: String) -> String {
        guard s.utf8.contains(where: { $0 == 38 || $0 == 60 || $0 == 62 || $0 == 34 }) else { return s }
        return s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func inline(_ raw: String) -> String {
        var s = escape(raw)
        // 기호가 없는 줄은 그 정규식을 돌리지 않는다. 바꿔 넣는 HTML 에는 이 기호들이 새로 생기지 않는다.
        let scan = LineScan(raw)
        // 코드 조각은 안쪽을 꾸미지 않도록 자리 표시로 빼 둔다.
        var codes: [String] = []
        var codeSources: [String] = []
        if scan.hasBacktick {
            s = replace(MarkdownHighlighter.code.matches(in: s, range: whole(s)), in: s) { groups in
                codes.append(groups[2])
                codeSources.append(groups[0])
                return "\u{1}\(codes.count - 1)\u{1}"
            }
        }
        // 링크 주소도 자리 표시로 빼 둔다. 주소에 든 `__` 나 `*` 가 굵게·기울임으로 바뀌면 링크가 깨진다.
        var tags: [String] = []
        /// 글에 그대로 적은 주소(`tags` 의 몇 번째인지 → 주소).
        var addresses: [Int: String] = [:]
        func kept(_ html: String) -> String {
            tags.append(html)
            return "\u{2}\(tags.count - 1)\u{2}"
        }
        func restore(_ mark: NSRegularExpression, _ s: String, _ item: (Int) -> String?) -> String {
            replace(mark.matches(in: s, range: whole(s)), in: s) { g in Int(g[1]).flatMap(item) ?? g[0] }
        }
        /// 주소 안의 `` ` `` 는 코드가 아니라 주소의 글자다.
        func address(_ url: String) -> String { codes.isEmpty ? url : restore(codeMarkRegex, url) { codeSources.indices.contains($0) ? codeSources[$0] : nil } }
        if scan.hasBracket {
            s = replace(WikiLink.regex.matches(in: s, range: whole(s)), in: s) { g in
                let title = g[1].trimmingCharacters(in: .whitespaces)
                return "<a class=\"wiki\" href=\"\(wikiURL(title))\">\(title)</a>"
            }
            s = replace(InlineMarks.links(in: s), in: s) { g in
                kept("<a href=\"\(safeURL(address(g[2])))\">") + g[1] + "</a>"
            }
        }
        if s.contains("://") { s = replace(autolinkRegex.matches(in: s, range: whole(s)), in: s) { g in
            // 끝의 `*` `_` `~` 는 `**주소**` 처럼 주소를 감싼 기호일 수 있어 밖에 두고, 짝이 없으면 아래에서 주소에 되돌린다.
            let end = g[0].lastIndex { !"*_~".contains($0) }.map(g[0].index(after:)) ?? g[0].endIndex
            addresses[tags.count] = address(String(g[0][..<end]))
            return kept("") + g[0][end...]
        } }
        if scan.hasStar || scan.hasUnderscore { s = replace(InlineMarks.bold(in: s), in: s) { g in "<strong>\(g[2])</strong>" } }
        if scan.hasStar { s = replace(InlineMarks.italicStar(in: s), in: s) { g in "<em>\(g[1])</em>" } }
        if scan.hasUnderscore { s = replace(InlineMarks.italicUnderscore(in: s), in: s) { g in "<em>\(g[1])</em>" } }
        if scan.hasTilde { s = replace(InlineMarks.strike(in: s), in: s) { g in "<del>\(g[1])</del>" } }
        if !addresses.isEmpty {
            s = replace(addressMarkRegex.matches(in: s, range: whole(s)), in: s) { g in
                guard let n = Int(g[1]), let start = addresses[n] else { return g[0] }
                let url = start + g[2]
                tags[n] = "<a href=\"\(url)\">\(url)</a>"
                return "\u{2}\(n)\u{2}"
            }
        }
        if scan.hasHash { s = replaceTags(in: s) }
        // 자리 표시는 한 번에 되돌린다(조각마다 줄 전체를 다시 훑지 않게).
        if !tags.isEmpty { s = restore(tagMarkRegex, s) { tags.indices.contains($0) ? tags[$0] : nil } }
        if !codes.isEmpty { s = restore(codeMarkRegex, s) { codes.indices.contains($0) ? "<code>\(codes[$0])</code>" : nil } }
        return s
    }

    /// 미리보기에서 `[[제목]]` 을 누르면 이 주소로 이동하려 하고, 앱이 가로채서 그 노트를 연다.
    public static let wikiScheme = "noteboard-note"

    static func wikiURL(_ escapedTitle: String) -> String {
        // 이미 HTML 이스케이프된 제목을 원래대로 돌린 뒤 주소에 넣는다.
        let raw = escapedTitle.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
        let encoded = raw.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return "\(wikiScheme):\(encoded)"
    }

    /// 태그를 꾸민다. HTML 태그 속(`<a href="...">`)은 건드리지 않는다.
    private static func replaceTags(in html: String) -> String {
        var out = ""
        var inTag = false
        var chunk = ""
        func flush() {
            let ns = chunk as NSString
            var last = 0
            for r in NoteTags.ranges(inLine: chunk) {
                out += ns.substring(with: NSRange(location: last, length: r.location - last))
                out += "<span class=\"tag\">" + ns.substring(with: r) + "</span>"
                last = NSMaxRange(r)
            }
            out += ns.substring(from: last)
            chunk = ""
        }
        for ch in html {
            if !inTag, ch == "<" { flush(); inTag = true; out.append(ch); continue }
            if inTag { out.append(ch); if ch == ">" { inTag = false }; continue }
            chunk.append(ch)
        }
        flush()
        return out
    }

    private static func safeURL(_ url: String) -> String {
        let lower = url.lowercased().trimmingCharacters(in: .whitespaces)
        if lower.hasPrefix("javascript:") || lower.hasPrefix("data:") || lower.hasPrefix("vbscript:") { return "#" }
        return url
    }

    // MARK: - 정규식 도우미

    private static func match(_ regex: NSRegularExpression, _ s: String) -> [String]? {
        let ns = s as NSString
        guard let m = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { idx in
            let r = m.range(at: idx)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    private static func whole(_ s: String) -> NSRange { NSRange(location: 0, length: (s as NSString).length) }

    private static func replace(_ found: [NSTextCheckingResult], in s: String, _ make: ([String]) -> String) -> String {
        if found.isEmpty { return s }
        let ns = s as NSString
        var result = ""
        var last = 0
        for m in found {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { idx -> String in
                let r = m.range(at: idx)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            result += make(groups)
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    private static let fenceRegex = try! NSRegularExpression(pattern: #"^\s{0,3}(```|~~~)(.*)$"#)
    private static let headingRegex = try! NSRegularExpression(pattern: #"^\s{0,3}(#{1,6})\s++(.*+)\s*#*\s*$"#)
    private static let quoteRegex = try! NSRegularExpression(pattern: #"^(\s*>\s?)(.*)$"#)
    private static let bulletRegex = try! NSRegularExpression(pattern: #"^(\s*)[-*+]\s+(\[([ xX])\]\s+)?(.*)$"#)
    private static let letteredRegex = try! NSRegularExpression(pattern: #"^([ \t]+)((?:[a-z]{1,2}|[ivxlc]{1,7}))[.)]\s+(.*)$"#)
    private static let orderedRegex = try! NSRegularExpression(pattern: #"^(\s*)(\d{1,9})[.)]\s+(.*)$"#)
    private static let tableDelimiterRegex = try! NSRegularExpression(pattern: #"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#)
    private static let codeMarkRegex = try! NSRegularExpression(pattern: "\u{1}([0-9]+)\u{1}")
    private static let addressMarkRegex = try! NSRegularExpression(pattern: "\u{2}([0-9]+)\u{2}([*_~]*)")
    private static let tagMarkRegex = try! NSRegularExpression(pattern: "\u{2}([0-9]+)\u{2}")
    private static let autolinkRegex = try! NSRegularExpression(pattern: #"(?<![\"=>\x{2}])\bhttps?://[^\s<\x{2}]+"#)
}
