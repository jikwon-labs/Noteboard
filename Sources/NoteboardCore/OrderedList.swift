import Foundation

/// 번호 목록의 번호를 들여쓰기 단계별로 다시 매긴다.
/// 맨 바깥은 1. 2. 3., 한 단계 안쪽은 a. b. c., 그 안쪽은 i. ii. iii. 이고 더 안쪽은 이 셋을 되풀이한다.
/// Tab 으로 한 단계 들어간 항목은 처음부터 새로 세고, Shift+Tab 으로 나온 항목은 위 단계 번호를 이어 간다.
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

        // 단계마다 (들여쓰기, 다음 번호, 번호 항목이 있었는지). 다음 번호가 nil 이면 글머리표 뒤라 새로 센다.
        var stack: [(indent: Int, next: Int?, ordered: Bool)] = []
        var edits: [TextEdit] = []
        for index in first...last {
            let range = lines[index]
            guard let it = item(ns.substring(with: range)) else { continue }
            while let top = stack.last, top.indent > it.indent { stack.removeLast() }
            let sameLevel = stack.last?.indent == it.indent
            // 바깥에 번호 단계가 몇 겹 있는지. 0겹은 1., 1겹은 a., 2겹은 i. 로 쓰고 되풀이한다.
            let depth = stack.filter { $0.indent < it.indent && $0.ordered }.count
            // 번호 목록 안이 아닌 곳의 "a." 는 목록으로 보지 않는다(들여 쓴 보통 글일 수 있다).
            let number = it.isLetter && depth == 0 ? nil : it.number
            guard let number else {
                // 글머리표: 이 단계의 번호 세기를 끊는다.
                if sameLevel { stack[stack.count - 1].next = nil } else { stack.append((it.indent, nil, false)) }
                continue
            }
            let wanted: Int
            if sameLevel, let next = stack[stack.count - 1].next {
                wanted = next
            } else {
                // 새 단계의 첫 항목. 맨 바깥은 쓴 번호를 그대로 두고(5. 부터 시작하는 목록), 안쪽 단계는 처음부터.
                wanted = stack.contains(where: { $0.indent < it.indent }) ? 1 : number
                if !sameLevel { stack.append((it.indent, nil, true)) }
            }
            stack[stack.count - 1].next = wanted + 1
            stack[stack.count - 1].ordered = true
            let label = [String(wanted), letters(for: wanted), roman(for: wanted)][depth % 3]
            let marker = NSRange(location: range.location + it.numberRange.location, length: it.numberRange.length)
            if ns.substring(with: marker) != label {
                edits.append(TextEdit(range: marker, replacement: label))
            }
        }
        return edits
    }

    /// 1 → a, 26 → z, 27 → aa. 두 글자로 못 쓰는 큰 수(702 초과)는 숫자로 둔다.
    public static func letters(for number: Int) -> String {
        guard number >= 1, number <= 702 else { return String(number) }
        let a = Int(("a" as Unicode.Scalar).value)
        func letter(_ n: Int) -> String { String(UnicodeScalar(UInt8(a + n))) }
        return number <= 26 ? letter(number - 1) : letter((number - 27) / 26) + letter((number - 27) % 26)
    }

    /// 1 → i, 4 → iv, 9 → ix. 399 를 넘으면 숫자로 둔다.
    public static func roman(for number: Int) -> String {
        guard number >= 1, number <= 399 else { return String(number) }
        let parts: [(Int, String)] = [(100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")]
        var rest = number
        var out = ""
        for (value, text) in parts {
            while rest >= value { out += text; rest -= value }
        }
        return out
    }

    /// 소문자 로마 숫자를 수로. 바르게 쓴 로마 숫자가 아니면 nil.
    public static func number(forRoman text: String) -> Int? {
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100]
        var total = 0
        var previous = 0
        for ch in text.reversed() {
            guard let value = values[ch] else { return nil }
            total += value < previous ? -value : value
            previous = max(previous, value)
        }
        return total > 0 && roman(for: total) == text ? total : nil
    }

    /// `letters(for:)` 의 반대. 소문자 한두 글자가 아니면 nil.
    public static func number(forLetters text: String) -> Int? {
        let a = ("a" as Unicode.Scalar).value
        let values = text.unicodeScalars.map { Int($0.value) - Int(a) }
        guard (1...2).contains(values.count), values.allSatisfy({ (0..<26).contains($0) }) else { return nil }
        return values.count == 1 ? values[0] + 1 : 27 + values[0] * 26 + values[1]
    }

    /// Shift+Tab 으로 `spaces` 칸 내어 쓸 때 줄 앞에서 바꿀 길이와 바꿔 넣을 글.
    /// 보통은 빈칸만 지운다. 맨 바깥으로 나오는 "a." 항목은 번호 항목으로 바꾼다(맨 바깥의 "a." 는 목록이 아니라서).
    public static func outdent(line: String, spaces: Int) -> (length: Int, replacement: String) {
        let ns = line as NSString
        if let m = lettered.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
           m.range(at: 1).length == spaces {
            return (NSMaxRange(m.range(at: 2)), "1")
        }
        return (spaces, "")
    }

    /// 편집들을 한 번에 적용한 글(시험용).
    public static func renumbered(_ text: String, around location: Int) -> String {
        renumber(text, around: location).reversed().reduce(text) { $1.applied(to: $0) }
    }

    private struct Item {
        var indent: Int
        /// 번호. 글자로 쓴 항목(a. i.)은 늘 안쪽 단계라 순서대로 새로 매기므로 1 로 둔다. 글머리표면 nil.
        var number: Int?
        var numberRange: NSRange
        var isLetter = false
    }

    private static func item(_ line: String) -> Item? {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        if let m = ordered.firstMatch(in: line, range: full) {
            return Item(indent: m.range(at: 1).length, number: Int(ns.substring(with: m.range(at: 2))),
                        numberRange: m.range(at: 2))
        }
        if let m = lettered.firstMatch(in: line, range: full) {
            return Item(indent: m.range(at: 1).length, number: 1, numberRange: m.range(at: 2), isLetter: true)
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
    /// 안쪽 단계의 "a." "iv." 항목. 들여 쓴 줄에서만 본다.
    private static let lettered = try! NSRegularExpression(pattern: #"^([ \t]+)((?:[a-z]{1,2}|[ivxlc]{1,7}))[.)]\s+"#)
}
