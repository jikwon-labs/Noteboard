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

# 시험은 폴더를 비우므로, 무엇이라도 들어 있거나 안을 볼 수 없는 폴더에서는 시작하지 않아야 한다.
DIR="$(mktemp -d)/notes"
mkdir -p "$DIR" && echo "지우면 안 되는 글" > "$DIR/장보기.txt"
for mode in 1 session-save stability; do
  for permission in 755 300; do
    chmod "$permission" "$DIR"
    code=0
    NOTEBOARD_SELFTEST="$mode" "$BIN/Noteboard" -storageFolder "$DIR" || code=$?
    # 2 는 "시작하지 않았다" 는 뜻이다. 다른 값은 시험이 돌다가 실패하거나 죽은 것이다.
    if [ "$code" != 2 ]; then echo "FAIL 비어 있지 않은 폴더에서 시험이 돌았다($mode, $permission, 종료 코드 $code)"; exit 1; fi
    chmod 755 "$DIR"
    if [ "$(ls "$DIR")" != "장보기.txt" ] || [ "$(cat "$DIR/장보기.txt")" != "지우면 안 되는 글" ]; then echo "FAIL 시험이 남의 파일을 건드렸다($mode, $permission)"; exit 1; fi
  done
done
echo "ok   비어 있지 않거나 안을 볼 수 없는 폴더에서는 시험을 시작하지 않는다"
