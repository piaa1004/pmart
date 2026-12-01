#!/usr/bin/env bash
# [처음 한 번, 선택] 드라이브 링크·묶음 암호를 이 PC 에 저장한다 → 1번이 묻지 않는다.
# 링크·암호는 화면에 보이지 않게 직접 입력한다. 실제로 풀어 보고 맞을 때만 저장(.pmart-vault/native-secrets-url·-pass).
# 이 대화(Claude)의 ! 로 돌리지 않는다 — Git Bash 창에서.
. "$(dirname "$0")/_common.sh"
s="$(secrets_script)" || exit 1
# MSYS_NO_PATHCONV 를 끄고 부른다(1-keys-fetch.sh 와 같은 이유 — curl 23)
env -u MSYS_NO_PATHCONV PMART_NATIVE_URL_FILE="$VAULT_DIR/native-secrets-url" PMART_NATIVE_PASS_FILE="$VAULT_DIR/native-secrets-pass" bash "$s" save
