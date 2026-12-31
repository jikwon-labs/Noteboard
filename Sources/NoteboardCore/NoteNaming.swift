import Foundation

/// 파일 이름 규칙. 파일 이름(확장자 뺀 부분)이 곧 제목이다.
/// 제목이 없는 노트는 `Untitled-yyyyMMdd-HHmmss` 로 저장하고, 화면에는 첫 줄을 대신 보여 준다.
public enum NoteNaming {
    public static let untitledPrefix = "Untitled-"
    public static let maxTitleLength = 120
    /// 파일 이름은 255 까지인데, macOS 는 한글을 자모로 풀어서 센다("긴" 이 3). 확장자와 겹칠 때 붙는 번호 자리를 남긴다.
    private static let maxNameUnits = 240

    private static func stampFormatter(_ timeZone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }

    public static func untitledStem(for date: Date, timeZone: TimeZone = .current) -> String {
        untitledPrefix + stampFormatter(timeZone).string(from: date)
    }

    /// `Untitled-20261116-143205` 또는 겹쳐서 붙은 `Untitled-20261116-143205 (2)`.
    public static func isUntitledStem(_ stem: String) -> Bool {
        stem.hasPrefix(untitledPrefix) && stem.range(of: #"^Untitled-\d{8}-\d{6}( \(\d+\))?$"#, options: .regularExpression) != nil
    }

    /// 파일 이름 → 화면 제목. 제목 없는 노트는 빈 문자열.
    public static func title(fromStem stem: String) -> String {
        isUntitledStem(stem) ? "" : stem
    }

    /// 사용자가 입력한 제목을 파일 이름으로 쓸 수 있게 다듬는다. 남는 게 없으면 빈 문자열(= 제목 없음).
    public static func sanitizedTitle(_ title: String) -> String {
        var s = title.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        s = String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init))
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        // 점으로 시작하면 숨김 파일이 된다.
        while s.hasPrefix(".") { s.removeFirst() }
        s = s.trimmingCharacters(in: .whitespaces)
        if s.count > maxTitleLength {
            s = String(s.prefix(maxTitleLength)).trimmingCharacters(in: .whitespaces)
        }
        while s.decomposedStringWithCanonicalMapping.utf16.count > maxNameUnits { s.removeLast() }
        s = s.trimmingCharacters(in: .whitespaces)
        return s
    }

    /// 폴더에 이미 있는 이름과 겹치지 않는 `이름.확장자`. 겹치면 `이름 (2).확장자` 처럼 번호를 붙인다.
    /// macOS 기본 디스크는 대소문자를 가리지 않으므로 비교도 대소문자를 무시한다.
    /// `alsoFree` 확장자로도 같은 이름이 비어 있어야 한다(글 노트는 옆에 붙는 그림 `이름.png` 자리도 비워 둔다).
    public static func uniqueFileName(stem: String, ext: String, existing: Set<String>, alsoFree: [String] = []) -> String {
        uniqueFileName(stem: stem, ext: ext, taken: Set(existing.map { $0.lowercased() }), alsoFree: alsoFree)
    }

    /// `taken` 은 이미 소문자로 바꿔 둔 이름들. 파일을 여러 개 옮길 때 매번 다시 만들지 않게 따로 받는다.
    static func uniqueFileName(stem: String, ext: String, taken: Set<String>, alsoFree: [String]) -> String {
        func free(_ s: String) -> Bool {
            ([ext] + alsoFree).allSatisfy { !taken.contains("\(s).\($0)".lowercased()) }
        }
        if free(stem) { return "\(stem).\(ext)" }
        var n = 2
        while true {
            let candidate = "\(stem) (\(n))"
            if free(candidate) { return "\(candidate).\(ext)" }
            n += 1
        }
    }
}
