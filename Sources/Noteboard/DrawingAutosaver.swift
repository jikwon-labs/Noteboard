import AppKit

/// 그림을 고친 뒤 잠깐 쉬면 저장한다. 노트에 붙은 그림판과 따로 뜬 그림 창이 같이 쓴다.
/// PNG 로 바꾸는 일은 오래 걸려서, 자동 저장에서는 다른 스레드에서 한다(그리는 손을 막지 않게).
final class DrawingAutosaver {
    private let canvas: CanvasView
    /// 지금 저장해도 되는지(버린 노트이거나, 파일도 없고 그린 것도 없으면 false).
    private let canSave: () -> Bool
    /// PNG 를 파일에 쓰고 성공했는지 돌려준다.
    private let store: (Data) -> Bool
    private(set) var isDirty = false
    /// 저장하지 않으면 사라질 그림이 있는지.
    var hasUnsaved: Bool { isDirty && canSave() }
    /// 고칠 때마다 는다. 바꾸는 동안 또 그렸는지 본다.
    private var edits = 0
    private var work: DispatchWorkItem?

    init(canvas: CanvasView, canSave: @escaping () -> Bool, store: @escaping (Data) -> Bool) {
        self.canvas = canvas
        // 읽지 못한 그림 파일은 그대로 둔다. 빈 그림판으로 덮어쓰면 원래 그림을 잃는다.
        self.canSave = { [weak canvas] in canvas?.isUnreadable == false && canSave() }
        self.store = store
        canvas.onChange = { [weak self] in self?.changed() }
    }

    private func changed() {
        isDirty = true
        edits += 1
        work?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveInBackground() }
        self.work = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func saveInBackground() {
        guard isDirty, canSave(), let encode = canvas.pngEncoder() else { return }
        let started = edits
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = encode()
            DispatchQueue.main.async {
                // 그사이 또 그렸으면 그 저장이 따로 온다. 이미 저장했거나 버렸으면 할 일이 없다.
                guard let self, let data, self.isDirty, self.edits == started, self.canSave() else { return }
                if self.store(data) { self.isDirty = false }
            }
        }
    }

    /// 기다리지 않고 바로 저장한다(창을 닫거나 앱을 끌 때).
    func saveNow() {
        work?.cancel()
        work = nil
        guard isDirty, canSave(), let data = canvas.pngData() else { return }
        if store(data) { isDirty = false }
    }

    /// 저장하지 않고 잊는다.
    func discard() {
        work?.cancel()
        work = nil
        isDirty = false
    }
}
