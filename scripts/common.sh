# 공통 — 저장소 경로는 이 파일 위치(scripts/..)에서 계산한다. Git Bash(Windows)·Linux 둘 다.
W="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WW=$(cygpath -w "$W" 2>/dev/null || echo "$W")
winpath() { cygpath -w "$1" 2>/dev/null || echo "$1"; }
export MSYS_NO_PATHCONV=1

# 빌드 PC 설정(.env, Git 제외) → 고정 버전(runtime/versions.env, 커밋)
[ -f "$W/.env" ] && { set -a; . "$W/.env"; set +a; }
[ -f "$W/runtime/versions.env" ] && { set -a; . "$W/runtime/versions.env"; set +a; }
IMAGE_REGISTRY=${IMAGE_REGISTRY:-docker.io/heeji4445}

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
backend_touches() { local a=$1 ob=$2 d f ev; d=$(appdir $a)
  while read -r f; do
    case "$f" in
      "$d"/*|libraries/*|build-logic/*|gradle/*|settings.gradle.kts|build.gradle.kts|gradle.properties) return 0;;
      contracts/openapi/$a.yaml|contracts/openapi/_common.yaml) return 0;;
      contracts/events/*.json) ev=$(basename "$f"); ev=${ev%%.v[0-9]*}
        git -C "$BACKEND_DIR" grep -q -w "$ev" "$BACKEND_SHA" -- "$d/src/main" 2>/dev/null && return 0;;
    esac
  done < <(git -C "${BACKEND_DIR:?.env 에 BACKEND_DIR}" diff --name-only "$ob" "$BACKEND_SHA" 2>/dev/null || echo "$d/?")   # diff 가 안 되면(옛 커밋 없음) 다시 빌드
  return 1; }
# 다시 빌드가 필요한가: 0 = 필요. 같은 입력으로 이미 만들었으면 1. 백엔드·config 커밋만 다르면 그 앱에 영향이 있는 변경이 있을 때만.
CFG_DIR=${CONFIG_DIR:-${BACKEND_DIR:-}/deploy/lan/.config-repo}
needs_build() { local a=$1 cur new ob oc; cur=$(cur_tag $a); new=$(build_tag $a)
  [ -n "${FORCE:-}" ] || [ -z "$cur" ] && return 0
  [ "$cur" = "$new" ] && return 1
  [ "${cur##*-}" != "${new##*-}" ] && return 0                     # 빌드 입력이 바뀜(옛 형식 태그도 여기 — 입력을 모른다)
  ob=${cur%%-c*}; oc=${cur#*-c}; oc=${oc%%-*}
  if [ "$ob" != "${BACKEND_SHA:0:7}" ]; then backend_touches $a "$ob" && return 0; fi
  if ! is_jvm $a && [ "$oc" != "${CONFIG_SHA:0:7}" ]; then           # AOT 가 local·home 설정으로 Bean 조건을 굳힌다
    git -C "$CFG_DIR" diff --quiet "$oc" "$CONFIG_SHA" -- "$a.yml" "$a-local.yml" application.yml application-local.yml 2>/dev/null || return 0
  fi
  return 1; }
is_jvm() { case " $JVM_APPS " in *" $1 "*) return 0;; esac; return 1; } # ADR-0053 OR-Tools 의존(sync-runtime 이 계산)
# 로컬 환경에서 만들지 않는 앱: eureka(Native 미지원·로컬에서 안 씀), mail-provisioner(LAN 메일 서버 전용)
is_skipped() { case $1 in eureka-server|mail-provisioner) return 0;; esac; return 1; }
apps() { grep -vE '^\s*(#|$)' "$W/runtime/profiles.txt" | awk '{print $1}'; }   # config-server 는 infra
need_versions() { [ -n "${BACKEND_SHA:-}" ] && [ -n "${CONFIG_SHA:-}" ] || { echo "runtime/versions.env 가 없다 — 먼저 scripts/sync-runtime.sh" >&2; exit 1; }; }
