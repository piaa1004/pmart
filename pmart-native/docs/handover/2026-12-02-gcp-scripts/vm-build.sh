#!/bin/bash
# 사용: bash vm-build.sh <앱 ...>   — build-all.sh 로 앱을 하나씩(FORCE 없음: images.env 에 없는 앱은 빌드), 끝나면 결과 요약
# PUSH=1 이면 빌드에 성공한 앱을 바로 push.sh 로 올린다
cd ~/pmart-project/pmart-native
S=$(date +%s)
bash scripts/build-all.sh "$@" > /tmp/build-last.log 2>&1; rc=$?
grep -vE '^\s*$' /tmp/build-last.log | grep -vE 'Downloading|Downloaded|Pulling|Waiting|Extracting|Verifying|Pull complete|Already exists' | tail -12
echo "build-all exit=$rc, $(( $(date +%s) - S ))초"
echo "== images.env"; cat runtime/images.env
echo "== summary"; tail -4 logs/summary.txt 2>/dev/null
if [ -n "${PUSH:-}" ] && [ $rc = 0 ]; then echo "== push"; bash scripts/push.sh "$@" 2>&1 | tail -5; fi
echo "== 메모리"; free -g | sed -n 2p; df -h / | tail -1
