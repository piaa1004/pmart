#!/usr/bin/env bash
# [새 PC 이거나 키가 바뀌었을 때] 드라이브 묶음을 받아 키 폴더(~/pmart/pmart-keys)를 채운다(VM 에서).
# 0번을 했으면 묻지 않고, 안 했으면 링크·암호를 묻는다. 이미 있는 다른 내용의 파일은 덮어쓰지 않는다.
. "$(dirname "$0")/_common.sh"
s="$(secrets_script)" || exit 1

PMART_NATIVE_URL_FILE="$VAULT_DIR/native-secrets-url" PMART_NATIVE_PASS_FILE="$VAULT_DIR/native-secrets-pass" bash "$s" fetch "$KEYS"
