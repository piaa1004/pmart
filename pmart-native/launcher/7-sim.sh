#!/usr/bin/env bash
# [필요할 때] 시뮬레이터(MFC·CDC·라이더) 컨테이너를 켠다(docs/simulator-containers.md — node 에서 vite 그대로, 시뮬레이터 코드 수정 없음).
# 사용:  ./7-sim.sh up mfc|cdc|rider      그 시뮬레이터만 켠다 → VM 127.0.0.1:15180(MFC)·15181(라이더)·15182(CDC)
#        ./7-sim.sh down mfc|cdc|rider    그 컨테이너만 끈다
#        ./7-sim.sh status                켜져 있는지
# 화면은 PC 에서 SSH 터널로 연다: ops/run-vm.sh tunnel → http://localhost:15180 등(시뮬레이터는 공개 포트에 열지 않는다)
# 먼저: ./2-up.sh 로 묶음을 띄운다 — mfc: mfc(+ 주문 넣기는 checkout) · cdc: cdc · rider: delivery(+ backoffice 관제)
# 비밀 폴더 = ~/pmart/.pmart-vault/sim-secrets(Git 밖) — 시험 직원 비밀번호(로컬 공개 시험값 pmart-local)와 로컬 라이더 서명키(vault-keys 가 만든 것)
. "$(dirname "$0")/_common.sh"
port_of() { case "$1" in mfc) echo 5180;; rider) echo 5181;; cdc) echo 5182;; *) return 1;; esac; }
make_secrets() {   # 매번 다시 만든다 — 값은 로컬 공개 시험값과 로컬 전용 라이더 키뿐(LAN 비밀 아님)
  SEC="$VAULT_DIR/sim-secrets"; mkdir -p "$SEC"
  for f in keycloak-claude-dev-password keycloak-claude-mfc-wrk-password keycloak-claude-mfc-sup-password keycloak-claude-mfc-sup-mk-password \
           keycloak-claude-mfc-sup-sj-password keycloak-claude-mfc-sup-cc-password keycloak-claude-mfc-sup-bn-password \
           keycloak-mfc-test-workers-password keycloak-cdc-test-workers-password keycloak-claude-cdc-sup-password; do
    printf pmart-local > "$SEC/$f"
  done
  RK="$VAULT_DIR/rider-auth"
  if [ -s "$RK/rider-auth-signing-key.pem" ]; then cp "$RK/rider-auth-signing-key.pem" "$RK/rider-auth-signing-kid" "$SEC/"
  elif [ "$1" = rider ]; then echo "[경고] 로컬 라이더 서명키가 없다($RK) — ./2-up.sh 를 한 번 돌리면 생긴다"; fi
}
case "${1:-}" in
  status)
    for s in mfc rider cdc; do c=$(docker ps --filter "name=^pmart-home-sim-$s-1$" --format '{{.Status}}' 2>/dev/null)
      printf '%-6s 127.0.0.1:1%s %s\n' $s "$(port_of $s)" "${c:-꺼짐}"; done;;
  up|down)
    s="${2:-}"; port_of "$s" >/dev/null || { echo "사용: ./7-sim.sh $1 mfc|cdc|rider"; exit 1; }
    cd "$RT"
    if [ "$1" = down ]; then COMPOSE_PROFILES=sim-$s ./up.sh rm -sf sim-$s; exit $?; fi
    grep -q "^sim-$s=" images.env || { echo "시뮬레이터 이미지 태그가 없다(images.env 의 sim-$s) — 빌드 VM 에서 scripts/sim-build.sh $s"; exit 1; }
    make_secrets $s
    [ "$(curl -s -o /dev/null -m 3 -w '%{http_code}' http://localhost:18080/ 2>/dev/null)" != 000 ] || echo "[경고] 게이트웨이가 응답하지 않는다 — 먼저 ./2-up.sh <묶음>(mfc: mfc · cdc: cdc · rider: delivery)"
    if [ "$s" = rider ]; then   # 카카오 REST 키(값은 화면에 내지 않는다): 시뮬레이션 카카오 앱 키 kakao-sim-rest-key 가 있으면 그것, 없으면 백엔드 모빌리티 키
      for kf in kakao-sim-rest-key kakao-mobility-rest-api-key; do [ -s "$KEYS/$kf" ] && { export KAKAO_MOBILITY_REST_KEY="$(tr -d '\r\n ' < "$KEYS/$kf")"; echo "카카오 키: 키 폴더 $kf"; break; }; done
      # 지도(카카오 JavaScript 키, 공개값 — 시뮬레이션 카카오 앱의 JavaScript SDK 도메인에 http://localhost:15181 등록 필요). 없으면 대체 지도
      [ -s "$KEYS/kakao-sim-js-key" ] && { export VITE_KAKAO_JS_KEY="$(tr -d '\r\n ' < "$KEYS/kakao-sim-js-key")"; echo "카카오 지도 키: 키 폴더 kakao-sim-js-key"; }
      [ -n "${KAKAO_MOBILITY_REST_KEY:-}" ] || echo "[경고] 카카오 REST 키 파일이 없다(키 폴더 kakao-sim-rest-key) — 길은 직선, 다시 배송 주소 검색은 거절"
    fi
    SECRETS_DIR="$KEYS" COMPOSE_PROFILES=sim-$s ./up.sh up -d sim-$s || exit 1
    echo "$s 시뮬레이터(컨테이너) https://$(sed -n -E 's/^PMART_PUBLIC_HOST=([^[:space:]#]*).*/\1/p' .env | tail -1):1$(port_of $s) (방화벽 = 내 IP 만)   끄기: ./7-sim.sh down $s";;
  *) sed -n '2,7p' "$0"; exit 1;;
esac
