import Foundation

/// 저장 폴더 하나를 다룬다. 노트 하나 = 파일 하나(`제목.md` / `제목.txt`).
/// 날짜는 파일의 생성·수정 시각을 그대로 쓴다.
public struct NoteLibrary: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder.standardizedFileURL
    }

    private var fm: FileManager { .default }

    public func ensureFolder() throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    public static func isNoteFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.hasPrefix(".") { return false }
        return NoteFormat(fileExtension: url.pathExtension) != nil
    }

    /// 폴더에 있는 이름들(숨김 파일 포함). 이름 겹침을 피할 때 쓴다.
    public func existingNames() -> Set<String> {
        Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    /// 노트 파일 목록. 고정한 노트가 위, 그다음 최근 수정이 위.
    /// 글 노트와 이름이 같은 PNG 는 그 노트에 붙은 그림이라 따로 보이지 않는다.
    /// `cache` 를 주면 지난번과 달라진 노트만 다시 읽는다.
    public func list(cache: SummaryCache? = nil) -> [NoteSummary] {
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        func stem(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent.lowercased() }
        var texts: [URL] = [], drawings: [URL] = []
        for url in urls {
            switch NoteFormat(fileExtension: url.pathExtension) {
            case .markdown, .plainText: texts.append(url)
            case .drawing: drawings.append(url)
            case nil: break
            }
        }
        var notes = texts
        var drawingStems = Set<String>()
        // 그림이 하나도 없으면(보통) 이름을 맞춰 볼 필요가 없다.
        if !drawings.isEmpty {
            let textStems = Set(texts.map(stem))
            drawingStems = Set(drawings.map(stem))
            notes += drawings.filter { !textStems.contains(stem($0)) }
        }
        return (cache ?? SummaryCache()).summaries(for: notes, drawing: { url in
            guard !drawingStems.isEmpty, NoteFormat(fileExtension: url.pathExtension)?.isText == true,
                  drawingStems.contains(stem(url)) else { return nil }
            return Self.attachedDrawingURL(for: url)
        }, read: readSummary).sorted(by: Self.listOrder)
    }

    // MARK: - 노트에 붙은 그림

    /// 글 노트 옆에 붙는 그림 파일 자리(`이름.png`).
    public static func attachedDrawingURL(for textURL: URL) -> URL {
        textURL.deletingPathExtension().appendingPathExtension(NoteFormat.drawing.fileExtension)
    }

    /// 파일이 없는 것이 확실한지. `fileExists` 는 폴더를 볼 권한이 없을 때도 없다고 답한다.
    public static func isMissing(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) != 0 && errno == ENOENT
    }

    /// 글 노트에 붙은 그림이 있으면 그 주소.
    public func attachedDrawing(for textURL: URL) -> URL? {
        guard NoteFormat(fileExtension: textURL.pathExtension)?.isText == true else { return nil }
        let url = Self.attachedDrawingURL(for: textURL)
        return fm.fileExists(atPath: url.path) ? url.standardizedFileURL : nil
    }

    /// 글 노트에 붙은 그림을 저장한다(없으면 만든다).
    public func writeAttachedDrawing(_ data: Data, for textURL: URL) throws {
        let url = Self.attachedDrawingURL(for: textURL)
        if fm.fileExists(atPath: url.path) {
            try write(data: data, to: url)
        } else {
            try data.write(to: url, options: [.withoutOverwriting])
        }
    }

    /// 고정한 노트가 위, 그 안에서는 최근 수정이 위.
    public static func listOrder(_ a: NoteSummary, _ b: NoteSummary) -> Bool {
        if a.pinned != b.pinned { return a.pinned }
        return a.modified > b.modified
    }

    public func summary(for url: URL) -> NoteSummary? { readSummary(url)?.0 }

    /// `complete` 는 본문까지 제대로 읽었는지.
    private func readSummary(_ url: URL) -> (NoteSummary, complete: Bool)? {
        guard let format = NoteFormat(fileExtension: url.pathExtension) else { return nil }
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .isRegularFileKey])
        guard values?.isRegularFile ?? false else { return nil }
        let modified = values?.contentModificationDate ?? Date.distantPast
        let created = values?.creationDate ?? modified
        // 그림은 글로 읽지 않는다.
        let body = format.isText ? try? read(url) : ""
        let stem = url.deletingPathExtension().lastPathComponent
        let drawing = attachedDrawing(for: url)
        // 그림만 고쳐도 최근 노트로 올라오게, 둘 중 늦은 시각을 쓴다.
        let drawingModified = drawing.flatMap { modificationDate(of: $0) } ?? .distantPast
        var summary = NoteSummary(url: url.standardizedFileURL, title: NoteNaming.title(fromStem: stem), format: format,
                                  created: created, modified: max(modified, drawingModified), body: body ?? "", pinned: isPinned(url))
        summary.drawingURL = drawing
        return (summary, body != nil)
    }

    // MARK: - 고정(Finder 태그)

    /// 고정 표시는 파일 안이 아니라 Finder 태그로 둔다. 이름을 바꾸거나 옮겨도 따라간다.
    public static let pinnedTag = "고정"

    public func isPinned(_ url: URL) -> Bool {
        tagNames(url).contains(Self.pinnedTag)
    }

    public func setPinned(_ pinned: Bool, for url: URL) throws {
        var tags = tagNames(url).filter { $0 != Self.pinnedTag }
        if pinned { tags.append(Self.pinnedTag) }
        try setTagNames(tags, for: url)
    }

    private func tagNames(_ url: URL) -> [String] {
        // 캐시된 값을 읽지 않도록 새 URL 로 묻는다.
        let fresh = URL(fileURLWithPath: url.path)
        return (try? fresh.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
    }

    private func setTagNames(_ tags: [String], for url: URL) throws {
        try (URL(fileURLWithPath: url.path) as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }

    // MARK: - 줄 북마크(파일 확장 속성)

    /// 북마크한 줄은 파일 안이 아니라 파일의 확장 속성에 둔다. 이름을 바꾸거나 옮겨도 따라간다.
    public static let bookmarksAttribute = "noteboard.bookmarks"

    /// 북마크한 줄(0 부터 센 줄 번호).
    public func bookmarks(for url: URL) -> Set<Int> {
        let size = getxattr(url.path, Self.bookmarksAttribute, nil, 0, 0, 0)
        guard size > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        let read = getxattr(url.path, Self.bookmarksAttribute, &bytes, size, 0, 0)
        guard read > 0 else { return [] }
        return LineBookmarks.decode(String(decoding: bytes.prefix(read), as: UTF8.self))
    }

    public func setBookmarks(_ lines: Set<Int>, for url: URL) {
        if lines.isEmpty {
            removexattr(url.path, Self.bookmarksAttribute, 0)
        } else {
            let bytes = Array(LineBookmarks.encode(lines).utf8)
            setxattr(url.path, Self.bookmarksAttribute, bytes, bytes.count, 0, 0)
        }
    }

    public func read(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let s = String(data: data, encoding: .utf8) { return s }
        // 맨 앞의 표시(BOM)로 알 수 있는 UTF-16·UTF-32.
        if data.starts(with: [0xFF, 0xFE, 0, 0]) || data.starts(with: [0, 0, 0xFE, 0xFF]) {
            if let s = String(data: data, encoding: .utf32) { return s }
        } else if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            if let s = String(data: data, encoding: .utf16) { return s }
        }
        // UTF-8 이 아니면(다른 편집기에서 만든 파일) 한국어 옛 인코딩을 한 번 더 시도한다.
        // 0x0422 = kCFStringEncodingDOSKorean (CP949, EUC-KR 의 확장)
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0422)))
        if let s = String(data: data, encoding: cp949) { return s }
        // 그래도 안 되면 서유럽 글자로 읽는다. 어떤 바이트도 버리지 않아서, 고쳐 저장해도 원래 글이 물음표로 뭉개지지 않는다.
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }

    public func modificationDate(of url: URL) -> Date? {
        // URL 은 한 번 물어본 값을 잠시 기억하므로 새 URL 로 묻는다(방금 바뀐 것을 놓치지 않게).
        try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private func fileStem(title: String, created: Date) -> String {
        let clean = NoteNaming.sanitizedTitle(title)
        return clean.isEmpty ? NoteNaming.untitledStem(for: created) : clean
    }

    /// 새 노트 파일을 만든다. 돌려준 주소가 이 노트의 파일이 된다.
    @discardableResult
    public func create(text: String, title: String, format: NoteFormat, created: Date = Date()) throws -> URL {
        try create(data: Data(text.utf8), title: title, format: format, created: created)
    }

    /// 새 노트 파일을 내용(글이든 그림이든) 그대로 만든다.
    @discardableResult
    public func create(data: Data, title: String, format: NoteFormat, created: Date = Date()) throws -> URL {
        try ensureFolder()
        let name = NoteNaming.uniqueFileName(stem: fileStem(title: title, created: created),
                                             ext: format.fileExtension, existing: existingNames(),
                                             alsoFree: Self.companionExtensions(format))
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: [.withoutOverwriting])
        return url.standardizedFileURL
    }

    public func write(_ text: String, to url: URL) throws {
        try write(data: Data(text.utf8), to: url)
    }

    /// 내용을 저장한다. 통째로 바꿔 쓰는 방식이라 생성 시각과 Finder 태그(고정 표시), 줄 북마크가 지워지므로 원래 값을 되돌려 놓는다.
    public func write(data: Data, to url: URL) throws {
        // 앱을 켜 둔 동안 저장 폴더가 지워졌으면 다시 만든다. 안 그러면 쓰던 글을 저장할 곳이 없다.
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
        let tags = tagNames(url)
        let marks = bookmarks(for: url)
        try data.write(to: url, options: [.atomic])
        if !marks.isEmpty { setBookmarks(marks, for: url) }
        if let created {
            try? fm.setAttributes([.creationDate: created], ofItemAtPath: url.path)
        }
        if !tags.isEmpty { try? setTagNames(tags, for: url) }
    }

    /// 다른 노트 끝에 글을 덧붙인다. 원래 글이 줄바꿈으로 끝나지 않으면 빈 줄 하나를 사이에 둔다.
    public func append(_ text: String, to url: URL) throws {
        let current = try read(url)
        try write(NoteText.appending(text, to: current), to: url)
    }

    /// 같은 이름으로 비워 둬야 하는 확장자: 글 노트는 그림 자리, 그림 노트는 글 자리.
    private static func companionExtensions(_ format: NoteFormat) -> [String] {
        format.isText ? [NoteFormat.drawing.fileExtension] : [NoteFormat.markdown.fileExtension, NoteFormat.plainText.fileExtension]
    }

    /// 대소문자만 다른 이름도 옮길 수 있게, 필요하면 임시 이름을 거쳐 옮긴다.
    private func move(_ from: URL, to target: URL) throws {
        if from.standardizedFileURL == target.standardizedFileURL { return }
        if from.lastPathComponent.lowercased() == target.lastPathComponent.lowercased() {
            let temp = folder.appendingPathComponent(".rename-\(UUID().uuidString)")
            try fm.moveItem(at: from, to: temp)
            try fm.moveItem(at: temp, to: target)
        } else {
            try fm.moveItem(at: from, to: target)
        }
    }

    /// 제목이나 포맷이 바뀌면 파일 이름을 바꾼다. 바뀐 주소를 돌려준다(같으면 그대로). 붙은 그림도 같이 옮긴다.
    public func rename(_ url: URL, title: String, format: NoteFormat) throws -> URL {
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        let stem = fileStem(title: title, created: created)
        let wanted = "\(stem).\(format.fileExtension)"
        if wanted == url.lastPathComponent { return url }
        let drawing = attachedDrawing(for: url)
        let isShared = drawing != nil && sharesDrawing(url)
        var names = existingNames()
        names.remove(url.lastPathComponent)
        if let drawing, !isShared { names.remove(drawing.lastPathComponent) }
        // 대소문자만 바뀌는 경우도 같은 파일로 본다.
        let name = NoteNaming.uniqueFileName(stem: stem, ext: format.fileExtension, existing: names,
                                             alsoFree: Self.companionExtensions(format))
        let target = folder.appendingPathComponent(name)
        try move(url, to: target)
        if let drawing {
            let newDrawing = Self.attachedDrawingURL(for: target)
            if isShared { try? fm.copyItem(at: drawing, to: newDrawing) } else { try? move(drawing, to: newDrawing) }
        }
        return target.standardizedFileURL
    }

    /// 이름이 같은 다른 글 노트(`메모.md` 와 `메모.txt`)가 있어서 그림 하나를 같이 쓰는지.
    private func sharesDrawing(_ url: URL) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        return existingNames().contains { name in
            let other = folder.appendingPathComponent(name)
            return name.lowercased() != url.lastPathComponent.lowercased() && NoteFormat(fileExtension: other.pathExtension)?.isText == true
                && other.deletingPathExtension().lastPathComponent.lowercased() == stem
        }
    }

    /// 휴지통으로 보낸다(복구 가능). 다른 노트가 같이 쓰는 그림은 남긴다. 휴지통 안의 자리를 돌려준다.
    @discardableResult
    public func trash(_ url: URL) throws -> [URL] {
        let drawing = sharesDrawing(url) ? nil : attachedDrawing(for: url)
        var results: [URL] = []
        for item in [url, drawing].compactMap({ $0 }) {
            var result: NSURL?
            do { try fm.trashItem(at: item, resultingItemURL: &result) } catch { if item == url { throw error } }
            if let result { results.append(result as URL) }
        }
        return results
    }

    // MARK: - 밖에서 이름을 바꾼 파일 찾기

    /// 파일 번호(inode). 이름을 바꿔도 그대로다.
    public static func fileNumber(of url: URL) -> UInt64? { SummaryCache.Stamp(url)?.inode }

    /// 이 번호의 글 노트가 폴더에 다른 이름으로 있으면 그 주소(Finder 에서 이름을 바꾼 경우).
    public func note(withFileNumber number: UInt64) -> URL? {
        existingNames().lazy.map { folder.appendingPathComponent($0) }
            .first { Self.isNoteFile($0) && NoteFormat(fileExtension: $0.pathExtension)?.isText == true && Self.fileNumber(of: $0) == number }?
            .standardizedFileURL
    }

    /// 아무것도 안 쓴 노트를 지운다. 비어 있을 때만 지운다.
    public func deleteIfBlank(_ url: URL) throws {
        guard NoteFormat(fileExtension: url.pathExtension)?.isText == true, attachedDrawing(for: url) == nil,
              let text = try? read(url), NoteText.isBlank(text) else { return }
        try fm.removeItem(at: url)
    }

    /// 노트 파일을 모두 새 폴더로 옮긴다. 옛 주소 → 새 주소 대응표와, 옮기지 못하고 남은 파일들을 돌려준다.
    /// 하나를 못 옮겨도 나머지는 계속 옮긴다. 도중에 멈추면 노트가 두 폴더에 갈리고 어디로 갔는지도 알 수 없다.
    public func moveAll(to newFolder: URL) throws -> (moved: [URL: URL], failed: [URL]) {
        let target = NoteLibrary(folder: newFolder)
        try target.ensureFolder()
        if target.folder == folder { return ([:], []) }
        var mapping: [URL: URL] = [:]
        var failed: [URL] = []
        // 옮길 곳에 있는 이름은 한 번만 읽고, 옮길 때마다 더한다(노트마다 폴더를 다시 읽으면 노트 수의 제곱으로 느려진다).
        var taken = Set(target.existingNames().map { $0.lowercased() })
        func move(_ url: URL, to dest: URL) -> Bool {
            do { try fm.moveItem(at: url, to: dest) } catch { failed.append(url.standardizedFileURL); return false }
            taken.insert(dest.lastPathComponent.lowercased())
            mapping[url.standardizedFileURL] = dest.standardizedFileURL
            return true
        }
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        // 글 노트를 먼저 옮기고(붙은 그림도 같은 이름으로), 남은 그림 노트를 옮긴다.
        let urls = names.sorted().map { folder.appendingPathComponent($0) }.filter(Self.isNoteFile)
        let texts = urls.filter { NoteFormat(fileExtension: $0.pathExtension)?.isText == true }
        for url in texts {
            let format = NoteFormat(fileExtension: url.pathExtension) ?? .markdown
            let drawing = attachedDrawing(for: url)
            let stem = url.deletingPathExtension().lastPathComponent
            let destName = NoteNaming.uniqueFileName(stem: stem, ext: url.pathExtension, taken: taken,
                                                     alsoFree: Self.companionExtensions(format))
            let dest = target.folder.appendingPathComponent(destName)
            if move(url, to: dest), let drawing { _ = move(drawing, to: Self.attachedDrawingURL(for: dest)) }
        }
        // 못 옮긴 글 노트의 그림은 그 노트 옆에 남긴다.
        let left = Set(failed.map { $0.deletingPathExtension().lastPathComponent.lowercased() })
        for url in urls where NoteFormat(fileExtension: url.pathExtension) == .drawing && fm.fileExists(atPath: url.path)
            && !left.contains(url.deletingPathExtension().lastPathComponent.lowercased()) {
            let stem = url.deletingPathExtension().lastPathComponent
            let destName = NoteNaming.uniqueFileName(stem: stem, ext: url.pathExtension, taken: taken,
                                                     alsoFree: Self.companionExtensions(.drawing))
            _ = move(url, to: target.folder.appendingPathComponent(destName))
        }
        return (mapping, failed)
    }
}
