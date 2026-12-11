# launcher/ 공통 — 직접 부르지 않는다. 실제 일은 pmart-native/runtime 의 스크립트가 한다(여기는 부르기만).
# GCP VM(Ubuntu)에서 돈다(2026-12-02). 비밀은 모두 저장소 밖: 키 폴더 ~/pmart/pmart-keys 와 ~/pmart/.pmart-vault(<pmart-native 의 부모> 아래 — infra.yml 기본값과 같은 곳)
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"        # pmart-native/launcher
N="$(cd "$HERE/.." && pwd)"                                # pmart-native
PROJ="$(cd "$N/.." && pwd)"                                # VM ~/pmart (pmart-native·pmart-seed·키 폴더가 있는 곳)
RT="$N/runtime"
KEYS="${PMART_KEYS_DIR:-$PROJ/pmart-keys}"                  # 외부 API 키 파일 폴더(up 때 Vault 에 채운다)
VAULT_DIR="${PMART_VAULT_DIR:-$PROJ/.pmart-vault}"          # Vault 열쇠 — 자동으로 만들어진다. 지우지 않는다. 저장소 밖
case "$VAULT_DIR/" in "$N"/*) echo "Vault 열쇠 폴더가 저장소 안이다($VAULT_DIR) — 중단"; exit 1;; esac
[ -d "$RT" ] || { echo "pmart-native 가 없다: $N"; exit 1; }
# 링크·암호 저장 기능(save)이 있는 native-secrets.sh — ① 백엔드 clone 판에 save 가 있으면 그것 ② 이 폴더의 사본(Git 제외 — 백엔드 파일이라
# 커밋하지 않는다) ③ 키 폴더의 사본
secrets_script() {
  local b="$PROJ/pmart-backend/deploy/vault/native-secrets.sh" here="$HERE"
  # 포크 사본(launcher/native-secrets.sh — 앱별 Firebase 키 이름, 2026-12-03)이 먼저
  if [ -f "$here/native-secrets.sh" ]; then echo "$here/native-secrets.sh"
  elif [ -f "$b" ] && grep -q '^save()' "$b"; then echo "$b"
  elif [ -f "$KEYS/native-secrets.sh" ]; then echo "$KEYS/native-secrets.sh"
  else echo "native-secrets.sh 를 찾지 못했다(백엔드 clone·$here·$KEYS)" >&2; return 1; fi
}
# 빌드 중에는 띄우지 않는다 — Vault 에 실제 키를 넣으면 이어서 빌드되는 앱의 AOT 가 읽을 수 있다(이미지는 공개)
no_build_running() {
  if docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^pmh-build-\|^pmh-jvm-'; then
    echo "지금 이미지 빌드 중이다 — 끝난 뒤에 다시"; exit 1
  fi
}
# 시뮬레이터 포트는 Tailscale 주소에만 연다(2026-12-11 S-12 — 공개 IP 로 열면 밖에서 직원·라이더 토큰을 받을 수 있다). runtime/.env 에
# PMART_SIM_BIND 를 적었으면 그 값, 아니면 이 VM 의 Tailscale 주소, 둘 다 없으면 infra.yml 기본값 127.0.0.1(터널로만).
if [ -z "${PMART_SIM_BIND:-}" ]; then
  PMART_SIM_BIND="$(sed -n -E 's/^PMART_SIM_BIND=([^[:space:]#]*).*/\1/p' "$RT/.env" 2>/dev/null | tail -1)"
  [ -n "$PMART_SIM_BIND" ] || PMART_SIM_BIND="$(tailscale ip -4 2>/dev/null | head -1 || true)"
  [ -n "$PMART_SIM_BIND" ] && export PMART_SIM_BIND || unset PMART_SIM_BIND
fi
# VM 고정 공개 IP(runtime/.env 의 PMART_PUBLIC_HOST) — 화면에 주소를 보여 줄 때만 쓴다
pub() { sed -n -E 's/^PMART_PUBLIC_HOST=([^[:space:]#]*).*/\1/p' "$RT/.env" 2>/dev/null | tail -1; }
addrs() { local h; h="$(pub)"; echo "백오피스 https://$h (hr :8444 · mfc :8445 · rider :8446 · cdc :8447) · 게이트웨이 https://$h:8443 · Swagger :8090 · Grafana :3000 · Kibana :5601"; }
