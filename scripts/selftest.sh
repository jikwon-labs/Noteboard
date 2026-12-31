#!/bin/bash
# 실제 창으로 저장 흐름(저장·제목 변경·포맷 전환·외부 수정·빈 노트 삭제·휴지통)과 체크리스트·링크·태그·고정·보내고 닫기·그림판을 돌려 본다.
# 시험 노트는 빈 임시 폴더에서만 만든다(휴지통 시험 파일은 휴지통에 남는다).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
BIN="$(swift build --show-bin-path)"
DIR="$(mktemp -d)/notes"
NOTEBOARD_SELFTEST=1 "$BIN/Noteboard" -storageFolder "$DIR"

# 껐다 켜기: 창을 열어 둔 채 끄고, 새로 켠 앱이 그대로 되살리는지 본다.
DIR="$(mktemp -d)/notes"
NOTEBOARD_SELFTEST=session-save "$BIN/Noteboard" -storageFolder "$DIR"
NOTEBOARD_SELFTEST=session-restore "$BIN/Noteboard" -storageFolder "$DIR"

# 저장 실패, 다른 프로그램과 겹친 수정, 아무렇게나 하는 조작에도 글을 잃거나 죽지 않는지 본다.
DIR="$(mktemp -d)/notes"
NOTEBOARD_SELFTEST=stability "$BIN/Noteboard" -storageFolder "$DIR"
