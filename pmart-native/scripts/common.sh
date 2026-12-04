# 공통 — 저장소 경로는 이 파일 위치(scripts/..)에서 계산한다. 빌드는 별도 빌드 VM(Linux, ops/build-vm.sh — 2026-12-02)에서만 돈다.
W="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# 빌드 PC 설정(.env, Git 제외) → 고정 버전(runtime/versions.env, 커밋)
[ -f "$W/.env" ] && { set -a; . "$W/.env"; set +a; }
[ -f "$W/runtime/versions.env" ] && { set -a; . "$W/runtime/versions.env"; set +a; }
IMAGE_REGISTRY=${IMAGE_REGISTRY:-docker.io/piaa73}   # 사용자 본인 Docker Hub 계정(2026-12-02)

# ---- 한 저장소(piaa1004/pmart, 2026-12-04) ----
# 백엔드·config·앱·시뮬레이터는 같은 저장소의 폴더(<저장소>/pmart-backend, pmart-config, pmart-clients, pmart-*-simulation).
# BACKEND_DIR·CONFIG_DIR 를 주지 않으면 그 폴더. 커밋 번호는 저장소 전체 것이고, 합치기 전 커밋(예 백엔드 862a102, config 147f141)은
# git subtree add 로 이력째 들어와 있어 그대로 쓸 수 있다(그 커밋에서는 폴더 없이 루트에 그 저장소 파일이 있다).
# git 명령은 저장소 루트(src_top)에서, 커밋 대신 그 폴더의 tree(src_tree)로 부른다 — 경로는 예전처럼 그 폴더 기준(contracts/…, services/…).
PROJ="$(cd "$W/.." && pwd)"
BACKEND_DIR=${BACKEND_DIR:-$PROJ/pmart-backend}
CONFIG_DIR=${CONFIG_DIR:-$PROJ/pmart-config}
src_top()  { git -C "$1" rev-parse --show-toplevel; }
src_rel()  { local p; p=$(git -C "$1" rev-parse --show-prefix) || return 1; echo "${p%/}"; }
# src_tree <폴더> <커밋> → 그 커밋에서 그 폴더의 tree id(합치기 전 커밋이면 루트 tree)
src_tree() { local top rel; top=$(src_top "$1") || return 1; rel=$(src_rel "$1")
  if [ -n "$rel" ] && git -C "$top" cat-file -e "$2:$rel" 2>/dev/null; then git -C "$top" rev-parse "$2:$rel"
  else git -C "$top" rev-parse --verify -q "$2^{tree}"; fi; }
# src_commit <폴더> [커밋] → 그 폴더를 마지막으로 바꾼 커밋(이미지 태그·고정 판 — 다른 폴더만 바뀐 커밋으로 태그가 바뀌지 않게)
#   subtree add·pull 로 들어온 판(폴더 내용이 가져온 원래 커밋과 같음)이면 그 원래 커밋 번호(예 시뮬레이터 4f08c7f)를 돌려준다
src_commit() { local top rel c t p; top=$(src_top "$1") || return 1; rel=$(src_rel "$1")
  c=$(git -C "$top" rev-parse --verify -q "${2:-HEAD}^{commit}") || return 1
  [ -n "$rel" ] && git -C "$top" cat-file -e "$c:$rel" 2>/dev/null || { echo "$c"; return; }
  c=$(git -C "$top" log -1 --format=%H "$c" -- "$rel"); t=$(git -C "$top" rev-parse "$c:$rel")
  for p in $(git -C "$top" rev-list --parents -n1 "$c" | cut -d' ' -f2-); do
    git -C "$top" cat-file -e "$p:$rel" 2>/dev/null && continue            # 폴더가 있는 부모 = 이 저장소 쪽 판
    [ "$(git -C "$top" rev-parse "$p^{tree}")" = "$t" ] && { echo "$p"; return; }
  done; echo "$c"; }
src_dirty() { git -C "$1" status --porcelain -- . "${@:2}"; }   # 그 폴더(또는 그 안 경로)에 커밋하지 않은 변경

PROJECT=pmart-home                 # compose 프로젝트 이름(runtime/*.yml 의 name 과 같게)
NETNS=$PROJECT-netns-1             # 빌드 때 AOT 가 붙는 네트워크
VOL_WORK=pmh-work VOL_GRADLE=pmh-gradle BUILDER=pmh/builder:25

appdir() { case $1 in api-gateway|config-server|eureka-server|mail-provisioner) echo "platform-services/$1";; *) echo "services/$1";; esac; }
gpath()  { echo ":$(appdir $1 | tr / :)"; }
# ---- 앱마다 태그(2026-11-28 사용자 결정 "B") ----
# runtime/images.env(커밋) = 앱마다 지금 쓰는 태그. 실행(gen-apps·up.sh)·푸시는 이 파일을 본다. 다시 빌드한 앱만 새 태그로 바뀐다.
# 새 태그 = <백엔드 sha7>-c<config sha7>-n<빌드 입력 해시 7>(Native) / -jvm(JVM). 빌드 입력 = 패치·빌더·실행 Dockerfile·그 앱의
# native-config·native-args·config-home 파일 — 이것만 바뀌어도 태그가 달라져 같은 태그를 덮어쓰지 않는다(push.sh 는 있는 태그를 건너뛴다).
IMAGES="$W/runtime/images.env"
cur_tag() { [ -f "$IMAGES" ] && awk -F= -v a="$1" '$1==a{print $2}' "$IMAGES"; }
inputs_hash() { ( cd "$W" && for f in $(ls -d patches/* builder/* runtime/Dockerfile.* native-config/$1/* scripts/native-args/$1.* runtime/config-home/$1-*.yml 2>/dev/null | sort); do
  [ -f "$f" ] && { echo "== $f"; tr -d '
' < "$f"; }; done ) | sha1sum | cut -c1-7; }
build_tag() { if is_jvm $1; then echo "${BACKEND_SHA:0:7}-c${CONFIG_SHA:0:7}-jvm"; else echo "${BACKEND_SHA:0:7}-c${CONFIG_SHA:0:7}-n$(inputs_hash $1)"; fi; }
image()  { local t=${2:-$(cur_tag $1)}; [ -n "$t" ] || { echo "images.env 에 $1 이 없다" >&2; return 1; }; echo "$IMAGE_REGISTRY/pmart-native-$1:$t"; }   # 로컬 환경 이미지는 모두 이 저장소(LAN pmart-<app> 과 분리)
set_tag() { local a=$1 t=$2; touch "$IMAGES"
  if grep -q "^$a=" "$IMAGES"; then sed -i "s|^$a=.*|$a=$t|" "$IMAGES"; else echo "$a=$t" >> "$IMAGES"; fi; }
# 백엔드 변경이 그 앱 이미지에 들어가는가: 그 앱 폴더, 공통(libraries·build-logic·gradle·루트 빌드 파일), 그 앱 API 계약(+ _common),
# 이벤트 계약은 그 앱 코드가 그 이벤트 이름을 쓸 때만(common-messaging 이 contracts/events 를 jar 에 넣어 실행 때 검증한다). 문서는 빼고 본다.
backend_touches() { local a=$1 ob=$2 d f ev top nt; d=$(appdir $a)
  top=$(src_top "$BACKEND_DIR") && nt=$(src_tree "$BACKEND_DIR" "$BACKEND_SHA") || return 0
  while read -r f; do
    case "$f" in
      "$d"/*|libraries/*|build-logic/*|gradle/*|settings.gradle.kts|build.gradle.kts|gradle.properties) return 0;;
      contracts/openapi/$a.yaml|contracts/openapi/_common.yaml) return 0;;
      contracts/events/*.json) ev=$(basename "$f"); ev=${ev%%.v[0-9]*}
        git -C "$top" grep -q -w "$ev" "$nt" -- "$d/src/main" 2>/dev/null && return 0;;
    esac
  done < <(ot=$(src_tree "$BACKEND_DIR" "$ob") && git -C "$top" diff --name-only "$ot" "$nt" 2>/dev/null || echo "$d/?")   # diff 가 안 되면(옛 커밋 없음) 다시 빌드
  return 1; }
# 다시 빌드가 필요한가: 0 = 필요. 같은 입력으로 이미 만들었으면 1. 백엔드·config 커밋만 다르면 그 앱에 영향이 있는 변경이 있을 때만.
CFG_DIR=$CONFIG_DIR
cfg_same() { local o n; o=$(src_tree "$CFG_DIR" "$1") && n=$(src_tree "$CFG_DIR" "$2") && git -C "$(src_top "$CFG_DIR")" diff --quiet "$o" "$n" -- "${@:3}"; }
needs_build() { local a=$1 cur new ob oc; cur=$(cur_tag $a); new=$(build_tag $a)
  [ -n "${FORCE:-}" ] || [ -z "$cur" ] && return 0
  [ "$cur" = "$new" ] && return 1
  [ "${cur##*-}" != "${new##*-}" ] && return 0                     # 빌드 입력이 바뀜(옛 형식 태그도 여기 — 입력을 모른다)
  ob=${cur%%-c*}; oc=${cur#*-c}; oc=${oc%%-*}
  if [ "$ob" != "${BACKEND_SHA:0:7}" ]; then backend_touches $a "$ob" && return 0; fi
  if ! is_jvm $a && [ "$oc" != "${CONFIG_SHA:0:7}" ]; then           # AOT 가 local·home 설정으로 Bean 조건을 굳힌다
    cfg_same "$oc" "$CONFIG_SHA" "$a.yml" "$a-local.yml" application.yml application-local.yml 2>/dev/null || return 0
  fi
  return 1; }
is_jvm() { case " $JVM_APPS " in *" $1 "*) return 0;; esac; return 1; } # ADR-0053 OR-Tools 의존(sync-runtime 이 계산)
# 로컬 환경에서 만들지 않는 앱: eureka(Native 미지원·로컬에서 안 씀). mail-provisioner 는 2026-11-30 부터 만든다(mail 묶음)
is_skipped() { case $1 in eureka-server) return 0;; esac; return 1; }
apps() { grep -vE '^\s*(#|$)' "$W/runtime/profiles.txt" | awk '{print $1}'; }   # config-server 는 infra
need_versions() { [ -n "${BACKEND_SHA:-}" ] && [ -n "${CONFIG_SHA:-}" ] || { echo "runtime/versions.env 가 없다 — 먼저 scripts/sync-runtime.sh" >&2; exit 1; }; }
