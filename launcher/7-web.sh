#!/usr/bin/env bash
# [필요할 때] 백오피스 웹 5개 + Swagger UI 를 컨테이너로(빌드한 화면 + nginx 하나, 정적만 — docs/web-containers.md)
# 사용:  ./7-web.sh up       켜기 → https://<VM IP>(backoffice) · :8444 hr · :8445 mfc · :8446 rider · :8447 cdc · :8090 Swagger UI
#        ./7-web.sh down     끄기
#        ./7-web.sh status   켜져 있는지
# 먼저: ./2-up.sh <묶음>(화면이 부를 서비스 — backoffice·mfc·cdc·delivery 등). 웹만 켜면 화면은 열리지만 API 가 비어 있다.
# 브라우저는 게이트웨이 https://<VM IP>:8443 을 직접 부른다(CORS 는 게이트웨이). PC 에 VM CA 를 넣어 둔다(ops/trust-ca.ps1).
. "$(dirname "$0")/_common.sh"
cd "$RT"
case "${1:-}" in
  up)
    grep -q "^web=" images.env || { echo "웹 이미지 태그가 없다(images.env 의 web) — 빌드 VM 에서 scripts/web-build.sh"; exit 1; }
    [ -f "$PROJ/.pmart-tls/server/cert.pem" ] || { echo "서버 인증서가 없다 — runtime/tls/tls.sh issue"; exit 1; }
    [ "$(curl -s -o /dev/null -m 3 -w '%{http_code}' http://localhost:18080/ 2>/dev/null)" != 000 ] || echo "[경고] 게이트웨이가 응답하지 않는다 — 먼저 ./2-up.sh <묶음>"
    # 카카오 지도 키(라이더 관제, 2026-12-04): 키 파일 → nginx 설정 한 줄(값은 화면·로그에 내지 않는다). 없으면 빈 값 → 관제는 표
    #   kakao-web-js-key(라이더 백오피스 주소를 JavaScript SDK 도메인에 등록한 카카오 앱) → 없으면 kakao-sim-js-key
    kf=; for f in kakao-web-js-key kakao-sim-js-key; do [ -s "$KEYS/$f" ] && { kf="$KEYS/$f"; break; }; done
    kv="$( [ -n "$kf" ] && tr -cd 'A-Za-z0-9' < "$kf" )"
    vd="${PMART_VAULT_DIR:-$PROJ/.pmart-vault}"; umask 022
    printf '# 7-web.sh 가 만든다(%s) — 손으로 고치지 않는다\nset $pmart_kakao_js_key "%s";\n' "${kf##*/}" "$kv" > "$vd/web-kakao.conf" || exit 1
    echo "카카오 지도 키: ${kf:+${kf##*/} (${#kv}자)}${kf:-없음 — 라이더 관제는 표}"
    SECRETS_DIR="$KEYS" COMPOSE_PROFILES=web ./up.sh up -d web || exit 1
    addrs;;
  down) COMPOSE_PROFILES=web ./up.sh rm -sf web;;
  status) docker ps -a --filter "name=^pmart-home-web-1$" --format '웹 {{.Status}}' | grep . || echo "웹 꺼짐";;
  *) sed -n '2,7p' "$0"; exit 1;;
esac
