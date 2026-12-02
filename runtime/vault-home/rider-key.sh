#!/bin/sh
# 로컬 라이더 토큰 서명키 — 처음 한 번만 만든다(infra.yml vault-keys, openssl 이 있는 이미지에서). LAN 키 아님, Git·문서에 남기지 않는다.
# 결과: <pmart-project>/.pmart-vault/rider-auth/rider-auth-signing-key.pem(PKCS#8)·rider-auth-signing-kid. vault-setup 이 Vault 에 넣는다.
# 시뮬레이터 비밀 폴더 .pmart-vault/sim-secrets 도 여기서 만든다(2026-12-02 — compose 파일만으로 sim-* 를 켤 수 있게. launcher/7-sim.sh make_secrets 와 같은 내용)
set -eu
[ -z "${PMART_VAULT_NO_SECRETS:-}" ] || exit 0
RK=/vdir/rider-auth
if [ ! -s "$RK/rider-auth-signing-key.pem" ]; then
  umask 077; mkdir -p "$RK"
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 2>/dev/null > "$RK/rider-auth-signing-key.pem"
  grep -q "BEGIN PRIVATE KEY" "$RK/rider-auth-signing-key.pem" || { rm -f "$RK/rider-auth-signing-key.pem"; echo "[vault] 라이더 서명키를 만들지 못했다" >&2; exit 1; }
  printf 'pmart-local-rider-%s' "$(date +%Y%m%d%H%M)" > "$RK/rider-auth-signing-kid"
  echo "[vault] 라이더 서명키 새로 만듦(.pmart-vault/rider-auth)"
fi
# 시뮬레이터 비밀(로컬 공개 시험값 pmart-local + 로컬 라이더 서명키 — LAN 비밀 아님). 매번 다시 쓴다
SEC=/vdir/sim-secrets; umask 022; mkdir -p "$SEC"
for f in keycloak-claude-dev-password keycloak-claude-mfc-wrk-password keycloak-claude-mfc-sup-password keycloak-claude-mfc-sup-mk-password \
         keycloak-claude-mfc-sup-sj-password keycloak-claude-mfc-sup-cc-password keycloak-claude-mfc-sup-bn-password \
         keycloak-mfc-test-workers-password keycloak-cdc-test-workers-password keycloak-claude-cdc-sup-password; do
  printf pmart-local > "$SEC/$f"
done
cp "$RK/rider-auth-signing-key.pem" "$RK/rider-auth-signing-kid" "$SEC/"
chmod 644 "$SEC"/*   # 시뮬레이터 컨테이너(node 사용자)가 읽는다
