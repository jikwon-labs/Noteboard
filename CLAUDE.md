# noteboard

맥 전용 퀵노트 앱(Swift 6 툴체인, SwiftPM). `⌥⇧N` 으로 새 노트 창, 노트 하나 = 파일 하나. 자세한 기능과 저장 규칙은 README.

## 빌드와 검증

- `swift build`, `swift test` — 보고 전에 항상 `swift test` 와 `scripts/selftest.sh` 를 돌린다.
- 자체 시험은 노트를 만들고 지운다. 빈 임시 폴더에서만 시작하고(아니면 종료 코드 2. 앞 단계의 노트를 읽는 `session-restore` 만 예외), 설정과 휴지통을 같이 쓰므로 한 번에 하나만 돌린다. 시험이 바꾼 설정은 시험이 되돌린다.
- 글이나 그림을 잃는 버그는 `SelfTestStability.swift` 에 먼저 재현하고(고치기 전에 실패하는 것을 확인) 고친다.
- 화면을 바꿨으면 `scripts/snapshots.sh` 로 PNG 를 뽑아 확인한다(창을 화면 밖에 그린다, 사용자 화면에 뜨지 않음).
- `scripts/bundle.sh` — 서명된 `build/Noteboard.app`. 앱을 직접 띄워 볼 때는 `-storageFolder <임시 폴더>` 를 붙여 사용자의 실제 노트 폴더를 건드리지 않는다.

## 구조

- `NoteboardCore` — 화면과 무관한 로직. 테스트(`Tests/NoteboardCoreTests`)는 이 타깃만 본다.
- `Noteboard` — AppKit 앱(Swift 5 언어 모드). 설정 창만 SwiftUI. 편집기는 TextKit 1(줄 번호가 줄 조각 단위라서).

## 규칙

- **버전**: `Sources/NoteboardCore/Version.swift` 한 곳에만 둔다. 배포는 사용자가 `scripts/release.sh <버전>` 으로 직접 한다. Claude 는 `DRY_RUN=1` 로만 돌린다. `release.sh` 가 도는 동안에는 레포 파일을 고치거나 커밋·push 하지 않는다(`Version.swift` 가 저절로 바뀌어 있으면 배포 중일 수 있다).
- **업데이트 주소**: 레포는 공개다. appcast 는 main 의 `appcast.xml`(raw 주소), dmg 는 이 레포의 릴리스 첨부 파일이고 로그인 없이 받는다. 앱은 `Accept: application/octet-stream` 헤더만 붙인다(빼면 dmg 대신 JSON 이 온다). 사용자의 토큰이나 정보를 요청에 붙이지 않는다(`PRIVACY.md` 의 약속). `SUFeedURL` 이나 `appcast.xml` 위치를 바꾸면 이미 설치된 앱이 업데이트를 못 찾으니 바꾸지 않는다. 토큰을 앱이나 레포에 넣지 않는다.
- **편집기 꾸밈**: `MarkdownStyler` 는 `didProcessEditing` 안에서 글꼴을 다시 칠하므로 끝에 `fixAttributes` 를 꼭 부른다(안 하면 한글이 안 보인다). `typingAttributes` 는 편집 처리 중에 바꾸지 않는다(글이 비면 AppKit 이 예외를 던진다).
- **저장**: 저장은 실패할 수 있다. 코드에서 노트 창을 닫을 때는 `window?.close()` 가 아니라 `closeUnlessUnsaved()` 를 쓴다(버리는 창만 `discardAndClose()`). 파일을 덮어쓰기 전에는 밖에서 바뀌었는지 보고, 읽지 못한 파일은 덮어쓰지 않는다.
- **경고 창**: 노트·파일 일로 묻거나 알릴 때는 `NoteCenter.ask` 를 거친다. `NSAlert` 를 직접 띄우면 자체 시험이 멈춘다.
- **속도**: 저장할 때마다 모든 노트를, 글자를 칠 때마다 글 전체를 다시 계산하지 않는다. 목록·검색은 `SummaryCache`, 줄 자리는 `LineIndex`, 꾸밈은 고친 문단만, 굵게·링크 같은 짝 기호는 `InlineMarks` 를 쓴다(정규식만 돌리면 긴 줄에서 멈춘다).
- **커밋 메시지**: `feat:` `fix:` `perf:` `chore:` `docs:` 머리말 뒤에 한국어 쉬운 말.
- `PLAN*.md` `REPORT*.md` 는 git 에 넣지 않는 로컬 문서다.
