import Foundation

/// 줄 번호에 붙이는 북마크. 줄 번호는 0 부터 센다(파일 속성에는 사람이 읽기 쉽게 1 부터 적는다).
public enum LineBookmarks {
    /// `oldText` 의 `range` 를 `replacement` 로 바꿀 때 북마크가 옮겨 갈 줄.
    /// 위에서 줄이 늘거나 줄면 따라 움직이고, 북마크한 줄이 통째로 지워지면 북마크도 없어진다.
    public static func shifted(_ lines: Set<Int>, in oldText: String, replacing range: NSRange, with replacement: String) -> Set<Int> {
        guard !lines.isEmpty else { return lines }
        let ns = oldText as NSString
        return shifted(lines, in: ns, index: LineIndex(ns), replacing: range, with: replacement)
    }

    /// `index` 는 `oldText` 의 줄 자리. 편집기가 이미 들고 있는 것을 쓰면 글자를 칠 때마다 전체를 훑지 않는다.
    public static func shifted(_ lines: Set<Int>, in ns: NSString, index: LineIndex, replacing range: NSRange,
                               with replacement: String) -> Set<Int> {
        guard !lines.isEmpty, NSMaxRange(range) <= ns.length else { return lines }
        let starts = index.starts
        let end = NSMaxRange(range)
        let removed = TextLines.newlineCount(in: ns, range)
        let added = TextLines.newlineCount(in: replacement as NSString, NSRange(location: 0, length: (replacement as NSString).length))
        let wholeLines = range.length > 0 && isLineStart(range.location, ns) && isLineStart(end, ns) && removed > 0
        var out = Set<Int>()
        for line in lines {
            guard line < starts.count else { continue }
            let start = starts[line]
            if start < range.location {
                out.insert(line)
            } else if start == range.location {
                if range.length == 0 {
                    // 줄 맨 앞에 줄을 끼워 넣으면 원래 줄은 아래로 밀린다.
                    out.insert(replacement.hasSuffix("\n") ? line + added : line)
                } else if !wholeLines {
                    out.insert(line)
                }
            } else if start >= end {
                out.insert(line - removed + added)
            }
            // 지워진 범위 안에서 시작하던 줄의 북마크는 없어진다.
        }
        return out
    }

    /// 파일 속성에 적는 글: "3,12,40" (1 부터 센 줄 번호).
    public static func encode(_ lines: Set<Int>) -> String {
        lines.sorted().map { String($0 + 1) }.joined(separator: ",")
    }

    public static func decode(_ text: String) -> Set<Int> {
        Set(text.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 >= 1 }.map { $0 - 1 })
    }

    /// 글의 줄 수(빈 글도 한 줄).
    public static func lineCount(of text: String) -> Int {
        let ns = text as NSString
        return TextLines.newlineCount(in: ns, NSRange(location: 0, length: ns.length)) + 1
    }

    private static func isLineStart(_ index: Int, _ ns: NSString) -> Bool {
        index == 0 || ns.character(at: index - 1) == 10
    }
}
