#!/bin/sh
# 로컬 라이더 토큰 서명키 — 처음 한 번만 만든다(infra.yml vault-keys, openssl 이 있는 이미지에서). LAN 키 아님, Git·문서에 남기지 않는다.
# 결과: <pmart-project>/.pmart-vault/rider-auth/rider-auth-signing-key.pem(PKCS#8)·rider-auth-signing-kid. vault-setup 이 Vault 에 넣는다.
set -eu
[ -z "${PMART_VAULT_NO_SECRETS:-}" ] || exit 0
RK=/vdir/rider-auth
[ -s "$RK/rider-auth-signing-key.pem" ] && exit 0
umask 077; mkdir -p "$RK"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 2>/dev/null > "$RK/rider-auth-signing-key.pem"
grep -q "BEGIN PRIVATE KEY" "$RK/rider-auth-signing-key.pem" || { rm -f "$RK/rider-auth-signing-key.pem"; echo "[vault] 라이더 서명키를 만들지 못했다" >&2; exit 1; }
printf 'pmart-local-rider-%s' "$(date +%Y%m%d%H%M)" > "$RK/rider-auth-signing-kid"
echo "[vault] 라이더 서명키 새로 만듦(.pmart-vault/rider-auth)"
