#!/bin/bash
# versions.env 의 CONFIG_SHA 판 pmart-config 를 runtime/pmart-config 에 꺼낸다(VM·다른 PC 용 — 빌드 PC 는 scripts/sync-runtime.sh 가 같은 일을 한다).
# 한 저장소(piaa1004/pmart, 2026-12-04): pmart-config 는 저장소의 pmart-config/ 폴더. 합치기 전 커밋(예 147f141)은 폴더 없이 루트에 있다.
# 이 파일이 저장소 안에 있으면 그 저장소에서, 아니면(파일만 올린 VM 등) PMART_REPO_URL 에서 받는다(private — GitHub 로그인 필요).
# 사용: ./fetch-config.sh            (주소를 바꾸려면 PMART_REPO_URL=...)
set -eu
cd "$(dirname "$0")"; . ./versions.env
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
if TOP=$(git -C .. rev-parse --show-toplevel 2>/dev/null) && git -C "$TOP" cat-file -e "$CONFIG_SHA^{commit}" 2>/dev/null; then :
else
  TOP="$T/repo"; git clone -q --no-checkout --filter=blob:none "${PMART_REPO_URL:-https://github.com/piaa1004/pmart.git}" "$TOP"
fi
if git -C "$TOP" cat-file -e "$CONFIG_SHA:pmart-config" 2>/dev/null; then TREE="$CONFIG_SHA:pmart-config"; else TREE="$CONFIG_SHA^{tree}"; fi
mkdir -p "$T/out"; git -C "$TOP" archive "$TREE" | tar -x -C "$T/out"
rm -rf pmart-config; mv "$T/out" pmart-config
echo "pmart-config $CONFIG_SHA"
