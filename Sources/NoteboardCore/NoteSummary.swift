import Foundation

/// 사이드바 목록 한 줄과 검색에 필요한 노트 정보.
public struct NoteSummary: Identifiable, Equatable, Sendable {
    public let url: URL
    /// 목록에서 노트를 가리키는 이름표(파일 경로). 자주 비교해서 미리 만들어 둔다.
    public let id: String
    /// 사용자가 붙인 제목. 없으면 빈 문자열.
    public let title: String
    public let format: NoteFormat
    public let created: Date
    public let modified: Date
    public let firstLine: String
    public let body: String
    /// 본문의 `#태그`(`#` 뺀 이름).
    public let tags: [String]
    /// 사이드바 맨 위에 고정했는지(Finder 태그로 저장).
    public let pinned: Bool
    private let searchable: SearchableText
    /// 글 노트 옆에 붙은 그림(`이름.png`). 없으면 nil.
    public var drawingURL: URL?
    public var hasDrawing: Bool { drawingURL != nil }

    public init(url: URL, title: String, format: NoteFormat, created: Date, modified: Date, body: String, pinned: Bool = false) {
        self.url = url
        self.id = url.standardizedFileURL.path
        self.title = title
        self.format = format
        self.created = created
        self.modified = modified
        self.body = body
        self.firstLine = NoteText.firstLine(of: body)
        self.tags = format.isText ? NoteTags.tags(in: body) : []
        self.pinned = pinned
        self.searchable = SearchableText(title: title, body: body)
    }

    public static func == (a: NoteSummary, b: NoteSummary) -> Bool {
        a.id == b.id && a.title == b.title && a.format == b.format && a.created == b.created && a.modified == b.modified
            && a.pinned == b.pinned && a.drawingURL == b.drawingURL && a.body == b.body
    }

    /// 제목이나 본문에 이 낱말이 있는지.
    func contains(_ term: SearchTerm) -> Bool { searchable.contains(term) }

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

/// 대소문자와 악센트를 가리지 않는 검색어 하나.
struct SearchTerm {
    /// 비교하기 좋게 접은 글(UTF-8).
    let folded: [UInt8]
    /// 날짜 표기에 나올 수 있는 글자로만 되어 있는지.
    let mayBeDate: Bool

    init(_ text: String) {
        folded = Array(Self.fold(text).utf8)
        mayBeDate = text.allSatisfy(DateLabel.searchCharacters.contains)
    }

    /// 대소문자·악센트를 없애고, 나눠 쓴 글자(자모로 풀린 한글 등)는 합친다.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).precomposedStringWithCanonicalMapping
    }

    func isIn(_ haystack: [UInt8]) -> Bool {
        guard !folded.isEmpty, haystack.count >= folded.count else { return false }
        return haystack.withUnsafeBytes { h in
            folded.withUnsafeBytes { n in memmem(h.baseAddress!, h.count, n.baseAddress!, n.count) != nil }
        }
    }
}

/// 노트 하나의 검색용 글. 접는 일은 처음 검색할 때 한 번만 한다(검색하지 않으면 만들지 않는다).
private final class SearchableText: @unchecked Sendable {
    private let lock = NSLock()
    private var source: (title: String, body: String)?
    private var folded: [UInt8] = []

    init(title: String, body: String) { source = (title, body) }

    func contains(_ term: SearchTerm) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let source {
            folded = Array(SearchTerm.fold(source.title + "\n" + source.body).utf8)
            self.source = nil
        }
        return term.isIn(folded)
    }
}

public enum NoteSearch {
    /// 띄어쓰기로 나눈 낱말이 모두 제목·본문·날짜 표기 중 어딘가에 있으면 남긴다. 순서는 그대로.
    /// `#태그` 낱말은 본문 글자가 아니라 그 노트의 태그와 맞춰 본다(`#할일` 이 `#할일들` 을 찾지 않게).
    public static func filter(_ notes: [NoteSummary], query: String, now: Date, calendar: Calendar = .current) -> [NoteSummary] {
        let all = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let tagTerms = all.filter { $0.count > 1 && $0.hasPrefix("#") }.map { String($0.dropFirst()) }
        let terms = all.filter { !($0.count > 1 && $0.hasPrefix("#")) }.map(SearchTerm.init)
        if all.isEmpty { return notes }
        let dates = DateLabel.Reference(now: now, calendar: calendar)
        return notes.filter { note in
            guard tagTerms.allSatisfy({ q in note.tags.contains { NoteTags.matches($0, query: q) } }) else { return false }
            // 날짜 표기는 본문에 없고 날짜일 수도 있는 낱말이 있을 때만 만든다.
            var dateText: [UInt8]?
            return terms.allSatisfy { term in
                if note.contains(term) { return true }
                guard term.mayBeDate else { return false }
                let text = dateText ?? Array((dates.searchText(note.modified) + "\n" + dates.searchText(note.created)).utf8)
                dateText = text
                return term.isIn(text)
            }
        }
    }
}
