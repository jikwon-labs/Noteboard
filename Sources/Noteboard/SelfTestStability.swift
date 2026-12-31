import AppKit
import WebKit
import NoteboardCore

/// 개발용: 저장이 실패하거나, 다른 프로그램이 파일을 건드리거나, 아무렇게나 조작해도 글을 잃거나 죽지 않는지 본다.
/// `NOTEBOARD_SELFTEST=stability Noteboard -storageFolder <빈 시험 폴더>` (scripts/selftest.sh)
extension SelfTest {
    static func runStability(app: AppDelegate) {
        app.setUpForSnapshots()
        let center = NoteCenter.shared
        center.activatesApp = false
        let fm = FileManager.default
        let folder = center.library.folder
        let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let storedFolder = UserDefaults.standard.persistentDomain(forName: domain)?["storageFolder"]
        func restoreStorageFolder() {
            if let storedFolder { UserDefaults.standard.set(storedFolder, forKey: "storageFolder") } else { UserDefaults.standard.removeObject(forKey: "storageFolder") }
        }
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print((ok ? "ok   " : "FAIL ") + what)
            if !ok { failures += 1 }
        }
        /// 경고 창 대신: 뜬 문구를 적어 두고 정해 둔 단추를 누른 것으로 한다.
        var alerts: [String] = []
        var answer = 0
        center.ask = { message, _, _ in alerts.append(message); return answer }

        func url(_ name: String) -> URL { folder.appendingPathComponent(name) }
        func put(_ text: String, _ name: String) { try? Data(text.utf8).write(to: url(name)) }
        func text(_ name: String) -> String? { try? center.library.read(url(name)) }
        func files() -> [String] { ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
        func type(_ s: String, _ c: NoteWindowController, at: Int? = nil) {
            c.editorTextView.insertText(s, replacementRange: NSRange(location: at ?? (c.editorTextView.string as NSString).length, length: 0))
        }
        func open(_ name: String) -> NoteWindowController {
            center.reload()
            center.open(center.summaries.first { $0.url.lastPathComponent == name }!, from: nil)
            return center.controller(for: url(name))!
        }
        func lock(_ name: String, _ on: Bool) { chflags(url(name).path, on ? UInt32(UF_IMMUTABLE) : 0) }
        func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        /// 앞 시험의 창과 파일을 치운다.
        func reset() {
            alerts = []
            answer = 0
            chmod(folder.path, 0o755)
            for c in center.controllers { c.discardAndClose() }
            for d in center.drawingControllers { d.discardAndClose() }
            for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] { lock(name, false); try? fm.removeItem(at: url(name)) }
            try? center.library.ensureFolder()
            center.reload()
        }
        func png(_ color: NSColor, _ side: Int = 40) -> Data {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            color.setFill()
            NSRect(x: 0, y: 0, width: side, height: side).fill()
            NSGraphicsContext.restoreGraphicsState()
            return rep.representation(using: .png, properties: [:])!
        }
        /// 그림판 왼쪽 위 픽셀이 붉은지.
        func isRed(_ canvas: CanvasView?) -> Bool {
            guard let data = canvas?.pngData(), let c = NSBitmapImageRep(data: data)?.colorAt(x: 5, y: 5) else { return false }
            return c.redComponent > 0.8 && c.blueComponent < 0.3
        }
        let line = [NSPoint(x: 10, y: 10), NSPoint(x: 60, y: 60)]

        // MARK: 저장 실패
        do {
            let c = center.newNote()
            type("처음 글", c)
            c.saveNow()
            let path = c.note.fileURL!
            try? fm.removeItem(at: folder)
            type(" 폴더가 지워진 뒤", c)
            c.saveNow()
            check((try? center.library.read(path)) == "처음 글 폴더가 지워진 뒤", "저장 폴더가 지워졌으면 다시 만들어 저장한다")
        }
        reset()
        do {
            let c = center.newNote()
            type("쓰기 막힌 폴더", c)
            chmod(folder.path, 0o500)
            c.window?.performClose(nil)
            check(center.controllers.contains { $0 === c } && alerts.count == 1, "저장이 안 되면 창을 닫지 않고 알린다: \(alerts)")
            c.closeUnlessUnsaved()
            check(center.controllers.contains { $0 === c }, "탭 닫기에서도 저장이 안 되면 닫지 않는다")
            app.skipQuitConfirmation = true
            check(app.applicationShouldTerminate(NSApp) == .terminateCancel, "저장 못 한 글이 있으면 앱을 끄지 않고 묻는다")
            chmod(folder.path, 0o755)
            app.skipQuitConfirmation = true
            check(app.applicationShouldTerminate(NSApp) == .terminateNow, "저장이 되면 그대로 끈다")
            check(files().count == 1 && text(files()[0]) == "쓰기 막힌 폴더", "막힌 게 풀리면 저장된다: \(files())")
            type(" 더", c)
            chmod(folder.path, 0o500)
            answer = 1
            c.window?.performClose(nil)
            check(!center.controllers.contains { $0 === c }, "저장하지 않고 닫기를 고르면 닫힌다")
        }
        reset()
        do {
            let c = center.newNote()
            c.setDrawingPanel(visible: true)
            type("그림 노트", c)
            c.saveNow()
            chmod(folder.path, 0o500)
            c.drawingPanel?.canvas.commitStroke(line)
            c.window?.performClose(nil)
            check(center.controllers.contains { $0 === c }, "그림을 저장하지 못했을 때도 창을 닫지 않는다")
            chmod(folder.path, 0o755)
            c.window?.performClose(nil)
            check(files().contains { $0.hasSuffix(".png") } && !center.controllers.contains { $0 === c }, "풀리면 그림이 저장되고 닫힌다: \(files())")
        }
        reset()

        // MARK: 그림 파일
        do {
            put("글", "깨진.md")
            put("그림이 아니다", "깨진.png")
            let c = open("깨진.md")
            c.setDrawingPanel(visible: true)
            c.drawingPanel?.canvas.commitStroke(line)
            c.saveNow()
            check(text("깨진.png") == "그림이 아니다", "읽지 못한 그림 위에 덮어쓰지 않는다")
            put("이것도 아니다", "혼자.png")
            center.reload()
            center.open(center.summaries.first { $0.url.lastPathComponent == "혼자.png" }!, from: nil)
            let d = center.drawingController(for: url("혼자.png"))
            d?.canvas.commitStroke(line)
            d?.saveNow()
            check(text("혼자.png") == "이것도 아니다", "그림 창에서도 읽지 못한 그림을 덮어쓰지 않는다")
        }
        reset()
        do {
            put("글", "그림.md")
            try? png(.blue).write(to: url("그림.png"))
            let c = open("그림.md")
            c.setDrawingPanel(visible: true)
            check(!isRed(c.drawingPanel?.canvas), "처음 그림은 파랑")
            c.setDrawingPanel(visible: false)
            Thread.sleep(forTimeInterval: 0.02)
            try? png(.red).write(to: url("그림.png"))
            c.setDrawingPanel(visible: true)
            check(isRed(c.drawingPanel?.canvas), "그림판을 닫아 둔 동안 밖에서 바뀐 그림을 다시 읽는다")
        }
        reset()

        do {
            // 권한이 없어 읽지는 못하지만, 폴더에 쓸 수 있으면 덮어쓰기는 되는 파일.
            put("글", "막힌.md")
            let red = png(.red)
            try? red.write(to: url("막힌.png"))
            try? red.write(to: url("막힌 그림.png"))
            chmod(url("막힌.png").path, 0)
            chmod(url("막힌 그림.png").path, 0)
            let c = open("막힌.md")
            c.setDrawingPanel(visible: true)
            c.drawingPanel?.canvas.commitStroke(line)
            c.saveNow()
            center.open(center.summaries.first { $0.url.lastPathComponent == "막힌 그림.png" }!, from: nil)
            let d = center.drawingController(for: url("막힌 그림.png"))
            d?.canvas.commitStroke(line)
            d?.saveNow()
            chmod(url("막힌.png").path, 0o644)
            chmod(url("막힌 그림.png").path, 0o644)
            check((try? Data(contentsOf: url("막힌.png"))) == red, "읽을 권한이 없는 그림을 덮어쓰지 않는다")
            check((try? Data(contentsOf: url("막힌 그림.png"))) == red, "그림 창에서도 읽을 권한이 없는 그림을 덮어쓰지 않는다")
            c.checkExternalChange()
            d?.checkExternalChange()
            check(isRed(c.drawingPanel?.canvas) && isRed(d?.canvas), "읽을 수 있게 되면 그림을 다시 읽는다")
        }
        reset()
        do {
            // 읽지 못하던 그림을 폴더 밖으로 뺐다가, 읽을 수 있게 고쳐 그대로(수정 시각도 같게) 되돌려 놓을 때.
            let red = png(.red), names = ["옮긴.png", "옮긴 그림.png"]
            let away = folder.deletingLastPathComponent().appendingPathComponent("밖-\(UUID().uuidString)")
            try? fm.createDirectory(at: away, withIntermediateDirectories: true)
            put("글", "옮긴.md")
            for name in names { try? red.write(to: url(name)); chmod(url(name).path, 0) }
            let c = open("옮긴.md")
            c.setDrawingPanel(visible: true)
            center.open(center.summaries.first { $0.url.lastPathComponent == "옮긴 그림.png" }!, from: nil)
            let d = center.drawingController(for: url("옮긴 그림.png"))
            func look() { c.checkExternalChange(); d?.checkExternalChange() }
            look()
            for name in names { try? fm.moveItem(at: url(name), to: away.appendingPathComponent(name)) }
            look()
            for name in names { chmod(away.appendingPathComponent(name).path, 0o644); try? fm.moveItem(at: away.appendingPathComponent(name), to: url(name)) }
            look()
            check(isRed(c.drawingPanel?.canvas) && isRed(d?.canvas), "뺐다가 되돌려 놓은 그림을 다시 읽는다")
            try? fm.removeItem(at: away)
        }
        reset()
        do {
            // 이미 보고 있던 그림을 밖에서 바꿨는데 읽을 수 없을 때.
            let blue = png(.blue), red = png(.red)
            put("글", "바뀐.md")
            try? blue.write(to: url("바뀐.png"))
            try? blue.write(to: url("바뀐 그림.png"))
            let c = open("바뀐.md")
            c.setDrawingPanel(visible: true)
            center.open(center.summaries.first { $0.url.lastPathComponent == "바뀐 그림.png" }!, from: nil)
            let d = center.drawingController(for: url("바뀐 그림.png"))
            c.drawingPanel?.canvas.commitStroke(line)
            d?.canvas.commitStroke(line)
            c.saveNow()
            d?.saveNow()
            Thread.sleep(forTimeInterval: 0.02)
            for name in ["바뀐.png", "바뀐 그림.png"] { try? red.write(to: url(name)); chmod(url(name).path, 0) }
            c.checkExternalChange()
            d?.checkExternalChange()
            for canvas in [c.drawingPanel?.canvas, d?.canvas] {
                canvas?.commitStroke(line)
                canvas?.undo(nil)
                canvas?.undoManager?.undo()
                canvas?.clear()
            }
            c.saveNow()
            d?.saveNow()
            for name in ["바뀐.png", "바뀐 그림.png"] { chmod(url(name).path, 0o644) }
            check((try? Data(contentsOf: url("바뀐.png"))) == red, "보고 있던 그림도 밖에서 바뀐 것을 못 읽었으면 덮어쓰지 않는다")
            check((try? Data(contentsOf: url("바뀐 그림.png"))) == red, "그림 창에서도 바뀐 것을 못 읽었으면 덮어쓰지 않는다")
            c.checkExternalChange()
            d?.checkExternalChange()
            check(isRed(c.drawingPanel?.canvas) && isRed(d?.canvas), "읽을 수 있게 되면 바뀐 그림을 보여 준다")
            c.drawingPanel?.canvas.commitStroke(line)
            c.saveNow()
            check((try? Data(contentsOf: url("바뀐.png"))) != red, "다시 읽은 뒤에는 그리고 저장할 수 있다")
            for name in ["바뀐.png", "바뀐 그림.png"] { try? Data("깨짐".utf8).write(to: url(name)) }
            c.checkExternalChange()
            d?.checkExternalChange()
            // 폴더를 볼 수 없을 뿐인데 파일이 없어진 것으로 여기면 안 된다.
            chmod(folder.path, 0)
            c.checkExternalChange()
            d?.checkExternalChange()
            chmod(folder.path, 0o755)
            c.drawingPanel?.canvas.commitStroke(line)
            d?.canvas.commitStroke(line)
            c.saveNow()
            d?.saveNow()
            check(text("바뀐.png") == "깨짐" && text("바뀐 그림.png") == "깨짐", "폴더를 잠깐 볼 수 없어도 읽지 못한 그림을 계속 지킨다")
            for name in ["바뀐.png", "바뀐 그림.png"] { try? fm.removeItem(at: url(name)) }
            c.checkExternalChange()
            d?.checkExternalChange()
            check(isRed(c.drawingPanel?.canvas) && isRed(d?.canvas), "읽지 못하던 파일이 없어져도 보이던 그림은 남는다")
            c.drawingPanel?.canvas.commitStroke(line)
            d?.canvas.commitStroke(line)
            c.saveNow()
            d?.saveNow()
            check(files().contains("바뀐.png") && files().contains("바뀐 그림.png"), "그 뒤에는 다시 그리고 저장할 수 있다: \(files())")
        }
        reset()
        do {
            put("글", "붙은 그림.md")
            let red = png(.red)
            try? red.write(to: url("붙은 그림.png"))
            let blank = center.newNote()
            blank.setDrawingPanel(visible: true)
            blank.drawingPanel?.canvas.commitStroke(line)
            blank.drawingPanel?.canvas.undoManager?.undo()
            center.reload()
            center.open(center.summaries.first { $0.title == "붙은 그림" }!, from: blank)
            let c = center.controller(for: url("붙은 그림.md"))
            check(isRed(c?.drawingPanel?.canvas), "그렸다 되돌린 빈 창에 연 노트도 붙은 그림을 읽는다")
            c?.saveNow()
            check((try? Data(contentsOf: url("붙은 그림.png"))) == red, "그 뒤 저장해도 붙은 그림이 그대로다")
        }
        reset()
        do {
            put("글", "다른 글.md")
            let blank = center.newNote()
            blank.setDrawingPanel(visible: true)
            chmod(folder.path, 0o500)
            blank.drawingPanel?.canvas.commitStroke(line)
            center.reload()
            center.open(center.summaries.first { $0.title == "다른 글" }!, from: blank)
            check(center.controllers.contains { $0 === blank } && blank.note.fileURL == nil && blank.drawingPanel?.canvas.hasContent == true,
                  "저장하지 못한 그림이 있는 창에는 다른 노트를 덮어 열지 않는다")
            chmod(folder.path, 0o755)
        }
        reset()

        // MARK: 이름
        do {
            let family = String(repeating: "👨‍👩‍👧‍👦", count: 60), loose = String(repeating: "각", count: 120).decomposedStringWithCanonicalMapping
            for (what, title) in [("한글 120자", String(repeating: "긴", count: 120)), ("풀어 쓴 한글", loose), ("묶음 이모지", family)] {
                let c = center.newNote()
                type("긴 제목", c)
                c.saveNow()
                center.rename(c.note.fileURL!, to: title)
                check(alerts.isEmpty && !c.note.title.isEmpty && fm.fileExists(atPath: c.note.fileURL!.path), "\(what) 제목으로 바꿀 수 있다: \(alerts)")
                alerts = []
            }
        }
        reset()
        do {
            put("가", "이름.md")
            put("나", "이름.txt")
            let c = open("이름.md")
            c.toggleNoteFormat(nil)
            check(c.note.fileURL?.lastPathComponent == "이름 (2).txt" && c.note.title == "이름 (2)" && text("이름.txt") == "나",
                  "포맷을 바꿔 이름이 겹치면 제목도 새 파일 이름을 따른다: \(c.note.title)")
            lock("이름 (2).txt", true)
            c.toggleNoteFormat(nil)
            check(c.note.format == .plainText && alerts.count == 1, "포맷을 못 바꾸면 원래 포맷으로 둔다: \(c.note.format)")
        }
        reset()

        // MARK: 다른 프로그램이 같이 고칠 때
        do {
            put("원래 글", "같이.md")
            let c = open("같이.md")
            type(" 여기서 고침", c)
            Thread.sleep(forTimeInterval: 0.02)
            put("밖에서 고침", "같이.md")
            c.saveNow()
            let all = files().compactMap(text)
            check(all.contains("원래 글 여기서 고침") && all.contains("밖에서 고침"), "양쪽에서 고치면 둘 다 남긴다: \(files())")
            type("!", c)
            c.saveNow()
            check(files().count == 2, "그 뒤 저장에서 사본이 또 생기지 않는다: \(files())")
        }
        reset()
        do {
            put("가나다라마바사", "되돌리기.md")
            let c = open("되돌리기.md")
            type("아자차카타파하", c)
            c.saveNow()
            Thread.sleep(forTimeInterval: 0.02)
            put("짧", "되돌리기.md")
            c.checkExternalChange()
            check(c.editorTextView.string == "짧", "밖에서 바뀐 글을 읽는다")
            c.editorTextView.undoManager?.undo()
            c.editorTextView.undoManager?.redo()
            check(c.editorTextView.string == "짧", "밖에서 바뀐 뒤 실행 취소해도 옛 글과 엉키지 않는다: \(c.editorTextView.string)")
            let blank = center.newNote()
            type("지울 글", blank)
            blank.editorTextView.selectAll(nil)
            blank.editorTextView.insertText("", replacementRange: blank.editorTextView.selectedRange())
            put("다른 노트", "다른.md")
            center.reload()
            center.open(center.summaries.first { $0.title == "다른" }!, from: blank)
            blank.editorTextView.undoManager?.undo()
            check(center.controller(for: url("다른.md"))?.editorTextView.string == "다른 노트", "빈 창에 연 노트에서 실행 취소해도 앞 글이 섞이지 않는다")
        }
        reset()
        do {
            put("옮겨질 글", "옛 이름.md")
            let c = open("옛 이름.md")
            try? fm.moveItem(at: url("옛 이름.md"), to: url("새 이름.md"))
            c.checkExternalChange()
            type(" 더", c)
            c.saveNow()
            check(files() == ["새 이름.md"] && text("새 이름.md") == "옮겨질 글 더" && c.note.title == "새 이름",
                  "Finder 에서 이름을 바꾼 노트를 따라간다: \(files())")
        }
        reset()
        do {
            put("밖에서 쓸 글", "감시.md")
            center.reload()
            spin(0.6)
            put("제자리에서 고친 글", "감시.md")
            spin(1.2)
            check(center.summaries.first?.body == "제자리에서 고친 글", "다른 편집기가 고치면 목록이 따라온다")
            let c = center.newNote()
            c.setDrawingPanel(visible: true)
            c.drawingPanel?.canvas.commitStroke(line)
            spin(0.62)
            c.drawingPanel?.canvas.commitStroke([NSPoint(x: 100, y: 10)])
            let wanted = c.drawingPanel?.canvas.pngData()
            c.window?.close()
            spin(0.8)
            let saved = files().first { $0.hasSuffix(".png") }.flatMap { try? Data(contentsOf: url($0)) }
            check(saved != nil && saved == wanted, "자동 저장 도중에 창을 닫아도 마지막 그림이 남는다")
        }
        reset()

        do {
            put("원래 글", "못 읽음.md")
            let c = open("못 읽음.md")
            type(" 여기서 고침", c)
            Thread.sleep(forTimeInterval: 0.02)
            put("밖에서 고침", "못 읽음.md")
            chmod(url("못 읽음.md").path, 0)
            c.saveNow()
            check(c.hasUnsaved, "밖에서 고친 글을 읽지 못하면 저장하지 않고 남겨 둔다")
            center.trash(url("못 읽음.md"))
            check(alerts.count == 1 && files() == ["못 읽음.md"] && center.controllers.contains { $0 === c },
                  "마지막 글을 저장하지 못했으면 휴지통으로 보내기 전에 묻는다: \(alerts)")
            put("붙일 글", "붙일.md")
            let source = open("붙일.md")
            alerts = []
            center.append(source, to: center.summaries.first { $0.url.lastPathComponent == "못 읽음.md" } ?? center.summaries[0])
            check(alerts.count == 1 && files().contains("붙일.md") && center.controllers.contains { $0 === source },
                  "붙인 글을 저장하지 못했으면 원래 노트를 지우지 않는다: \(files())")
            chmod(url("못 읽음.md").path, 0o644)
            check(text("못 읽음.md") == "밖에서 고침", "읽지 못한 글을 덮어쓰지 않는다")
            check(c.editorTextView.string == "원래 글 여기서 고침", "저장하지 못한 붙이기는 되돌린다: \(c.editorTextView.string)")
            center.append(source, to: center.summaries.first { $0.url.lastPathComponent == "못 읽음.md" } ?? center.summaries[0])
            let joined = text("못 읽음.md") ?? ""
            check(joined.components(separatedBy: "붙일 글").count == 2 && joined.hasPrefix("원래 글 여기서 고침"), "다시 붙여도 한 번만 붙는다: \(joined)")
        }
        reset()
        do {
            // 고친 것 없이 열어 둔 노트에 붙이는데, 밖에서는 바뀌었고 저장은 안 될 때.
            put("받을 글", "받을.md")
            put("보낼 글", "보낼.md")
            let target = open("받을.md"), source = open("보낼.md")
            target.editorTextView.toggleBookmark(line: 0)
            Thread.sleep(forTimeInterval: 0.02)
            // 번호가 이어지지 않는 목록: 되돌릴 때 번호를 다시 매기면 안 된다.
            put("1. 밖에서\n3. 바꾼 줄", "받을.md")
            lock("받을.md", true)
            func append() { center.append(source, to: center.summaries.first { $0.url.lastPathComponent == "받을.md" }!) }
            // 밖에서 바뀐 글을 읽은 뒤의 편집 기록과 커서.
            target.checkExternalChange()
            target.editorTextView.bookmarks = [0]
            target.editorTextView.setSelectedRange(NSRange(location: 2, length: 3))
            append()
            check(target.editorTextView.undoManager?.canUndo == false && target.editorTextView.selectedRange() == NSRange(location: 2, length: 3),
                  "실패한 붙이기는 실행 취소 기록과 커서를 건드리지 않는다: \(target.editorTextView.selectedRange())")
            check(!target.hasUnsaved && target.editorTextView.bookmarks == [0] && alerts.count == 1 && files() == ["받을.md", "보낼.md"],
                  "붙이기가 실패하면 받는 노트는 고친 것 없는 상태와 북마크까지 그대로다: \(target.hasUnsaved) \(target.editorTextView.bookmarks) \(files())")
            lock("받을.md", false)
            spin(0.8)
            target.saveNow()
            check(text("받을.md") == "1. 밖에서\n3. 바꾼 줄", "취소된 붙이기가 나중에 밖의 글을 덮어쓰지 않는다: \(text("받을.md") ?? "")")
            append()
            check(text("받을.md")?.hasPrefix("1. 밖에서\n3. 바꾼 줄") == true && text("받을.md")?.contains("보낼 글") == true && files() == ["받을.md"],
                  "붙이기는 밖에서 바뀐 글 뒤에 붙는다: \(text("받을.md") ?? "") \(files())")
        }
        reset()
        do {
            put("원래 글", "잠긴.md")
            let c = open("잠긴.md")
            type(" 여기서 고침", c)
            Thread.sleep(forTimeInterval: 0.02)
            put("밖에서 고침", "잠긴.md")
            lock("잠긴.md", true)
            for _ in 0..<3 { type("!", c); c.saveNow() }
            check(files().count == 2 && c.hasUnsaved, "저장이 계속 실패해도 밖에서 고친 글의 사본은 하나만 만든다: \(files())")
            lock("잠긴.md", false)
            // 동기화 프로그램처럼 수정 시각을 그대로 둔 채 내용만 바꾼다.
            var before = stat()
            stat(url("잠긴.md").path, &before)
            put("밖에서 또 고침", "잠긴.md")
            var times = [before.st_atimespec, before.st_mtimespec]
            utimensat(AT_FDCWD, url("잠긴.md").path, &times, 0)
            c.saveNow()
            let all = files().compactMap(text)
            check(all.count == 3 && all.contains("밖에서 고침") && all.contains("밖에서 또 고침") && text("잠긴.md") == "원래 글 여기서 고침!!!",
                  "밖에서 또 고치면 그것도 남긴다: \(files())")
        }
        reset()
        do {
            put("같은 글", "바꿔치기.md")
            let c = open("바꿔치기.md")
            Thread.sleep(forTimeInterval: 0.02)
            try? Data("같은 글".utf8).write(to: url("바꿔치기.md"), options: .atomic)
            c.checkExternalChange()
            try? fm.moveItem(at: url("바꿔치기.md"), to: url("바뀐 이름.md"))
            type("!", c)
            c.saveNow()
            check(files() == ["바뀐 이름.md"], "같은 내용으로 새로 쓴 파일도 이름을 바꾸면 따라간다: \(files())")
        }
        reset()

        // MARK: 휴지통·폴더 옮기기
        do {
            put("글", "버릴.md")
            let c = open("버릴.md")
            type(" 마지막 줄", c)
            lock("버릴.md", true)
            center.trash(url("버릴.md"))
            check(center.controllers.contains { $0 === c } && c.editorTextView.string == "글 마지막 줄" && !alerts.isEmpty,
                  "휴지통으로 못 보내면 창과 글을 그대로 둔다: \(alerts)")
            lock("버릴.md", false)
            put("가", "같은.md")
            put("나", "같은.txt")
            try? png(.red).write(to: url("같은.png"))
            center.reload()
            center.rename(url("같은.md"), to: "바뀐")
            check(files().contains("바뀐.png") && files().contains("같은.png"), "그림을 같이 쓰는 노트 하나의 제목을 바꿔도 둘 다 그림이 남는다: \(files())")
        }
        reset()
        do {
            for i in 0..<6 { put("글 \(i)", "n\(i).md") }
            let moved = open("n0.md"), stuck = open("n3.md")
            lock("n3.md", true)
            let target = folder.deletingLastPathComponent().appendingPathComponent("새 폴더-\(UUID().uuidString)")
            center.changeFolder(to: target, moveExisting: true)
            type("!", moved)
            moved.saveNow()
            let there = ((try? fm.contentsOfDirectory(atPath: target.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
            check(there == ["n0.md", "n1.md", "n2.md", "n4.md", "n5.md"] && files() == ["n3.md"], "하나를 못 옮겨도 나머지는 옮긴다: \(there) / \(files())")
            check((try? center.library.read(target.appendingPathComponent("n0.md"))) == "글 0!", "옮긴 노트는 새 자리에 저장된다")
            check(stuck.note.fileURL?.path == url("n3.md").path && alerts.count == 1, "못 옮긴 노트는 원래 자리를 가리키고 알려 준다: \(alerts)")
            lock("n3.md", false)
            center.changeFolder(to: folder, moveExisting: true)
            try? fm.removeItem(at: target)
            // 폴더를 바꾸면 설정에 남는다. 다음에 실행 인자 없이 켠 앱이 이 시험 폴더를 쓰지 않게 원래대로 돌린다.
            restoreStorageFolder()
        }
        reset()

        // MARK: 미리보기
        do {
            let c = center.newNote()
            type("# 미리보기 글", c)
            c.toggleNotePreview(nil)
            let web = c.previewWebView
            func shown() -> String {
                var out: String?
                web?.evaluateJavaScript("document.body.innerText") { value, _ in out = value as? String ?? "" }
                for _ in 0..<40 where out == nil { spin(0.05) }
                return out ?? ""
            }
            for _ in 0..<40 where !shown().contains("미리보기 글") { spin(0.1) }
            if let pid = web?.value(forKey: "_webProcessIdentifier") as? pid_t, pid > 0 {
                kill(pid, SIGKILL)
                spin(0.3)
                for _ in 0..<40 where !shown().contains("미리보기 글") { spin(0.1) }
                check(shown().contains("미리보기 글"), "미리보기를 그리는 프로세스가 죽어도 다시 보여 준다")
            } else {
                check(false, "미리보기 프로세스 번호를 알 수 없다")
            }
        }
        reset()

        // MARK: 아무렇게나 조작하기
        fuzzEditor(check)
        reset()
        fuzzTabs(check)
        reset()

        print(failures == 0 ? "SELFTEST(안정성) PASSED" : "SELFTEST(안정성) FAILED (\(failures))")
        exit(failures == 0 ? 0 : 1)
    }

    /// 편집기에 아무 동작이나 넣고, 줄 번호·북마크·꾸밈이 처음부터 다시 계산한 것과 같은지 본다.
    private static func fuzzEditor(_ check: (Bool, String) -> Void) {
        var random = SeededRandom(seed: 7)
        let pieces = ["가", "a", "\n", "\n\n", "- 항목", "1. 하나\n", "```\n", "- [ ] 할 일\n", "**굵게**", "#태그 ", "[[링크]]", "  ", "\t", "😀", "`코드`", "> 인용\n", "\r\n", "~~~"]
        let c = NoteCenter.shared.newNote()
        let tv = c.editorTextView
        let undo = tv.undoManager!
        undo.groupsByEvent = false
        while undo.groupingLevel > 0 { undo.endUndoGrouping() }
        defer { undo.groupsByEvent = true }
        var problem: String?
        for step in 0..<3000 where problem == nil {
            let length = (tv.string as NSString).length
            let at = Int.random(in: 0...length, using: &random)
            let range = (tv.string as NSString).rangeOfComposedCharacterSequences(
                for: NSRange(location: at, length: Int.random(in: 0...min(12, length - at), using: &random)))
            let action = Int.random(in: 0..<14, using: &random)
            let undoing = action == 9 || action == 10
            if !undoing { undo.beginUndoGrouping() }
            switch action {
            case 0...3: tv.insertText(pieces.randomElement(using: &random)!, replacementRange: range)
            case 4: tv.setSelectedRange(range); tv.insertNewline(nil)
            case 5: tv.setSelectedRange(NSRange(location: at, length: 0)); tv.insertTab(nil)
            case 6: tv.setSelectedRange(NSRange(location: at, length: 0)); tv.insertBacktab(nil)
            case 7: tv.setSelectedRange(range); tv.deleteBackward(nil)
            case 8: tv.setSelectedRange(NSRange(location: at, length: 0)); tv.toggleChecklist(nil)
            case 9: if undo.canUndo { undo.undo() }
            case 10: if undo.canRedo { undo.redo() }
            case 11: tv.toggleBookmark(line: tv.lineIndex.line(at: at))
            case 12:
                // 한글 조합: 조합 중이다가 끝난다.
                tv.setSelectedRange(NSRange(location: range.location, length: 0))
                tv.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                tv.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                tv.insertText("한", replacementRange: NSRange(location: NSNotFound, length: 0))
            default: if length > 4000 { tv.selectAll(nil); tv.insertText("", replacementRange: tv.selectedRange()) }
            }
            if !undoing { undo.endUndoGrouping() }
            let text = tv.string as NSString
            if tv.lineIndex != LineIndex(text) { problem = "\(step)번째(\(action)): 줄 자리가 다르다" }
            if let max = tv.bookmarks.max(), max >= tv.lineIndex.count { problem = "\(step)번째(\(action)): 북마크가 없는 줄에 있다" }
            if c.note.text != tv.string { problem = "\(step)번째(\(action)): 노트 글이 편집기와 다르다" }
            if step % 50 == 0, let storage = tv.textStorage, let styler = storage.delegate as? MarkdownStyler {
                let before = NSAttributedString(attributedString: storage)
                styler.restyle(storage)
                if !before.isEqual(to: storage) { problem = "\(step)번째(\(action)): 고친 곳만 칠한 꾸밈이 전체를 칠한 것과 다르다" }
            }
        }
        check(problem == nil, "편집기에 아무 동작이나 3,000번 넣어도 줄 번호·북마크·꾸밈이 맞다\(problem.map { ": " + $0 } ?? "")")
    }

    /// 탭을 아무렇게나 열고 닫고 옮기고 묶어도 창과 탭 구성이 어긋나지 않는지 본다.
    private static func fuzzTabs(_ check: (Bool, String) -> Void) {
        var random = SeededRandom(seed: 11)
        let center = NoteCenter.shared
        _ = center.newNote()
        var problem: String?
        for step in 0..<600 where problem == nil {
            guard let c = center.controllers.randomElement(using: &random) else { _ = center.newNote(); continue }
            let set = c.tabSet
            let action = Int.random(in: 0..<13, using: &random)
            switch action {
            case 0, 1: if center.controllers.count < 14 { _ = center.newTab(in: c) }
            case 2: if center.controllers.count < 14 { _ = center.newNote() }
            case 3: c.window?.close()
            case 4: set?.select(c)
            case 5: set?.move(c, to: Int.random(in: -1...12, using: &random))
            case 6: _ = set?.addToNewGroup(c)
            case 7: if let g = set?.strip.groups.keys.sorted().randomElement(using: &random) { set?.addToGroup(c, g) }
            case 8: set?.removeFromGroup(c)
            case 9: if let g = set?.strip.groups.keys.sorted().randomElement(using: &random) { set?.toggleCollapsed(g) }
            case 10: set?.detach(c)
            case 11: center.mergeAllWindows(into: c)
            default: if let g = set?.strip.groups.keys.sorted().randomElement(using: &random) { set?.ungroup(g) }
            }
            for c in center.controllers {
                guard let set = c.tabSet, set.contains(c) else { problem = "\(step)번째(\(action)): 탭 묶음에서 빠진 노트가 있다"; break }
                guard let shown = set.selectedController, center.controllers.contains(where: { $0 === shown }) else { problem = "\(step)번째(\(action)): 고른 탭이 없다"; break }
                if (c.window?.isVisible == true) != (c === shown) { problem = "\(step)번째(\(action)): 고른 탭의 창만 보여야 한다" }
                if c.tabStripView.tabs.count != set.count { problem = "\(step)번째(\(action)): 탭 막대 수가 다르다" }
            }
            if Set(center.controllers.map(ObjectIdentifier.init)).count != center.tabSets.reduce(0, { $0 + $1.count }) { problem = "\(step)번째(\(action)): 노트 수와 탭 수가 다르다" }
        }
        check(problem == nil, "탭을 아무렇게나 600번 다뤄도 어긋나지 않는다\(problem.map { ": " + $0 } ?? "")")
    }
}

/// 실패하면 똑같이 다시 돌려 볼 수 있게 씨앗을 정해 쓰는 난수.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
