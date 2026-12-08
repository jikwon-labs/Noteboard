import AppKit
import NoteboardCore

/// 개발용: 실제 창과 NoteCenter 로 저장 흐름을 돌려 보고 결과를 출력한 뒤 끝낸다.
/// `NOTEBOARD_SELFTEST=1 Noteboard -storageFolder <빈 시험 폴더>` (scripts/selftest.sh)
enum SelfTest {
    static func run(app: AppDelegate) {
        app.setUpForSnapshots()
        let center = NoteCenter.shared
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            print((ok ? "ok   " : "FAIL ") + what)
            if !ok { failures.append(what) }
        }
        let folder = center.library.folder
        func files() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        }
        check(files().isEmpty, "시험 폴더가 비어 있다")

        // 1. 빈 창은 파일을 만들지 않고, 닫아도 아무것도 남지 않는다.
        let empty = center.newNote()
        empty.saveNow()
        check(files().isEmpty, "빈 창은 파일을 만들지 않는다")
        empty.window?.close()
        check(files().isEmpty, "빈 창을 닫아도 파일이 없다")

        // 2. 글을 쓰면 Untitled 파일이 생기고 내용이 저장된다.
        let a = center.newNote()
        a.editorTextView.insertText("# 첫 노트\n- 하나", replacementRange: NSRange(location: 0, length: 0))
        a.saveNow()
        let first = files()
        check(first.count == 1 && NoteNaming.isUntitledStem((first.first! as NSString).deletingPathExtension), "글을 쓰면 Untitled 파일 하나: \(first)")
        if let url = a.note.fileURL {
            check((try? center.library.read(url)) == "# 첫 노트\n- 하나", "내용이 그대로 저장된다")
        }
        check(a.window?.title == "첫 노트", "제목 표시줄은 첫 줄: \(a.window?.title ?? "")")

        // 3. 목록 이어 쓰기
        a.editorTextView.setSelectedRange(NSRange(location: (a.editorTextView.string as NSString).length, length: 0))
        a.editorTextView.insertNewline(nil)
        check(a.editorTextView.string.hasSuffix("- 하나\n- "), "Enter 를 치면 다음 줄에 '- ' 가 붙는다")
        a.editorTextView.insertNewline(nil)
        check(a.editorTextView.string.hasSuffix("- 하나\n"), "빈 항목에서 Enter 를 치면 기호가 지워진다")

        // 4. 제목 바꾸기 → 파일 이름이 바뀐다.
        if let url = a.note.fileURL {
            center.rename(url, to: "회의 메모")
            check(files() == ["회의 메모.md"], "제목을 바꾸면 파일 이름이 바뀐다: \(files())")
            check(a.window?.title == "회의 메모", "창 제목도 바뀐다")
        }

        // 5. 포맷 바꾸기 → 확장자가 바뀐다.
        a.toggleNoteFormat(nil)
        check(files() == ["회의 메모.txt"], "TXT 로 바꾸면 확장자가 바뀐다: \(files())")
        a.toggleNoteFormat(nil)
        check(files() == ["회의 메모.md"], "MD 로 되돌리면 확장자도 되돌아온다")

        // 6. 다른 편집기에서 고치면 창에 반영된다.
        if let url = a.note.fileURL {
            try? Data("밖에서 고친 내용".utf8).write(to: url)
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
            a.checkExternalChange()
            check(a.editorTextView.string == "밖에서 고친 내용", "외부 수정이 창에 반영된다")
        }

        // 7. 사이드바: 빈 창에서 고르면 그 창에 열리고, 이미 열린 노트는 새 창을 만들지 않는다.
        center.reload()
        let b = center.newNote()
        let countBefore = center.controllers.count
        if let summary = center.summaries.first {
            center.open(summary, from: b)
            check(center.controllers.count == countBefore, "이미 열린 노트를 고르면 새 창을 만들지 않는다")
        }
        // 사이드바는 편집기 위에 겹쳐 열린다: 창과 편집 영역이 움직이지 않는다.
        let frameBefore = b.window?.frame ?? .zero
        let editorBefore = b.editorAreaView.frame
        b.setSidebar(visible: true)
        b.window?.contentView?.layoutSubtreeIfNeeded()
        check(b.window?.frame == frameBefore, "사이드바를 열어도 창 크기·위치 그대로 (\(frameBefore) → \(b.window?.frame ?? .zero))")
        check(b.editorAreaView.frame == editorBefore, "사이드바를 열어도 편집 영역 그대로")
        b.window?.cancelOperation(nil)
        check(!b.isSidebarVisible && b.window?.isVisible == true, "사이드바가 열려 있으면 Esc 는 사이드바만 닫는다")
        b.setSidebar(visible: true)
        b.setSidebar(visible: false)
        check(b.window?.frame == frameBefore, "사이드바를 닫아도 창 크기·위치 그대로")

        // 7-1. 사이드바 검색: 실제 키 입력과 같은 경로(필드 편집기에 글자 넣기)로 걸러지는지.
        try? Data("장보기 목록\n우유, 계란".utf8).write(to: folder.appendingPathComponent("장보기.txt"))
        center.reload()
        b.setSidebar(visible: true)
        b.window?.makeFirstResponder(b.sidebarView.searchField)
        if let editor = b.sidebarView.searchField.currentEditor() as? NSTextView {
            editor.insertText("우유", replacementRange: editor.selectedRange())
        }
        check(b.sidebarView.visibleTitles == ["장보기"], "검색어를 치면 목록이 걸러진다: \(b.sidebarView.visibleTitles)")
        b.sidebarView.searchField.stringValue = ""
        b.sidebarView.searchField.sendAction(b.sidebarView.searchField.action, to: b.sidebarView.searchField.target)
        check(b.sidebarView.visibleTitles.count == 2, "검색어를 지우면 다시 다 보인다: \(b.sidebarView.visibleTitles)")
        b.setSidebar(visible: false)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("장보기.txt"))
        center.reload()

        // 7-2. 메뉴 단축키: 설정의 단축키가 메뉴 항목에 붙어 있고, 그 항목이 창의 동작으로 이어지는지.
        // (시험 중에는 앱이 비활성이라 키 창이 없어서 키 이벤트 대신 메뉴 항목을 찾아 그 동작을 보낸다.)
        let menu = MainMenu.build()
        func menuItem(for shortcut: Shortcut) -> NSMenuItem? {
            var found: NSMenuItem?
            func walk(_ m: NSMenu) {
                for item in m.items {
                    if item.keyEquivalent == shortcut.key, item.keyEquivalentModifierMask == MainMenu.modifierFlags(shortcut) { found = item }
                    if let sub = item.submenu { walk(sub) }
                }
            }
            walk(menu)
            return found
        }
        for (action, expectVisible) in [(ShortcutAction.toggleSidebar, true), (.togglePreview, true), (.toggleFloating, !b.isFloating)] {
            let shortcut = Preferences.shared.shortcut(action)
            guard let item = menuItem(for: shortcut), let selector = item.action else {
                check(false, "\(shortcut.display) 메뉴 항목이 있다")
                continue
            }
            b.perform(selector, with: item)
            let state: Bool
            switch action {
            case .toggleSidebar: state = b.isSidebarVisible
            case .togglePreview: state = b.isPreviewing
            default: state = b.isFloating
            }
            check(state == expectVisible, "\(shortcut.display) → \(item.title)")
            b.perform(selector, with: item)
        }

        // 7-3. ⌘D 는 그림판 패널을 열고 닫는다.
        if let item = menuItem(for: Shortcut(keyCode: 2, key: "d", command: true)), let selector = item.action {
            b.perform(selector, with: item)
            check(b.isDrawingVisible, "⌘D → \(item.title) 열기")
            b.perform(selector, with: item)
            check(!b.isDrawingVisible, "⌘D 한 번 더 → 닫기")
        } else {
            check(false, "⌘D 메뉴 항목이 있다")
        }

        // 8. 쓰다가 전부 지우고 닫으면 파일이 지워진다.
        let c = center.newNote()
        c.editorTextView.insertText("잠깐 쓴 글", replacementRange: NSRange(location: 0, length: 0))
        c.saveNow()
        check(files().count == 2, "두 번째 노트 파일이 생긴다")
        c.editorTextView.selectAll(nil)
        c.editorTextView.insertText("", replacementRange: c.editorTextView.selectedRange())
        c.window?.close()
        check(files() == ["회의 메모.md"], "다 지우고 닫으면 파일이 지워진다: \(files())")

        // 9. 휴지통으로 보내면 창도 닫히고 파일이 사라진다.
        if let url = a.note.fileURL {
            center.trash(url)
            check(files().isEmpty, "휴지통으로 보내면 파일이 사라진다")
            check(!center.controllers.contains { $0 === a }, "그 노트의 창도 닫힌다")
        }

        // 10. 체크리스트: 상자를 누르면 체크되고 목록 맨 아래로 내려간다. ⇧⌘L 은 줄을 체크리스트로 만든다.
        let todo = center.newNote()
        // 시험은 한 번의 이벤트 안에서 다 돌아서, 실행 취소 단위를 직접 나눈다.
        let undo = todo.editorTextView.undoManager
        undo?.groupsByEvent = false
        undo?.beginUndoGrouping()
        todo.editorTextView.insertText("- [ ] 우유\n- [ ] 계란", replacementRange: NSRange(location: 0, length: 0))
        undo?.endUndoGrouping()
        undo?.beginUndoGrouping()
        click(todo.editorTextView, at: 3)
        undo?.endUndoGrouping()
        check(todo.editorTextView.string == "- [ ] 계란\n- [x] 우유", "상자를 누르면 체크되고 아래로 간다: \(todo.editorTextView.string.debugDescription)")
        undo?.undo()
        undo?.groupsByEvent = true
        check(todo.editorTextView.string == "- [ ] 우유\n- [ ] 계란", "체크도 실행 취소된다: \(todo.editorTextView.string.debugDescription) level=\(todo.editorTextView.undoManager?.groupingLevel ?? -1)")
        todo.editorTextView.setSelectedRange(NSRange(location: (todo.editorTextView.string as NSString).length, length: 0))
        todo.editorTextView.insertText("\n빵", replacementRange: todo.editorTextView.selectedRange())
        todo.editorTextView.toggleChecklist(nil)
        check(todo.editorTextView.string.hasSuffix("\n- [ ] 빵"), "⇧⌘L 로 줄이 체크리스트가 된다: \(todo.editorTextView.string.debugDescription)")
        todo.editorTextView.insertText(" #장보기", replacementRange: todo.editorTextView.selectedRange())
        todo.saveNow()

        // 11. 태그: 사이드바에서 #태그 로 거른다.
        let memo = center.newNote()
        memo.editorTextView.insertText("# 회의\n#회의록 [[장보기 목록]] 확인", replacementRange: NSRange(location: 0, length: 0))
        memo.saveNow()
        center.reload()
        memo.setSidebar(visible: true)
        memo.sidebarView.filter(byTag: "장보기")
        check(memo.sidebarView.visibleTitles == ["우유"], "#장보기 로 거르면 체크리스트 노트 하나: \(memo.sidebarView.visibleTitles)")
        memo.sidebarView.filter(byTag: "회의록")
        check(memo.sidebarView.visibleTitles == ["회의"], "#회의록 으로 거르면 회의 노트: \(memo.sidebarView.visibleTitles)")
        memo.setSidebar(visible: false)

        // 12. [[링크]]: 누르면 그 제목의 노트를 열고, 없으면 그 제목으로 새 노트를 만든다.
        var clickedLink: String?
        let openLink = memo.editorTextView.onOpenWikiLink
        memo.editorTextView.onOpenWikiLink = { clickedLink = $0 }
        let linkAt = (memo.editorTextView.string as NSString).range(of: "장보기 목록").location + 1
        click(memo.editorTextView, at: linkAt)
        check(clickedLink == "장보기 목록", "[[링크]] 를 누르면 제목이 넘어온다: \(clickedLink ?? "nil")")
        memo.editorTextView.onOpenWikiLink = openLink
        let before = center.controllers.count
        center.openNote(titled: "새 링크 노트", from: memo)
        check(center.controllers.count == before + 1 && center.controllers.last?.note.title == "새 링크 노트", "없는 제목이면 그 제목의 새 창")
        if let linked = center.controllers.last {
            linked.editorTextView.insertText("링크로 만든 노트", replacementRange: NSRange(location: 0, length: 0))
            linked.saveNow()
            check(files().contains("새 링크 노트.md"), "그 제목으로 파일이 생긴다: \(files())")
        }
        center.reload()
        let countNow = center.controllers.count
        center.openNote(titled: "회의", from: memo)
        check(center.controllers.count == countNow, "있는 노트는 그 창을 앞으로(새 창 없음)")

        // 12-1. [[ 자동완성: 후보는 제목에서 찾고, 고르면 닫는 괄호까지 넣는다.
        center.reload()
        let editor = memo.editorTextView
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        editor.insertText("\n[[새 ", replacementRange: editor.selectedRange())
        let partial = editor.rangeForUserCompletion
        var picked = 0
        let options = editor.completions(forPartialWordRange: partial, indexOfSelectedItem: &picked) ?? []
        check(options == ["새 링크 노트"], "[[ 뒤 글자로 노트 제목 후보를 찾는다: \(options)")
        if let first = options.first {
            editor.insertCompletion(first, forPartialWordRange: partial, movement: NSReturnTextMovement, isFinal: true)
        }
        check(editor.string.hasSuffix("[[새 링크 노트]]"), "고르면 ]] 까지 넣는다: \(editor.string.debugDescription)")

        // 13. 고정: Finder 태그로 표시하고 목록 맨 위에 둔다.
        if let url = todo.note.fileURL {
            center.setPinned(true, for: url)
            check(center.summaries.first?.url.standardizedFileURL == url.standardizedFileURL && center.summaries.first?.pinned == true,
                  "고정한 노트가 맨 위에 온다")
            todo.editorTextView.insertText(" 더", replacementRange: todo.editorTextView.selectedRange())
            todo.saveNow()
            check(center.library.isPinned(url), "저장해도 고정이 풀리지 않는다")
        }

        // 14. ⌘↩ 복사하고 닫기: 클립보드에 넣고 창을 닫는다. 노트 파일은 남는다.
        center.pasteboard = NSPasteboard(name: NSPasteboard.Name("noteboard.selftest.\(UUID().uuidString)"))
        let quick = center.newNote()
        quick.editorTextView.insertText("복사할 글", replacementRange: NSRange(location: 0, length: 0))
        quick.copyAndClose(nil)
        check(center.pasteboard.string(forType: .string) == "복사할 글", "⌘↩ 로 클립보드에 들어간다")
        check(!center.controllers.contains { $0 === quick }, "⌘↩ 뒤에 창이 닫힌다")
        check(quick.note.fileURL.map { FileManager.default.fileExists(atPath: $0.path) } == true, "복사하고 닫아도 노트는 남는다")

        // 15. ⇧⌘↩ 다른 노트에 붙이기: 붙인 뒤 보낸 노트는 휴지통으로. 받는 노트가 열려 있으면 그 창에 붙는다.
        center.reload()
        let sender = center.newNote()
        sender.editorTextView.insertText("보낼 글", replacementRange: NSRange(location: 0, length: 0))
        sender.saveNow()
        let senderURL = sender.note.fileURL
        if let target = center.summaries.first(where: { $0.title == "새 링크 노트" }) {
            center.append(sender, to: target)
            let text = (try? center.library.read(target.url)) ?? ""
            check(text.hasSuffix("\n\n보낼 글\n"), "받는 노트 끝에 붙는다: \(text.debugDescription)")
            check(senderURL.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false, "보낸 노트는 휴지통으로 간다")
            check(center.controller(for: target.url)?.editorTextView.string.hasSuffix("보낼 글\n") == true, "열려 있는 받는 창에도 바로 보인다")
        } else {
            check(false, "받을 노트를 찾는다")
        }

        // 16. ⌘O 빠른 열기
        center.reload()
        QuickOpenPanel.shared.show(mode: .open)
        QuickOpenPanel.shared.setQuery("링크")
        check(QuickOpenPanel.shared.visibleTitles == ["새 링크 노트"], "빠른 열기에서 제목으로 찾는다: \(QuickOpenPanel.shared.visibleTitles)")
        QuickOpenPanel.shared.setQuery("#회의록")
        check(QuickOpenPanel.shared.visibleTitles == ["회의"], "빠른 열기에서 #태그 로 찾는다")
        QuickOpenPanel.shared.close()

        // 17. 그림판 패널: 노트 창 오른쪽에 펼쳐지고, 그림은 노트 옆 PNG(같은 이름)로 저장된다.
        func pngFiles() -> [String] { files().filter { $0.hasSuffix(".png") } }
        let blankDrawing = center.newDrawing()
        check(blankDrawing.isDrawingVisible, "새 그림은 그림판 패널이 열린 노트 창")
        blankDrawing.window?.close()
        check(pngFiles().isEmpty, "아무것도 안 그린 새 그림은 파일을 만들지 않는다: \(files())")

        // 앞서 끌어 둔 비율이 남아 있으면 반반 시험이 흔들리므로 처음 값으로 둔다.
        Preferences.shared.drawingRatio = 0.5
        let sketch = center.newDrawing()
        let openWidth = sketch.window?.frame.width ?? 0
        sketch.setDrawingPanel(visible: false)
        let closedWidth = sketch.window?.frame.width ?? 0
        check(abs(openWidth - closedWidth) < 1, "그림판을 열고 닫아도 창 크기는 그대로 (\(closedWidth) / \(openWidth))")
        sketch.setDrawingPanel(visible: true)
        let half = sketch.drawingPanel?.frame.width ?? 0
        let textHalf = sketch.editorTextView.enclosingScrollView?.frame.width ?? 0
        check(abs(half - textHalf) < 2 && half > 150, "창 안을 글과 그림판이 반씩 나눈다 (글 \(textHalf) / 그림 \(half))")
        // 경계선 끌기: 실제 마우스 끌기와 같은 경로로 보낸다.
        if let handle = findHandle(in: sketch.window?.contentView), let window = sketch.window, let root = window.contentView {
            let area = root.bounds.maxX - (sketch.editorTextView.enclosingScrollView?.superview?.frame.minX ?? 0)
            let targetX = root.bounds.maxX - area * 0.7
            let point = root.convert(NSPoint(x: targetX, y: root.bounds.midY), to: nil)
            if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: point, modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                handle.mouseDragged(with: drag)
            }
            let wide = sketch.drawingPanel?.frame.width ?? 0
            check(abs(wide - area * 0.7) < 3, "경계선을 끌면 그림판이 넓어진다 (\(wide) / 전체 \(area))")
            check(abs(Preferences.shared.drawingRatio - 0.7) < 0.02, "끈 비율을 기억한다: \(Preferences.shared.drawingRatio)")
            let farLeft = root.convert(NSPoint(x: 5, y: root.bounds.midY), to: nil)
            if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: farLeft, modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                handle.mouseDragged(with: drag)
            }
            let textWidth = sketch.editorTextView.enclosingScrollView?.frame.width ?? 0
            check(textWidth >= WindowGeometry.textMinimumWidthBesideDrawing - 1, "끝까지 끌어도 글 폭은 최소 \(Int(WindowGeometry.textMinimumWidthBesideDrawing)) 남는다: \(textWidth)")
            sketch.setDrawingRatio(0.5)
        } else {
            check(false, "경계선이 있다")
        }
        let canvas = sketch.drawingPanel?.canvas
        canvas?.commitStroke([NSPoint(x: 20, y: 20), NSPoint(x: 60, y: 40), NSPoint(x: 120, y: 30)])
        sketch.saveNow()
        let mdOfSketch = sketch.note.fileURL?.lastPathComponent ?? ""
        check(pngFiles().count == 1 && pngFiles().first == (mdOfSketch as NSString).deletingPathExtension + ".png",
              "그리면 노트 파일과 같은 이름의 PNG 가 생긴다: \(files())")
        // 화면 이동: 오른쪽으로 끌고(가운데 버튼과 같은 경로) 그 자리에 그으면 그림이 그만큼 넓어진다.
        if let canvas {
            let before = canvas.pngData().flatMap { NSImage(data: $0)?.size } ?? .zero
            // 앞 시험에서 그림판이 넓어졌다 돌아와 비트맵이 보이는 것보다 클 수 있으니, 그보다 멀리 옮긴다.
            canvas.pan(by: CGSize(width: -600, height: 0))
            check(canvas.offset.x == 600, "화면을 왼쪽으로 밀면 오른쪽 그림이 보인다: \(canvas.offset)")
            canvas.commitStroke([NSPoint(x: 100, y: 50), NSPoint(x: 140, y: 60)])
            let after = canvas.pngData().flatMap { NSImage(data: $0)?.size } ?? .zero
            check(after.width >= 740 && after.width > before.width, "움직인 자리에 그으면 그림이 그쪽으로 넓어진다 (\(before.width) → \(after.width))")
            canvas.pan(by: CGSize(width: 0, height: 300))
            canvas.commitStroke([NSPoint(x: 30, y: 10)])
            let upward = canvas.pngData().flatMap { NSImage(data: $0)?.size } ?? .zero
            check(upward.height > after.height + 200, "위쪽으로도 넓어진다 (\(after.height) → \(upward.height))")
            canvas.resetPan()
            check(canvas.offset == .zero, "0 키 자리로 돌아간다")
            // 굵기: 버튼 그림과 커서가 굵기에 따라 달라진다.
            let panel = sketch.drawingPanel
            panel?.setWidth(9)
            let thickCursor = CanvasView.brushCursor(diameter: canvas.strokeWidth, erasing: false).image.size.width
            panel?.setWidth(2)
            let thinCursor = CanvasView.brushCursor(diameter: canvas.strokeWidth, erasing: false).image.size.width
            check(thickCursor > thinCursor, "굵은 붓은 커서 동그라미도 크다 (\(thinCursor) / \(thickCursor))")
            canvas.isErasing = true
            check(canvas.strokeWidth == 2 * CanvasView.eraserScale, "지우개 커서는 지우는 폭만큼")
            panel?.setWidth(4)
            check(!canvas.isErasing && canvas.pen.width == 4, "굵기를 고르면 지우개가 꺼지고 그 굵기가 된다")
        }
        let pngData = canvas?.pngData()
        let pngSize = sketch.attachedDrawingURL.flatMap { NSImage(contentsOf: $0)?.size } ?? .zero
        check(pngSize.width >= half - 2 && pngSize.height > 50, "PNG 크기가 그림판 크기만 하다: \(pngSize)")
        check(canvas?.undoManager?.canUndo == true && canvas?.undoManager !== sketch.editorTextView.undoManager,
              "그림 실행 취소는 글 실행 취소와 따로 간다")
        center.reload()
        let sketchSummaries = center.summaries.filter { $0.url.lastPathComponent == mdOfSketch }
        check(sketchSummaries.count == 1 && sketchSummaries.first?.hasDrawing == true && !center.summaries.contains { $0.format == .drawing },
              "사이드바에는 노트 한 줄로만 보인다(그림 표시)")
        sketch.window?.close()
        check(files().contains(mdOfSketch) && pngFiles().count == 1, "글 없이 그림만 있어도 닫을 때 지우지 않는다: \(files())")

        center.reload()
        if let summary = center.summaries.first(where: { $0.url.lastPathComponent == mdOfSketch }) {
            check(summary.displayTitle == "그림", "글 없는 그림 노트는 '그림' 으로 보인다: \(summary.displayTitle)")
            center.open(summary, from: nil)
            let reopened = center.controller(for: summary.url)
            check(reopened?.isDrawingVisible == true && reopened?.drawingPanel?.canvas.hasContent == true, "다시 열면 패널이 열리고 그림이 보인다")
            center.rename(summary.url, to: "구상도")
            check(files().contains("구상도.md") && files().contains("구상도.png"), "제목을 바꾸면 그림 파일 이름도 같이 바뀐다: \(files())")
            if let url = reopened?.note.fileURL {
                center.trash(url)
                check(!files().contains("구상도.md") && pngFiles().isEmpty, "휴지통으로 보내면 그림도 같이 간다: \(files())")
            }
        } else {
            check(false, "그림을 붙인 노트가 목록에 있다")
        }

        // 18. 노트에 붙지 않은 PNG 는 따로 그림 창으로 연다.
        if let pngData {
            try? pngData.write(to: folder.appendingPathComponent("따로 있는 그림.png"))
        }
        center.reload()
        if let loose = center.summaries.first(where: { $0.format == .drawing }) {
            center.open(loose, from: nil)
            let window = center.drawingController(for: loose.url)
            check(window?.canvas.hasContent == true, "따로 있는 PNG 는 그림 창으로 열린다")
            window?.window?.close()
        } else {
            check(false, "따로 있는 PNG 가 목록에 보인다")
        }

        print(failures.isEmpty ? "SELFTEST PASSED" : "SELFTEST FAILED (\(failures.count))")
        exit(failures.isEmpty ? 0 : 1)
    }

    private static func findHandle(in view: NSView?) -> SplitHandleView? {
        guard let view else { return nil }
        if let handle = view as? SplitHandleView, !handle.isHidden { return handle }
        for sub in view.subviews { if let found = findHandle(in: sub) { return found } }
        return nil
    }

    /// 편집기의 글자 하나를 마우스로 누른 것처럼 한다.
    private static func click(_ editor: EditorTextView, at charIndex: Int) {
        guard let lm = editor.layoutManager, let tc = editor.textContainer, let window = editor.window else { return }
        lm.ensureLayout(for: tc)
        let glyph = lm.glyphIndexForCharacter(at: charIndex)
        var rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
        rect.origin.x += editor.textContainerOrigin.x
        rect.origin.y += editor.textContainerOrigin.y
        let point = editor.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        guard let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                             clickCount: 1, pressure: 1) else { return }
        editor.mouseDown(with: event)
    }
}
