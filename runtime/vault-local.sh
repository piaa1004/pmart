#!/bin/bash
# 로컬 Vault 준비만 따로 돌리기(손으로 — 평소에는 필요 없다). 2026-12-01 부터 실제 일은 compose 의 한 번 도는 컨테이너가 한다:
#   vault-keys(라이더 서명키 처음 한 번, vault-home/rider-key.sh) → vault-setup(init·풀기·AppRole·비밀 채우기, vault-home/vault-setup.sh)
#   config-server 가 vault-setup 이 끝나기를 기다리므로 `docker compose -f compose.<묶음>.yml up -d` 한 번이면 된다(사용자 "compose 파일로 기동, sh 말고").
# 이 스크립트: 앱은 건드리지 않고 Vault 만 다시 채울 때(키 폴더가 바뀌었을 때 등). 결과 줄을 화면에 보여 준다.
set -eu
cd "$(dirname "$0")"
export CONFIG_SERVER_TAG="${CONFIG_SERVER_TAG:-$(awk -F= '$1=="config-server"{print $2}' images.env)}"
docker compose -f infra.yml -f apps.yml up -d netns vault
docker compose -f infra.yml -f apps.yml up --no-log-prefix vault-keys vault-setup
