#!/usr/bin/env bash
# 팀 저장소(code-and-pick)의 새 커밋을 한 저장소(piaa1004/pmart)의 폴더로 받는다 — git subtree pull(이력째, --squash 쓰지 않음).
# 사용: ops/upstream-pull.sh <폴더> [브랜치]      예) ops/upstream-pull.sh pmart-backend      (기본 브랜치 main)
#       ops/upstream-pull.sh --list               받을 수 있는 폴더와 팀 저장소 최신 커밋
# - 커밋하지 않은 변경이 있으면 멈춘다. 충돌이 나면 평소 merge 처럼 고치고 커밋한다. 푸시는 따로(비밀값 검사 먼저).
# - GitHub "Sync fork" 는 쓰지 않는다(예전 포크 저장소용이었다). 받은 뒤 Native 이미지를 다시 만들지는 PLAN=1 scripts/build-all.sh 로 본다.
set -eu
TOP="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
ORG="${PMART_UPSTREAM_ORG:-code-and-pick}"
FOLDERS="pmart-native pmart-backend pmart-clients pmart-config pmart-mfc-simulation pmart-rider-simulation pmart-cdc-simulation pmart-all-docs pmart-native-check"
if [ "${1:-}" = "--list" ]; then
  for f in $FOLDERS; do printf '%-24s %s\n' "$f" "$(git ls-remote "https://github.com/$ORG/$f.git" refs/heads/main 2>/dev/null | cut -c1-9 || echo '?')"; done; exit 0
fi
F="${1:?폴더 이름 — ops/upstream-pull.sh --list}"; BR="${2:-main}"
case " $FOLDERS " in *" $F "*) ;; *) echo "모르는 폴더: $F"; exit 1;; esac
cd "$TOP"
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "커밋하지 않은 변경이 있다 — 먼저 커밋하거나 치운다"; exit 1; }
git subtree pull --prefix="$F" "https://github.com/$ORG/$F.git" "$BR" \
  -m "$F: 팀 저장소 $ORG/$F $BR 받음(git subtree pull)"
git log --oneline -1
