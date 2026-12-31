import AppKit
import NoteboardCore

/// 한 창에 탭으로 묶인 노트들. 노트마다 창은 따로 있고, 같은 자리에 겹쳐 둔 채 고른 탭의 창만 화면에 낸다.
/// 순서·묶음 규칙은 NoteboardCore 의 TabStrip 이 맡는다.
final class NoteTabSet {
    private(set) var strip: TabStrip<ObjectIdentifier>
    private var members: [ObjectIdentifier: NoteWindowController] = [:]

    init(first: NoteWindowController) {
        strip = TabStrip(ObjectIdentifier(first))
        members[ObjectIdentifier(first)] = first
    }

    /// 저장해 둔 탭 구성을 그대로 되살린다. strip 의 탭마다 노트가 하나씩 있어야 한다.
    init(restoring saved: TabStrip<String>, notes: [String: NoteWindowController]) {
        strip = saved.mapIDs { ObjectIdentifier(notes[$0]!) }
        for path in saved.tabs {
            let c = notes[path]!
            members[ObjectIdentifier(c)] = c
            c.tabSet = self
        }
    }

    /// 탭 순서대로.
    var controllers: [NoteWindowController] { strip.tabs.compactMap { members[$0] } }
    var selectedController: NoteWindowController? { members[strip.selected] }
    var count: Int { strip.tabs.count }

    func contains(_ c: NoteWindowController) -> Bool { members[ObjectIdentifier(c)] != nil }

    // MARK: - 탭 넣고 빼기

    /// 탭을 맨 끝에 붙인다. 사이드바·항상 위에 상태는 이 창을 따른다.
    func add(_ c: NoteWindowController, select: Bool) {
        let host = selectedController
        c.tabSet = self
        members[ObjectIdentifier(c)] = c
        if let host { c.matchWindowState(of: host) }
        strip.append(ObjectIdentifier(c), select: select)
        if select { reveal(c, replacing: host) } else { c.window?.orderOut(nil) }
        refresh()
    }

    func select(_ c: NoteWindowController) {
        guard contains(c) else { return }
        let old = selectedController
        strip.select(ObjectIdentifier(c))
        reveal(c, replacing: old)
        refresh()
    }

    func selectNeighbor(_ step: Int) {
        if let next = members[strip.neighbor(step)] { select(next) }
    }

    /// ⌘1~⌘9.
    func selectTab(number: Int) {
        if let id = strip.tab(number: number), let c = members[id] { select(c) }
    }

    /// 창이 닫힐 때. 고른 탭이었으면 옆 탭을 같은 자리에 낸다.
    func remove(_ c: NoteWindowController) {
        let id = ObjectIdentifier(c)
        guard members[id] != nil else { return }
        let wasSelected = strip.selected == id
        let next = strip.remove(id).flatMap { members[$0] }
        members[id] = nil
        if c.tabSet === self { c.tabSet = nil }
        if wasSelected, let next { reveal(next, replacing: c) }
        refresh()
    }

    /// 탭 하나를 떼어 새 창으로. 원래 자리에서 조금 비켜 띄운다.
    func detach(_ c: NoteWindowController) {
        guard contains(c), count > 1, let frame = c.window?.frame ?? selectedController?.window?.frame else { return }
        remove(c)
        c.tabSet = NoteTabSet(first: c)
        c.window?.setFrame(frame.offsetBy(dx: 28, dy: -28), display: false)
        c.refreshTabStrip()
        c.showAndFocus()
    }

    /// 다른 창의 탭을 전부 이 창 끝으로 데려온다. 고른 탭은 그대로.
    func absorb(_ other: NoteTabSet) {
        guard other !== self else { return }
        for c in other.controllers {
            other.members[ObjectIdentifier(c)] = nil
            add(c, select: false)
        }
    }

    // MARK: - 순서·묶음

    func move(_ c: NoteWindowController, to index: Int) {
        strip.move(ObjectIdentifier(c), to: index)
        refresh()
    }

    @discardableResult
    func addToNewGroup(_ c: NoteWindowController) -> Int {
        let g = strip.addToNewGroup(ObjectIdentifier(c))
        refresh()
        return g
    }

    func addToGroup(_ c: NoteWindowController, _ group: Int) {
        strip.addToGroup(ObjectIdentifier(c), group)
        refresh()
    }

    func removeFromGroup(_ c: NoteWindowController) {
        strip.removeFromGroup(ObjectIdentifier(c))
        refresh()
    }

    func assign(_ c: NoteWindowController, to group: Int?) {
        strip.assign(ObjectIdentifier(c), to: group)
        refresh()
    }

    func ungroup(_ group: Int) {
        strip.ungroup(group)
        refresh()
    }

    func toggleCollapsed(_ group: Int) {
        let old = selectedController
        guard strip.toggleCollapsed(group) else { NSSound.beep(); return }
        if let now = selectedController, now !== old { reveal(now, replacing: old) }
        refresh()
    }

    func rename(_ group: Int, to name: String) {
        strip.rename(group, to: name)
        refresh()
    }

    func setColor(_ group: Int, _ color: Int) {
        strip.setColor(group, color)
        refresh()
    }

    func controllers(in group: Int) -> [NoteWindowController] { strip.tabs(in: group).compactMap { members[$0] } }

    func group(of c: NoteWindowController) -> Int? { strip.group(of: ObjectIdentifier(c)) }

    // MARK: - 화면

    /// c 의 창을 old 창 자리에 같은 크기로 내고, old 창은 내린다.
    private func reveal(_ c: NoteWindowController, replacing old: NoteWindowController?) {
        guard let window = c.window else { return }
        guard let old, old !== c, let oldWindow = old.window else { return }
        window.setFrame(oldWindow.frame, display: false)
        let wasKey = oldWindow.isKeyWindow
        if oldWindow.isVisible {
            window.order(.above, relativeTo: oldWindow.windowNumber)
            if wasKey || NSApp.isActive { window.makeKeyAndOrderFront(nil) }
            c.focusEditor()
        }
        oldWindow.orderOut(nil)
    }

    /// 모든 탭의 탭 막대를 다시 그린다(숨은 탭도, 나중에 보일 때 맞도록).
    func refresh() {
        // 내용은 탭마다 같으므로 한 번만 만든다.
        let model = stripModel()
        for c in members.values { c.refreshTabStrip(model) }
    }

    /// 탭 막대에 그릴 내용.
    typealias StripModel = (tabs: [TabStripView.Tab], groups: [Int: TabStripView.Group], selected: Int)

    func stripModel() -> StripModel {
        let tabs = controllers.map { c in
            TabStripView.Tab(title: c.note.displayTitle, group: strip.group(of: ObjectIdentifier(c)))
        }
        var groups: [Int: TabStripView.Group] = [:]
        for (id, info) in strip.groups {
            groups[id] = TabStripView.Group(name: info.name, color: TabStripView.groupColor(info.color), collapsed: info.collapsed)
        }
        let selected = strip.tabs.firstIndex(of: strip.selected) ?? 0
        return (tabs, groups, selected)
    }
}
