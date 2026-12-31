import Foundation

public enum NoteText {
    /// 사이드바에 보여 줄 첫 줄. 내용이 있는 첫 줄에서 마크다운 기호(`# `, `- `, `> `, `[ ] `, `1. `)를 뗀다.
    public static func firstLine(of text: String, maxLength: Int = 200) -> String {
        // 보통 첫 줄에서 끝나므로 글 전체를 줄로 나누지 않고 한 줄씩 떼어 본다(글자를 칠 때마다 부른다).
        var rest = text[...]
        while !rest.isEmpty {
            let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
            let raw = rest[..<end]
            rest = end < rest.endIndex ? rest[rest.index(after: end)...] : rest[end...]
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("```") { continue }
            line = line.replacingOccurrences(
                of: #"^(#{1,6}\s+|>\s*|[-*+]\s+(\[[ xX]\]\s+)?|\d+[.)]\s+)"#,
                with: "", options: .regularExpression)
            line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.count > maxLength { line = String(line.prefix(maxLength)) }
            return line
        }
        return ""
    }

    public static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains)
    }

    /// `base` 끝에 `addition` 을 붙인다. 둘 사이에는 빈 줄 하나. 붙일 글 앞뒤의 빈 줄은 정리한다.
    public static func appending(_ addition: String, to base: String) -> String {
        let add = addition.trimmingCharacters(in: .newlines)
        if add.isEmpty { return base }
        // 끝에서부터만 본다. 정규식(\s+$)은 글 가운데의 긴 공백마다 끝까지 되짚어서 느리다.
        let trimmedBase = base.lastIndex { !$0.isWhitespace }.map { String(base[...$0]) } ?? ""
        if trimmedBase.isEmpty { return add + "\n" }
        return trimmedBase + "\n\n" + add + "\n"
    }
}
