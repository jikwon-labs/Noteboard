import AppKit
import Combine
import Sparkle

/// Sparkle 자동 업데이트. 새 버전이 있으면 메뉴바 아이콘에 점을 찍고 메뉴에 설치 항목을 띄운다.
/// 메뉴바 앱이라 Sparkle 의 "부드러운 알림"을 쓴다: 앱이 앞에 있지 않을 때는 창을 띄우지 않고 표시만 한다.
///
/// 업데이트 정보와 파일은 공개 레포(jikwon-labs/Noteboard)에서 로그인 없이 받는다. 사용자 정보는 보내지 않는다(PRIVACY.md).
final class UpdaterController: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    @Published private(set) var availableVersion: String?
    @Published private(set) var isAvailable = false

    private var controller: SPUStandardUpdaterController?
    /// 업데이트를 설치하려고 앱을 다시 시작하기 직전(종료 확인을 건너뛰게 한다).
    var onWillRelaunch: (() -> Void)?

    override init() {
        super.init()
        let info = Bundle.main.infoDictionary ?? [:]
        let publicKey = (info["SUPublicEDKey"] as? String) ?? ""
        let feed = (info["SUFeedURL"] as? String) ?? ""
        // swift run 같은 개발 실행이나 서명 키 없는 빌드에서는 켜지 않는다.
        guard Bundle.main.bundleURL.pathExtension == "app", !publicKey.isEmpty, !feed.isEmpty else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        isAvailable = true
        // dmg 주소가 GitHub API 주소라, 이 헤더가 없으면 파일 대신 JSON 이 온다.
        controller.updater.httpHeaders = ["Accept": "application/octet-stream"]
        controller.startUpdater()
        if ProcessInfo.processInfo.environment["NOTEBOARD_UPDATE_PROBE"] != nil {
            NSLog("noteboard: 업데이트 확인 시험 시작")
            controller.updater.checkForUpdatesInBackground()
        }
    }

    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            controller?.updater.automaticallyChecksForUpdates = newValue
            objectWillChange.send()
        }
    }

    func checkForUpdates() {
        guard let controller else { return }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    private func setAvailable(_ version: String?) {
        DispatchQueue.main.async { self.availableVersion = version }
    }

    // MARK: SPUUpdaterDelegate

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        NSLog("noteboard: 새 버전 발견 \(item.displayVersionString) (build \(item.versionString))")
        setAvailable(item.displayVersionString)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        NSLog("noteboard: 최신 버전이다")
        setAvailable(nil)
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        onWillRelaunch?()
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        NSLog("noteboard: 업데이트 확인 실패 \(error.localizedDescription)")
    }

    // MARK: SPUStandardUserDriverDelegate (부드러운 알림)

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        setAvailable(update.displayVersionString)
    }
}
