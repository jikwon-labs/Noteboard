import XCTest
@testable import NoteboardCore

final class NamingTests: XCTestCase {
    func testUntitledStemRoundTrip() {
        let date = Date(timeIntervalSince1970: 1_794_700_000)
        let stem = NoteNaming.untitledStem(for: date, timeZone: TimeZone(identifier: "Asia/Seoul")!)
        XCTAssertTrue(stem.hasPrefix("Untitled-"))
        XCTAssertTrue(NoteNaming.isUntitledStem(stem))
        XCTAssertTrue(NoteNaming.isUntitledStem(stem + " (2)"))
        XCTAssertEqual(NoteNaming.title(fromStem: stem), "")
        XCTAssertEqual(NoteNaming.title(fromStem: "API 메모"), "API 메모")
        XCTAssertFalse(NoteNaming.isUntitledStem("Untitled"))
    }

    func testSanitizedTitle() {
        XCTAssertEqual(NoteNaming.sanitizedTitle("  회의 / 메모:정리  "), "회의 - 메모-정리")
        XCTAssertEqual(NoteNaming.sanitizedTitle("...숨김"), "숨김")
        XCTAssertEqual(NoteNaming.sanitizedTitle("줄\n바꿈\t탭"), "줄바꿈탭")
        XCTAssertEqual(NoteNaming.sanitizedTitle("   "), "")
        XCTAssertEqual(NoteNaming.sanitizedTitle(String(repeating: "가", count: 300)).count, NoteNaming.maxTitleLength)
    }

    func testUniqueFileName() {
        let existing: Set = ["메모.md", "메모 (2).md", "Other.txt"]
        XCTAssertEqual(NoteNaming.uniqueFileName(stem: "메모", ext: "md", existing: existing), "메모 (3).md")
        XCTAssertEqual(NoteNaming.uniqueFileName(stem: "메모", ext: "txt", existing: existing), "메모.txt")
        XCTAssertEqual(NoteNaming.uniqueFileName(stem: "other", ext: "txt", existing: existing), "other (2).txt")
    }
}

final class TextTests: XCTestCase {
    func testFirstLineStripsMarkdown() {
        XCTAssertEqual(NoteText.firstLine(of: "\n\n# 릴리즈 체크리스트\n- 하나"), "릴리즈 체크리스트")
        XCTAssertEqual(NoteText.firstLine(of: "- [x] 끝난 일"), "끝난 일")
        XCTAssertEqual(NoteText.firstLine(of: "  > 인용문"), "인용문")
        XCTAssertEqual(NoteText.firstLine(of: "3. 셋째"), "셋째")
        XCTAssertEqual(NoteText.firstLine(of: "```swift\nlet a = 1\n```"), "let a = 1")
        XCTAssertEqual(NoteText.firstLine(of: "   \n  "), "")
    }

    func testFormat() {
        XCTAssertEqual(NoteFormat(fileExtension: "MD"), .markdown)
        XCTAssertEqual(NoteFormat(fileExtension: "txt"), .plainText)
        XCTAssertNil(NoteFormat(fileExtension: "rtf"))
        XCTAssertEqual(NoteFormat.markdown.toggled, .plainText)
    }
}

final class DateAndSearchTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testShortLabels() {
        let now = date(2026, 11, 16, 15)
        XCTAssertEqual(DateLabel.short(date(2026, 11, 16, 14, 32), now: now, calendar: calendar), "오늘 14:32")
        XCTAssertEqual(DateLabel.short(date(2026, 11, 15, 9), now: now, calendar: calendar), "어제")
        XCTAssertEqual(DateLabel.short(date(2026, 11, 14), now: now, calendar: calendar), "11.14")
        XCTAssertEqual(DateLabel.short(date(2025, 3, 2), now: now, calendar: calendar), "2025.03.02")
    }

    func testSearchByTitleBodyAndDate() {
        let now = date(2026, 11, 16, 15)
        let notes = [
            NoteSummary(url: URL(fileURLWithPath: "/n/릴리즈 체크리스트.md"), title: "릴리즈 체크리스트", format: .markdown,
                        created: date(2026, 11, 16, 9), modified: date(2026, 11, 16, 14, 32), body: "# 릴리즈\n- Sparkle 키"),
            NoteSummary(url: URL(fileURLWithPath: "/n/Untitled-20261114-120000.md"), title: "", format: .markdown,
                        created: date(2026, 11, 14), modified: date(2026, 11, 14), body: "점심 먹고 할 일: 택배 반품"),
        ]
        XCTAssertEqual(NoteSearch.filter(notes, query: "", now: now, calendar: calendar).count, 2)
        XCTAssertEqual(NoteSearch.filter(notes, query: "릴리즈", now: now, calendar: calendar).map(\.title), ["릴리즈 체크리스트"])
        XCTAssertEqual(NoteSearch.filter(notes, query: "sparkle", now: now, calendar: calendar).count, 1)
        XCTAssertEqual(NoteSearch.filter(notes, query: "택배", now: now, calendar: calendar).first?.firstLine, "점심 먹고 할 일: 택배 반품")
        XCTAssertEqual(NoteSearch.filter(notes, query: "11.14", now: now, calendar: calendar).count, 1)
        XCTAssertEqual(NoteSearch.filter(notes, query: "11월 14일", now: now, calendar: calendar).count, 1)
        XCTAssertEqual(NoteSearch.filter(notes, query: "오늘", now: now, calendar: calendar).count, 1)
        XCTAssertEqual(NoteSearch.filter(notes, query: "11월 반품", now: now, calendar: calendar).count, 1)
        XCTAssertEqual(NoteSearch.filter(notes, query: "없는말", now: now, calendar: calendar).count, 0)
    }

    func testSummaryDisplay() {
        let now = date(2026, 11, 16, 15)
        let titled = NoteSummary(url: URL(fileURLWithPath: "/a.md"), title: "API 메모", format: .markdown,
                                 created: now, modified: date(2026, 11, 15), body: "# API 메모\nPOST /notes")
        XCTAssertEqual(titled.displayTitle, "API 메모")
        XCTAssertEqual(titled.subtitle(now: now, calendar: calendar), "어제 · API 메모")
        let untitled = NoteSummary(url: URL(fileURLWithPath: "/b.md"), title: "", format: .markdown,
                                   created: now, modified: date(2026, 11, 14), body: "\n배포 주기는 2주")
        XCTAssertEqual(untitled.displayTitle, "배포 주기는 2주")
        XCTAssertEqual(untitled.subtitle(now: now, calendar: calendar), "11.14")
    }
}

final class LibraryTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("noteboard-tests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testCreateWriteRenameList() throws {
        let lib = NoteLibrary(folder: folder)
        let created = Date(timeIntervalSince1970: 1_794_700_000)
        let url = try lib.create(text: "첫 줄\n둘째 줄", title: "", format: .markdown, created: created)
        XCTAssertTrue(NoteNaming.isUntitledStem(url.deletingPathExtension().lastPathComponent))
        XCTAssertEqual(url.pathExtension, "md")

        let before = try url.resourceValues(forKeys: [.creationDateKey]).creationDate
        try lib.write("바뀐 내용", to: url)
        XCTAssertEqual(try lib.read(url), "바뀐 내용")
        let after = try url.resourceValues(forKeys: [.creationDateKey]).creationDate
        XCTAssertEqual(before, after, "저장해도 생성 시각은 그대로여야 한다")

        let renamed = try lib.rename(url, title: "회의/메모", format: .plainText)
        XCTAssertEqual(renamed.lastPathComponent, "회의-메모.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        let second = try lib.create(text: "x", title: "회의-메모", format: .plainText)
        XCTAssertEqual(second.lastPathComponent, "회의-메모 (2).txt")

        // 대소문자만 바뀌는 이름 변경
        let caseURL = try lib.create(text: "y", title: "abc", format: .markdown)
        let caseRenamed = try lib.rename(caseURL, title: "ABC", format: .markdown)
        XCTAssertEqual(caseRenamed.lastPathComponent, "ABC.md")

        // 제목을 지우면 다시 Untitled 이름
        let untitledAgain = try lib.rename(renamed, title: "  ", format: .plainText)
        XCTAssertTrue(NoteNaming.isUntitledStem(untitledAgain.deletingPathExtension().lastPathComponent))

        try Data("숨김".utf8).write(to: folder.appendingPathComponent(".hidden.md"))
        try Data("사진".utf8).write(to: folder.appendingPathComponent("photo.jpg"))
        let list = lib.list()
        XCTAssertEqual(list.count, 3)
        XCTAssertTrue(list.allSatisfy { NoteLibrary.isNoteFile($0.url) })
    }

    func testDeleteIfBlankAndMoveAll() throws {
        let lib = NoteLibrary(folder: folder)
        let blank = try lib.create(text: "  \n ", title: "", format: .markdown)
        let kept = try lib.create(text: "내용", title: "남김", format: .markdown)
        try lib.deleteIfBlank(blank)
        try lib.deleteIfBlank(kept)
        XCTAssertFalse(FileManager.default.fileExists(atPath: blank.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))

        let other = folder.appendingPathComponent("moved")
        try Data("이미 있음".utf8).write(to: { try! FileManager.default.createDirectory(at: other, withIntermediateDirectories: true); return other.appendingPathComponent("남김.md") }())
        let mapping = try lib.moveAll(to: other).moved
        XCTAssertEqual(mapping.count, 1)
        XCTAssertEqual(mapping[kept]?.lastPathComponent, "남김 (2).md")
    }
}

final class ListContinuationTests: XCTestCase {
    func testBullets() {
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "- 하나"), .insert("\n- "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "  * 둘"), .insert("\n  * "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "- [x] 끝"), .insert("\n- [ ] "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "- "), .clearLine)
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "- [ ] "), .clearLine)
    }

    func testOrderedAndQuote() {
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "9. 아홉"), .insert("\n10. "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "1) 첫"), .insert("\n2) "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "  a. 가"), .insert("\n  b. "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "  z. 끝"), .insert("\n  aa. "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "    iii. 셋"), .insert("\n    iv. "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "  i. 아홉째"), .insert("\n  j. "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "  a. "), .clearLine)
        XCTAssertNil(ListContinuation.onNewline(currentLine: "a. 맨 앞의 글"))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "> 인용"), .insert("\n> "))
        XCTAssertEqual(ListContinuation.onNewline(currentLine: "> "), .clearLine)
        XCTAssertNil(ListContinuation.onNewline(currentLine: "그냥 문장"))
        XCTAssertNil(ListContinuation.onNewline(currentLine: "-하이픈"))
    }
}

final class OrderedListTests: XCTestCase {
    func testIndentedItemsUseLettersFromA() {
        let text = "1. 안정성\n  2. 11월\n2. 구매 이탈\n  3. 결제\n  4. 상세\n"
        XCTAssertEqual(OrderedList.renumbered(text, around: 10),
                       "1. 안정성\n  a. 11월\n2. 구매 이탈\n  a. 결제\n  b. 상세\n")
        // 세 번째 단계는 i. ii. iii., 네 번째는 다시 숫자.
        XCTAssertEqual(OrderedList.renumbered("1. 가\n  1. 나\n    b. 다\n    5. 라\n      c. 마\n    i. 바\n    x. 사\n  i. 아", around: 0),
                       "1. 가\n  a. 나\n    i. 다\n    ii. 라\n      1. 마\n    iii. 바\n    iv. 사\n  b. 아")
        XCTAssertEqual((1...10).map(OrderedList.roman(for:)), ["i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x"])
        for n in [1, 4, 9, 14, 40, 49, 90, 399] { XCTAssertEqual(OrderedList.number(forRoman: OrderedList.roman(for: n)), n) }
        XCTAssertNil(OrderedList.number(forRoman: "iiii"))
        XCTAssertNil(OrderedList.number(forRoman: "ab"))
    }

    func testOutdentContinuesParent() {
        // Shift+Tab 으로 나온 항목은 위 단계 번호를 잇고, 그 뒤 항목도 따라 밀린다.
        let text = "1. 하나\n  a. 가\n2. 나\n2. 둘"
        XCTAssertEqual(OrderedList.renumbered(text, around: 0), "1. 하나\n  a. 가\n2. 나\n3. 둘")
        // 맨 바깥으로 나오는 a. 항목은 번호 항목이 된다.
        XCTAssertTrue(OrderedList.outdent(line: "  b. 나", spaces: 2) == (3, "1"))
        XCTAssertTrue(OrderedList.outdent(line: "    b. 나", spaces: 2) == (2, ""))
        XCTAssertTrue(OrderedList.outdent(line: "  - 나", spaces: 2) == (2, ""))
    }

    func testInsertingNestedItemBetweenKeepsOuterNumbers() {
        // 1. 2. 사이에 Enter 로 생긴 항목을 안쪽 단계로 바꾸면 밀렸던 바깥 번호가 돌아온다.
        XCTAssertEqual(OrderedList.renumbered("1. 가\n  - 사이\n3. 나\n4. 다", around: 8), "1. 가\n  - 사이\n2. 나\n3. 다")
        XCTAssertEqual(OrderedList.renumbered("1. 가\n  2. 사이\n3. 나\n4. 다", around: 8), "1. 가\n  a. 사이\n2. 나\n3. 다")
        // 항목 하나를 지운 뒤.
        XCTAssertEqual(OrderedList.renumbered("1. 가\n3. 다", around: 0), "1. 가\n2. 다")
    }

    func testKeepsTopLevelStartAndStopsAtBlankLine() {
        let text = "5. 다섯\n7. 여섯\n\n9. 다른 목록"
        XCTAssertEqual(OrderedList.renumbered(text, around: 0), "5. 다섯\n6. 여섯\n\n9. 다른 목록")
        XCTAssertEqual(OrderedList.renumber("그냥 문장\n3. 셋", around: 0), [])
    }

    func testBulletBreaksCountAndWidthChange() {
        XCTAssertEqual(OrderedList.renumbered("1. a\n  - b\n  3. c\n2. d", around: 0), "1. a\n  - b\n  a. c\n2. d")
        let nine = (1...9).map { "\($0). x" }.joined(separator: "\n") + "\n9. y"
        XCTAssertTrue(OrderedList.renumbered(nine, around: 0).hasSuffix("\n10. y"))
    }

    func testLettersOnlyInsideNumberedList() {
        // 번호 목록 밖의 들여 쓴 "a." 는 건드리지 않는다. 글머리표 아래 번호는 숫자 그대로.
        XCTAssertEqual(OrderedList.renumber("  c. 그냥 글\n  ex. 예시", around: 0), [])
        XCTAssertEqual(OrderedList.renumbered("- 가\n  3. 나\n  7. 다", around: 0), "- 가\n  1. 나\n  2. 다")
        XCTAssertEqual(OrderedList.letters(for: 1), "a")
        XCTAssertEqual(OrderedList.letters(for: 26), "z")
        XCTAssertEqual(OrderedList.letters(for: 27), "aa")
        XCTAssertEqual(OrderedList.letters(for: 702), "zz")
        for n in [1, 26, 27, 52, 53, 702] { XCTAssertEqual(OrderedList.number(forLetters: OrderedList.letters(for: n)), n) }
        XCTAssertNil(OrderedList.number(forLetters: "A"))
    }
}

final class LetteredListHTMLTests: XCTestCase {
    func testNestedLettersRenderAsTypeA() {
        let deep = MarkdownHTML.render("1. 가\n  a. 나\n    i. 다\n    ii. 라")
        XCTAssertTrue(deep.contains("<ol type=\"a\">\n<li>나\n<ol type=\"i\">\n<li>다</li>\n<li>라</li>\n</ol>"), deep)
        let html = MarkdownHTML.render("1. 가\n  a. 나\n  b. 다\n2. 라")
        XCTAssertTrue(html.contains("<ol>\n<li>가\n<ol type=\"a\">\n<li>나</li>\n<li>다</li>\n</ol>\n</li>\n<li>라</li>\n</ol>"), html)
        XCTAssertTrue(MarkdownHighlighter.tokens(in: "1. 가\n  a. 나").contains(MarkdownToken(.listMarker, NSRange(location: 7, length: 2))))
    }
}

final class LineBookmarksTests: XCTestCase {
    private func shift(_ lines: Set<Int>, _ text: String, _ range: NSRange, _ replacement: String) -> Set<Int> {
        LineBookmarks.shifted(lines, in: text, replacing: range, with: replacement)
    }

    func testBookmarksFollowTheirLines() {
        let text = "가\n나\n다\n라"
        // 위에서 줄이 늘면 내려가고, 아래에서 늘면 그대로.
        XCTAssertEqual(shift([2], text, NSRange(location: 1, length: 0), "\n새 줄"), [3])
        XCTAssertEqual(shift([1], text, NSRange(location: 5, length: 0), "\n새 줄"), [1])
        // 북마크한 줄 끝에서 Enter 는 그대로, 맨 앞에서 Enter 는 글을 따라 내려간다.
        XCTAssertEqual(shift([1], text, NSRange(location: 3, length: 0), "\n"), [1])
        XCTAssertEqual(shift([1], text, NSRange(location: 2, length: 0), "\n"), [2])
        // 줄 안에서 글자를 고치는 건 영향이 없다.
        XCTAssertEqual(shift([1, 3], text, NSRange(location: 2, length: 1), "나나"), [1, 3])
    }

    func testDeletingLines() {
        let text = "가\n나\n다\n라"
        // 북마크한 줄을 통째로 지우면 없어지고, 아래 북마크는 올라온다.
        XCTAssertEqual(shift([1, 3], text, NSRange(location: 2, length: 2), ""), [2])
        // 위 줄을 지우면 올라온다.
        XCTAssertEqual(shift([2], text, NSRange(location: 0, length: 4), ""), [0])
        // 줄 앞에서 지워 윗줄과 붙으면 윗줄로 간다.
        XCTAssertEqual(shift([2], text, NSRange(location: 3, length: 1), ""), [1])
        // 여러 줄을 골라 다른 글로 바꾸면 그 안의 북마크는 없어진다.
        XCTAssertEqual(shift([0, 1, 2, 3], text, NSRange(location: 1, length: 4), "x"), [0, 1])
    }

    func testEncoding() {
        XCTAssertEqual(LineBookmarks.encode([11, 2, 0]), "1,3,12")
        XCTAssertEqual(LineBookmarks.decode("1, 3,12,x,0"), [0, 2, 11])
        XCTAssertEqual(LineBookmarks.lineCount(of: ""), 1)
        XCTAssertEqual(LineBookmarks.lineCount(of: "가\n나\n"), 3)
    }

    func testStoredOnFileAndKeptAcrossSaves() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = NoteLibrary(folder: folder)
        try library.ensureFolder()
        let url = try library.create(text: "가\n나\n다", title: "북마크", format: .markdown, created: Date())
        XCTAssertEqual(library.bookmarks(for: url), [])
        library.setBookmarks([0, 2], for: url)
        XCTAssertEqual(library.bookmarks(for: url), [0, 2])
        try library.write("가\n나\n다\n라", to: url)
        XCTAssertEqual(library.bookmarks(for: url), [0, 2])
        let renamed = try library.rename(url, title: "새 이름", format: .markdown)
        XCTAssertEqual(library.bookmarks(for: renamed), [0, 2])
        library.setBookmarks([], for: renamed)
        XCTAssertEqual(library.bookmarks(for: renamed), [])
    }
}

final class HangingIndentTests: XCTestCase {
    func testPrefixesCoverIndentMarkerAndCheckbox() {
        let text = "보통 줄\n- 하나\n  - [ ] 둘\n10. 열\n  a. 가\n    들여 쓴 줄\n-붙은 글\n"
        let ns = text as NSString
        XCTAssertEqual(HangingIndent.prefixes(in: text).map { ns.substring(with: $0) },
                       ["- ", "  - [ ] ", "10. ", "  a. ", "    "])
    }
}

final class ShortcutGuideTests: XCTestCase {
    func testShowsCurrentCustomShortcuts() {
        let custom = Shortcut(keyCode: 40, key: "k", option: true, control: true)
        let sections = ShortcutGuide.sections { $0 == .newNote ? custom : $0.defaultShortcut }
        let rows = sections.flatMap { $0.rows }
        XCTAssertEqual(rows.first { $0.title == "새 노트" }?.keys, "⌃⌥K")
        // 설정에서 바꿀 수 있는 단축키는 모두 목록에 나온다.
        for action in ShortcutAction.allCases where action != .newNote {
            XCTAssertTrue(rows.contains { $0.keys == action.defaultShortcut.display }, "\(action) 이 목록에 없다")
        }
        XCTAssertTrue(rows.contains { $0.keys == ShortcutGuide.showGuideKeys })
    }

    func testButtonTipShowsKeys() {
        let preview = ShortcutAction.togglePreview.defaultShortcut.display
        XCTAssertEqual(ShortcutGuide.tip("미리보기", keys: preview), "미리보기 (⇧⌘P)")
        // 버튼 말풍선에 쓰는 고정 단축키도 단축키 보기 목록과 같아야 한다.
        let rows = ShortcutGuide.sections { $0.defaultShortcut }.flatMap { $0.rows }
        XCTAssertEqual(rows.first { $0.title == "그림판" }?.keys, ShortcutGuide.drawingKeys)
        XCTAssertEqual(rows.first { $0.title == "마크다운 · 텍스트 바꾸기" }?.keys, ShortcutGuide.formatKeys)
    }
}

final class GeometryTests: XCTestCase {
    func testDefaultSizeIsQuarterOfScreen() {
        let size = WindowGeometry.defaultSize(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        XCTAssertEqual(size, CGSize(width: 378, height: 245))
        let tiny = WindowGeometry.defaultSize(screenFrame: CGRect(x: 0, y: 0, width: 800, height: 400))
        XCTAssertEqual(tiny, WindowGeometry.minimumSize)
    }

    func testCascade() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 950)
        let size = CGSize(width: 378, height: 245)
        let first = WindowGeometry.origin(for: size, in: visible, occupied: [])
        XCTAssertEqual(first, CGPoint(x: 567, y: 353))
        let second = WindowGeometry.origin(for: size, in: visible, occupied: [first])
        XCTAssertEqual(second, CGPoint(x: 589, y: 331))
    }

    func testDrawingRatioClamps() {
        XCTAssertEqual(WindowGeometry.drawingRatio(drawingWidth: 300, areaWidth: 600), 0.5, accuracy: 0.001)
        // 그림판은 190 아래로, 글은 120 아래로 줄지 않는다.
        XCTAssertEqual(WindowGeometry.drawingRatio(drawingWidth: 50, areaWidth: 600), 190.0 / 600, accuracy: 0.001)
        XCTAssertEqual(WindowGeometry.drawingRatio(drawingWidth: 590, areaWidth: 600), 480.0 / 600, accuracy: 0.001)
    }
}

final class SidebarWidthTests: XCTestCase {
    func testClamp() {
        XCTAssertEqual(WindowGeometry.clampedSidebarWidth(100), 160)
        XCTAssertEqual(WindowGeometry.clampedSidebarWidth(300.4), 300)
        XCTAssertEqual(WindowGeometry.clampedSidebarWidth(900), 480)
        XCTAssertTrue(WindowGeometry.sidebarWidthRange.contains(WindowGeometry.sidebarWidth))
    }
}

final class ShortcutTests: XCTestCase {
    func testDisplay() {
        XCTAssertEqual(ShortcutAction.newNote.defaultShortcut.display, "⌥⇧N")
        XCTAssertEqual(ShortcutAction.toggleSidebar.defaultShortcut.display, "⌘B")
        XCTAssertEqual(ShortcutAction.bringAllToFront.defaultShortcut.display, "⌥⇧M")
        XCTAssertEqual(ShortcutAction.allCases.filter(\.isGlobal), [.newNote, .bringAllToFront])
        XCTAssertEqual(Shortcut(keyCode: 49, key: " ", command: true).display, "⌘Space")
        XCTAssertFalse(Shortcut(keyCode: 45, key: "n", shift: true).hasRequiredModifier)
        let defaults = Set(ShortcutAction.allCases.map(\.defaultShortcut))
        XCTAssertEqual(defaults.count, ShortcutAction.allCases.count, "기본 단축키끼리 겹치면 안 된다")
    }
}

final class MarkdownTests: XCTestCase {
    func styles(_ text: String) -> [(MarkdownStyle, String)] {
        let ns = text as NSString
        return MarkdownHighlighter.tokens(in: text).map { ($0.style, ns.substring(with: $0.range)) }
    }

    func testHighlighterHeadingAndInline() {
        let t = styles("# 제목\n- **굵게** 와 `코드`\n- [x] 끝난 일")
        XCTAssertTrue(t.contains { $0.0 == .syntax && $0.1 == "# " })
        XCTAssertTrue(t.contains { $0.0 == .heading(1) && $0.1 == "제목" })
        XCTAssertTrue(t.contains { $0.0 == .listMarker && $0.1 == "-" })
        XCTAssertTrue(t.contains { $0.0 == .bold && $0.1 == "굵게" })
        XCTAssertTrue(t.contains { $0.0 == .inlineCode && $0.1 == "코드" })
        XCTAssertTrue(t.contains { $0.0 == .done && $0.1 == "끝난 일" })
        XCTAssertFalse(t.contains { $0.0 == .italic }, "**굵게** 를 기울임으로 잘못 읽으면 안 된다")
    }

    func testHighlighterCodeFenceAndSnakeCase() {
        let t = styles("```\n# 코드 안\n```\nsnake_case_name *기울임*")
        XCTAssertTrue(t.contains { $0.0 == .codeBlock && $0.1 == "# 코드 안" })
        XCTAssertFalse(t.contains { if case .heading = $0.0 { return true }; return false })
        XCTAssertEqual(t.filter { $0.0 == .italic }.map(\.1), ["기울임"])
    }

    func testHighlighterLinkAndUnicodeOffsets() {
        let text = "😀 [문서](https://example.com) 끝"
        let t = styles(text)
        XCTAssertTrue(t.contains { $0.0 == .link && $0.1 == "문서" })
        XCTAssertTrue(t.contains { $0.0 == .syntax && $0.1 == "](https://example.com)" })
    }

    func testHTML() {
        let html = MarkdownHTML.render("""
        # 제목
        - 하나
          - 안쪽
        - [x] 끝
        1. 첫

        문단 **굵게** <script>
        둘째 줄 [링크](https://a.com) `a<b`
        > 인용
        ```
        <코드>
        ```
        """)
        XCTAssertTrue(html.contains("<h1>제목</h1>"))
        XCTAssertTrue(html.contains("<li>하나\n<ul>\n<li>안쪽</li>"))
        XCTAssertTrue(html.contains("<input type=\"checkbox\" disabled checked>"))
        XCTAssertTrue(html.contains("<ol>\n<li>첫</li>"))
        XCTAssertTrue(html.contains("<strong>굵게</strong> &lt;script&gt;<br>"))
        XCTAssertTrue(html.contains("<a href=\"https://a.com\">링크</a>"))
        XCTAssertTrue(html.contains("<code>a&lt;b</code>"))
        XCTAssertTrue(html.contains("<blockquote>\n<p>인용</p>"))
        XCTAssertTrue(html.contains("<pre><code>&lt;코드&gt;</code></pre>"))
        XCTAssertFalse(html.contains("<script>"))
    }

    func testHTMLTable() {
        let html = MarkdownHTML.render("""
        윗글
        | 심각도 | 건수 |
        | --- | ---: |
        | **치명** | 1 |
        | a \\| b |
        아랫글
        """)
        XCTAssertEqual(html, """
        <p>윗글</p>
        <div class="table"><table>
        <thead>
        <tr><th>심각도</th><th style="text-align: right">건수</th></tr>
        </thead>
        <tbody>
        <tr><td><strong>치명</strong></td><td style="text-align: right">1</td></tr>
        <tr><td>a | b</td><td style="text-align: right"></td></tr>
        </tbody>
        </table></div>
        <p>아랫글</p>

        """)
        // 양 끝의 | 가 없어도 표.
        XCTAssertTrue(MarkdownHTML.render("a | b\n:-: | ---\n1 | 2").contains("<th style=\"text-align: center\">a</th><th>b</th>"))
    }

    func testHTMLNotTable() {
        // 구분 줄이 없거나 칸 수가 다르거나 코드 블록 안이면 표가 아니다.
        for text in ["| a | b |\n| c | d |", "| a | b |\n| --- |", "a\n---", "```\n| a |\n| - |\n```"] {
            XCTAssertFalse(MarkdownHTML.render(text).contains("<table>"), text)
        }
    }

    func testHTMLBlocksUnsafeLinks() {
        XCTAssertTrue(MarkdownHTML.render("[x](javascript:alert(1))").contains("href=\"#\""))
        XCTAssertTrue(MarkdownHTML.render("주소 https://example.com/a_b_c 끝").contains("<a href=\"https://example.com/a_b_c\">"))
    }
}

final class ChecklistTests: XCTestCase {
    func testToggleMovesCheckedItemToEndOfList() {
        let text = "할 일\n- [ ] 우유\n  - 저지방\n- [ ] 계란\n- [ ] 빵\n\n끝"
        let at = (text as NSString).range(of: "우유").location
        let edit = Checklist.toggle(in: text, at: at)!
        XCTAssertEqual(edit.applied(to: text), "할 일\n- [ ] 계란\n- [ ] 빵\n- [x] 우유\n  - 저지방\n\n끝")
    }

    func testUncheckStaysInPlace() {
        let text = "- [x] 하나\n- [ ] 둘"
        XCTAssertEqual(Checklist.toggle(in: text, at: 0)!.applied(to: text), "- [ ] 하나\n- [ ] 둘")
    }

    func testToggleLastLineWithoutNewline() {
        let text = "- [ ] 하나\n- [ ] 둘"
        XCTAssertEqual(Checklist.toggle(in: text, at: 3)!.applied(to: text), "- [ ] 둘\n- [x] 하나")
        XCTAssertNil(Checklist.toggle(in: "그냥 줄", at: 1))
    }

    func testToggleLineCommand() {
        XCTAssertEqual(Checklist.toggleLine(in: "  장보기", at: 3)!.applied(to: "  장보기"), "  - [ ] 장보기")
        XCTAssertEqual(Checklist.toggleLine(in: "- 장보기", at: 3)!.applied(to: "- 장보기"), "- [ ] 장보기")
        XCTAssertEqual(Checklist.toggleLine(in: "- [ ] 장보기", at: 3)!.applied(to: "- [ ] 장보기"), "- [x] 장보기")
        XCTAssertEqual(Checklist.toggleLine(in: "", at: 0)!.applied(to: ""), "- [ ] ")
        // 커서가 마지막 줄 끝에 있을 때(줄바꿈으로 끝나지 않는 글)
        XCTAssertEqual(Checklist.toggleLine(in: "\n빵", at: 2)!.applied(to: "\n빵"), "\n- [ ] 빵")
        XCTAssertEqual(Checklist.toggleLine(in: "빵\n", at: 2)!.applied(to: "빵\n"), "빵\n- [ ] ")
    }

    func testBoxRange() {
        XCTAssertEqual(Checklist.boxRange(inLine: "  - [x] 끝"), NSRange(location: 4, length: 3))
        XCTAssertNil(Checklist.boxRange(inLine: "- [링크](a)"))
    }
}

final class TagAndLinkTests: XCTestCase {
    func testTags() {
        let text = "# 제목\n#할일 회의 #프로젝트/noteboard #1 a#b\n`#코드` 와 http://x.com/#frag\n```\n#블록\n```\n#할일 #끝-"
        XCTAssertEqual(NoteTags.tags(in: text), ["할일", "프로젝트/noteboard", "끝"])
    }

    func testTagSearch() {
        let now = Date()
        let a = NoteSummary(url: URL(fileURLWithPath: "/n/a.md"), title: "a", format: .markdown, created: now, modified: now, body: "#할일/오늘 우유")
        let b = NoteSummary(url: URL(fileURLWithPath: "/n/b.md"), title: "b", format: .markdown, created: now, modified: now, body: "#할일들 우유")
        XCTAssertEqual(NoteSearch.filter([a, b], query: "#할일", now: now).map(\.title), ["a"])
        XCTAssertEqual(NoteSearch.filter([a, b], query: "#할일들 우유", now: now).map(\.title), ["b"])
        XCTAssertEqual(NoteTags.allTags(in: [a, b]).map(\.name).sorted(), ["할일/오늘", "할일들"])
    }

    func testWikiLinks() {
        let text = "참고 [[API 메모]] 와 [[ ]] 그리고 [[읽을 책]]"
        XCTAssertEqual(WikiLink.links(in: text).map(\.title), ["API 메모", "읽을 책"])
        let loc = (text as NSString).range(of: "메모").location
        XCTAssertEqual(WikiLink.link(at: loc, in: text)?.title, "API 메모")
        XCTAssertNil(WikiLink.link(at: 0, in: text))
    }

    func testCompletionRange() {
        let text = "앞 [[AP"
        XCTAssertEqual(WikiLink.completionRange(in: text, caret: (text as NSString).length), NSRange(location: 4, length: 2))
        XCTAssertNil(WikiLink.completionRange(in: "[[끝]] 뒤", caret: 6))
        XCTAssertEqual(WikiLink.completionRange(in: "[[", caret: 2), NSRange(location: 2, length: 0))
    }

    func testResolveAndCompletions() {
        let now = Date()
        let api = NoteSummary(url: URL(fileURLWithPath: "/n/API 메모.md"), title: "API 메모", format: .markdown, created: now, modified: now, body: "")
        let slash = NoteSummary(url: URL(fileURLWithPath: "/n/a-b.md"), title: "a-b", format: .markdown, created: now, modified: now, body: "")
        let untitled = NoteSummary(url: URL(fileURLWithPath: "/n/Untitled-20261116-143205.md"), title: "", format: .markdown, created: now, modified: now, body: "장보기 목록\n우유")
        let notes = [api, slash, untitled]
        XCTAssertEqual(WikiLink.resolve("api 메모", in: notes)?.url, api.url)
        XCTAssertEqual(WikiLink.resolve("a/b", in: notes)?.url, slash.url)
        XCTAssertEqual(WikiLink.resolve("장보기 목록", in: notes)?.url, untitled.url)
        XCTAssertNil(WikiLink.resolve("없음", in: notes))
        XCTAssertEqual(WikiLink.completions(for: "메", in: notes), ["API 메모"])
        XCTAssertEqual(WikiLink.completions(for: "a", in: notes), ["API 메모", "a-b"])
    }

    func testHighlighterTagsLinksAndCheckbox() {
        let text = "- [x] 끝 #태그 [[노트]] `#아님`"
        let tokens = MarkdownHighlighter.tokens(in: text)
        let ns = text as NSString
        XCTAssertTrue(tokens.contains(MarkdownToken(.checkbox(checked: true), NSRange(location: 2, length: 3))))
        XCTAssertTrue(tokens.contains(MarkdownToken(.tag, ns.range(of: "#태그"))))
        XCTAssertTrue(tokens.contains(MarkdownToken(.wikiLink, ns.range(of: "노트"))))
        XCTAssertFalse(tokens.contains { $0.style == .tag && $0.range == ns.range(of: "#아님") })
    }

    func testHTMLTagsAndWikiLinks() {
        let html = MarkdownHTML.render("#할일 [[API 메모]] [링크](https://a.com/#x) `#코드`")
        XCTAssertTrue(html.contains("<span class=\"tag\">#할일</span>"), html)
        XCTAssertTrue(html.contains("<a class=\"wiki\" href=\"noteboard-note:API%20%EB%A9%94%EB%AA%A8\">API 메모</a>"), html)
        XCTAssertTrue(html.contains("<a href=\"https://a.com/#x\">링크</a>"), html)
        XCTAssertTrue(html.contains("<code>#코드</code>"), html)
    }
}

final class PinAndDrawingTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("noteboard-pin-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testPinnedSurvivesSaveAndRenameAndSortsFirst() throws {
        let lib = NoteLibrary(folder: folder)
        let old = try lib.create(text: "오래된", title: "오래된", format: .markdown, created: Date().addingTimeInterval(-100))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-100)], ofItemAtPath: old.path)
        _ = try lib.create(text: "새것", title: "새것", format: .markdown)
        XCTAssertEqual(lib.list().map(\.title), ["새것", "오래된"])
        try lib.setPinned(true, for: old)
        XCTAssertEqual(lib.list().map(\.title), ["오래된", "새것"])
        try lib.write("고친 내용", to: old)
        XCTAssertTrue(lib.isPinned(old), "저장해도 고정이 남는다")
        let renamed = try lib.rename(old, title: "바뀐 이름", format: .markdown)
        XCTAssertTrue(lib.isPinned(renamed), "이름을 바꿔도 고정이 남는다")
        try lib.setPinned(false, for: renamed)
        XCTAssertFalse(lib.isPinned(renamed))
    }

    func testDrawingNoteFile() throws {
        let lib = NoteLibrary(folder: folder)
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let url = try lib.create(data: png, title: "", format: .drawing)
        XCTAssertEqual(url.pathExtension, "png")
        let summary = try XCTUnwrap(lib.list().first)
        XCTAssertEqual(summary.format, .drawing)
        XCTAssertEqual(summary.body, "")
        XCTAssertEqual(summary.displayTitle, "그림")
        try lib.deleteIfBlank(url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "그림은 빈 노트로 지우지 않는다")
        XCTAssertEqual(NoteFormat.drawing.toggled, .drawing)
    }

    func testAppend() throws {
        XCTAssertEqual(NoteText.appending("새 줄\n", to: "원래\n\n"), "원래\n\n새 줄\n")
        XCTAssertEqual(NoteText.appending("새 줄", to: ""), "새 줄\n")
        let lib = NoteLibrary(folder: folder)
        let url = try lib.create(text: "받은 편지함", title: "받은 편지함", format: .markdown)
        try lib.append("- 할 일", to: url)
        XCTAssertEqual(try lib.read(url), "받은 편지함\n\n- 할 일\n")
    }
}

final class AttachedDrawingTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("noteboard-attached-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testAttachedDrawingFollowsNote() throws {
        let lib = NoteLibrary(folder: folder)
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let note = try lib.create(text: "", title: "", format: .markdown)
        try lib.writeAttachedDrawing(png, for: note)
        // 목록에는 노트 한 줄만, 그림은 그 노트에 붙어 있다.
        let list = lib.list()
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.format, .markdown)
        XCTAssertTrue(list.first?.hasDrawing == true)
        XCTAssertEqual(list.first?.displayTitle, "그림")
        // 글이 비어도 그림이 있으면 지우지 않는다.
        try lib.deleteIfBlank(note)
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
        // 이름을 바꾸면 그림도 따라간다.
        let renamed = try lib.rename(note, title: "구상", format: .markdown)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), ["구상.md", "구상.png"])
        let txt = try lib.rename(renamed, title: "구상", format: .plainText)
        XCTAssertNotNil(lib.attachedDrawing(for: txt))
        // 휴지통으로 보내면 둘 다 간다.
        try lib.trash(txt)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }, [])
    }

    func testNewNoteAvoidsLoneDrawingName() throws {
        let lib = NoteLibrary(folder: folder)
        _ = try lib.create(data: Data([1]), title: "스케치", format: .drawing)
        let note = try lib.create(text: "글", title: "스케치", format: .markdown)
        XCTAssertEqual(note.lastPathComponent, "스케치 (2).md", "따로 있는 그림이 남의 노트에 붙지 않게 이름을 비킨다")
        XCTAssertEqual(lib.list().count, 2)
        XCTAssertEqual(NoteNaming.uniqueFileName(stem: "a", ext: "md", existing: ["a.png"], alsoFree: ["png"]), "a (2).md")
    }

    func testMoveAllKeepsDrawingWithNote() throws {
        let lib = NoteLibrary(folder: folder)
        let note = try lib.create(text: "x", title: "노트", format: .markdown)
        try lib.writeAttachedDrawing(Data([1]), for: note)
        let dest = folder.appendingPathComponent("moved")
        _ = try lib.moveAll(to: dest)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: dest.path)), ["노트.md", "노트.png"])
    }
}

final class TabStripTests: XCTestCase {
    func make(_ ids: [String]) -> TabStrip<String> {
        var s = TabStrip(ids[0])
        for id in ids.dropFirst() { s.append(id) }
        return s
    }

    func testAppendSelectsAndGoesToEnd() {
        let s = make(["a", "b", "c"])
        XCTAssertEqual(s.tabs, ["a", "b", "c"])
        XCTAssertEqual(s.selected, "c")
    }

    func testRemoveSelectedPicksRightThenLeft() {
        var s = make(["a", "b", "c"])
        s.select("b")
        XCTAssertEqual(s.remove("b"), "c")
        XCTAssertEqual(s.remove("c"), "a")
        XCTAssertNil(s.remove("a"))
    }

    func testRemoveOtherKeepsSelection() {
        var s = make(["a", "b", "c"])
        s.select("a")
        XCTAssertEqual(s.remove("c"), "a")
        XCTAssertEqual(s.tabs, ["a", "b"])
    }

    func testNeighborWraps() {
        var s = make(["a", "b", "c"])
        s.select("c")
        XCTAssertEqual(s.neighbor(1), "a")
        XCTAssertEqual(s.neighbor(-1), "b")
    }

    func testMoveReorders() {
        var s = make(["a", "b", "c"])
        s.move("c", to: 0)
        XCTAssertEqual(s.tabs, ["c", "a", "b"])
    }

    func testNewGroupAndMoveIntoGroupJoins() {
        var s = make(["a", "b", "c", "d"])
        let g = s.addToNewGroup("a")
        s.addToGroup("b", g)
        XCTAssertEqual(s.tabs(in: g), ["a", "b"])
        // d 를 a 와 b 사이로 옮기면 묶음에 들어간다.
        s.move("d", to: 1)
        XCTAssertEqual(s.tabs, ["a", "d", "b", "c"])
        XCTAssertEqual(s.group(of: "d"), g)
        // 묶음 밖 끝으로 옮기면 빠진다.
        s.move("d", to: 3)
        XCTAssertNil(s.group(of: "d"))
        XCTAssertEqual(s.tabs(in: g), ["a", "b"])
    }

    func testAddToGroupMovesTabNextToGroup() {
        var s = make(["a", "b", "c", "d"])
        let g = s.addToNewGroup("a")
        s.addToGroup("d", g)
        XCTAssertEqual(s.tabs, ["a", "d", "b", "c"])
    }

    func testRemoveFromGroupPlacesAfterGroup() {
        var s = make(["a", "b", "c", "d"])
        let g = s.addToNewGroup("a")
        s.addToGroup("b", g)
        s.addToGroup("c", g)
        s.removeFromGroup("a")
        XCTAssertEqual(s.tabs, ["b", "c", "a", "d"])
        XCTAssertNil(s.group(of: "a"))
        XCTAssertEqual(s.tabs(in: g), ["b", "c"])
    }

    func testNewGroupInsideAnotherGroupSplitsOut() {
        var s = make(["a", "b", "c"])
        let g1 = s.addToNewGroup("a")
        s.addToGroup("b", g1)
        s.addToGroup("c", g1)
        let g2 = s.addToNewGroup("b")
        XCTAssertEqual(s.tabs, ["a", "c", "b"])
        XCTAssertEqual(s.tabs(in: g1), ["a", "c"])
        XCTAssertEqual(s.tabs(in: g2), ["b"])
        XCTAssertNotEqual(s.groups[g1]?.color, s.groups[g2]?.color, "새 묶음은 안 쓴 색")
    }

    func testEmptyGroupDisappears() {
        var s = make(["a", "b"])
        let g = s.addToNewGroup("a")
        s.removeFromGroup("a")
        XCTAssertNil(s.groups[g])
        let g2 = s.addToNewGroup("b")
        s.remove("b")
        XCTAssertNil(s.groups[g2])
    }

    func testCollapseMovesSelectionOutAndSelectExpands() {
        var s = make(["a", "b", "c"])
        let g = s.addToNewGroup("a")
        s.addToGroup("b", g)
        s.select("b")
        XCTAssertTrue(s.toggleCollapsed(g))
        XCTAssertEqual(s.selected, "c")
        XCTAssertEqual(s.visibleTabs, ["c"])
        XCTAssertEqual(s.neighbor(1), "c", "접힌 탭은 건너뛴다")
        s.select("a")
        XCTAssertEqual(s.groups[g]?.collapsed, false, "접힌 묶음의 탭을 고르면 편다")
    }

    func testTabNumberPicksVisibleTabAndNineIsLast() {
        var s = make(["a", "b", "c", "d"])
        XCTAssertEqual(s.tab(number: 1), "a")
        XCTAssertEqual(s.tab(number: 3), "c")
        XCTAssertNil(s.tab(number: 5), "없는 번째는 nil")
        XCTAssertNil(s.tab(number: 0))
        XCTAssertEqual(s.tab(number: 9), "d", "⌘9 는 마지막 탭")
        let g = s.addToNewGroup("a")
        s.addToGroup("b", g)
        s.select("c")
        XCTAssertTrue(s.toggleCollapsed(g))
        XCTAssertEqual(s.tab(number: 1), "c", "접힌 묶음의 탭은 세지 않는다")
        XCTAssertEqual(s.tab(number: 2), "d")
    }

    func testCannotCollapseWhenNothingOutside() {
        var s = make(["a", "b"])
        let g = s.addToNewGroup("a")
        s.addToGroup("b", g)
        XCTAssertFalse(s.toggleCollapsed(g))
        XCTAssertEqual(s.groups[g]?.collapsed, false)
    }

    func testRemoveSelectedSkipsCollapsed() {
        var s = make(["a", "b", "c", "d"])
        let g = s.addToNewGroup("c")
        s.addToGroup("d", g)
        s.select("b")
        s.toggleCollapsed(g)
        XCTAssertEqual(s.remove("b"), "a", "접힌 묶음 대신 왼쪽 탭을 고른다")
    }

    func testAssignJoinsAdjacentGroupInPlace() {
        var s = make(["a", "b", "c", "d"])
        let g = s.addToNewGroup("a")
        s.addToGroup("b", g)
        // c 는 묶음(a, b) 바로 오른쪽: 자리를 그대로 두고 묶음에 들어간다.
        s.assign("c", to: g)
        XCTAssertEqual(s.tabs, ["a", "b", "c", "d"])
        XCTAssertEqual(s.tabs(in: g), ["a", "b", "c"])
        // 끝 탭을 묶음 밖으로 빼면 자리는 그대로.
        s.assign("c", to: nil)
        XCTAssertEqual(s.tabs, ["a", "b", "c", "d"])
        XCTAssertNil(s.group(of: "c"))
    }

    func testAssignFarTabMovesToGroupEnd() {
        var s = make(["a", "b", "c", "d"])
        let g = s.addToNewGroup("a")
        s.assign("d", to: g)
        XCTAssertEqual(s.tabs, ["a", "d", "b", "c"])
        XCTAssertEqual(s.tabs(in: g), ["a", "d"])
    }

    func testAssignOutOfMiddleMovesAfterGroup() {
        var s = make(["a", "b", "c"])
        let g = s.addToNewGroup("a")
        s.addToGroup("b", g)
        s.addToGroup("c", g)
        s.assign("b", to: nil)
        XCTAssertEqual(s.tabs, ["a", "c", "b"])
        XCTAssertEqual(s.tabs(in: g), ["a", "c"])
    }

    func testAssignBetweenTwoGroups() {
        var s = make(["a", "b", "c"])
        let g1 = s.addToNewGroup("a")
        let g2 = s.addToNewGroup("c")
        // b 는 g1 과 g2 사이: 어느 쪽에든 제자리에서 들어간다.
        s.assign("b", to: g2)
        XCTAssertEqual(s.tabs, ["a", "b", "c"])
        XCTAssertEqual(s.tabs(in: g2), ["b", "c"])
        s.assign("b", to: g1)
        XCTAssertEqual(s.tabs(in: g1), ["a", "b"])
        XCTAssertEqual(s.tabs(in: g2), ["c"])
    }

    func testUngroupKeepsOrder() {
        var s = make(["a", "b", "c"])
        let g = s.addToNewGroup("b")
        s.rename(g, to: "배포")
        s.setColor(g, 11)
        XCTAssertEqual(s.groups[g], TabGroupInfo(name: "배포", color: 3))
        s.ungroup(g)
        XCTAssertEqual(s.tabs, ["a", "b", "c"])
        XCTAssertNil(s.group(of: "b"))
        XCTAssertTrue(s.groups.isEmpty)
    }
}

final class SessionStateTests: XCTestCase {
    /// a, [b, c](접힘), d 에서 d 를 고른 창.
    func makeWindow() -> SessionState.Window {
        var strip = TabStrip("/n/a.md")
        for p in ["/n/b.md", "/n/c.md", "/n/d.txt"] { strip.append(p) }
        let g = strip.addToNewGroup("/n/b.md", name: "배포")
        strip.addToGroup("/n/c.md", g)
        strip.toggleCollapsed(g)
        let tabs = Dictionary(uniqueKeysWithValues: strip.tabs.map { ($0, SessionState.Tab(cursor: 3)) })
        return .init(frame: CGRect(x: 10, y: 20, width: 400, height: 300), floating: true, strip: strip, tabs: tabs)
    }

    func testRoundTrip() throws {
        let state = SessionState(windows: [makeWindow()],
                                 drawings: [.init(path: "/n/그림.png", frame: CGRect(x: 1, y: 2, width: 300, height: 200), floating: false)])
        let back = try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(back, state)
        XCTAssertEqual(back.windows[0].strip.groups.values.first, TabGroupInfo(name: "배포", color: 0, collapsed: true))
    }

    func testKeepingDropsMissingNotes() {
        let window = makeWindow()
        let kept = window.keeping { $0 != "/n/d.txt" }
        XCTAssertEqual(kept?.strip.tabs, ["/n/a.md", "/n/b.md", "/n/c.md"])
        XCTAssertEqual(kept?.strip.selected, "/n/a.md")
        XCTAssertNil(kept?.tabs["/n/d.txt"])
        XCTAssertNil(window.keeping { _ in false })
    }

    func testMapIDsKeepsStructureAndNewGroupNumbers() {
        var s = TabStrip("a")
        s.append("b")
        let g = s.addToNewGroup("a")
        var mapped = s.mapIDs { $0 + "!" }
        XCTAssertEqual(mapped.tabs, ["a!", "b!"])
        XCTAssertEqual(mapped.selected, "b!")
        XCTAssertEqual(mapped.group(of: "a!"), g)
        XCTAssertNotEqual(mapped.addToNewGroup("b!"), g)
    }

    func testRestoredFrame() {
        let main = CGRect(x: 0, y: 0, width: 1500, height: 900)
        let side = CGRect(x: 1500, y: 0, width: 1000, height: 800)
        let inside = CGRect(x: 1600, y: 100, width: 400, height: 300)
        XCTAssertEqual(WindowGeometry.restoredFrame(inside, visibleFrames: [main, side]), inside)
        // 일부만 걸쳐 둔 창은 그대로 둔다.
        let partly = CGRect(x: 1300, y: 100, width: 400, height: 300)
        XCTAssertEqual(WindowGeometry.restoredFrame(partly, visibleFrames: [main]), partly)
        // 모니터를 뺐으면 남은 화면 안으로 옮기고, 화면보다 크면 줄인다.
        XCTAssertEqual(WindowGeometry.restoredFrame(inside, visibleFrames: [main]), CGRect(x: 1100, y: 100, width: 400, height: 300))
        XCTAssertEqual(WindowGeometry.restoredFrame(CGRect(x: 5000, y: 0, width: 2000, height: 1200), visibleFrames: [main]), main)
        XCTAssertEqual(WindowGeometry.restoredFrame(inside, visibleFrames: []), inside)
    }
}

final class RestyleTrackerTests: XCTestCase {
    /// `old` 를 칠해 둔 상태에서 `new` 로 고쳤을 때 다시 칠하는 글.
    private func restyled(_ old: String, _ new: String, edited: NSRange) -> String {
        var tracker = RestyleTracker()
        _ = tracker.takeRange(in: old, tracksFences: true)
        let ns = new as NSString
        tracker.recordEdit(edited, delta: ns.length - (old as NSString).length)
        return ns.substring(with: tracker.takeRange(in: new, tracksFences: true).range)
    }

    func testTypingRestylesOnlyThatParagraph() {
        let old = "# 제목\n- 하나\n- 둘\n끝", new = "# 제목\n- 하나\n- 둘가\n끝"
        let at = (new as NSString).range(of: "가")
        XCTAssertEqual(restyled(old, new, edited: at), "- 둘가\n")
        // AppKit 이 바뀐 범위를 문단 끝(줄바꿈 포함)까지로 알려도 다음 줄은 넣지 않는다.
        XCTAssertEqual(restyled(old, new, edited: NSRange(location: at.location, length: 2)), "- 둘가\n")
    }

    func testSplittingAndJoiningLinesRestylesBothHalves() {
        let joined = "앞\n- 가- 나\n뒤", split = "앞\n- 가\n- 나\n뒤"
        XCTAssertEqual(restyled(joined, split, edited: NSRange(location: 5, length: 1)), "- 가\n- 나\n")
        XCTAssertEqual(restyled(split, joined, edited: NSRange(location: 5, length: 0)), "- 가- 나\n")
        // 줄 맨 앞에 빈 줄을 넣으면 아래 줄은 그대로다.
        XCTAssertEqual(restyled("앞\n뒤", "앞\n\n뒤", edited: NSRange(location: 2, length: 1)), "\n")
    }

    func testOpeningFenceRestylesToTheEnd() {
        var tracker = RestyleTracker()
        _ = tracker.takeRange(in: "앞\n``\n가\n나", tracksFences: true)
        let text = "앞\n```\n가\n나"
        tracker.recordEdit(NSRange(location: 4, length: 1), delta: 1)
        XCTAssertEqual((text as NSString).substring(with: tracker.takeRange(in: text, tracksFences: true).range), "```\n가\n나")
        tracker.recordEdit(NSRange(location: 6, length: 1), delta: 0)
        let next = tracker.takeRange(in: text, tracksFences: true)
        XCTAssertTrue(next.inFence)
        XCTAssertEqual((text as NSString).substring(with: next.range), "가\n")
    }

    func testFenceLineStarts() {
        XCTAssertEqual(MarkdownHighlighter.fenceLineStarts(in: "```swift\nlet a\n  ~~~ ```\n글 ``` 안\n    ```\n```"), [0, 15, 41])
        XCTAssertEqual(MarkdownHighlighter.fenceLineStarts(in: "코드 없음"), [])
    }

    /// 아무렇게나 고쳐도 고친 곳만 다시 본 결과가 전체를 다시 본 결과와 같다. 한글 조합처럼 몇 번 미뤘다가 한꺼번에 칠하는 경우도 섞는다.
    func testRandomEditsMatchFullPass() {
        let pieces = ["가", " ", "\n", "\n\n", "```", "`", "~~~\n", "# ", "- [x] ", "  a. ", "1. ", "> ", "**굵게**", "#태그", "\r\n", "\u{2028}", "```\n코드\n```\n", ""]
        var seed: UInt64 = 7
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        func paint(_ styles: inout [String], _ text: String, _ range: NSRange, _ inFence: Bool) {
            for i in range.location..<NSMaxRange(range) { styles[i] = "" }
            for token in MarkdownHighlighter.tokens(in: text, range: range, inFence: inFence) {
                for i in token.range.location..<NSMaxRange(token.range) { styles[i] += "\(token.style) " }
            }
        }
        for round in 0..<20 {
            var tracker = RestyleTracker()
            let text = NSMutableString(string: "# 제목\n본문\n```\n코드\n```\n- 목록\n끝")
            var styles = [String](repeating: "", count: text.length)
            let first = tracker.takeRange(in: text as String, tracksFences: true)
            paint(&styles, text as String, first.range, first.inFence)
            for step in 0..<150 {
                let at = random(text.length + 1)
                let old = NSRange(location: at, length: random(3) == 0 ? min(random(12), text.length - at) : 0)
                let piece = pieces[random(pieces.count)]
                let length = (piece as NSString).length
                text.replaceCharacters(in: old, with: piece)
                styles.replaceSubrange(old.location..<NSMaxRange(old), with: [String](repeating: "안 칠함", count: length))
                tracker.recordEdit(NSRange(location: at, length: length), delta: length - old.length)
                if random(4) == 0 { continue }
                let next = tracker.takeRange(in: text as String, tracksFences: true)
                paint(&styles, text as String, next.range, next.inFence)
                var full = [String](repeating: "", count: text.length)
                paint(&full, text as String, NSRange(location: 0, length: text.length), false)
                XCTAssertEqual(styles, full, "\(round)회 \(step)번째")
                if styles != full { return }
            }
        }
    }
}

/// 글을 고칠 때마다 줄 자리를 처음부터 세지 않고 고친 곳만 바꾼다. 결과는 처음부터 센 것과 같아야 한다.
final class LineIndexTests: XCTestCase {
    func testRandomEditsMatchFullScan() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["가", "a", "\n", "\n\n", "줄\n", "\r\n", "😀", ""]
        for _ in 0..<200 {
            let text = NSMutableString(string: (0..<30).map { _ in pieces.randomElement(using: &random)! }.joined())
            var index = LineIndex(text)
            for _ in 0..<20 {
                let at = Int.random(in: 0...text.length, using: &random)
                let length = Int.random(in: 0...min(6, text.length - at), using: &random)
                let new = pieces.randomElement(using: &random)! + pieces.randomElement(using: &random)!
                text.replaceCharacters(in: NSRange(location: at, length: length), with: new)
                let added = (new as NSString).length
                index.update(edited: NSRange(location: at, length: added), delta: added - length, in: text)
                XCTAssertEqual(index, LineIndex(text))
            }
            for at in 0...text.length {
                let line = index.line(at: at)
                XCTAssertTrue(index.starts[line] <= at && (line + 1 == index.count || index.starts[line + 1] > at))
            }
        }
    }

    func testLongTextCrossesBufferEdge() {
        let text = String(repeating: "가나다라마바사\n", count: 3000) + "끝"
        XCTAssertEqual(LineIndex(text as NSString).count, 3001)
        let fence = String(repeating: "a", count: 2046) + "\n```\n코드\n"
        XCTAssertEqual(MarkdownHighlighter.fenceLineStarts(in: fence), [2047])
    }
}

/// 노트 목록은 달라진 파일만 다시 읽는다.
final class SummaryCacheTests: XCTestCase {
    private var folder: URL!
    private var library: NoteLibrary!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("noteboard-cache-\(UUID().uuidString)")
        library = NoteLibrary(folder: folder)
        try library.ensureFolder()
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// 방금 고친 파일은 확실하지 않아 다시 읽으므로, 오래전에 쓴 것처럼 기다린다.
    private func settle() { Thread.sleep(forTimeInterval: 2.1) }

    func testReadsOnlyChangedNotes() throws {
        for i in 0..<20 { try library.create(text: "노트 \(i) #태그\(i)", title: "n\(i)", format: .markdown) }
        settle()
        let cache = SummaryCache()
        XCTAssertEqual(library.list(cache: cache).count, 20)
        XCTAssertEqual(cache.lastReadCount, 20)
        XCTAssertEqual(library.list(cache: cache), library.list())
        XCTAssertEqual(cache.lastReadCount, 0)

        // 내용, 고정(수정 시각은 그대로), 붙은 그림, 이름, 삭제가 모두 바로 보여야 한다.
        func url(_ i: Int, _ ext: String = "md") -> URL { folder.appendingPathComponent("n\(i).\(ext)") }
        try library.write("바뀐 글 #새태그", to: url(1))
        try library.setPinned(true, for: url(2))
        try library.writeAttachedDrawing(Data([1]), for: url(3))
        try FileManager.default.removeItem(at: url(4))
        _ = try library.rename(url(5), title: "새 이름", format: .plainText)
        let list = library.list(cache: cache)
        XCTAssertEqual(list, library.list())
        XCTAssertEqual(cache.lastReadCount, 4)
        XCTAssertEqual(list.first?.title, "n2")
        XCTAssertEqual(list.first { $0.title == "n1" }?.tags, ["새태그"])
        XCTAssertTrue(list.first { $0.title == "n3" }!.hasDrawing)
        settle()
        XCTAssertEqual(library.list(cache: cache), list)
        // 그림만 지워도 그 노트를 다시 읽는다.
        try FileManager.default.removeItem(at: url(3, "png"))
        XCTAssertFalse(library.list(cache: cache).first { $0.title == "n3" }!.hasDrawing)
    }
}

/// 검색은 글을 미리 접어 두고 바이트로 찾는다. 대소문자·악센트·풀어 쓴 한글은 전처럼 가리지 않는다.
final class SearchFoldingTests: XCTestCase {
    func testFoldedSearch() {
        let now = Date(timeIntervalSince1970: 1_798_800_000)
        let note = NoteSummary(url: URL(fileURLWithPath: "/tmp/a.md"), title: "Résumé", format: .markdown, created: now, modified: now,
                               body: "Apple 각도 \u{1100}\u{1161}\u{1102}\u{1161} straße")
        func found(_ q: String) -> Bool { !NoteSearch.filter([note], query: q, now: now).isEmpty }
        for q in ["resume", "RÉSUMÉ", "apple", "가나", "각도", "오늘", "apple 오늘"] { XCTAssertTrue(found(q), q) }
        for q in ["가도", "없음", "apple 없음", "어제"] { XCTAssertFalse(found(q), q) }
    }
}

/// 짝 기호 찾기는 빠르게 하려고 정규식을 골라서 돌린다. 결과는 정규식을 그대로 돌린 것과 같아야 한다.
final class InlineMarksTests: XCTestCase {
    func testSameAsPlainRegex() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["*", "**", "_", "__", "~~", "~", "[", "]", "](", ")", "(", "[a](b)", " ", "a", "가", "😀", "`", "***", "x y", "[[", "]]", "!"]
        func ranges(_ found: [NSTextCheckingResult]) -> [[NSRange]] { found.map { m in (0..<m.numberOfRanges).map(m.range(at:)) } }
        for _ in 0..<20_000 {
            let text = (0..<Int.random(in: 1...14, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            let full = NSRange(location: 0, length: (text as NSString).length)
            for (regex, fast) in [(MarkdownHighlighter.bold, InlineMarks.bold), (MarkdownHighlighter.italicStar, InlineMarks.italicStar),
                                  (MarkdownHighlighter.italicUnderscore, InlineMarks.italicUnderscore),
                                  (MarkdownHighlighter.strike, InlineMarks.strike), (MarkdownHighlighter.link, InlineMarks.links)] {
                XCTAssertEqual(ranges(fast(text)), ranges(regex.matches(in: text, range: full)), "\(regex.pattern) \(text)")
            }
        }
    }
}

/// 이상하게 생긴 큰 글(붙여 넣은 로그·JSON 등)에도 앱이 죽거나 멈추지 않아야 한다.
final class HeavyTextTests: XCTestCase {
    private func repeated(_ s: String, _ n: Int) -> String { String(repeating: s, count: n) }

    func testNoFreezeOnLongLines() {
        let texts = ["# a" + repeated(" ", 20_000) + "x", repeated("**a ", 10_000), repeated("__a ", 10_000), repeated("**a ", 10_000) + "b__",
                     repeated("*a ", 10_000), repeated("_a ", 10_000), repeated("~~a ", 10_000), repeated("[a", 20_000), repeated("[a", 20_000) + "]",
                     repeated("[a](b", 10_000), repeated("[[a", 20_000), repeated("`a ``b ", 5_000)]
        for text in texts {
            let start = Date()
            _ = MarkdownHTML.render(text)
            _ = MarkdownHighlighter.tokens(in: text)
            // 고치기 전에는 4초에서 끝나지 않는 것까지 있었다. 느린 컴퓨터도 넉넉히 통과하는 선이다.
            XCTAssertLessThan(Date().timeIntervalSince(start), 2, String(text.prefix(20)))
        }
    }

    func testDeepNestingDoesNotOverflow() {
        XCTAssertTrue(MarkdownHTML.render(repeated(">", 20_000) + " 끝").contains("끝"))
        let nested = (0..<5_000).map { repeated(" ", $0) + "- 항목\($0)" }.joined(separator: "\n")
        XCTAssertTrue(MarkdownHTML.render(nested).contains("항목4999"))
        let mixed = MarkdownHTML.render(repeated("- a\n1. b\n", 50_000))
        XCTAssertEqual(mixed.components(separatedBy: "<ul>").count, 50_001)
        XCTAssertTrue(mixed.hasSuffix("</ol>\n"))
    }

    /// 편집기는 긴 글을 토막 내어 꾸민다. 한 번에 꾸민 것과 같아야 한다.
    func testTokensInPartsMatchWhole() {
        let text = repeated("# 제목\n- [x] **굵게** `코드`\n```\n**코드 안**\n```\n~~~\n열린 채\n~~~\n", 20) + "```\n끝까지 코드\n**a**"
        let ns = text as NSString
        for size in [1, 7, 40, 500] {
            var parts: [MarkdownToken] = []
            var inFence = false
            var at = 0
            while at < ns.length {
                let part = ns.paragraphRange(for: NSRange(location: at, length: min(size, ns.length - at)))
                parts += MarkdownHighlighter.tokens(in: text, range: part, inFence: &inFence)
                at = NSMaxRange(part)
            }
            XCTAssertEqual(parts, MarkdownHighlighter.tokens(in: text))
        }
    }
}

/// 글을 잃거나 망가뜨리지 않는지.
final class SafetyTests: XCTestCase {
    private var folder: URL!
    private var library: NoteLibrary!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("noteboard-safety-\(UUID().uuidString)")
        library = NoteLibrary(folder: folder)
        try library.ensureFolder()
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func url(_ name: String) -> URL { folder.appendingPathComponent(name) }

    func testLongTitlesFitInFileName() throws {
        for title in [String(repeating: "긴", count: 120), String(repeating: "각", count: 120).decomposedStringWithCanonicalMapping,
                      String(repeating: "👨‍👩‍👧‍👦", count: 60), String(repeating: "a", count: 300)] {
            let first = try library.create(text: "하나", title: title, format: .markdown)
            let second = try library.create(text: "둘", title: title, format: .markdown)
            XCTAssertEqual(try library.read(first), "하나")
            XCTAssertEqual(try library.read(second), "둘")
        }
        XCTAssertEqual(NoteNaming.sanitizedTitle(String(repeating: "가", count: 110)).count, 110)
    }

    func testReadsOtherEncodingsWithoutLosingText() throws {
        let text = "안녕 café\n둘째 줄"
        for encoding in [String.Encoding.utf16, .utf32, .utf8] {
            try text.data(using: encoding)!.write(to: url("a.txt"))
            XCTAssertEqual(try library.read(url("a.txt")), text)
        }
        try "naïve café – “quote”".data(using: .windowsCP1252)!.write(to: url("b.txt"))
        XCTAssertFalse(try library.read(url("b.txt")).contains("\u{FFFD}"))
    }

    func testWriteRecreatesMissingFolder() throws {
        let note = try library.create(text: "글", title: "노트", format: .markdown)
        try FileManager.default.removeItem(at: folder)
        try library.write("다시", to: note)
        XCTAssertEqual(try library.read(note), "다시")
    }

    func testNotesSharingOneDrawing() throws {
        let trashed = try library.create(text: "가", title: "같은", format: .markdown)
        try Data("나".utf8).write(to: url("같은.txt"))
        try library.writeAttachedDrawing(Data([1]), for: trashed)
        let renamed = try library.rename(trashed, title: "바뀐", format: .markdown)
        XCTAssertEqual(try Data(contentsOf: NoteLibrary.attachedDrawingURL(for: renamed)), Data([1]))
        XCTAssertNotNil(library.attachedDrawing(for: url("같은.txt")))
        XCTAssertEqual(NoteLibrary.fileNumber(of: renamed).flatMap(library.note), renamed)
    }

    func testMoveAllKeepsGoingAfterFailure() throws {
        for i in 0..<4 { try library.create(text: "\(i)", title: "n\(i)", format: .markdown) }
        try library.writeAttachedDrawing(Data([1]), for: url("n1.md"))
        chflags(url("n1.md").path, UInt32(UF_IMMUTABLE))
        defer { chflags(url("n1.md").path, 0) }
        let target = folder.appendingPathComponent("새 폴더")
        let result = try library.moveAll(to: target)
        XCTAssertEqual(result.failed.map(\.lastPathComponent), ["n1.md"])
        XCTAssertEqual(result.moved.count, 3)
        XCTAssertNotNil(library.attachedDrawing(for: url("n1.md")), "못 옮긴 노트의 그림은 그 옆에 남는다")
    }

    func testMarksInsideURLsStayInURLs() {
        XCTAssertEqual(MarkdownHTML.inline("https://a.b/__init__.py"), "<a href=\"https://a.b/__init__.py\">https://a.b/__init__.py</a>")
        XCTAssertEqual(MarkdownHTML.inline("[글](https://a.b/x*y*z/__c__)"), "<a href=\"https://a.b/x*y*z/__c__\">글</a>")
        XCTAssertEqual(MarkdownHTML.inline("**https://a.b/c**"), "<strong><a href=\"https://a.b/c\">https://a.b/c</a></strong>")
        for url in ["https://a.b/user_", "https://a.b/x*", "https://a.b/~", "https://a.b/__init__", "https://a.b/c**"] {
            XCTAssertEqual(MarkdownHTML.inline(url), "<a href=\"\(url)\">\(url)</a>")
            XCTAssertEqual(MarkdownHTML.inline("snake_case \(url) 뒤 글"), "snake_case <a href=\"\(url)\">\(url)</a> 뒤 글")
        }
        XCTAssertEqual(MarkdownHTML.inline("_글 https://a.b/c_"), "<em>글 <a href=\"https://a.b/c\">https://a.b/c</a></em>")
        XCTAssertEqual(MarkdownHTML.inline("~~https://a.b/c_~~"), "<del><a href=\"https://a.b/c_\">https://a.b/c_</a></del>")
        XCTAssertEqual(MarkdownHTML.inline("[**굵게**](u) `x`"), "<a href=\"u\"><strong>굵게</strong></a> <code>x</code>")
        XCTAssertEqual(MarkdownHTML.inline("[a](x`b`y)"), "<a href=\"x`b`y\">a</a>")
        XCTAssertEqual(MarkdownHTML.inline("[https://a.b](https://a.b)"), "<a href=\"https://a.b\">https://a.b</a>")
    }
}
