#!/bin/bash
# 묶음별 docker compose 파일 — runtime/compose.<묶음>.yml (생성 파일, 직접 고치지 않는다. 2026-12-01 사용자 "묶음별 파일 여러 개")
# 실행 대상은 GCP VM(42GB, Ubuntu) 한 대(2026-12-02). 정본은 infra.yml + profiles.txt(→ apps.yml). 이 스크립트가 묶음마다 필요한 서비스만 골라 한 파일로 펼친다.
# - 인프라(DB·Kafka·Vault·Keycloak·ES·감시·로그)는 모든 묶음 파일에 들어간다(profile 없음). logstash(검색 색인)는 상품 색인이 도는 묶음만
# - ${변수} 는 펼치지 않는다(값은 runtime/.env — compose 가 같은 폴더의 .env 를 읽는다. PMART_PUBLIC_HOST 는 꼭 있어야 한다)
# - 이미지 태그는 지금 images.env 값으로 적힌다. config-server·web·sim 태그도 파일에 적는다
# 사용(VM 의 runtime 폴더에서):  docker compose -f compose.shop.yml up -d --remove-orphans   (다른 묶음 앱은 내려간다 — 데이터는 볼륨에 남는다)
#   첫 기동(시험 데이터 넣기): docker compose -f compose.first.yml up -d   (= setup,backoffice,mfc,mail,cdc)
# 여러 묶음을 함께: up.sh(COMPOSE_PROFILES=shop,mfc) 를 쓰거나 compose.all.yml.
# 언제 부르나: 이미지를 push 한 뒤(gen-apps.sh 다음 — 빌드 VM 이 끝나면 ops/build-vm.sh fetch 가 images.env 를 가져온다)
# 묶음 목록을 바꾸려면 BUNDLES="이름=묶음,묶음 …" — 예 BUNDLES="ops=delivery,backoffice,mfc" ./gen-compose.sh
set -eu
cd "$(dirname "$0")"
[ -f versions.env ] && [ -f apps.yml ] || { echo "versions.env·apps.yml 이 먼저 있어야 한다(./gen-apps.sh)" >&2; exit 1; }
tagof() { awk -F= -v k="$1" '$1==k{print $2}' images.env; }
CST="$(tagof config-server)"
[ -n "$CST" ] || { echo "images.env 에 config-server 태그가 없다" >&2; exit 1; }
WEBT="$(tagof web)"; SMT="$(tagof sim-mfc)"; SCT="$(tagof sim-cdc)"; SRT="$(tagof sim-rider)"   # 없으면 그 덧붙임 파일은 만들지 않는다
# 이름=고를 profile. first = 첫 기동·시험 데이터 넣기(launcher/6-seed-all.sh 가 요구하는 묶음 — 2026-12-01 사용자 "compose 파일로")
BUNDLES="${BUNDLES:-setup shop checkout delivery mfc cdc backoffice search ai mail all first=setup,backoffice,mfc,mail,cdc web sim-mfc sim-cdc sim-rider}"
# web·sim-* 는 덧붙여 켜는 파일 — 묶음 파일로 켠 뒤 `docker compose -f compose.web.yml up -d`(--remove-orphans 없이 — 붙이면 묶음 앱이 내려간다)
# 펼치기만 하므로 PMART_PUBLIC_HOST 가 없어도 되게 자리값을 준다(--no-interpolate 라 파일에는 ${…} 그대로 남는다)
dc() { PMART_PUBLIC_HOST="${PMART_PUBLIC_HOST:-x}" CONFIG_SERVER_TAG="$CST" docker compose -f infra.yml -f apps.yml "$@"; }
full="$(mktemp)"; trap 'rm -f "$full"' EXIT
dc config --no-interpolate --no-path-resolution > "$full"
for e in $BUNDLES; do
  b=${e%%=*}; sel=${e#*=}
  case $b in web) t=$WEBT;; sim-mfc) t=$SMT;; sim-cdc) t=$SCT;; sim-rider) t=$SRT;; *) t=x;; esac
  [ -n "$t" ] || { rm -f "compose.$b.yml"; echo "compose.$b.yml  건너뜀(images.env 에 $b 태그 없음 — 먼저 빌드·push)"; continue; }
  p="$sel"
  case ",$sel," in *,setup,*|*,shop,*|*,checkout,*|*,delivery,*|*,search,*|*,all,*) p="$p,indexer";; esac
  keep=" $(COMPOSE_PROFILES=$p dc config --services 2>/dev/null | tr '\n' ' ') "
  # 덧붙여 켜는 파일은 그 서비스 + netns(같은 네트워크)만 — 인프라는 묶음 파일이 이미 띄웠다(넣으면 켤 때 인프라 설정을 다시 맞춘다)
  case $b in web|sim-*) keep=" netns $b ";; esac
  out="compose.$b.yml"
  {
    echo "# 생성 파일(gen-compose.sh) — VM 묶음 '$b'. 고치려면 profiles.txt·infra.yml 을 고치고 ./gen-apps.sh && ./gen-compose.sh(이미지 push 뒤)"
    case $b in
      web|sim-*) echo "# 덧붙여 켜는 파일 — 묶음 파일로 켠 뒤(runtime 폴더에서): docker compose -f $out up -d   (--remove-orphans 를 붙이지 않는다 — 묶음 앱이 내려간다). 이것만 끄기: docker compose -f $out rm -sf $b";;
      *) echo "# 사용(runtime 폴더에서): docker compose -f $out up -d --remove-orphans   — Vault 준비(vault-keys·vault-setup)도 이 파일 안에서 먼저 돈다. 끄기: docker compose -f $out down";;
    esac
    awk -v keep="$keep" '
      /^[a-z]/ { sec=$0; skip=0; inprof=0; print; next }
      sec=="services:" && /^  [a-z0-9-]+:$/ { n=$1; sub(":","",n); skip = (index(keep, " " n " ") == 0); inprof=0; if (!skip) print; next }
      skip { next }
      sec=="services:" && /^    profiles:/ { inprof=1; next }
      inprof && /^      - / { next }
      { inprof=0; print }
    ' "$full" | awk '
      # ${…_DIR:-…} 경로는 펼치지 않으면 compose 가 볼륨 이름으로 읽는다 → 원래대로 bind
      /source: \$\{(PMART_VAULT_DIR|SECRETS_DIR|PMART_SEED_DIR|PMART_TLS_DIR)/ { vd=1; print; next }
      vd && /type: volume/ { sub("type: volume", "type: bind"); print; next }
      vd && /volume: \{\}/ { vd=0; sub("volume: \\{\\}", "bind: {}"); print; next }
      { print }
    ' | sed \
      -e "s|\${CONFIG_SERVER_TAG:?images.env}|$CST|" \
      -e "s|\${WEB_TAG:-none}|$WEBT|" -e "s|\${SIM_MFC_TAG:-none}|$SMT|" -e "s|\${SIM_CDC_TAG:-none}|$SCT|" -e "s|\${SIM_RIDER_TAG:-none}|$SRT|"
  } > "$out"
  echo "$out  서비스 $(echo $keep | wc -w)"
done
