import Foundation

/// 사이드바 목록 한 줄과 검색에 필요한 노트 정보.
public struct NoteSummary: Identifiable, Equatable, Sendable {
    public var url: URL
    /// 사용자가 붙인 제목. 없으면 빈 문자열.
    public var title: String
    public var format: NoteFormat
    public var created: Date
    public var modified: Date
    public var firstLine: String
    public var body: String
    /// 본문의 `#태그`(`#` 뺀 이름).
    public var tags: [String]
    /// 사이드바 맨 위에 고정했는지(Finder 태그로 저장).
    public var pinned: Bool
    /// 글 노트 옆에 붙은 그림(`이름.png`). 없으면 nil.
    public var drawingURL: URL?
    public var hasDrawing: Bool { drawingURL != nil }

    public var id: String { url.standardizedFileURL.path }

    public init(url: URL, title: String, format: NoteFormat, created: Date, modified: Date, body: String, pinned: Bool = false) {
        self.url = url
        self.title = title
        self.format = format
        self.created = created
        self.modified = modified
        self.body = body
        self.firstLine = NoteText.firstLine(of: body)
        self.tags = format.isText ? NoteTags.tags(in: body) : []
        self.pinned = pinned
    }

    /// 목록 첫 줄: 제목이 있으면 제목, 없으면 첫 줄.
    public var displayTitle: String {
        if !title.isEmpty { return title }
        if !firstLine.isEmpty { return firstLine }
        return format == .drawing || hasDrawing ? "그림" : "빈 노트"
    }

    /// 목록 둘째 줄: 날짜, 제목이 있으면 첫 줄도 덧붙인다.
    public func subtitle(now: Date, calendar: Calendar = .current) -> String {
        let date = DateLabel.short(modified, now: now, calendar: calendar)
        if format == .drawing { return "\(date) · 그림" }
        if !title.isEmpty, !firstLine.isEmpty { return "\(date) · \(firstLine)" }
        return date
    }
}

public enum NoteSearch {
    /// 띄어쓰기로 나눈 낱말이 모두 제목·본문·날짜 표기 중 어딘가에 있으면 남긴다. 순서는 그대로.
    /// `#태그` 낱말은 본문 글자가 아니라 그 노트의 태그와 맞춰 본다(`#할일` 이 `#할일들` 을 찾지 않게).
    public static func filter(_ notes: [NoteSummary], query: String, now: Date, calendar: Calendar = .current) -> [NoteSummary] {
        let all = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let tagTerms = all.filter { $0.count > 1 && $0.hasPrefix("#") }.map { String($0.dropFirst()) }
        let terms = all.filter { !($0.count > 1 && $0.hasPrefix("#")) }
        if all.isEmpty { return notes }
        return notes.filter { note in
            guard tagTerms.allSatisfy({ q in note.tags.contains { NoteTags.matches($0, query: q) } }) else { return false }
            if terms.isEmpty { return true }
            let haystack = [
                note.title,
                note.body,
                DateLabel.searchText(note.modified, now: now, calendar: calendar),
                DateLabel.searchText(note.created, now: now, calendar: calendar),
            ].joined(separator: "\n")
            return terms.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
