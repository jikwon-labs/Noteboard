import AppKit
import NoteboardCore

/// 개발용: 실제 창과 NoteCenter 로 저장 흐름을 돌려 보고 결과를 출력한 뒤 끝낸다.
/// `NOTEBOARD_SELFTEST=1 Noteboard -storageFolder <빈 시험 폴더>` (scripts/selftest.sh)
enum SelfTest {
    static func run(app: AppDelegate) {
        let mode = ProcessInfo.processInfo.environment["NOTEBOARD_SELFTEST"]
        if let reason = refusal(mode) {
            print("SELFTEST 를 돌리지 않았다: \(reason)")
            exit(2)
        }
        switch mode {
        case "session-save": runSessionSave(app: app)
        case "session-restore": runSessionRestore(app: app)
        case "stability": runStability(app: app)
        default: runAll(app: app)
        }
    }

    /// 시험은 노트를 만들고, 덮어쓰고, 지운다. 사용자의 실제 노트 폴더에서 돌 여지가 조금이라도 있으면 그 까닭을 돌려준다.
    private static func refusal(_ mode: String?) -> String? {
        // 빈 값이면 앱이 기본 노트 폴더를 쓰므로 없는 것과 같다.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        guard let path = arguments["storageFolder"] as? String, !path.isEmpty else { return "-storageFolder <시험 폴더> 를 붙여야 한다" }
        // 앞 단계가 남긴 노트를 읽는 시험.
        if mode == "session-restore" { return nil }
        let folder = NoteCenter.shared.library.folder.path
        var info = stat()
        if lstat(folder, &info) != 0, errno == ENOENT { return nil }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return "폴더 안을 볼 수 없다 \(folder)" }
        return names.isEmpty ? nil : "빈 폴더가 아니다 \(folder)"
    }

    // MARK: - 껐다 켜기(프로세스 둘로 나눠 돌린다: 하나는 창을 열고 끄고, 다음 하나는 켜서 확인한다)

    private static let longText = (1...200).map { "\($0)번째 줄" }.joined(separator: "\n")

    /// 시험 창 자리. 기본 자리(화면 가운데)와 다르게 둔다.
    private static func sessionFrame(_ step: CGFloat) -> NSRect {
        let screen = NSScreen.screens.first?.visibleFrame ?? .zero
        return NSRect(x: screen.minX + 40 + step, y: screen.minY + 40 + step, width: 430, height: 310)
    }

    private static func runSessionSave(app: AppDelegate) {
        app.setUpForSnapshots()
        let center = NoteCenter.shared
        center.activatesApp = false
        Preferences.shared.lastSession = nil
        func write(_ text: String, in c: NoteWindowController) {
            c.editorTextView.insertText(text, replacementRange: NSRange(location: 0, length: 0))
        }
        // 뒤 창: 탭 넷(글, 묶음에 든 미리보기, 지워질 노트, 빈 탭). 빈 탭을 고른 채로 끈다.
        let a = center.newNote()
        a.window?.setFrame(sessionFrame(0), display: false)
        write(longText, in: a)
        a.editorTextView.setSelectedRange(NSRange(location: 500, length: 0))
        let b = center.newTab(in: a)
        write("# 묶음에 든 노트", in: b)
        b.toggleNotePreview(nil)
        let gone = center.newTab(in: a)
        write("지워질 노트", in: gone)
        if let set = a.tabSet {
            let g = set.addToNewGroup(b)
            set.rename(g, to: "배포")
            set.setColor(g, 5)
        }
        _ = center.newTab(in: a)
        a.setFloating(false)
        // 앞 창: 0.5초 자동 저장을 기다리지 않고 바로 끈다.
        let front = center.newNote()
        front.window?.setFrame(sessionFrame(120), display: false)
        write("방금 쓴 글", in: front)
        front.setDrawingPanel(visible: true)

        // 업데이트로 다시 켜질 때처럼 묻지 않고 진짜로 끈다.
        app.skipQuitConfirmation = true
        NSApp.terminate(nil)
    }

    private static func runSessionRestore(app: AppDelegate) {
        app.setUpForSnapshots()
        let center = NoteCenter.shared
        center.activatesApp = false
        var failed = false
        func check(_ ok: Bool, _ what: String) {
            print((ok ? "ok   " : "FAIL ") + what)
            if !ok { failed = true }
        }
        // 뜻밖의 경고 창이 뜨면 누를 사람이 없어 시험이 끝없이 멈춘다. 실패로 적고 넘어간다.
        NoteCenter.shared.ask = { message, detail, _ in check(false, "뜻밖의 경고: \(message) \(detail)"); return 0 }
        // 꺼져 있는 동안 노트 하나를 지운다.
        for note in center.library.list() where note.body == "지워질 노트" { try? FileManager.default.removeItem(at: note.url) }
        app.openFirstWindows(asLoginItem: false)
        func find(_ text: String) -> NoteWindowController? { center.controllers.first { $0.note.text == text } }
        let a = find(longText), b = find("# 묶음에 든 노트"), front = find("방금 쓴 글")
        check(center.controllers.count == 3 && a != nil && b != nil && front != nil,
              "다시 켜면 쓰던 노트만 열린다(빈 탭과 지운 노트는 빠진다): \(center.controllers.map(\.note.displayTitle))")
        check(front?.window?.frame == sessionFrame(120) && a?.window?.frame == sessionFrame(0), "창 자리와 크기가 그대로다")
        check(front?.isDrawingVisible == true && a?.isDrawingVisible == false, "열어 둔 그림판도 다시 열린다")
        check(center.tabSets.first?.selectedController === front && center.tabSets.count == 2, "앞에 있던 창이 앞에 온다")
        if let a, let b, let set = a.tabSet {
            check(set.controllers.count == 2 && set.controllers.first === a && b.tabSet === set, "탭 순서가 그대로다")
            let g = set.group(of: b)
            check(g.flatMap { set.strip.groups[$0] } == TabGroupInfo(name: "배포", color: 5), "묶음 이름과 색이 그대로다")
            check(a.tabStripView.tabs.count == 2, "탭 막대에도 그려진다")
            check(a.editorTextView.selectedRange().location == 500, "커서가 있던 자리에 온다")
            check(b.isPreviewing && !a.isPreviewing, "미리보기로 보던 노트는 미리보기로 열린다")
            check(!a.isFloating && !b.isFloating && front?.isFloating == Preferences.shared.newWindowsFloat, "항상 위에 상태가 그대로다")
            check([a, b].filter { $0.window?.isVisible == true }.count == 1 && set.selectedController?.window?.isVisible == true,
                  "창마다 고른 탭 하나만 보인다")
            set.select(a)
            a.window?.contentView?.layoutSubtreeIfNeeded()
            check(a.editorTextView.visibleRect.minY > 0, "긴 노트는 커서 자리로 스크롤돼 있다")
        }

        // 창을 다 닫고 끄면 다음에는 되살릴 창이 없다: 직접 켜면 새 노트, 로그인 때는 아무것도 안 뜬다.
        for c in center.controllers { c.window?.close() }
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        app.openFirstWindows(asLoginItem: true)
        check(center.controllers.isEmpty, "창을 다 닫고 껐으면 로그인 때 아무 창도 안 뜬다")
        app.openFirstWindows(asLoginItem: false)
        check(center.controllers.count == 1 && center.controllers.first?.note.isPristine == true, "창을 다 닫고 껐으면 직접 켤 때 새 노트가 뜬다")
        Preferences.shared.lastSession = nil
        print(failed ? "SELFTEST(껐다 켜기) FAILED" : "SELFTEST(껐다 켜기) PASSED")
        exit(failed ? 1 : 0)
    }

    private static func runAll(app: AppDelegate) {
        app.setUpForSnapshots()
        let center = NoteCenter.shared
        center.activatesApp = false
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            print((ok ? "ok   " : "FAIL ") + what)
            if !ok { failures.append(what) }
        }
        // 뜻밖의 경고 창이 뜨면 누를 사람이 없어 시험이 끝없이 멈춘다. 실패로 적고 넘어간다.
        NoteCenter.shared.ask = { message, detail, _ in check(false, "뜻밖의 경고: \(message) \(detail)"); return 0 }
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

        // 3-1. 번호 목록: Tab 으로 들어가면 a 부터, Shift+Tab 으로 나오면 위 번호를 잇는다.
        let list = center.newNote()
        func retypeAll(_ text: String) {
            list.editorTextView.selectAll(nil)
            list.editorTextView.insertText(text, replacementRange: list.editorTextView.selectedRange())
        }
        let tv = list.editorTextView
        tv.insertText("1. 안정성", replacementRange: NSRange(location: 0, length: 0))
        tv.insertNewline(nil)
        tv.insertTab(nil)
        tv.insertText("11월", replacementRange: tv.selectedRange())
        check(tv.string == "1. 안정성\n  a. 11월", "Tab 으로 들어간 번호는 a 부터: \(tv.string.debugDescription)")
        tv.insertNewline(nil)
        check(tv.string == "1. 안정성\n  a. 11월\n  b. ", "안쪽 단계에서 Enter 를 치면 다음 글자가 붙는다: \(tv.string.debugDescription)")
        tv.insertTab(nil)
        tv.insertText("첫 주", replacementRange: tv.selectedRange())
        tv.insertNewline(nil)
        tv.insertText("둘째 주", replacementRange: tv.selectedRange())
        check(tv.string == "1. 안정성\n  a. 11월\n    i. 첫 주\n    ii. 둘째 주", "세 번째 단계는 i. ii. 로 센다: \(tv.string.debugDescription)")
        tv.insertNewline(nil)
        tv.insertBacktab(nil)
        check(tv.string.hasSuffix("\n  b. "), "한 단계 나오면 a. b. 를 잇는다: \(tv.string.debugDescription)")
        retypeAll("1. 안정성\n  a. 11월\n  b. ")
        tv.insertBacktab(nil)
        tv.insertText("구매", replacementRange: tv.selectedRange())
        check(tv.string == "1. 안정성\n  a. 11월\n2. 구매", "Shift+Tab 으로 나온 번호는 위 번호를 잇는다: \(tv.string.debugDescription)")

        // 3-1-1. 1. 2. 3. 사이에 안쪽 줄을 직접 써넣어도 바깥 번호가 이어진다.
        func retype(_ text: String) {
            tv.selectAll(nil)
            tv.insertText(text, replacementRange: tv.selectedRange())
        }
        retype("1. 가\n2. 나\n3. 다")
        tv.setSelectedRange(NSRange(location: 4, length: 0))
        tv.insertNewline(nil)
        check(tv.string == "1. 가\n2. \n3. 나\n4. 다", "사이에서 Enter 를 치면 뒤 번호가 밀린다: \(tv.string.debugDescription)")
        for _ in 0..<3 { tv.deleteBackward(nil) }
        for ch in "  - 사이" { tv.insertText(String(ch), replacementRange: tv.selectedRange()) }
        check(tv.string == "1. 가\n  - 사이\n2. 나\n3. 다", "번호를 지우고 안쪽 줄을 직접 써도 바깥 번호가 돌아온다: \(tv.string.debugDescription)")
        check(tv.selectedRange().location == ("1. 가\n  - 사이" as NSString).length, "번호를 다시 매겨도 커서는 쓰던 자리에 있다")
        retype("1. 가\n2. 나\n3. 다")
        tv.setSelectedRange(NSRange(location: 5, length: 5))
        tv.insertText("", replacementRange: tv.selectedRange())
        check(tv.string == "1. 가\n2. 다", "가운데 항목을 지우면 번호가 당겨진다: \(tv.string.debugDescription)")

        // 3-1-2. 줄 번호를 누르면 그 줄 전체, 끌면 여러 줄을 고른다.
        retype("첫 줄\n둘째 줄\n셋째 줄\n넷째 줄")
        list.window?.layoutIfNeeded()
        if let ruler = tv.lineNumberRuler as? LineNumberRulerView, let lm = tv.layoutManager, let window = list.window {
            func rulerEvent(_ type: NSEvent.EventType, line: Int, shift: Bool = false) -> NSEvent {
                let ns = tv.string as NSString
                var start = 0
                for _ in 0..<line { start = NSMaxRange(ns.lineRange(for: NSRange(location: start, length: 0))) }
                let fragment = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: start), effectiveRange: nil)
                let inText = NSPoint(x: 0, y: fragment.midY + tv.textContainerOrigin.y)
                let point = NSPoint(x: ruler.convert(ruler.bounds, to: nil).midX, y: tv.convert(inText, to: nil).y)
                return NSEvent.mouseEvent(with: type, location: point, modifierFlags: shift ? [.shift] : [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                          clickCount: 1, pressure: 1)!
            }
            ruler.mouseDown(with: rulerEvent(.leftMouseDown, line: 1))
            ruler.mouseUp(with: rulerEvent(.leftMouseUp, line: 1))
            check(tv.selectedRange() == NSRange(location: 4, length: 5), "줄 번호를 누르면 그 줄 전체를 고른다: \(tv.selectedRange())")
            ruler.mouseDown(with: rulerEvent(.leftMouseDown, line: 2))
            ruler.mouseDragged(with: rulerEvent(.leftMouseDragged, line: 3))
            check(tv.selectedRange() == NSRange(location: 9, length: 9), "줄 번호를 아래로 끌면 여러 줄을 고른다: \(tv.selectedRange())")
            ruler.mouseDragged(with: rulerEvent(.leftMouseDragged, line: 0))
            ruler.mouseUp(with: rulerEvent(.leftMouseUp, line: 0))
            check(tv.selectedRange() == NSRange(location: 0, length: 14), "위로 끌면 시작한 줄까지 고른다: \(tv.selectedRange())")
            ruler.mouseDown(with: rulerEvent(.leftMouseDown, line: 3, shift: true))
            ruler.mouseUp(with: rulerEvent(.leftMouseUp, line: 3))
            check(tv.selectedRange() == NSRange(location: 0, length: 18), "⇧ 를 누르고 누르면 고른 곳을 그 줄까지 늘린다: \(tv.selectedRange())")
            check(ruler.clipsToBounds, "줄 번호는 자 밖(제목 표시줄)에 그려지지 않는다")

            // 3-1-4. 줄 번호를 ⌥ 와 함께 누르면 북마크. 글을 고치면 줄을 따라가고, 파일 속성에 저장된다.
            func optionClick(line: Int) {
                let plain = rulerEvent(.leftMouseDown, line: line)
                let event = NSEvent.mouseEvent(with: .leftMouseDown, location: plain.locationInWindow, modifierFlags: [.option],
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                               clickCount: 1, pressure: 1)!
                ruler.mouseDown(with: event)
                ruler.mouseUp(with: event)
            }
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            optionClick(line: 2)
            check(tv.bookmarks == [2] && tv.selectedRange().length == 0, "⌥ 를 누르고 줄 번호를 누르면 북마크가 붙는다(줄은 고르지 않는다): \(tv.bookmarks)")
            tv.insertText("맨 위 줄\n", replacementRange: NSRange(location: 0, length: 0))
            check(tv.bookmarks == [3], "위에 줄을 넣으면 북마크가 따라 내려간다: \(tv.bookmarks)")
            list.saveNow()
            if let url = list.note.fileURL {
                let library = NoteLibrary(folder: url.deletingLastPathComponent())
                check(library.bookmarks(for: url) == [3], "북마크가 파일 속성에 저장된다: \(library.bookmarks(for: url))")
                tv.insertText(" 더", replacementRange: NSRange(location: 0, length: 0))
                list.saveNow()
                check(library.bookmarks(for: url) == [3], "글을 저장해도 북마크가 남는다")
                optionClick(line: 0)
                check(library.bookmarks(for: url) == [0, 3], "북마크를 더 붙이면 바로 저장된다: \(library.bookmarks(for: url))")
                optionClick(line: 0)
                optionClick(line: 3)
                check(tv.bookmarks.isEmpty && library.bookmarks(for: url).isEmpty, "다시 누르면 북마크가 떨어진다")
            } else {
                check(false, "북마크 시험 노트가 저장된다")
            }
        } else {
            check(false, "줄 번호 자를 찾는다")
        }

        // 3-1-3. 목록 항목이 길어 줄이 넘어가면 둘째 줄이 내용 시작 자리에 맞춰진다.
        let long = String(repeating: "디자인 팀과 연락을 할 때 ", count: 8)
        retype("보통 줄 " + long + "\n  - " + long)
        list.window?.layoutIfNeeded()
        if let lm = tv.layoutManager, let tc = tv.textContainer {
            lm.ensureLayout(for: tc)
            let ns = tv.string as NSString
            let itemStart = ns.range(of: "\n  - ").location + 1
            func wrappedX(from start: Int) -> (first: CGFloat, wrapped: CGFloat, lines: Int) {
                let glyphs = lm.glyphRange(forCharacterRange: ns.paragraphRange(for: NSRange(location: start, length: 0)), actualCharacterRange: nil)
                var xs: [CGFloat] = []
                // 줄 조각마다 첫 글자가 놓인 자리.
                lm.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, _ in
                    xs.append(rect.minX + lm.location(forGlyphAt: range.location).x)
                }
                return (xs.first ?? 0, xs.dropFirst().first ?? -1, xs.count)
            }
            let plain = wrappedX(from: 0), item = wrappedX(from: itemStart)
            let contentX = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: itemStart + 4), effectiveRange: nil).minX
                + lm.location(forGlyphAt: lm.glyphIndexForCharacter(at: itemStart + 4)).x
            check(plain.lines > 1 && abs(plain.wrapped - plain.first) < 0.5, "보통 줄은 넘어가도 맨 앞에서 시작한다: \(plain)")
            check(item.lines > 1 && abs(item.wrapped - contentX) < 0.5 && item.wrapped > item.first + 10,
                  "목록 항목은 넘어간 줄이 내용 시작 자리에 맞는다: \(item) 내용 \(contentX)")
        }
        tv.undoManager?.removeAllActions()
        tv.selectAll(nil)
        tv.insertText("", replacementRange: tv.selectedRange())
        list.window?.close()
        check(files().count == 1, "번호 시험 노트는 비우고 닫으면 남지 않는다: \(files())")

        // 3-1-4. 글자를 칠 때 고친 문단만 다시 칠하고(긴 노트에서 느려지지 않게), 결과는 전체를 칠한 것과 같다.
        checkPartialRestyle(check)

        // 3-2. ⌘/ 단축키 보기: 메뉴에 있고, 누를 때마다 열고 닫는다.
        let guideItem = MainMenu.build().items.compactMap(\.submenu).flatMap(\.items)
            .first { $0.action == #selector(AppDelegate.showShortcuts(_:)) }
        check(guideItem?.keyEquivalent == "/" && guideItem?.keyEquivalentModifierMask == .command, "도움말 메뉴에 단축키 보기 ⌘/")
        app.showShortcuts(nil)
        check(ShortcutGuidePanel.shared.window.isVisible, "단축키 보기를 누르면 창이 뜬다")
        app.showShortcuts(nil)
        check(!ShortcutGuidePanel.shared.window.isVisible, "한 번 더 누르면 닫힌다")

        // 3-3. ⌘F 찾기 막대는 글 아래에 붙는다(위에 붙으면 열고 닫을 때마다 글이 밀린다).
        let finder = center.newNote()
        let findItem = NSMenuItem()
        findItem.tag = NSTextFinder.Action.showFindInterface.rawValue
        finder.editorTextView.performFindPanelAction(findItem)
        if let scroll = finder.editorTextView.enclosingScrollView, let bar = scroll.findBarView {
            scroll.layoutSubtreeIfNeeded()
            let barTop = scroll.convert(bar.frame, from: bar.superview).minY
            check(scroll.isFindBarVisible && barTop > scroll.bounds.midY,
                  "찾기 막대는 글 아래에 붙는다 (막대 위쪽 \(barTop), 높이 \(scroll.bounds.height))")
        } else {
            check(false, "⌘F 로 찾기 막대가 뜬다")
        }
        finder.window?.close()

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
        // 7-0. 글이 있는 창에서 다른 노트를 고르면 새 창이 아니라 그 창에 탭이 붙는다. "새 창에서 열기"는 따로 뜬 창.
        let tabFile = folder.appendingPathComponent("탭 시험.md")
        try? Data("탭으로 열릴 노트".utf8).write(to: tabFile)
        center.reload()
        if let summary = center.summaries.first(where: { $0.title == "탭 시험" }), let hostFrame = a.window?.frame {
            let before = center.controllers.count
            center.open(summary, from: a)
            let opened = center.controller(for: tabFile)
            check(center.controllers.count == before + 1 && opened != nil, "사이드바에서 고르면 노트가 하나 더 열린다")
            check(opened?.tabSet != nil && opened?.tabSet === a.tabSet && a.tabSet?.count == 2 && a.tabSet?.selectedController === opened,
                  "사이드바에서 고르면 지금 창에 탭으로 붙고 그 탭이 보인다")
            check(opened?.window?.frame == hostFrame && a.window?.isVisible == false, "새 탭은 같은 자리에 뜨고 원래 탭은 뒤로 간다")
            opened?.window?.close()
            check(a.tabSet?.count ?? 1 == 1 && a.window?.isVisible == true, "그 탭을 닫으면 원래 탭이 다시 보인다")

            center.open(summary, from: a, forceNewWindow: true)
            let separate = center.controller(for: tabFile)
            check(separate != nil && separate?.tabSet !== a.tabSet, "새 창에서 열기는 따로 뜬 창으로 연다")
            separate?.window?.close()
        } else {
            check(false, "탭 시험 노트가 목록에 있다")
        }
        try? FileManager.default.removeItem(at: tabFile)
        center.reload()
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

        // 사이드바 폭: 끌어서 바꾼 폭이 반영·저장되고, 범위를 넘으면 잘린다.
        let savedWidth = Preferences.shared.sidebarWidth
        b.setSidebar(visible: true)
        b.setSidebarWidth(250, save: true)
        b.window?.contentView?.layoutSubtreeIfNeeded()
        check(b.sidebarView.frame.width == 250 && Preferences.shared.sidebarWidth == 250, "사이드바 폭을 바꾸면 반영·저장된다: \(b.sidebarView.frame.width)")
        b.setSidebarWidth(40, save: false)
        check(b.sidebarWidth == WindowGeometry.sidebarWidthRange.lowerBound, "사이드바 폭은 최소 폭 아래로 줄지 않는다")
        b.setSidebar(visible: false)
        b.setSidebar(visible: true)
        check(b.sidebarWidth == 250, "다시 열면 저장한 폭으로 열린다")
        b.setSidebar(visible: false)
        b.window?.contentView?.layoutSubtreeIfNeeded()
        check((b.sidebarView.frame.maxX) <= 0, "닫으면 사이드바가 창 밖으로 빠진다: \(b.sidebarView.frame)")
        // 실제 마우스처럼 창에 눌러-끌기-떼기를 보내 폭이 바뀌는지(손잡이가 마우스를 받는지).
        b.setSidebarWidth(WindowGeometry.sidebarWidth, save: true)
        b.setSidebar(visible: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))   // 미끄러져 나오는 애니메이션이 끝날 때까지
        b.window?.contentView?.layoutSubtreeIfNeeded()
        if let window = b.window, let root = window.contentView {
            let edge = root.convert(NSPoint(x: b.sidebarView.frame.maxX - 2, y: b.sidebarView.frame.midY), to: nil)
            let hit = root.superview.flatMap { root.hitTest($0.convert(edge, from: nil)) }
            check(hit === b.sidebarView.resizeHandle, "사이드바 가장자리를 누르면 손잡이가 받는다 (받은 쪽: \(hit.map { String(describing: type(of: $0)) } ?? "없음"))")
            func mouse(_ type: NSEvent.EventType, dx: CGFloat) {
                if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: edge.x + dx, y: edge.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    window.sendEvent(e)
                }
            }
            mouse(.leftMouseDown, dx: 0)
            mouse(.leftMouseDragged, dx: 40)
            mouse(.leftMouseDragged, dx: 80)
            mouse(.leftMouseUp, dx: 80)
            root.layoutSubtreeIfNeeded()
            check(b.sidebarView.frame.width == WindowGeometry.sidebarWidth + 80 && Preferences.shared.sidebarWidth == WindowGeometry.sidebarWidth + 80,
                  "가장자리를 80 끌면 폭이 80 늘고 저장된다: \(b.sidebarView.frame.width)")
        }
        b.setSidebar(visible: false)
        Preferences.shared.sidebarWidth = savedWidth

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
        // 메뉴 동작은 실제 앱처럼 응답 체인(편집기 → 창 → 창 컨트롤러)으로 보낸다.
        // 창 등이 같은 이름의 동작을 갖고 있으면 컨트롤러까지 오지 않으니 그것도 잡는다.
        func sendThroughChain(_ selector: Selector, _ item: NSMenuItem, expect controller: NoteWindowController) {
            guard let window = controller.window else { return }
            var responder: NSResponder? = window.firstResponder
            var target: AnyObject?
            while let r = responder {
                if r.responds(to: selector) { target = r; break }
                responder = r.nextResponder
            }
            if target == nil, let delegate = window.delegate as AnyObject?, delegate.responds(to: selector) { target = delegate }
            check(target === controller, "\(item.title) 메뉴 동작이 창 컨트롤러에 닿는다 (받은 쪽: \(target.map { String(describing: type(of: $0)) } ?? "없음"))")
            _ = target?.perform(selector, with: item)
        }
        for (action, expectVisible) in [(ShortcutAction.toggleSidebar, true), (.togglePreview, true), (.toggleFloating, !b.isFloating)] {
            let shortcut = Preferences.shared.shortcut(action)
            guard let item = menuItem(for: shortcut), let selector = item.action else {
                check(false, "\(shortcut.display) 메뉴 항목이 있다")
                continue
            }
            sendThroughChain(selector, item, expect: b)
            let state: Bool
            switch action {
            case .toggleSidebar: state = b.isSidebarVisible
            case .togglePreview: state = b.isPreviewing
            default: state = b.isFloating
            }
            check(state == expectVisible, "\(shortcut.display) → \(item.title)")
            sendThroughChain(selector, item, expect: b)
        }

        // 7-3. ⌘D 는 그림판 패널을 열고 닫는다.
        if let item = menuItem(for: Shortcut(keyCode: 2, key: "d", command: true)), let selector = item.action {
            sendThroughChain(selector, item, expect: b)
            check(b.isDrawingVisible, "⌘D → \(item.title) 열기")
            sendThroughChain(selector, item, expect: b)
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
        // 창 기본 폭은 화면의 1/4 이라, 작은 화면에서는 글 최소 폭에 막혀 70% 까지 못 끈다. 넉넉한 폭에서 본다.
        if let window = sketch.window, window.frame.width < 520 {
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: 520, height: window.frame.height)), display: false)
            window.layoutIfNeeded()
        }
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
        if let canvas { checkCanvasUndo(canvas, check: check) }
        checkCanvasLimit(check: check)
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

        // 19. 탭: ⌘T 는 지금 창에 탭을 붙이고, 화면에는 고른 탭의 창 하나만 보인다.
        let host = center.newNote()
        host.editorTextView.insertText("탭 주인", replacementRange: NSRange(location: 0, length: 0))
        let menuForTabs = MainMenu.build()
        let allItems = menuForTabs.items.compactMap(\.submenu).flatMap(\.items)
        let newTabItem = allItems.first { $0.action == #selector(NoteWindowController.newNoteTab(_:)) }
        check(newTabItem?.keyEquivalent == "t" && newTabItem?.keyEquivalentModifierMask == [.command], "⌘T 메뉴 항목이 새 탭으로 이어진다")
        let numberItems = allItems.filter { $0.action == #selector(NoteWindowController.selectNoteTabByNumber(_:)) }
        check(numberItems.map(\.keyEquivalent) == (1...9).map(String.init) && numberItems.map(\.tag) == Array(1...9)
              && numberItems.allSatisfy { $0.keyEquivalentModifierMask == [.command] && $0.allowsKeyEquivalentWhenHidden },
              "⌘1~⌘9 메뉴 항목이 탭 번호로 이어진다")
        let tabCountBefore = center.controllers.count
        host.newNoteTab(newTabItem)
        let tab = center.controllers.last!
        tab.editorTextView.insertText("탭 손님", replacementRange: NSRange(location: 0, length: 0))
        check(center.controllers.count == tabCountBefore + 1, "새 탭을 열면 노트가 하나 늘어난다")
        check(host.tabSet != nil && host.tabSet === tab.tabSet && host.tabSet?.count == 2, "새 탭은 지금 창의 탭 묶음에 들어간다")
        check(tab.window?.isVisible == true && host.window?.isVisible == false, "화면에는 고른 탭(새 탭)의 창만 보인다")
        check(tab.window?.frame == host.window?.frame, "새 탭은 같은 자리·같은 크기")
        check(tab.tabStripView.tabs.map(\.title) == ["탭 주인", "탭 손님"] && tab.tabStripView.selected == 1,
              "탭 막대에 두 제목, 고른 탭은 두 번째: \(tab.tabStripView.tabs.map(\.title))")

        // 탭 막대에서 첫 탭을 누르면 그 노트가 같은 자리에 보이고 다른 탭은 내려간다.
        tab.window?.setFrame(NSRect(x: 300, y: 300, width: 500, height: 300), display: false)
        tab.tabStrip(tab.tabStripView, select: 0)
        check(host.window?.isVisible == true && tab.window?.isVisible == false, "탭을 누르면 그 노트로 바뀐다")
        check(host.window?.frame == NSRect(x: 300, y: 300, width: 500, height: 300), "바뀐 탭도 같은 자리·같은 크기")
        host.selectNextNoteTab(nil)
        check(tab.window?.isVisible == true && host.tabSet?.selectedController === tab, "⌃Tab 으로 다음 탭")
        tab.selectNextNoteTab(nil)
        check(host.tabSet?.selectedController === host, "마지막 탭에서 ⌃Tab 하면 첫 탭으로 돈다")
        func tabNumberItem(_ n: Int) -> NSMenuItem {
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.tag = n
            return item
        }
        host.selectNoteTabByNumber(tabNumberItem(2))
        check(host.tabSet?.selectedController === tab && tab.window?.isVisible == true, "⌘2 로 두 번째 탭")
        tab.selectNoteTabByNumber(tabNumberItem(1))
        check(host.tabSet?.selectedController === host && host.window?.isVisible == true, "⌘1 로 첫 탭")
        host.selectNoteTabByNumber(tabNumberItem(9))
        check(host.tabSet?.selectedController === tab, "⌘9 는 마지막 탭")
        tab.selectNoteTabByNumber(tabNumberItem(1))

        host.setFloating(!host.isFloating)
        check(tab.isFloating == host.isFloating, "항상 위에는 탭끼리 같이 바뀐다")
        // 사이드바는 노트 위에 겹쳐 열리므로(창 크기 그대로) 탭마다 따로다.
        let sharedFrame = host.window?.frame
        host.setSidebar(visible: true)
        check(!tab.isSidebarVisible && host.window?.frame == sharedFrame, "사이드바는 탭마다 따로 열리고 창 크기는 그대로다")
        host.setSidebar(visible: false)

        // 창이 가장 좁고 탭이 많아도 탭과 + 가 막대 밖(오른쪽 버튼 자리)으로 넘치지 않는다.
        var extra: [NoteWindowController] = []
        for n in 0..<4 {
            let t = center.newTab(in: host)
            t.editorTextView.insertText("좁은 창 시험 탭 \(n) 제목이 꽤 길다", replacementRange: NSRange(location: 0, length: 0))
            extra.append(t)
        }
        if let shown = host.tabSet?.selectedController, let w = shown.window {
            let normal = w.frame
            defer { w.setFrame(normal, display: false) }
            w.setContentSize(WindowGeometry.minimumSize)
            w.contentView?.layoutSubtreeIfNeeded()
            let strip = shown.tabStripView
            let rects = strip.layoutRects()
            let edges = rects.tabRects.values.map(\.maxX) + [rects.plusRect?.maxX ?? 0] + rects.chipRects.values.map(\.maxX)
            // 탭이 다 들어가거나, 너무 좁으면 고른 탭 하나만 보인다. 어느 쪽이든 막대 밖으로는 안 나간다.
            let fits = rects.tabRects.count == 6 || rects.order == [strip.selected]
            let tabsOK = fits && edges.allSatisfy { $0 <= strip.bounds.maxX + 0.5 }
            let overlap = rects.tabRects.values.contains { r in rects.plusRect.map { $0.intersects(r) } ?? false }
            check(tabsOK && !overlap, "좁은 창에 탭 6개여도 막대 안에 들어간다 (막대 \(Int(strip.bounds.width)), 끝 \(Int(edges.max() ?? 0)))")
        }
        for t in extra { t.editorTextView.selectAll(nil); t.editorTextView.insertText("", replacementRange: t.editorTextView.selectedRange()); t.window?.close() }
        host.tabSet?.select(host)

        // 탭 위를 누르면 제목 표시줄(창 끌기)이 아니라 탭 막대가 마우스를 받는다.
        if let shown = host.tabSet?.selectedController, let w = shown.window, let frameView = w.contentView?.superview {
            frameView.layoutSubtreeIfNeeded()
            let strip = shown.tabStripView
            if let first = strip.layoutRects().tabRects[0] {
                let inWindow = strip.convert(NSPoint(x: first.midX, y: first.midY), to: nil)
                let hitView = frameView.hitTest(frameView.convert(inWindow, from: nil))
                check(strip is NSControl && strip.responds(to: NSSelectorFromString("_opaqueRectForWindowMoveWhenInTitlebar")),
                      "탭 막대는 제목 표시줄 창 끌기에서 빠지는 컨트롤이다")
                check(hitView === strip, "탭을 누르면 탭 막대가 마우스를 받는다 (받은 것: \(hitView.map { String(describing: type(of: $0)) } ?? "없음"))")
            }
        }

        // 실제 마우스 흐름(누르기 → 끌기 → 떼기)으로 고르지 않은 탭을 끌면 순서가 바뀌고 창은 제자리다.
        if let set = host.tabSet, let shown = set.selectedController, let w = shown.window,
           let rects = Optional(shown.tabStripView.layoutRects()), let r0 = rects.tabRects[0], let r1 = rects.tabRects[1] {
            let strip = shown.tabStripView
            let frameBefore = w.frame
            let other = set.controllers[1]
            func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
                let p = strip.convert(NSPoint(x: x, y: y), to: nil)
                return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseDragged, r1.midX - 10, r1.midY), atStart: false)
            NSApp.postEvent(event(.leftMouseDragged, r0.minX + 2, r1.midY), atStart: false)
            NSApp.postEvent(event(.leftMouseUp, r0.minX + 2, r1.midY), atStart: false)
            w.sendEvent(event(.leftMouseDown, r1.midX, r1.midY))
            check(set.controllers.first === other, "끌어서 놓으면 탭 순서가 바뀐다 (r0 \(r0), r1 \(r1), 막대 \(strip.bounds.width), 순서 \(set.controllers.map(\.note.displayTitle)))")
            check(set.selectedController === other && other.window?.frame == frameBefore, "놓은 탭이 골라지고 창은 제자리다")
            // 같은 끌기에서 왼쪽으로 넘겼다가 다시 오른쪽으로 돌아오면 원래 순서.
            if let w2 = other.window, let rr = Optional(other.tabStripView.layoutRects()), let a0 = rr.tabRects[0], let a1 = rr.tabRects[1] {
                let s2 = other.tabStripView
                func ev(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                    let p = s2.convert(NSPoint(x: x, y: a0.midY), to: nil)
                    return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: w2.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                }
                let order = set.controllers.map(\.note.displayTitle)
                NSApp.postEvent(ev(.leftMouseDragged, a0.midX + 10), atStart: false)
                NSApp.postEvent(ev(.leftMouseDragged, a1.maxX - 2), atStart: false)
                NSApp.postEvent(ev(.leftMouseDragged, a0.minX + 2), atStart: false)
                NSApp.postEvent(ev(.leftMouseUp, a0.minX + 2), atStart: false)
                w2.sendEvent(ev(.leftMouseDown, a0.midX))
                check(set.controllers.map(\.note.displayTitle) == order, "오른쪽으로 끌었다가 다시 왼쪽으로 돌아오면 원래 순서: \(set.controllers.map(\.note.displayTitle))")
            }
            set.move(other, to: 1)
            set.select(set.controllers[0])
        }

        // 끌어서 묶음에 넣고 빼기(실제 마우스 흐름).
        if let set = host.tabSet {
            set.select(host)
            let g = set.addToNewGroup(host)
            set.rename(g, to: "끌기")
            func drag(in c: NoteWindowController, index: Int, to x: (TabStripView.Layout) -> CGFloat) {
                guard let w = c.window else { return }
                let strip = c.tabStripView
                strip.layoutSubtreeIfNeeded()
                let layout = strip.layoutRects()
                guard let r = layout.tabRects[index] else { check(false, "끌 탭 자리를 찾는다"); return }
                let target = x(layout)
                func ev(_ type: NSEvent.EventType, _ px: CGFloat) -> NSEvent {
                    let p = strip.convert(NSPoint(x: px, y: r.midY), to: nil)
                    return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                }
                let steps = 6
                for n in 1...steps { NSApp.postEvent(ev(.leftMouseDragged, r.midX + (target - r.midX) * CGFloat(n) / CGFloat(steps)), atStart: false) }
                NSApp.postEvent(ev(.leftMouseUp, target), atStart: false)
                w.sendEvent(ev(.leftMouseDown, r.midX))
            }
            // 손님 탭을 왼쪽 묶음(이름표 + 주인 탭) 위로 반쯤 끌어다 놓으면 묶음에 들어간다.
            drag(in: host, index: 1) { l in (l.tabRects[1]?.midX ?? 0) - (l.tabRects[1]?.width ?? 0) * 0.6 }
            check(set.group(of: tab) == g, "탭을 묶음 위로 끌어다 놓으면 묶음에 들어간다 (\(set.strip.groups.count)개 묶음, 순서 \(set.controllers.map(\.note.displayTitle)))")
            // 다시 막대 오른쪽 끝으로 끌어다 놓으면 묶음에서 빠진다.
            if let index = set.controllers.firstIndex(where: { $0 === tab }), let shown = set.selectedController {
                drag(in: shown, index: index) { l in (l.plusRect?.minX ?? 300) - 4 }
            }
            check(set.group(of: tab) == nil, "묶음 밖으로 끌어다 놓으면 묶음에서 빠진다")
            set.ungroup(g)
            if set.controllers.first !== host { set.move(host, to: 0) }
            set.select(host)
        }

        // 끌어서 순서 바꾸기(탭 막대가 부르는 동작).
        host.tabStrip(host.tabStripView, move: 0, to: 1)
        check(host.tabSet?.controllers.first === tab, "탭 순서를 바꿀 수 있다")
        host.tabStrip(host.tabStripView, move: 1, to: 0)

        let separate = center.newNote()
        separate.editorTextView.insertText("따로 뜬 창", replacementRange: NSRange(location: 0, length: 0))
        check(separate.tabSet?.count == 1 && separate.tabSet !== host.tabSet, "새 노트(⌥⇧N)는 탭이 아니라 따로 뜬 창이다")

        // 20. 오른쪽 클릭 메뉴와 묶음.
        let tabMenu = host.tabStrip(host.tabStripView, menuForTab: 1)
        let titles = tabMenu?.items.map(\.title) ?? []
        check(["새 묶음에 추가", "새 창으로 옮기기", "다른 탭 닫기"].allSatisfy(titles.contains), "탭 오른쪽 클릭 메뉴: \(titles)")
        if let set = host.tabSet {
            set.select(tab)
            let g = set.addToNewGroup(tab)
            set.rename(g, to: "배포")
            check(host.tabStripView.groups[g]?.name == "배포" && host.tabStripView.tabs[1].group == g, "새 묶음에 넣고 이름을 붙인다")
            let groupMenu = host.tabStrip(host.tabStripView, menuForGroup: g)?.items.map(\.title) ?? []
            check(groupMenu.contains("접기") && groupMenu.contains("묶음 풀기"), "묶음 이름표 오른쪽 클릭 메뉴: \(groupMenu)")
            host.tabStrip(host.tabStripView, toggleGroup: g)
            check(set.strip.groups[g]?.collapsed == true && set.selectedController === host && host.window?.isVisible == true && tab.window?.isVisible == false,
                  "묶음을 접으면 고른 탭이 묶음 밖으로 옮겨 가고 그 노트가 보인다")
            check(host.tabStripView.layoutRects().order == [0], "접힌 묶음의 탭은 막대에서 빠진다")
            set.select(tab)
            check(set.strip.groups[g]?.collapsed == false && tab.window?.isVisible == true, "접힌 묶음의 탭을 고르면 펴진다")
            set.ungroup(g)
            check(set.strip.groups.isEmpty, "묶음 풀기")
        }

        // 21. 메뉴바의 열린 노트 목록: 숨은 탭까지 다 있고, 고르면 그 탭이 앞에 온다.
        let openItems = StatusItemController.openNoteItems(app: app)
        let listed = openItems.filter { $0.action == #selector(AppDelegate.focusNote(_:)) }
        check(Set(listed.map(\.title)) == Set(center.controllers.map(\.note.displayTitle)) && listed.count == center.controllers.count,
              "메뉴바 목록에 열린 노트가 다 있다: \(listed.map(\.title))")
        check(openItems.contains { $0.action == #selector(AppDelegate.bringAllToFront(_:)) && $0.keyEquivalent == "m" && $0.keyEquivalentModifierMask == [.option, .shift] },
              "메뉴바 목록에 ⌥⇧M 노트 창 모두 앞으로가 있다")
        if let hostItem = listed.first(where: { ($0.representedObject as AnyObject?) === host }) {
            check(host.tabSet?.selectedController === tab, "고르기 전에는 손님 탭이 보인다")
            app.focusNote(hostItem)
            check(host.tabSet?.selectedController === host && host.window?.isVisible == true && tab.window?.isVisible == false,
                  "목록에서 숨은 탭을 고르면 그 탭이 앞에 온다")
        } else {
            check(false, "메뉴바 목록에서 탭 주인 노트를 찾는다")
        }

        // 22. 모두 앞으로: 핀을 끄고 숨겨진 창도 다시 보인다. 탭 묶음은 고른 탭 하나만.
        separate.setFloating(false)
        separate.window?.orderOut(nil)
        center.bringAllToFront()
        check(separate.window?.isVisible == true, "모두 앞으로 하면 숨었던 창이 다시 보인다")
        check(host.window?.isVisible == true && tab.window?.isVisible == false, "모두 앞으로 해도 숨은 탭은 그대로 숨어 있다")

        // 23. 새 창으로 옮기기, 모든 창 합치기.
        host.tabSet?.detach(tab)
        check(tab.tabSet !== host.tabSet && tab.tabSet?.count == 1 && host.tabSet?.count == 1, "탭을 새 창으로 옮긴다")
        check(tab.window?.isVisible == true && host.window?.isVisible == true, "옮긴 뒤에는 두 창 다 보인다")
        host.mergeAllNoteWindows(nil)
        let merged = center.controllers.allSatisfy { $0.tabSet === host.tabSet }
        let visibleCount = center.controllers.filter { $0.window?.isVisible == true }.count
        check(merged && host.tabSet?.count == center.controllers.count, "모든 창을 탭으로 합친다 (\(host.tabSet?.count ?? 0)/\(center.controllers.count))")
        check(visibleCount == 1, "합친 뒤에는 창 하나만 보인다 (\(visibleCount))")

        // 24. 고른 탭을 닫으면 옆 탭이 같은 자리에 보이고, 그 노트만 닫힌다.
        host.tabSet?.select(tab)
        let closingFrame = tab.window?.frame
        tab.window?.close()
        let shownAfter = host.tabSet?.selectedController
        check(!center.controllers.contains { $0 === tab } && shownAfter?.window?.isVisible == true && shownAfter?.window?.frame == closingFrame,
              "고른 탭을 닫으면 옆 탭이 같은 자리에 보인다")
        for c in center.controllers where c !== b {
            c.editorTextView.selectAll(nil)
            c.editorTextView.insertText("", replacementRange: c.editorTextView.selectedRange())
        }
        for c in center.controllers { c.window?.close() }
        check(center.controllers.isEmpty, "탭을 다 닫으면 남는 창이 없다")

        print(failures.isEmpty ? "SELFTEST PASSED" : "SELFTEST FAILED (\(failures.count))")
        exit(failures.isEmpty ? 0 : 1)
    }

    private static func checkPartialRestyle(_ check: (Bool, String) -> Void) {
        let c = NoteCenter.shared.newNote()
        let tv = c.editorTextView
        guard let storage = tv.textStorage, let styler = storage.delegate as? MarkdownStyler,
              let lm = tv.layoutManager, let tc = tv.textContainer else { return check(false, "꾸밈 시험 노트를 연다") }
        /// 같은 글을 처음부터 전체 칠한 것과 글꼴·색·문단 모양이 같은지.
        func matchesFullStyle() -> Bool {
            let fresh = NSTextStorage(string: storage.string)
            let full = MarkdownStyler()
            full.format = styler.format
            full.fontSize = styler.fontSize
            full.restyle(fresh)
            return NSAttributedString(attributedString: storage).isEqual(to: NSAttributedString(attributedString: fresh))
        }
        let sample = "# 제목\n보통 글 **굵게** `코드`\n- [ ] 할 일\n  - 안쪽 항목 #태그\n1. 하나\n2. 둘\n> 인용\n```\nlet a = 1\n```\n끝 줄\n"
        tv.insertText(String(repeating: sample, count: 30), replacementRange: NSRange(location: 0, length: 0))
        let end = NSRange(location: storage.length, length: 0)
        tv.insertText("가", replacementRange: end)
        check(styler.lastStyledRange == NSRange(location: end.location, length: 1),
              "긴 노트 끝에 글자를 치면 그 줄만 다시 칠한다: \(styler.lastStyledRange) / \(storage.length)")

        let middle = (storage.string as NSString).range(of: "글 **굵게**").location
        tv.insertText("가", replacementRange: NSRange(location: middle, length: 0))
        let paragraph = (storage.string as NSString).paragraphRange(for: NSRange(location: middle, length: 0))
        check(styler.lastStyledRange == paragraph,
              "위쪽 문단 가운데에 글자를 치면 그 문단만 다시 칠한다: \(styler.lastStyledRange) / \(paragraph)")
        check(lm.firstUnlaidCharacterIndex() == storage.length, "그 아래 줄들의 자리는 다시 계산하지 않는다")

        // 한글 조합: 조합 중에는 미루고, 글자가 정해지면 칠한다. 조합만 끝낸 뒤 다른 줄을 고쳐도 빠지지 않는다.
        let none = NSRange(location: NSNotFound, length: 0)
        tv.setSelectedRange(NSRange(location: 1, length: 0))
        tv.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
        tv.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
        tv.insertText("한", replacementRange: none)
        check(matchesFullStyle(), "한글을 조합해 넣은 뒤 꾸밈이 맞다")
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
        tv.unmarkText()
        tv.insertText("나", replacementRange: NSRange(location: storage.length, length: 0))
        check(matchesFullStyle(), "조합만 끝내고 다른 줄을 고쳐도 꾸밈이 맞다")

        tv.selectAll(nil)
        tv.insertText(String(repeating: sample, count: 3), replacementRange: tv.selectedRange())
        let pieces = ["가", " ", "\n", "```", "`", "~~~\n", "# ", "- [x] ", "  ", "3. ", "> ", "**", "#태그 ", "😀", "```\n코드\n```\n", ""]
        var seed: UInt64 = 11
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        var wrongAt: Int?
        for step in 0..<300 where wrongAt == nil {
            let ns = storage.string as NSString
            let at = random(ns.length + 1)
            let range = ns.rangeOfComposedCharacterSequences(for: NSRange(location: at, length: random(3) == 0 ? min(random(15), ns.length - at) : 0))
            tv.setSelectedRange(range)
            tv.apply(TextEdit(range: range, replacement: pieces[random(pieces.count)]))
            if step % 10 == 9 { tv.undoManager?.undo() }
            if !matchesFullStyle() { wrongAt = step }
        }
        check(wrongAt == nil, "아무렇게나 300번 고치고 실행 취소해도 전체를 칠한 것과 꾸밈이 같다\(wrongAt.map { " (\($0)번째에서 다름)" } ?? "")")

        // 줄 자리도 처음부터 다시 계산한 것과 같다.
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        lm.invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
        lm.ensureLayout(for: tc)
        check(abs(lm.usedRect(for: tc).height - used.height) < 0.5, "글 높이가 처음부터 다시 계산한 것과 같다")

        tv.undoManager?.removeAllActions()
        tv.selectAll(nil)
        tv.insertText("", replacementRange: tv.selectedRange())
        c.window?.close()
    }

    /// 실행 취소는 바뀐 네모만 들고 있다가 되돌린다. 되돌린 그림과 다시 실행한 그림이 그때 그림과 픽셀까지 같아야 한다.
    private static func checkCanvasUndo(_ canvas: CanvasView, check: (Bool, String) -> Void) {
        func pixels() -> Data? {
            canvas.pngData().flatMap { NSBitmapImageRep(data: $0) }.flatMap { rep in
                rep.bitmapData.map { Data(bytes: $0, count: rep.bytesPerRow * rep.pixelsHigh) }
            }
        }
        guard let undo = canvas.undoManager else { check(false, "그림판에 실행 취소가 있다"); return }
        // 이벤트 하나로 묶이지 않게 동작마다 따로 묶는다.
        undo.groupsByEvent = false
        while undo.groupingLevel > 0 { undo.endUndoGrouping() }
        defer { undo.groupsByEvent = true }
        let steps: [() -> Void] = [
            { canvas.commitStroke([NSPoint(x: 30, y: 60), NSPoint(x: 90, y: 90), NSPoint(x: 150, y: 20)]) },
            { canvas.commitStroke([NSPoint(x: 80, y: 40)]) },
            { canvas.isErasing = true; canvas.commitStroke([NSPoint(x: 20, y: 40), NSPoint(x: 140, y: 60)]); canvas.isErasing = false },
            { canvas.pan(by: CGSize(width: -900, height: 200)); canvas.commitStroke([NSPoint(x: 50, y: 50), NSPoint(x: 70, y: 90)]); canvas.resetPan() },
            { canvas.clear() },
            { canvas.commitStroke([NSPoint(x: 10, y: 10), NSPoint(x: 60, y: 10)]) },
        ]
        var states = [pixels()]
        for step in steps {
            undo.beginUndoGrouping(); step(); undo.endUndoGrouping()
            states.append(pixels())
        }
        check(zip(states, states.dropFirst()).allSatisfy { $0 != $1 }, "그리고 지울 때마다 그림이 바뀐다")
        var same = true
        for n in (0..<steps.count).reversed() { undo.undo(); same = same && pixels() == states[n] }
        check(same, "실행 취소하면 그 전 그림과 픽셀까지 같다")
        same = true
        for n in 1...steps.count { undo.redo(); same = same && pixels() == states[n] }
        check(same, "다시 실행하면 그 뒤 그림과 픽셀까지 같다")
        for _ in steps { undo.undo() }
    }

    /// 화면을 멀리 옮겨 가며 그려도 비트맵이 메모리를 다 쓸 만큼 커지지 않고, 처음 자리로 돌아올 수 있다.
    private static func checkCanvasLimit(check: (Bool, String) -> Void) {
        let canvas = CanvasView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let line = [NSPoint(x: 10, y: 10), NSPoint(x: 500, y: 300)]
        canvas.commitStroke(line)
        for _ in 0..<60 {
            canvas.pan(by: CGSize(width: -900, height: 700))
            canvas.commitStroke(line)
        }
        let size = canvas.pngData().flatMap { NSBitmapImageRep(data: $0) }.map { CGFloat($0.pixelsWide) * CGFloat($0.pixelsHigh) } ?? 0
        check(size > 0 && size <= CanvasView.maxPixels * 1.01, "멀리 옮겨 가며 그려도 그림 크기에 한도가 있다: \(Int(size))px")
        let far = canvas.offset
        canvas.pan(by: CGSize(width: 900, height: -700))
        check(far != .zero && canvas.offset != far, "한도에 닿아도 되돌아올 수 있다: \(far) → \(canvas.offset)")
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
