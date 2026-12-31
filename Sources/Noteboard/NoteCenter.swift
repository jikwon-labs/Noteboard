import AppKit
import NoteboardCore

/// 앱 전체의 노트 관리: 저장 폴더, 목록, 열린 창들, 저장·이름 변경·삭제.
final class NoteCenter {
    static let shared = NoteCenter()

    private(set) var library: NoteLibrary
    private(set) var summaries: [NoteSummary] = []
    private let cache = SummaryCache()
    private(set) var controllers: [NoteWindowController] = [] {
        didSet { updateActivationPolicy() }
    }
    private(set) var drawingControllers: [DrawingWindowController] = [] {
        didSet { updateActivationPolicy() }
    }
    /// "복사하고 닫기"가 쓰는 클립보드(자가 시험에서는 따로 쓴다).
    var pasteboard: NSPasteboard = .general
    /// 자체 시험·스냅숏은 화면 밖에서 돌므로 앱을 앞으로 끌어오지 않는다(사용자 키보드 입력을 가로채지 않게).
    var activatesApp = true
    private var watcher: FolderWatcher!
    private var reloadWork: DispatchWorkItem?

    private init() {
        library = NoteLibrary(folder: Preferences.shared.storageFolder)
        try? library.ensureFolder()
        watcher = FolderWatcher { [weak self] in self?.folderChanged() }
        watcher.watch(library.folder)
        reload()
        NotificationCenter.default.addObserver(forName: .preferencesChanged, object: nil, queue: .main) { [weak self] _ in
            self?.updateActivationPolicy()
        }
    }

    /// 평소엔 메뉴바 앱(Dock·⌘Tab 에 없음)이고, 노트 창이 하나라도 열려 있으면 일반 앱으로 바꿔 ⌘Tab 으로 오갈 수 있게 한다.
    /// macOS 는 Dock 아이콘 없이 ⌘Tab 에만 넣는 방법이 없어서 그동안 Dock 아이콘도 보인다.
    private func updateActivationPolicy() {
        // 자체 시험·스냅숏은 화면 밖에서 도니 Dock 에 아이콘을 띄우지 않는다.
        guard activatesApp else { return }
        let hasWindows = !controllers.isEmpty || !drawingControllers.isEmpty
        let wanted: NSApplication.ActivationPolicy = hasWindows && Preferences.shared.showInAppSwitcher ? .regular : .accessory
        guard NSApp.activationPolicy() != wanted else { return }
        NSApp.setActivationPolicy(wanted)
    }

    // MARK: - 목록

    func reload() {
        summaries = library.list(cache: cache)
        NotificationCenter.default.post(name: .notesChanged, object: nil)
    }

    private func folderChanged() {
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reload()
            for c in self.controllers { c.checkExternalChange() }
            for d in self.drawingControllers { d.checkExternalChange() }
        }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    // MARK: - 창

    /// 단축키로 여는 새 창. 사이드바는 닫힌 상태로 연다.
    @discardableResult
    func newNote(showSidebar: Bool = false, focusSearch: Bool = false) -> NoteWindowController {
        let controller = NoteWindowController(note: NoteDocument(format: Preferences.shared.defaultFormat))
        place(controller)
        controllers.append(controller)
        controller.showAndFocus()
        if showSidebar { controller.setSidebar(visible: true, focusSearch: focusSearch) }
        return controller
    }

    /// 새 그림: 그림판 패널을 연 새 노트 창.
    @discardableResult
    func newDrawing() -> NoteWindowController {
        let controller = newNote()
        controller.setDrawingPanel(visible: true)
        if let canvas = controller.drawingPanel?.canvas { controller.window?.makeFirstResponder(canvas) }
        return controller
    }

    /// 지금 창에 새 노트 탭을 붙인다(⌘T, 탭 막대의 +). 사이드바·항상 위에 상태는 그 창을 따른다.
    @discardableResult
    func newTab(in host: NoteWindowController) -> NoteWindowController {
        let controller = NoteWindowController(note: NoteDocument(format: Preferences.shared.defaultFormat))
        controllers.append(controller)
        let set = host.tabSet ?? NoteTabSet(first: host)
        host.tabSet = set
        set.add(controller, select: true)
        controller.showAndFocus()
        return controller
    }

    /// 열린 창(탭 묶음)들. 앞에 있는 창부터.
    var tabSets: [NoteTabSet] {
        var seen: [NoteTabSet] = []
        for c in orderedControllers {
            if let set = c.tabSet, !seen.contains(where: { $0 === set }) { seen.append(set) }
        }
        return seen
    }

    /// 다른 창의 탭을 전부 이 창으로 모은다.
    func mergeAllWindows(into host: NoteWindowController) {
        guard let target = host.tabSet else { return }
        for set in tabSets where set !== target { target.absorb(set) }
        host.showAndFocus()
    }

    /// 열린 노트를 앞에 있는 창부터, 같은 창 안에서는 탭 순서대로.
    var orderedControllers: [NoteWindowController] {
        var front: [ObjectIdentifier: Int] = [:]
        for (n, window) in NSApp.orderedWindows.enumerated() { front[ObjectIdentifier(window)] = n }
        // 비교할 때마다 찾지 않게 노트마다 (창 순서, 탭 순서, 연 순서)를 미리 정해 둔다.
        var tabIndex: [ObjectIdentifier: Int] = [:]
        var seen = Set<ObjectIdentifier>()
        for set in controllers.compactMap(\.tabSet) where seen.insert(ObjectIdentifier(set)).inserted {
            for (n, c) in set.controllers.enumerated() { tabIndex[ObjectIdentifier(c)] = n }
        }
        return controllers.enumerated().map { n, c in
            let shown = c.tabSet?.selectedController?.window ?? c.window
            let rank = shown.flatMap { front[ObjectIdentifier($0)] } ?? Int.max
            return (key: (rank, tabIndex[ObjectIdentifier(c)] ?? 0, n), controller: c)
        }.sorted { $0.key < $1.key }.map(\.controller)
    }

    /// 노트 창을 전부 앞으로(전역 단축키, 메뉴바). 다른 앱 뒤에 묻힌 창, 숨은 창, 최소화한 창도 꺼낸다. 겹친 순서는 그대로.
    func bringAllToFront() {
        guard !controllers.isEmpty || !drawingControllers.isEmpty else {
            newNote()
            return
        }
        NSApp.unhide(nil)
        if activatesApp {
            NSApp.activate()
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        }
        // 탭 묶음마다 고른 탭의 창 하나만 낸다.
        let shown = tabSets.compactMap { $0.selectedController?.window } + drawingControllers.compactMap(\.window)
        for window in shown.reversed() {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.orderFront(nil)
        }
        shown.first?.makeKeyAndOrderFront(nil)
    }

    /// 마우스가 있는 화면 가운데에, 이미 창이 있으면 계단식으로.
    private func place(_ controller: NSWindowController) {
        guard let window = controller.window else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let visible = screen.visibleFrame
        let size = Preferences.shared.savedWindowSize.map { WindowGeometry.clamped($0, to: visible) }
            ?? WindowGeometry.defaultSize(screenFrame: screen.frame)
        let occupied = controllers.compactMap { $0.window?.isVisible == true ? $0.window?.frame.origin : nil }
            + drawingControllers.compactMap { $0.window?.frame.origin }
        let origin = WindowGeometry.origin(for: size, in: visible, occupied: occupied)
        window.setFrame(NSRect(origin: origin, size: size), display: false)
    }

    func controller(for url: URL) -> NoteWindowController? {
        let key = url.standardizedFileURL.path
        return controllers.first { $0.note.fileURL?.standardizedFileURL.path == key }
    }

    func drawingController(for url: URL) -> DrawingWindowController? {
        let key = url.standardizedFileURL.path
        return drawingControllers.first { $0.drawing.fileURL?.standardizedFileURL.path == key }
    }

    /// 사이드바에서 노트를 골랐을 때. 이미 열려 있으면 그 탭을, 지금 창이 비어 있으면 그 창에, 아니면 지금 창의 새 탭에.
    /// source 가 없거나(빠른 열기·링크) forceNewWindow 면 새 창에.
    func open(_ summary: NoteSummary, from source: NoteWindowController?, forceNewWindow: Bool = false) {
        if let existing = controller(for: summary.url) {
            existing.showAndFocus()
            return
        }
        if summary.format == .drawing {
            openDrawing(summary)
            return
        }
        guard let note = document(for: summary) else {
            NSSound.beep()
            reload()
            return
        }
        if !forceNewWindow, let source, source.canBeReused() {
            source.load(note)
            source.showAndFocus()
            return
        }
        let controller = NoteWindowController(note: note)
        controllers.append(controller)
        if !forceNewWindow, let source, source.window != nil {
            let set = source.tabSet ?? NoteTabSet(first: source)
            source.tabSet = set
            set.add(controller, select: true)
        } else {
            place(controller)
        }
        controller.showAndFocus()
        if summary.hasDrawing { controller.setDrawingPanel(visible: true) }
    }

    private func document(for summary: NoteSummary) -> NoteDocument? {
        guard let text = try? libraryFor(summary.url).read(summary.url) else { return nil }
        return NoteDocument(url: summary.url, title: summary.title, format: summary.format, text: text,
                            created: summary.created, modified: summary.modified)
    }

    private func openDrawing(_ summary: NoteSummary) {
        if let existing = drawingController(for: summary.url) {
            existing.showAndFocus()
            return
        }
        guard FileManager.default.fileExists(atPath: summary.url.path) else {
            NSSound.beep()
            reload()
            return
        }
        let doc = DrawingDocument(url: summary.url, title: summary.title, created: summary.created, modified: summary.modified)
        let controller = DrawingWindowController(drawing: doc)
        place(controller)
        drawingControllers.append(controller)
        controller.showAndFocus()
    }

    /// `[[제목]]` 을 눌렀을 때: 그 제목의 노트를 열고, 없으면 그 제목으로 새 노트를 만든다.
    func openNote(titled title: String, from source: NoteWindowController?) {
        if let summary = WikiLink.resolve(title, in: summaries) {
            open(summary, from: nil)
            return
        }
        let doc = NoteDocument(format: .markdown)
        doc.title = NoteNaming.sanitizedTitle(title)
        let controller = NoteWindowController(note: doc)
        place(controller)
        controllers.append(controller)
        controller.showAndFocus()
    }

    // MARK: - 고정

    func isPinned(_ url: URL) -> Bool {
        let id = url.standardizedFileURL.path
        return summaries.first { $0.id == id }?.pinned ?? libraryFor(url).isPinned(url)
    }

    func setPinned(_ pinned: Bool, for url: URL) {
        do {
            try libraryFor(url).setPinned(pinned, for: url)
        } catch {
            presentError(pinned ? "노트를 고정하지 못했습니다" : "고정을 풀지 못했습니다", error)
        }
        reload()
    }

    // MARK: - 보내고 닫기

    /// ⌘↩: 노트 전체를 클립보드에 넣고 창을 닫는다. 노트는 그대로 남는다.
    func copyAndClose(_ controller: NoteWindowController) {
        controller.saveNow()
        let text = controller.note.text
        guard !NoteText.isBlank(text) else { NSSound.beep(); return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        controller.closeUnlessUnsaved()
    }

    /// ⇧⌘↩: 이 노트의 글을 다른 노트 끝에 붙이고, 이 노트는 휴지통으로 보낸다.
    func append(_ controller: NoteWindowController, to target: NoteSummary) {
        controller.saveNow()
        let text = controller.note.text
        guard !NoteText.isBlank(text), target.format.isText,
              target.url.standardizedFileURL != controller.note.fileURL?.standardizedFileURL else { NSSound.beep(); return }
        do {
            if let open = self.controller(for: target.url) {
                // 열려 있는 노트는 그 창의 편집기에 붙여야 고치던 내용과 섞이지 않는다.
                // 파일에 먼저 쓰고, 됐을 때만 편집기에 보인다. 실패하면 받는 노트는 글도 실행 취소 기록도 그대로다.
                guard open.syncWithFile(), let url = open.note.fileURL else {
                    _ = ask("다른 노트에 붙이지 못했습니다", "그 노트를 저장할 수 없습니다. 글을 잃지 않게 원래 노트를 그대로 둡니다.", [])
                    return
                }
                try keepOutsideEdit(of: open.note, at: url)
                let joined = NoteText.appending(text, to: open.note.text)
                try libraryFor(url).write(joined, to: url)
                open.showAppended(joined, modificationDate: libraryFor(url).modificationDate(of: url))
            } else {
                try libraryFor(target.url).append(text, to: target.url)
            }
        } catch {
            presentError("다른 노트에 붙이지 못했습니다", error)
            return
        }
        if let url = controller.note.fileURL {
            trash(url)
        } else {
            controller.discardAndClose()
        }
        reload()
    }

    // MARK: - 저장

    private func libraryFor(_ url: URL) -> NoteLibrary {
        NoteLibrary(folder: url.deletingLastPathComponent())
    }

    func save(_ note: NoteDocument) {
        do {
            if note.fileURL != nil {
                guard note.isDirty else { return }
                followRename(note)
                guard let url = note.fileURL else { return }
                try keepOutsideEdit(of: note, at: url)
                try libraryFor(url).write(note.text, to: url)
            } else {
                // 아무것도 안 쓴 창은 파일을 만들지 않는다.
                if note.isBlank { return }
                try createFile(for: note)
            }
            note.markSaved(modificationDate: note.fileURL.flatMap { library.modificationDate(of: $0) })
        } catch {
            NSLog("noteboard: 저장 실패 \(error)")
            return
        }
        scheduleReload()
    }

    private func createFile(for note: NoteDocument) throws {
        let url = try library.create(text: note.text, title: note.title, format: note.format, created: note.created)
        setFile(url, of: note)
    }

    /// 파일 이름이 곧 제목이므로 둘을 같이 바꾼다(이름이 겹쳐 `(2)` 가 붙으면 제목에도 보인다).
    private func setFile(_ url: URL, of note: NoteDocument) {
        note.fileURL = url
        note.title = NoteNaming.title(fromStem: url.deletingPathExtension().lastPathComponent)
    }

    /// 열린 노트의 파일 이름을 Finder 에서 바꿨으면 그 파일을 따라간다. 안 그러면 저장할 때 옛 이름의 파일이 또 생긴다.
    @discardableResult
    func followRename(_ note: NoteDocument) -> Bool {
        guard let url = note.fileURL, let number = note.fileNumber, !FileManager.default.fileExists(atPath: url.path),
              let moved = libraryFor(url).note(withFileNumber: number), moved.pathExtension == url.pathExtension,
              controller(for: moved) == nil else { return false }
        setFile(moved, of: note)
        return true
    }

    /// 여기서 고치는 동안 다른 프로그램도 같은 파일을 고쳤으면, 덮어쓰기 전에 그쪽 글을 옆에 따로 남긴다.
    /// 그쪽 글을 읽지 못하면 오류를 던져 저장을 멈춘다(읽지 못한 글을 덮어쓰지 않게).
    private func keepOutsideEdit(of note: NoteDocument, at url: URL) throws {
        let library = libraryFor(url)
        guard let modified = library.modificationDate(of: url), modified != note.knownModificationDate else { return }
        let outside = try library.read(url)
        guard outside != note.savedText, outside != note.text, outside != note.keptOutsideText else { return }
        try library.create(text: outside, title: url.deletingPathExtension().lastPathComponent + " (밖에서 고친 글)", format: note.format)
        note.keptOutsideText = outside
    }

    /// 노트 옆에 붙은 그림 저장. 노트 파일이 아직 없으면(글을 안 쓰고 그리기만 한 경우) 빈 노트 파일을 먼저 만든다.
    /// 저장한 그림 파일의 수정 시각을 돌려준다.
    @discardableResult
    func saveAttachedDrawing(_ data: Data, for controller: NoteWindowController) -> Date? {
        let note = controller.note
        do {
            if note.fileURL == nil {
                try createFile(for: note)
                note.markSaved(modificationDate: note.fileURL.flatMap { library.modificationDate(of: $0) })
            }
            guard let url = note.fileURL else { return nil }
            try libraryFor(url).writeAttachedDrawing(data, for: url)
            scheduleReload()
            return libraryFor(url).modificationDate(of: NoteLibrary.attachedDrawingURL(for: url))
        } catch {
            NSLog("noteboard: 그림 저장 실패 \(error)")
            return nil
        }
    }

    /// 그림 노트 저장. 파일이 없으면 만든다.
    func save(_ drawing: DrawingDocument, data: Data) -> Bool {
        do {
            if let url = drawing.fileURL {
                try libraryFor(url).write(data: data, to: url)
            } else {
                drawing.fileURL = try library.create(data: data, title: drawing.title, format: .drawing, created: drawing.created)
            }
            drawing.knownModificationDate = drawing.fileURL.flatMap { library.modificationDate(of: $0) }
        } catch {
            NSLog("noteboard: 그림 저장 실패 \(error)")
            return false
        }
        scheduleReload()
        return true
    }

    private func scheduleReload() {
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    /// 사이드바에서 제목을 바꿨을 때. 파일 이름이 곧 제목이다.
    func rename(_ url: URL, to title: String) {
        let open = controller(for: url)
        open?.saveNow()
        let openDrawing = drawingController(for: url)
        openDrawing?.saveNow()
        do {
            let format = NoteFormat(fileExtension: url.pathExtension) ?? .markdown
            let newURL = try libraryFor(url).rename(url, title: title, format: format)
            if let open {
                open.note.fileURL = newURL
                open.note.title = NoteNaming.title(fromStem: newURL.deletingPathExtension().lastPathComponent)
                open.documentRenamed()
            }
            if let drawing = openDrawing {
                drawing.drawing.fileURL = newURL
                drawing.drawing.title = NoteNaming.title(fromStem: newURL.deletingPathExtension().lastPathComponent)
                drawing.documentRenamed()
            }
        } catch {
            presentError("제목을 바꾸지 못했습니다", error)
        }
        reload()
    }

    /// 포맷(MD ↔ TXT)을 바꾸면 확장자도 바꾼다.
    func setFormat(_ format: NoteFormat, for controller: NoteWindowController) {
        let note = controller.note
        let old = note.format
        note.format = format
        guard let url = note.fileURL else { return }
        do {
            setFile(try libraryFor(url).rename(url, title: note.title, format: format), of: note)
            controller.documentRenamed()
        } catch {
            note.format = old
            presentError("포맷을 바꾸지 못했습니다", error)
        }
        reload()
    }

    func trash(_ url: URL) {
        // 마지막에 쓴 글까지 저장해서 보내고, 창은 파일을 옮긴 뒤에 닫는다(못 옮기면 창에 글이 남아 있어야 한다).
        let open = controller(for: url), openDrawing = drawingController(for: url)
        open?.saveNow()
        openDrawing?.saveNow()
        if open?.hasUnsaved == true || openDrawing?.hasUnsaved == true,
           ask("마지막에 고친 내용을 저장하지 못했습니다", "지금 휴지통으로 보내면 휴지통에는 그 전에 저장한 내용만 남습니다.",
               ["보내지 않기", "그래도 보내기"]) != 1 { return }
        do {
            try libraryFor(url).trash(open?.note.fileURL ?? url)
            open?.discardAndClose()
            openDrawing?.discardAndClose()
        } catch {
            presentError("휴지통으로 옮기지 못했습니다", error)
        }
        reload()
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// 창을 닫을 때: 마지막 내용을 저장하고, 아무것도 안 쓴 노트는 지운다.
    func windowWillClose(_ controller: NoteWindowController) {
        finish(controller)
        controllers.removeAll { $0 === controller }
        scheduleReload()
    }

    func drawingWindowWillClose(_ controller: DrawingWindowController) {
        controller.saveNow()
        drawingControllers.removeAll { $0 === controller }
        scheduleReload()
    }

    private func finish(_ controller: NoteWindowController) {
        controller.saveNow()
        if let url = controller.note.fileURL, controller.note.isBlank {
            try? libraryFor(url).deleteIfBlank(url)
        }
    }

    /// 모두 저장해 보고, 그래도 저장하지 못한 노트와 그림의 수를 센다.
    func saveAllCountingFailures() -> Int {
        for c in controllers { c.saveNow() }
        for d in drawingControllers { d.saveNow() }
        return controllers.filter(\.hasUnsaved).count + drawingControllers.filter(\.hasUnsaved).count
    }

    /// 저장하지 못한 채 닫으려 할 때 묻는다. 그래도 닫겠다면 true.
    func confirmLosing(_ title: String) -> Bool {
        ask("\"\(title)\" 을(를) 저장하지 못했습니다",
            "저장 폴더(\(library.folder.path))에 쓸 수 있는지 확인해 주세요. 지금 닫으면 저장하지 못한 내용은 사라집니다.",
            ["닫지 않기", "저장하지 않고 닫기"]) == 1
    }

    /// 앱을 끌 때.
    func flushAll() {
        for c in controllers { finish(c) }
        for d in drawingControllers { d.saveNow() }
    }

    // MARK: - 쓰던 창 되살리기

    /// 지금 열린 창들. 파일이 없는 빈 노트는 뺀다.
    private func currentSession() -> SessionState {
        func savedPath(_ url: URL?) -> String? {
            guard let path = url?.standardizedFileURL.path, FileManager.default.fileExists(atPath: path) else { return nil }
            return path
        }
        let windows = tabSets.compactMap { set -> SessionState.Window? in
            guard let shown = set.selectedController, let frame = shown.window?.frame else { return nil }
            var strip = set.strip
            var paths: [ObjectIdentifier: String] = [:]
            var tabs: [String: SessionState.Tab] = [:]
            for c in set.controllers {
                if let path = savedPath(c.note.fileURL) {
                    paths[ObjectIdentifier(c)] = path
                    tabs[path] = c.sessionTab
                } else if strip.remove(ObjectIdentifier(c)) == nil {
                    return nil
                }
            }
            return .init(frame: frame, floating: shown.isFloating, strip: strip.mapIDs { paths[$0]! }, tabs: tabs)
        }
        let drawings = drawingControllers.compactMap { d -> SessionState.Drawing? in
            guard let path = savedPath(d.drawing.fileURL), let frame = d.window?.frame else { return nil }
            return .init(path: path, frame: frame, floating: d.isFloating)
        }
        return SessionState(windows: windows, drawings: drawings)
    }

    /// 열린 창들을 적어 둔다. 글을 다 저장한 뒤에 부른다.
    func saveSession() {
        Preferences.shared.lastSession = currentSession()
    }

    /// 지난번에 쓰던 창들을 다시 연다. 하나도 못 열면 false.
    /// 여는 도중에 앱이 죽어도 다음번에는 빈 창으로 켜지게, 기록을 지우고 연 다음 다시 적는다.
    func restoreLastSession(activate: Bool) -> Bool {
        guard let session = Preferences.shared.lastSession, !session.isEmpty else { return false }
        Preferences.shared.lastSession = nil
        restore(session, activate: activate)
        saveSession()
        return !controllers.isEmpty || !drawingControllers.isEmpty
    }

    private func restore(_ session: SessionState, activate: Bool) {
        let screens = NSScreen.screens.map(\.visibleFrame)
        for saved in session.drawings {
            let url = URL(fileURLWithPath: saved.path)
            guard let summary = libraryFor(url).summary(for: url), summary.format == .drawing else { continue }
            let controller = DrawingWindowController(drawing: DrawingDocument(
                url: summary.url, title: summary.title, created: summary.created, modified: summary.modified))
            controller.setFloating(saved.floating)
            controller.window?.setFrame(WindowGeometry.restoredFrame(saved.frame, visibleFrames: screens), display: false)
            drawingControllers.append(controller)
            controller.window?.orderFront(nil)
        }
        var front: NoteWindowController?
        // 뒤에 있던 창부터 내면 겹친 순서가 그대로 된다.
        for saved in session.windows.reversed() {
            var notes: [String: NoteWindowController] = [:]
            for path in saved.strip.tabs {
                let url = URL(fileURLWithPath: path)
                guard let summary = libraryFor(url).summary(for: url), summary.format.isText,
                      let note = document(for: summary) else { continue }
                notes[path] = NoteWindowController(note: note)
            }
            guard let window = saved.keeping({ notes[$0] != nil }) else { continue }
            let set = NoteTabSet(restoring: window.strip, notes: notes)
            let frame = WindowGeometry.restoredFrame(window.frame, visibleFrames: screens)
            for path in window.strip.tabs {
                guard let controller = notes[path] else { continue }
                controller.setFloating(window.floating)
                controller.window?.setFrame(frame, display: false)
                if let tab = window.tabs[path] { controller.restore(tab) }
                controllers.append(controller)
            }
            set.refresh()
            set.selectedController?.window?.orderFront(nil)
            front = set.selectedController
        }
        if activate, let front {
            front.showAndFocus()
        } else if activate {
            drawingControllers.last?.showAndFocus()
        }
    }

    // MARK: - 저장 폴더 바꾸기

    func changeFolder(to folder: URL, moveExisting: Bool) {
        for c in controllers { c.saveNow() }
        for d in drawingControllers { d.saveNow() }
        var notMoved = 0
        do {
            let target = NoteLibrary(folder: folder)
            try target.ensureFolder()
            if moveExisting {
                let (mapping, failed) = try library.moveAll(to: folder)
                notMoved = failed.count
                for c in controllers {
                    if let url = c.note.fileURL?.standardizedFileURL, let moved = mapping[url] {
                        c.note.fileURL = moved
                    }
                }
                for d in drawingControllers {
                    if let url = d.drawing.fileURL?.standardizedFileURL, let moved = mapping[url] {
                        d.drawing.fileURL = moved
                    }
                }
            }
            library = target
            Preferences.shared.storageFolder = target.folder
            watcher.watch(target.folder)
        } catch {
            presentError("저장 폴더를 바꾸지 못했습니다", error)
        }
        reload()
        if notMoved > 0 {
            _ = ask("파일 \(notMoved)개를 옮기지 못했습니다", "옮기지 못한 파일은 원래 폴더에 그대로 있습니다. 저장 폴더는 새 폴더로 바뀌었습니다.", [])
        }
    }

    private func presentError(_ message: String, _ error: Error) {
        _ = ask(message, error.localizedDescription, [])
    }

    /// 경고 창을 띄우고 몇 번째 단추를 눌렀는지 돌려준다(단추를 안 주면 "확인" 하나). 자체 시험에서는 창 없이 바로 답하게 바꾼다.
    var ask: (_ message: String, _ detail: String, _ buttons: [String]) -> Int = { message, detail, buttons in
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.alertStyle = .warning
        for title in buttons { alert.addButton(withTitle: title) }
        NSApp.activate()
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}
