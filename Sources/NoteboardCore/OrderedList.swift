import Foundation

/// 번호 목록의 번호를 들여쓰기 단계별로 다시 매긴다.
/// Tab 으로 한 단계 들어간 항목은 1 부터 새로 세고, Shift+Tab 으로 나온 항목은 위 단계 번호를 이어 간다.
public enum OrderedList {
    /// `location` 이 있는 줄을 포함한, 빈 줄이나 목록이 아닌 줄로 끊기지 않는 목록 덩어리를 다시 번호 매긴다.
    /// 번호 숫자 부분만 바꾸는 편집들(앞에서부터 순서대로)을 돌려준다. 바꿀 게 없으면 빈 배열.
    public static func renumber(_ text: String, around location: Int) -> [TextEdit] {
        let ns = text as NSString
        guard location <= ns.length else { return [] }
        let lines = lineRanges(ns)
        guard let caretLine = lines.lastIndex(where: { $0.location <= location }),
              item(ns.substring(with: lines[caretLine])) != nil else { return [] }

        var first = caretLine
        while first > 0, item(ns.substring(with: lines[first - 1])) != nil { first -= 1 }
        var last = caretLine
        while last + 1 < lines.count, item(ns.substring(with: lines[last + 1])) != nil { last += 1 }

        // 단계마다 (들여쓰기, 다음 번호). 다음 번호가 nil 이면 글머리표 단계.
        var stack: [(indent: Int, next: Int?)] = []
        var edits: [TextEdit] = []
        for index in first...last {
            let range = lines[index]
            guard let it = item(ns.substring(with: range)) else { continue }
            while let top = stack.last, top.indent > it.indent { stack.removeLast() }
            let sameLevel = stack.last?.indent == it.indent
            guard let number = it.number else {
                // 글머리표: 이 단계의 번호 세기를 끊는다.
                if sameLevel { stack[stack.count - 1].next = nil } else { stack.append((it.indent, nil)) }
                continue
            }
            let wanted: Int
            if sameLevel, let next = stack[stack.count - 1].next {
                wanted = next
            } else {
                // 새 단계의 첫 항목. 맨 바깥은 쓴 번호를 그대로 두고(5. 부터 시작하는 목록), 안쪽 단계는 1 부터.
                wanted = stack.contains(where: { $0.indent < it.indent }) ? 1 : number
                if sameLevel { stack.removeLast() }
                stack.append((it.indent, nil))
            }
            stack[stack.count - 1].next = wanted + 1
            if wanted != number {
                let digits = NSRange(location: range.location + it.numberRange.location, length: it.numberRange.length)
                edits.append(TextEdit(range: digits, replacement: String(wanted)))
            }
        }
        return edits
    }

    /// 편집들을 한 번에 적용한 글(시험용).
    public static func renumbered(_ text: String, around location: Int) -> String {
        renumber(text, around: location).reversed().reduce(text) { $1.applied(to: $0) }
    }

    private struct Item {
        var indent: Int
        var number: Int?
        var numberRange: NSRange
    }

    private static func item(_ line: String) -> Item? {
        let full = NSRange(location: 0, length: (line as NSString).length)
        if let m = ordered.firstMatch(in: line, range: full) {
            return Item(indent: m.range(at: 1).length, number: Int((line as NSString).substring(with: m.range(at: 2))),
                        numberRange: m.range(at: 2))
        }
        if let m = bullet.firstMatch(in: line, range: full) {
            return Item(indent: m.range(at: 1).length, number: nil, numberRange: NSRange(location: NSNotFound, length: 0))
        }
        return nil
    }

    /// 줄마다 줄바꿈을 뺀 범위.
    private static func lineRanges(_ ns: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var start = 0
        repeat {
            var end = 0, contentsEnd = 0
            ns.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
            ranges.append(NSRange(location: start, length: contentsEnd - start))
            if end == start { break }
            start = end
        } while start < ns.length
        // 마지막 글자가 줄바꿈이면 그 뒤의 빈 줄도 하나 있다.
        if ns.length > 0, let last = ranges.last, NSMaxRange(last) < ns.length {
            ranges.append(NSRange(location: ns.length, length: 0))
        }
        return ranges
    }

    private static let bullet = try! NSRegularExpression(pattern: #"^([ \t]*)[-*+]\s+"#)
    private static let ordered = try! NSRegularExpression(pattern: #"^([ \t]*)(\d{1,9})[.)]\s+"#)
}
