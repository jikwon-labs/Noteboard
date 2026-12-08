import Foundation

/// 본문 일부를 바꾸는 편집 하나. 범위는 NSString(UTF-16) 기준.
public struct TextEdit: Equatable, Sendable {
    public var range: NSRange
    public var replacement: String

    public init(range: NSRange, replacement: String) {
        self.range = range
        self.replacement = replacement
    }

    public func applied(to text: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: replacement)
    }
}

/// 마크다운 체크리스트(`- [ ] 할 일`). 상자를 누르면 체크하고, 체크한 항목은 그 목록 맨 아래로 내린다.
public enum Checklist {
    /// 한 줄 안에서 `[ ]` / `[x]` 상자의 범위. 체크리스트 줄이 아니면 nil.
    public static func boxRange(inLine line: String) -> NSRange? {
        let ns = line as NSString
        guard let m = taskRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return m.range(at: 3)
    }

    public static func isChecked(line: String) -> Bool? {
        guard let box = boxRange(inLine: line) else { return nil }
        return (line as NSString).substring(with: box).lowercased().contains("x")
    }

    /// `location` 이 있는 줄의 상자를 뒤집는다. 체크하면 그 항목(딸린 하위 줄 포함)을 같은 목록 맨 아래로 옮긴다.
    public static func toggle(in text: String, at location: Int) -> TextEdit? {
        let lines = Lines(text)
        guard let index = lines.index(containing: location),
              let checked = isChecked(line: lines.content[index]) else { return nil }
        var content = lines.content
        content[index] = flipped(content[index], toChecked: !checked)
        if checked {
            // 체크를 풀 때는 자리를 옮기지 않는다.
            return lines.edit(replacingLines: index...index, with: [content[index]])
        }
        let indent = indentWidth(content[index])
        // 옮길 묶음: 그 항목과, 그보다 더 들여 쓴 하위 줄들.
        var groupEnd = index
        while groupEnd + 1 < content.count, isChild(content[groupEnd + 1], of: indent) { groupEnd += 1 }
        // 같은 목록의 끝: 같은 들여쓰기의 체크리스트 줄과 그 하위 줄이 이어지는 데까지.
        var blockEnd = groupEnd
        while blockEnd + 1 < content.count {
            let next = content[blockEnd + 1]
            if isChild(next, of: indent) || (isChecked(line: next) != nil && indentWidth(next) == indent) {
                blockEnd += 1
            } else {
                break
            }
        }
        let group = Array(content[index...groupEnd])
        let rest = groupEnd < blockEnd ? Array(content[(groupEnd + 1)...blockEnd]) : []
        return lines.edit(replacingLines: index...blockEnd, with: rest + group)
    }

    /// ⇧⌘L: 보통 줄은 체크리스트로, 글머리표 줄은 상자를 붙이고, 체크리스트 줄은 체크를 뒤집는다.
    public static func toggleLine(in text: String, at location: Int) -> TextEdit? {
        let lines = Lines(text)
        guard let index = lines.index(containing: location) else { return nil }
        let line = lines.content[index]
        if isChecked(line: line) != nil { return toggle(in: text, at: location) }
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        if let m = bulletRegex.firstMatch(in: line, range: full) {
            let insertAt = m.range(at: 3).location
            return TextEdit(range: NSRange(location: lines.starts[index] + insertAt, length: 0), replacement: "[ ] ")
        }
        let indent = line.prefix { $0 == " " || $0 == "\t" }
        let body = String(line.dropFirst(indent.count))
        return lines.edit(replacingLines: index...index, with: [indent + "- [ ] " + body])
    }

    private static func flipped(_ line: String, toChecked: Bool) -> String {
        guard let box = boxRange(inLine: line) else { return line }
        return (line as NSString).replacingCharacters(in: box, with: toChecked ? "[x]" : "[ ]")
    }

    private static func indentWidth(_ line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func isChild(_ line: String, of indent: Int) -> Bool {
        !line.trimmingCharacters(in: .whitespaces).isEmpty && indentWidth(line) > indent
    }

    private static let taskRegex = try! NSRegularExpression(pattern: #"^(\s*)([-*+])\s+(\[[ xX]\])(\s|$)"#)
    private static let bulletRegex = try! NSRegularExpression(pattern: #"^(\s*)([-*+])\s+(.*)$"#)
}

/// 본문을 줄 단위로 나눠 둔 것(줄바꿈 문자 제외). 줄 시작 위치는 UTF-16 기준.
struct Lines {
    let text: NSString
    let content: [String]
    let starts: [Int]

    init(_ text: String) {
        self.text = text as NSString
        var content: [String] = []
        var starts: [Int] = []
        var loc = 0
        let ns = text as NSString
        repeat {
            var lineEnd = 0
            var contentsEnd = 0
            ns.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: loc, length: 0))
            starts.append(loc)
            content.append(ns.substring(with: NSRange(location: loc, length: contentsEnd - loc)))
            if lineEnd <= loc { break }
            loc = lineEnd
        } while loc < ns.length
        // 끝이 줄바꿈이면 마지막 빈 줄도 한 줄로 센다.
        if ns.length > 0, loc == ns.length, starts.last != loc,
           let last = UnicodeScalar(ns.character(at: ns.length - 1)), CharacterSet.newlines.contains(last) {
            starts.append(loc)
            content.append("")
        }
        self.content = content
        self.starts = starts
    }

    func index(containing location: Int) -> Int? {
        guard location >= 0, location <= text.length, !starts.isEmpty else { return nil }
        return starts.lastIndex { $0 <= location }
    }

    func contentEnd(_ index: Int) -> Int {
        starts[index] + (content[index] as NSString).length
    }

    /// 몇 줄을 다른 줄들로 바꾸는 편집(마지막 줄의 줄바꿈은 그대로 둔다).
    func edit(replacingLines range: ClosedRange<Int>, with newLines: [String]) -> TextEdit {
        let start = starts[range.lowerBound]
        let end = contentEnd(range.upperBound)
        return TextEdit(range: NSRange(location: start, length: end - start), replacement: newLines.joined(separator: "\n"))
    }
}
