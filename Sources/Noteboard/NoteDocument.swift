import Foundation
import NoteboardCore

/// 창 하나가 들고 있는 노트. 파일은 내용이 처음 생길 때 만든다(빈 창은 파일이 없다).
final class NoteDocument {
    var fileURL: URL? { didSet { rememberFile() } }
    /// 마지막으로 본 파일의 번호(inode). Finder 에서 이름을 바꿔도 그대로라 따라갈 수 있다.
    private(set) var fileNumber: UInt64?
    /// 사용자가 붙인 제목. 없으면 빈 문자열.
    var title: String
    var format: NoteFormat
    var text: String
    let created: Date
    private(set) var savedText: String
    /// 마지막으로 읽거나 쓴 시점의 파일 수정 시각. 다른 편집기가 고쳤는지 판단할 때 쓴다.
    var knownModificationDate: Date?

    init(format: NoteFormat) {
        self.fileURL = nil
        self.title = ""
        self.format = format
        self.text = ""
        self.savedText = ""
        self.created = Date()
    }

    init(url: URL, title: String, format: NoteFormat, text: String, created: Date, modified: Date?) {
        self.fileURL = url
        self.title = title
        self.format = format
        self.text = text
        self.savedText = text
        self.created = created
        self.knownModificationDate = modified
        rememberFile()
    }

    private func rememberFile() { fileNumber = fileURL.flatMap(NoteLibrary.fileNumber) }

    /// 저장하지 않으면 사라질 글이 있는지. 빈 새 노트는 저장할 것이 없다.
    var hasUnsavedText: Bool { isDirty && (fileURL != nil || !isBlank) }

    var isBlank: Bool { NoteText.isBlank(text) }
    var isDirty: Bool { text != savedText }
    /// 파일도 내용도 없는 막 연 창. 사이드바에서 고른 노트를 이 창에 그대로 연다.
    var isPristine: Bool { fileURL == nil && text.isEmpty }

    var displayTitle: String {
        if !title.isEmpty { return title }
        let first = NoteText.firstLine(of: text)
        return first.isEmpty ? "새 노트" : first
    }

    func markSaved(modificationDate: Date?) {
        savedText = text
        knownModificationDate = modificationDate
        // 통째로 바꿔 쓰는 저장이라 번호가 바뀐다.
        rememberFile()
    }

    /// 파일에 지금 이 글이 있다는 것만 적는다(쓰던 글은 그대로 두고, 아직 저장 안 된 것으로 남는다).
    func markOnDisk(_ diskText: String, modificationDate: Date?) {
        savedText = diskText
        knownModificationDate = modificationDate
        rememberFile()
    }

    func replaceFromDisk(_ newText: String, modificationDate: Date?) {
        text = newText
        savedText = newText
        knownModificationDate = modificationDate
        rememberFile()
    }
}
