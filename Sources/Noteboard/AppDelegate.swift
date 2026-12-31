import AppKit
import NoteboardCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    let hotKey = GlobalHotKey(id: 1)
    let bringAllHotKey = GlobalHotKey(id: 2)
    private(set) var updater: UpdaterController!
    private var statusItem: StatusItemController!
    private var settings: SettingsWindowController?
    private var observers: [NSObjectProtocol] = []
    /// 업데이트 설치로 다시 시작하거나 맥을 끌 때는 종료 확인을 묻지 않는다.
    var skipQuitConfirmation = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let dir = ProcessInfo.processInfo.environment["NOTEBOARD_SNAPSHOT_DIR"] {
            Snapshots.run(outputDirectory: URL(fileURLWithPath: dir), app: self)
            return
        }
        if ProcessInfo.processInfo.environment["NOTEBOARD_SELFTEST"] != nil {
            // 메인 큐가 아니라 런루프에서 돌린다. 메인 큐 안에서 돌면 시험이 기다리는 동안 파일 감시 같은 다른 일이 멈춘다.
            RunLoop.main.perform { SelfTest.run(app: self) }
            return
        }
        NSApp.mainMenu = MainMenu.build()
        _ = NoteCenter.shared
        updater = UpdaterController()
        statusItem = StatusItemController(app: self)

        hotKey.onPress = { NoteCenter.shared.newNote() }
        bringAllHotKey.onPress = { NoteCenter.shared.bringAllToFront() }
        registerHotKey()
        observers.append(NotificationCenter.default.addObserver(forName: .shortcutsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.registerHotKey()
            MainMenu.applyShortcuts()
            NoteCenter.shared.controllers.forEach { $0.updateToolTips() }
            NoteCenter.shared.drawingControllers.forEach { $0.updateToolTips() }
        })

        updater.onWillRelaunch = { [weak self] in self?.skipQuitConfirmation = true }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification,
                                                                            object: nil, queue: .main) { [weak self] _ in
            self?.skipQuitConfirmation = true
        })

        LoginItem.enableOnFirstLaunchIfInstalled()

        openFirstWindows(asLoginItem: launchedAsLoginItem())
    }

    /// 끄기 전에 쓰던 창을 다시 연다(업데이트, 종료, 맥 재시동). 되살릴 창이 없으면 새 노트를 하나 띄우는데,
    /// 로그인 때 자동으로 켜진 경우에는 띄우지 않는다. 로그인 때는 다른 앱의 입력을 가로채지 않게 앞으로 나서지 않는다.
    func openFirstWindows(asLoginItem: Bool) {
        if NoteCenter.shared.restoreLastSession(activate: !asLoginItem) { return }
        if !asLoginItem { NoteCenter.shared.newNote() }
    }

    func setUpForSnapshots() {
        updater = UpdaterController()
    }

    func globalHotKey(for action: ShortcutAction) -> GlobalHotKey? {
        switch action {
        case .newNote: return hotKey
        case .bringAllToFront: return bringAllHotKey
        default: return nil
        }
    }

    func registerHotKey() {
        for action in ShortcutAction.allCases where action.isGlobal {
            let shortcut = Preferences.shared.shortcut(action)
            if globalHotKey(for: action)?.register(shortcut) == false {
                NSLog("noteboard: 전역 단축키 \(shortcut.display) 등록 실패(다른 앱이 쓰는 중)")
            }
        }
    }

    func unregisterHotKeys() {
        hotKey.unregister()
        bringAllHotKey.unregister()
    }

    private func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NoteCenter.shared.newNote() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// ⌘Q 나 메뉴의 "종료"로 끌 때 한 번 묻는다. 끄면 전역 단축키도 멈추기 때문이다.
    /// 저장하지 못한 글이 있으면(폴더가 사라졌거나 디스크가 찼을 때) 업데이트나 맥 종료 때도 먼저 묻는다.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let unsaved = NoteCenter.shared.saveAllCountingFailures()
        if unsaved > 0 {
            if NoteCenter.shared.ask("노트 \(unsaved)개를 저장하지 못했습니다", "지금 종료하면 저장하지 못한 내용은 사라집니다. 저장 폴더에 쓸 수 있는지 확인해 주세요.",
                                     ["종료하지 않기", "그래도 종료"]) == 1 { return .terminateNow }
            skipQuitConfirmation = false
            return .terminateCancel
        }
        if skipQuitConfirmation { return .terminateNow }
        NSApp.activate()
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        return Self.makeQuitAlert().runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    static func makeQuitAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "noteboard를 종료할까요?"
        alert.alertStyle = .informational
        alert.window.appearance = NSAppearance(named: .darkAqua)
        alert.addButton(withTitle: "종료")
        let cancel = alert.addButton(withTitle: "취소")
        cancel.keyEquivalent = "\u{1b}"
        return alert
    }

    func applicationWillTerminate(_ notification: Notification) {
        NoteCenter.shared.flushAll()
        NoteCenter.shared.saveSession()
    }

    // MARK: - 메뉴 동작

    @objc func newNote(_ sender: Any?) {
        NoteCenter.shared.newNote()
    }

    @objc func newDrawing(_ sender: Any?) {
        NoteCenter.shared.newDrawing()
    }

    @objc func quickOpen(_ sender: Any?) {
        QuickOpenPanel.shared.show(mode: .open)
    }

    @objc func bringAllToFront(_ sender: Any?) {
        NoteCenter.shared.bringAllToFront()
    }

    /// 메뉴바의 열린 노트 목록에서 고른 창을 앞으로.
    @objc func focusNote(_ sender: NSMenuItem) {
        guard let controller = sender.representedObject as? NoteWindowController else { return }
        if controller.window?.isMiniaturized == true { controller.window?.deminiaturize(nil) }
        controller.showAndFocus()
    }

    @objc func showNoteList(_ sender: Any?) {
        NoteCenter.shared.newNote(showSidebar: true, focusSearch: true)
    }

    @objc func openSettings(_ sender: Any?) {
        if settings == nil { settings = SettingsWindowController(app: self) }
        settings?.show()
    }

    @objc func showShortcuts(_ sender: Any?) {
        ShortcutGuidePanel.shared.toggle()
    }

    @objc func openStorageFolder(_ sender: Any?) {
        NSWorkspace.shared.open(NoteCenter.shared.library.folder)
    }

    @objc func checkForUpdates(_ sender: Any?) {
        updater.checkForUpdates()
    }

    @objc func increaseFontSize(_ sender: Any?) {
        Preferences.shared.fontSize += 1
    }

    @objc func decreaseFontSize(_ sender: Any?) {
        Preferences.shared.fontSize -= 1
    }

    @objc func resetFontSize(_ sender: Any?) {
        Preferences.shared.fontSize = Preferences.defaultFontSize
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(checkForUpdates(_:)) { return updater?.isAvailable ?? false }
        return true
    }
}
