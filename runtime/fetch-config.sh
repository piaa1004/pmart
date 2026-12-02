#!/bin/bash
# 팀원 PC: versions.env 의 CONFIG_SHA 로 pmart-config(private, 팀원 읽기 권한 있음)를 runtime/pmart-config 에 받는다.
# 빌드 PC 는 scripts/sync-runtime.sh 가 같은 일을 로컬 사본에서 한다.
# 사용: ./fetch-config.sh            (주소를 바꾸려면 PMART_CONFIG_URL=...)
set -eu
cd "$(dirname "$0")"; . ./versions.env
URL=${PMART_CONFIG_URL:-https://github.com/code-and-pick/pmart-config.git}
T=$(mktemp -d)
git clone -q --no-checkout "$URL" "$T/repo"
git -C "$T/repo" checkout -q "$CONFIG_SHA"
rm -rf pmart-config; mkdir -p pmart-config
git -C "$T/repo" archive "$CONFIG_SHA" | tar -x -C pmart-config
rm -rf "$T"
echo "pmart-config $CONFIG_SHA"
