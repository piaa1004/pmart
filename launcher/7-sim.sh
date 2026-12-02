#!/usr/bin/env bash
# [필요할 때] 시뮬레이터(MFC·CDC·라이더)를 로컬 환경에 붙여 npm run dev 로 켠다 — 컨테이너가 아니다(2026-12-01 사용자 "똑같이 npm run dev 로").
# 사용:  ./7-sim.sh mfc | cdc | rider     이 창에서 돈다 — 끄기는 Ctrl+C
#        ./7-sim.sh stop [mfc|cdc|rider]  창을 닫았거나 남아 있을 때 — 포트를 붙잡은 프로세스를 하위까지(taskkill /T) 끈다
#        ./7-sim.sh status                켜져 있는지(포트 기준, 컨테이너 포함)
#   컨테이너로(2026-12-01, docs/simulator-containers.md — Node 없이, 필요한 것만):
#        ./7-sim.sh up mfc|cdc|rider      그 시뮬레이터 컨테이너만 켠다 → http://localhost:15180(MFC)·15181(라이더)·15182(CDC)
#        ./7-sim.sh down mfc|cdc|rider    그 컨테이너만 끈다
# 먼저: ./2-up.sh 로 묶음을 띄운다 — mfc: mfc(+ 주문 넣기는 checkout) · cdc: cdc · rider: delivery(+ backoffice 관제)
# 시뮬레이터 코드는 고치지 않는다. 바꾸는 것은 환경변수뿐:
#   게이트웨이 18080 · Keycloak 18180 · employee-auth 18511 · 고객 auth 18501 · cdc-inventory 18601 · cdc-outbound 18603(runtime/infra.yml netns, 127.0.0.1 만)
#   비밀 폴더 = <pmart-project>/.pmart-vault/sim-secrets(Git 밖) — 시험 직원 비밀번호(로컬 공개 시험값 pmart-local)와 로컬 라이더 서명키(vault-local.sh 가 만든 것)
#   --host 127.0.0.1 — 시뮬레이터 설정은 LAN 에 열지만(host: true) 로컬 환경은 이 PC 에서만
. "$(dirname "$0")/_common.sh"
port_of() { case "$1" in mfc) echo 5180;; rider) echo 5181;; cdc) echo 5182;; *) return 1;; esac; }
# 로컬 비밀 폴더(매번 다시 만든다 — 값은 로컬 공개 시험값과 로컬 전용 라이더 키뿐, LAN 비밀 아님). npm run dev·컨테이너 둘 다 쓴다
make_secrets() {
  SEC="$VAULT_DIR/sim-secrets"; mkdir -p "$SEC"
  for f in keycloak-claude-dev-password keycloak-claude-mfc-wrk-password keycloak-claude-mfc-sup-password keycloak-claude-mfc-sup-mk-password            keycloak-claude-mfc-sup-sj-password keycloak-claude-mfc-sup-cc-password keycloak-claude-mfc-sup-bn-password            keycloak-mfc-test-workers-password keycloak-cdc-test-workers-password keycloak-claude-cdc-sup-password; do
    printf pmart-local > "$SEC/$f"
  done
  RK="$VAULT_DIR/rider-auth"
  if [ -s "$RK/rider-auth-signing-key.pem" ]; then cp "$RK/rider-auth-signing-key.pem" "$RK/rider-auth-signing-kid" "$SEC/"
  elif [ "$1" = rider ]; then echo "[경고] 로컬 라이더 서명키가 없다($RK) — ./2-up.sh 를 한 번 돌리면 생긴다"; fi
}
pids_on() { netstat -ano 2>/dev/null | tr -d '\r' | awk -v p=":$1" '$1=="TCP" && $4=="LISTENING" && substr($2, length($2)-length(p)+1)==p {print $5}' | sort -u; }

case "${1:-}" in
  status)
    for s in mfc rider cdc; do p=$(port_of $s); pid=$(pids_on $p | tr '\n' ' '); c=$(docker ps --filter "name=^pmart-home-sim-$s-1$" --format '{{.Status}}' 2>/dev/null)
      printf '%-6s npm %s %-16s 컨테이너 1%s %s\n' $s $p "${pid:+켜짐 pid $pid}${pid:-꺼짐}" $p "${c:-꺼짐}"; done
    exit 0;;
  up|down)
    s="${2:-}"; port_of "$s" >/dev/null || { echo "사용: ./7-sim.sh $1 mfc|cdc|rider"; exit 1; }
    cd "$RT"
    if [ "$1" = down ]; then COMPOSE_PROFILES=sim-$s ./up.sh rm -sf sim-$s; exit $?; fi
    grep -q "^sim-$s=" images.env || { echo "시뮬레이터 이미지 태그가 없다(images.env 의 sim-$s) — 빌드 PC 에서 scripts/sim-build.sh $s"; exit 1; }
    make_secrets $s
    [ "$(curl -s -o /dev/null -m 3 -w '%{http_code}' http://localhost:18080/ 2>/dev/null)" != 000 ] || echo "[경고] 게이트웨이(18080)가 응답하지 않는다 — 먼저 ./2-up.sh <묶음>(mfc: mfc · cdc: cdc · rider: delivery)"
    SECRETS_DIR="$KEYS" COMPOSE_PROFILES=sim-$s ./up.sh up -d sim-$s || exit 1
    echo "$s 시뮬레이터(컨테이너) http://localhost:1$(port_of $s)   끄기: ./7-sim.sh down $s"
    exit 0;;
  stop)
    for s in ${2:-mfc rider cdc}; do
      p=$(port_of $s) || { echo "모르는 시뮬레이터: $s"; exit 1; }
      for pid in $(pids_on $p); do taskkill /PID "$pid" /T /F >/dev/null 2>&1 && echo "$s($p) 끔 — pid $pid"; done   # MSYS_NO_PATHCONV=1(_common.sh) 이라 /PID 그대로 넘어간다
    done
    exit 0;;
  mfc|cdc|rider) s=$1;;
  *) sed -n '2,5p' "$0"; exit 1;;
esac

dir="$PROJ/pmart-$s-simulation"
[ -f "$dir/package.json" ] || { echo "시뮬레이터 저장소가 없다: $dir (git clone 먼저)"; exit 1; }
[ -n "$(pids_on "$(port_of $s)")" ] && { echo "$s 시뮬레이터가 이미 켜져 있다 — ./7-sim.sh stop $s"; exit 1; }
[ "$(curl -s -o /dev/null -m 3 -w '%{http_code}' http://localhost:18080/ 2>/dev/null)" != 000 ] || echo "[경고] 게이트웨이(18080)가 응답하지 않는다 — ./2-up.sh 먼저"

make_secrets $s

export PMART_GATEWAY=http://localhost:18080 PMART_KEYCLOAK=http://localhost:18180 PMART_EMPLOYEE_AUTH=http://localhost:18511 \
       PMART_CUSTOMER_AUTH=http://localhost:18501 PMART_RIDER_ISSUER=http://localhost:8510 \
       PMART_CDC_INVENTORY=http://localhost:18601 PMART_CDC_OUTBOUND=http://localhost:18603 \
       PMART_SECRETS_DIR="$(cygpath -w "$SEC" 2>/dev/null || echo "$SEC")" \
       PMART_LABELS_DIR="$(cygpath -w "$PROJ/pmart-seed/mfc/busanjin/labels" 2>/dev/null || echo "$PROJ/pmart-seed/mfc/busanjin/labels")"
unset MSYS_NO_PATHCONV
cd "$dir"
[ -d node_modules ] || { echo "처음 — npm ci"; npm ci || exit 1; }
echo "$s 시뮬레이터 http://localhost:$(port_of $s)  (끄기 Ctrl+C)"
exec npm run dev -- --host 127.0.0.1
