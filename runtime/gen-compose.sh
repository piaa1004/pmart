#!/bin/bash
# 묶음별 docker compose 파일 — runtime/compose.<묶음>.yml (생성 파일, 직접 고치지 않는다. 2026-12-01 사용자 "묶음별 파일 여러 개")
# 정본은 그대로 infra.yml + profiles.txt(→ apps.yml). 이 스크립트가 묶음마다 필요한 서비스만 골라 한 파일로 펼친다.
# - 그 묶음을 띄울 때 up.sh 가 켜는 인프라(es·keycloak·zipkin·pgvector·indexer — 기본값 기준)까지 넣고 profiles: 는 뺀다 → 파일만 고르면 전부 뜬다
# - ${변수} 는 펼치지 않는다(값은 runtime/.env — compose 가 같은 폴더의 .env 를 읽는다). 경로도 상대 경로 그대로(파일은 runtime/ 에 둔다)
# - 이미지 태그는 지금 images.env 값으로 적힌다. config-server 태그도 파일에 적는다
# 사용(runtime 폴더에서):  docker compose -f compose.shop.yml up -d --remove-orphans   (Vault 준비는 파일 안의 vault-setup 이 먼저 한다. 다른 묶음 앱은 내려간다 — 데이터는 볼륨에 남는다)
#   첫 기동(시험 데이터 넣기): docker compose -f compose.first.yml up -d   (= setup,backoffice,mfc,mail,cdc)
# 여러 묶음을 함께: up.sh(COMPOSE_PROFILES=shop,mfc) 를 쓰거나 compose.all.yml.
# 언제 부르나: 손으로만 — 이미지를 push 한 뒤(gen-apps.sh 다음). 빌드 중에는 부르지 않는다(받는 PC 에 없는 새 태그가 들어간다)
# 두 벌을 같이 만든다(2026-12-02 사용자 "42기가 GCP VM 에서 실행될 compose 를 프로파일별로" — fork piaa1004/pmart-native):
#   local → compose.<묶음>.yml     팀원 Windows 노트북(Docker 8~16GB) — 지금까지와 같다
#   vm    → compose.vm.<묶음>.yml  GCP Linux VM(메모리 42GB, Ubuntu 24.04) — 이미지 기본 piaa73, Linux 키 폴더, 인프라 힙 키움(아래 vm_sed)
#   하나만: GEN_MODES=vm ./gen-compose.sh
set -eu
cd "$(dirname "$0")"
[ -f versions.env ] && [ -f apps.yml ] || { echo "versions.env·apps.yml 이 먼저 있어야 한다(./gen-apps.sh)" >&2; exit 1; }
CST="$(awk -F= '$1=="config-server"{print $2}' images.env)"
[ -n "$CST" ] || { echo "images.env 에 config-server 태그가 없다" >&2; exit 1; }
tagof() { awk -F= -v k="$1" '$1==k{print $2}' images.env; }
WEBT="$(tagof web)"; SMT="$(tagof sim-mfc)"; SCT="$(tagof sim-cdc)"; SRT="$(tagof sim-rider)"   # 없으면 그 덧붙임 파일은 만들지 않는다
# 이름=고를 profile. first = 첫 기동·시험 데이터 넣기(launcher/6-seed-all.sh 가 요구하는 묶음 — 2026-12-01 사용자 "compose 파일로")
BUNDLES="setup shop checkout delivery mfc cdc backoffice search ai mail all first=setup,backoffice,mfc,mail,cdc web sim-mfc sim-cdc sim-rider"
# web·sim-* 는 덧붙여 켜는 파일 — 묶음 파일로 켠 뒤 `docker compose -f compose.web.yml up -d`(--remove-orphans 없이 — 붙이면 묶음 앱이 내려간다)
dc() { CONFIG_SERVER_TAG="$CST" docker compose -f infra.yml -f apps.yml "$@"; }
full="$(mktemp)"; trap 'rm -f "$full"' EXIT
dc config --no-interpolate --no-path-resolution > "$full"
# VM 용으로 바꾸는 것 — 값은 모두 ${변수:-기본값} 의 기본값만 바꾼다(runtime/.env 로 다시 바꿀 수 있다)
#  - 이미지 계정: 기본 piaa73(VM_REGISTRY 로 바꿈). Docker Hub 공개 저장소라 로그인 없이 받는다
#  - 키 폴더: C:/pmart-keys 는 Linux 에서 vault-setup 이 "invalid volume specification" 으로 멈춘다(2026-12-01 빌드 VM 실측)
#    → runtime 기준 ../../pmart-keys = ~/pmart-project/pmart-keys(Vault 열쇠 폴더 ../../.pmart-vault 와 같은 자리, VM 사용자 이름과 상관없음)
#  - 인프라 힙(추정 — 42GB 에서 여유가 커서 올림, 아직 VM 실측 없음): ES 1g, Kafka·Connect 1g, Logstash 512m. 앱 힙(APP_XMX 256m·product-content 1g)은 실측대로 둔다
VM_REGISTRY="${VM_REGISTRY:-docker.io/piaa73}"
vm_sed() {
  sed \
    -e "s|\${IMAGE_REGISTRY:-docker.io/heeji4445}|\${IMAGE_REGISTRY:-$VM_REGISTRY}|g" \
    -e "s|\${SECRETS_DIR:-C:/pmart-keys}|\${SECRETS_DIR:-../../pmart-keys}|g" \
    -e "s|\${ES_HEAP:--Xms512m -Xmx512m}|\${ES_HEAP:--Xms1g -Xmx1g}|" \
    -e "s|\${KAFKA_HEAP:--Xmx768m -Xms256m}|\${KAFKA_HEAP:--Xmx1g -Xms512m}|" \
    -e "s|\${CONNECT_HEAP:--Xmx768m -Xms256m}|\${CONNECT_HEAP:--Xmx1g -Xms512m}|" \
    -e "s|\${LOGSTASH_HEAP:--Xms256m -Xmx256m}|\${LOGSTASH_HEAP:--Xms512m -Xmx512m}|"
}
for mode in ${GEN_MODES:-local vm}; do
case $mode in local) pre=compose; post=cat;; vm) pre=compose.vm; post=vm_sed;; *) echo "GEN_MODES 는 local·vm" >&2; exit 1;; esac
for e in $BUNDLES; do
  b=${e%%=*}; sel=${e#*=}
  case $b in web) t=$WEBT;; sim-mfc) t=$SMT;; sim-cdc) t=$SCT;; sim-rider) t=$SRT;; *) t=x;; esac
  [ -n "$t" ] || { rm -f "$pre.$b.yml"; echo "$pre.$b.yml  건너뜀(images.env 에 $b 태그 없음 — 먼저 빌드·push)"; continue; }
  # up.sh 기본값과 같은 인프라: es·keycloak·zipkin·pgvector 는 늘, indexer(logstash)는 상품 색인이 도는 묶음만
  p="$sel,es,keycloak,zipkin,pgvector"
  case ",$sel," in *,setup,*|*,shop,*|*,checkout,*|*,delivery,*|*,search,*|*,all,*) p="$p,indexer";; esac
  keep=" $(COMPOSE_PROFILES=$p dc config --services 2>/dev/null | tr '\n' ' ') "
  # 덧붙여 켜는 파일은 그 서비스 + netns(같은 네트워크)만 — 인프라는 묶음 파일이 이미 띄웠다(넣으면 켤 때 인프라 설정을 다시 맞춘다)
  case $b in web|sim-*) keep=" netns $b ";; esac
  out="$pre.$b.yml"
  {
    echo "# 생성 파일(gen-compose.sh) — 묶음 '$b'. 고치려면 profiles.txt·infra.yml 을 고치고 ./gen-apps.sh && ./gen-compose.sh(이미지 push 뒤)"
    [ $mode = vm ] && echo "# GCP Linux VM(42GB) 용 — 이미지 기본 $VM_REGISTRY, 키 폴더 기본 ~/pmart-project/pmart-keys, 인프라 힙 키움. VM 에서 켜는 법: docs/gcp-vm-run.md"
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
      # ${PMART_VAULT_DIR:-…} 경로는 펼치지 않으면 compose 가 볼륨 이름으로 읽는다 → 원래대로 bind
      /source: \$\{(PMART_VAULT_DIR|SECRETS_DIR|PMART_SEED_DIR)/ { vd=1; print; next }
      vd && /type: volume/ { sub("type: volume", "type: bind"); print; next }
      vd && /volume: \{\}/ { vd=0; sub("volume: \\{\\}", "bind: {}"); print; next }
      { print }
    ' | sed \
      -e "s|\${CONFIG_SERVER_TAG:?images.env}|$CST|" \
      -e "s|\${WEB_TAG:-none}|$WEBT|" -e "s|\${SIM_MFC_TAG:-none}|$SMT|" -e "s|\${SIM_CDC_TAG:-none}|$SCT|" -e "s|\${SIM_RIDER_TAG:-none}|$SRT|" \
      -e "s|\${PMART_EMPLOYEE_AUTH_PROFILES:-local,home}|\${PMART_EMPLOYEE_AUTH_PROFILES:-local,home,keycloak}|" | $post
  } > "$out"
  echo "$out  서비스 $(echo $keep | wc -w)"
done
done
