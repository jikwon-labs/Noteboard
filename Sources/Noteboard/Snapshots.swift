import AppKit
import NoteboardCore

/// 개발용: 창을 화면 밖에 띄워 PNG 로 저장하고 끝낸다. 디자인 시안과 맞춰 볼 때 쓴다.
/// `NOTEBOARD_SNAPSHOT_DIR=<폴더> Noteboard -storageFolder <시험 폴더>` (scripts/snapshots.sh)
enum Snapshots {
    static func run(outputDirectory: URL, app: AppDelegate) {
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        app.setUpForSnapshots()
        NoteCenter.shared.activatesApp = false
        seedLibrary()
        NoteCenter.shared.reload()

        var shots: [(String, NSWindow)] = []

        let empty = NoteCenter.shared.newNote()
        shots.append(("1-new-note", empty.window!))

        let writing = NoteCenter.shared.newNote()
        writing.editorTextView.string = ""
        writing.editorTextView.insertText(sampleMarkdown, replacementRange: NSRange(location: 0, length: 0))
        shots.append(("2-writing", writing.window!))

        let plain = NoteCenter.shared.newNote()
        plain.toggleNoteFormat(nil)
        plain.editorTextView.insertText(samplePlain, replacementRange: NSRange(location: 0, length: 0))
        plain.setFloating(false)
        shots.append(("4-plain-text", plain.window!))

        let withSidebar = NoteCenter.shared.newNote()
        if let api = NoteCenter.shared.summaries.first(where: { $0.title == "API 메모" }) {
            NoteCenter.shared.open(api, from: withSidebar)
        }
        withSidebar.setSidebar(visible: true)
        shots.append(("5-sidebar", withSidebar.window!))

        let preview = NoteCenter.shared.newNote()
        preview.editorTextView.insertText(sampleMarkdown, replacementRange: NSRange(location: 0, length: 0))
        preview.toggleNotePreview(nil)
        shots.append(("3-preview", preview.window!))

        let previewTable = NoteCenter.shared.newNote()
        previewTable.editorTextView.insertText(sampleTable, replacementRange: NSRange(location: 0, length: 0))
        previewTable.toggleNotePreview(nil)
        shots.append(("3-preview-table", previewTable.window!))

        let tabs = NoteCenter.shared.newNote()
        if let api = NoteCenter.shared.summaries.first(where: { $0.title == "릴리즈 체크리스트" }) {
            NoteCenter.shared.open(api, from: tabs)
        }
        let second = NoteCenter.shared.newTab(in: tabs)
        second.editorTextView.insertText(samplePlain, replacementRange: NSRange(location: 0, length: 0))
        shots.append(("6-tabs", second.window!))

        // 탭이 있는 창에서 사이드바를 연 모습: 경계선이 탭 막대를 넘지 않는지 본다.
        let tabsSidebar = NoteCenter.shared.newNote()
        tabsSidebar.editorTextView.insertText(sampleMarkdown, replacementRange: NSRange(location: 0, length: 0))
        let tabsSidebarSecond = NoteCenter.shared.newTab(in: tabsSidebar)
        tabsSidebarSecond.editorTextView.insertText(samplePlain, replacementRange: NSRange(location: 0, length: 0))
        tabsSidebarSecond.setSidebar(visible: true)
        shots.append(("6-tabs-sidebar", tabsSidebarSecond.window!))

        let grouped = NoteCenter.shared.newNote()
        grouped.editorTextView.insertText(sampleMarkdown, replacementRange: NSRange(location: 0, length: 0))
        let groupedSecond = NoteCenter.shared.newTab(in: grouped)
        groupedSecond.editorTextView.insertText("# API 메모\n", replacementRange: NSRange(location: 0, length: 0))
        let groupedThird = NoteCenter.shared.newTab(in: grouped)
        groupedThird.editorTextView.insertText("장보기", replacementRange: NSRange(location: 0, length: 0))
        if let set = grouped.tabSet {
            let g = set.addToNewGroup(grouped)
            set.addToGroup(groupedSecond, g)
            set.rename(g, to: "배포")
            set.setColor(g, 3)
            set.select(grouped)
        }
        shots.append(("6-tabs-group", grouped.window!))

        let dragged = NoteCenter.shared.newNote()
        dragged.editorTextView.insertText("릴리즈 체크리스트", replacementRange: NSRange(location: 0, length: 0))
        let draggedSecond = NoteCenter.shared.newTab(in: dragged)
        draggedSecond.editorTextView.insertText("API 메모 정리", replacementRange: NSRange(location: 0, length: 0))
        let draggedThird = NoteCenter.shared.newTab(in: dragged)
        draggedThird.editorTextView.insertText("장보기 목록", replacementRange: NSRange(location: 0, length: 0))
        if let set = dragged.tabSet {
            let g = set.addToNewGroup(dragged)
            set.addToGroup(draggedSecond, g)
            set.rename(g, to: "배포")
            set.setColor(g, 4)
            set.select(draggedThird)
        }
        draggedThird.tabStripView.layoutSubtreeIfNeeded()
        // 셋째 탭(고른 탭)을 둘째 탭 위로 반쯤 끌고 있는 모습.
        let w1 = draggedThird.tabStripView.layoutRects().tabRects[1]?.width ?? 80
        draggedThird.tabStripView.previewDrag(2, offset: -w1 * 0.9)
        shots.append(("6-tabs-dragging", draggedThird.window!))

        // 묶음 이름·색 팝오버의 안쪽(팝오버 대신 비슷한 바탕의 창에 얹어 그린다).
        let editor = GroupEditorController(name: "배포", color: 1)
        let editorView = editor.view
        let editorWindow = NSWindow(contentRect: NSRect(origin: .zero, size: editor.preferredContentSize),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
        editorWindow.appearance = NSAppearance(named: .darkAqua)
        editorWindow.backgroundColor = NSColor(white: 0.17, alpha: 1)
        editorWindow.contentView = editorView
        shots.append(("8-group-editor", editorWindow))

        let settings = SettingsWindowController(app: app)
        shots.append(("7-settings", settings.window!))

        let features = NoteCenter.shared.newNote()
        features.editorTextView.insertText(sampleFeatures, replacementRange: NSRange(location: 0, length: 0))
        shots.append(("6-checklist-tags-links", features.window!))

        let drawing = NoteCenter.shared.newDrawing()
        drawing.editorTextView.insertText("# 화면 구상\n\n- 위: 제목\n- 가운데: 물결 두 줄\n- 오른쪽 아래: 동그라미", replacementRange: NSRange(location: 0, length: 0))
        if let canvas = drawing.drawingPanel?.canvas {
            drawing.window?.layoutIfNeeded()
            canvas.ensureCanvas(covering: canvas.bounds.size)
            drawSample(on: canvas)
        }
        shots.append(("8-drawing-panel", drawing.window!))

        QuickOpenPanel.shared.show(mode: .open)
        QuickOpenPanel.shared.setQuery("")
        shots.append(("9-quick-open", QuickOpenPanel.shared.window))

        ShortcutGuidePanel.shared.toggle()
        shots.append(("10-shortcuts", ShortcutGuidePanel.shared.window))

        let find = NoteCenter.shared.newNote()
        find.editorTextView.insertText((1...20).map { "\($0)번째 줄 회의 메모" }.joined(separator: "\n"), replacementRange: NSRange(location: 0, length: 0))
        find.editorTextView.setSelectedRange(NSRange(location: 0, length: 0))
        find.editorTextView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        let showFind = NSMenuItem()
        showFind.tag = NSTextFinder.Action.showFindInterface.rawValue
        find.editorTextView.performFindPanelAction(showFind)
        shots.append(("11-find-bar", find.window!))

        // 번호 목록(안쪽은 a. b. c.), 넘어간 줄 맞춤, 스크롤했을 때 줄 번호가 신호등 자리로 올라가지 않는지.
        let lists = NoteCenter.shared.newNote()
        lists.editorTextView.insertText(sampleLists, replacementRange: NSRange(location: 0, length: 0))
        lists.editorTextView.setSelectedRange(NSRange(location: 0, length: 0))
        lists.editorTextView.bookmarks = [2, 6]
        shots.append(("12-lists", lists.window!))
        let scrolled = NoteCenter.shared.newNote()
        scrolled.editorTextView.insertText(sampleLists + "\n" + (1...30).map { "\($0). 항목" }.joined(separator: "\n"),
                                           replacementRange: NSRange(location: 0, length: 0))
        shots.append(("12-lists-scrolled", scrolled.window!))

        for (_, window) in shots {
            window.setFrameOrigin(NSPoint(x: -6000, y: 200))
            window.orderFrontRegardless()
        }

        // 줄 번호가 위쪽에 반쯤 걸치게 스크롤한다.
        scrolled.window?.layoutIfNeeded()
        scrolled.editorTextView.scroll(NSPoint(x: 0, y: 172))

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            for (name, window) in shots {
                guard let view = window.contentView?.superview else { continue }
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: outputDirectory.appendingPathComponent("\(name).png"))
                }
                print("snapshot \(name) \(Int(window.frame.width))x\(Int(window.frame.height))")
            }
            // 시험 노트가 저장되지 않게 닫지 않고 바로 끝낸다.
            exit(0)
        }
    }

    private static func seedLibrary() {
        let library = NoteLibrary(folder: Preferences.shared.storageFolder)
        try? library.ensureFolder()
        guard library.list().isEmpty else { return }
        let now = Date()
        let notes: [(String, String, NoteFormat, TimeInterval)] = [
            ("릴리즈 체크리스트", "# 릴리즈 체크리스트\n\n- Sparkle 서명 키 만들기\n- 릴리즈 레포 이름 정하기", .markdown, -60 * 30),
            ("", "배포 주기는 2주로, 급한 수정은 패치로\n\n- 다음 회의: 목요일 오후", .markdown, -60 * 60 * 3),
            ("API 메모", "# API 메모\n\nPOST /notes 응답 형식 정리\n- id, title, updatedAt\n- 실패하면 code, message", .markdown, -60 * 60 * 26),
            ("", "점심 먹고 할 일: 영수증 정리, 택배 반품", .plainText, -60 * 60 * 50),
            ("읽을 책", "# 읽을 책\n\n- 디자인과 인간 심리\n- 리팩터링 2판", .markdown, -60 * 60 * 24 * 7),
        ]
        for (title, body, format, offset) in notes {
            let date = now.addingTimeInterval(offset)
            if let url = try? library.create(text: body, title: title, format: format, created: date) {
                try? FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
                if title == "읽을 책" { try? library.setPinned(true, for: url) }
            }
        }
        // 그림 노트 하나(작은 PNG).
        let image = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { rect in
            Theme.background.setFill()
            rect.fill()
            return true
        }
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
           let url = try? library.create(data: png, title: "화면 구상", format: .drawing, created: now.addingTimeInterval(-60 * 60 * 5)) {
            let date = now.addingTimeInterval(-60 * 60 * 5)
            try? FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
        }
    }

    private static func drawSample(on canvas: CanvasView) {
        func wave(_ y: CGFloat, amplitude: CGFloat) -> [NSPoint] {
            stride(from: 20, through: 280, by: 6).map { x in NSPoint(x: x, y: y + sin(x / 24) * amplitude) }
        }
        canvas.pen = .init(color: CanvasView.colors[0].color, width: 4)
        canvas.commitStroke(wave(70, amplitude: 18))
        canvas.pen = .init(color: CanvasView.colors[1].color, width: 9)
        canvas.commitStroke(wave(130, amplitude: 10))
        canvas.pen = .init(color: CanvasView.colors[3].color, width: 2)
        canvas.commitStroke((0...40).map { i in
            let t = CGFloat(i) / 40 * .pi * 2
            return NSPoint(x: 220 + cos(t) * 40, y: 200 + sin(t) * 26)
        })
    }

    private static let sampleFeatures = """
    # 이번 주 할 일 #업무

    - [ ] 릴리즈 노트 쓰기
    - [ ] [[API 메모]] 응답 형식 확인
    - [x] 아이콘 정리
    #회의록 은 목요일에
    """

    private static let sampleLists = """
    1. 팀 전체가 잘한 점
      - 디자인 팀과 연락을 할 때 개발적 소통은 정기회의에서만 해서 대응까지 시간이 걸렸다
    2. 2차 MVP에서 아쉬웠던 점은 무엇이었고 다음에는 어떻게 바꾸면 좋을까요?
      a. 일정 공유가 늦어서 목요일 보고까지 늦어짐
      b. 회의록 정리
        i. 담당자 정하기
        ii. 다음 회의 날짜 잡기
          1. 목요일 오후
    3. 다음에 바꿀 점
    - [ ] 체크리스트 항목도 길어지면 둘째 줄이 내용 시작 자리에 맞춰져야 한다
    """

    private static let sampleMarkdown = """
    # 릴리즈 체크리스트

    - Sparkle 서명 키 만들기
    - **릴리즈 레포** 이름 정하기
    - [x] 앱 이름 정하기

    배포 전에 `appcast.xml` 위치 확인
    참고: [Sparkle 문서](https://sparkle-project.org/documentation/)
    """

    private static let sampleTable = """
    점검 결과를 심각도로 나눴다.
    | 심각도 | 건수 | 예 |
    | --- | ---: | --- |
    | 치명 | 1 | `submitOpenAlert` |
    | 높음 | 1 | **회원번호**로 묶기 |
    | 낮음 | 17 | 문구 정리 |

    **고칠 순서**
    1. 회원 확인에 실패하면 바로 멈추기
    """

    private static let samplePlain = """
    # 이건 TXT라 꾸밈 없이 그대로 보임
    배포 주기는 2주로. 급한 수정은 그때그때 패치 버전으로 올리고, 릴리즈 노트는 한 줄씩만 쓰기로 함

    - 다음 회의: 목요일 오후
    """
}
