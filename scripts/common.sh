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
image()  { echo "$IMAGE_REGISTRY/pmart-native-$1:$IMAGE_TAG"; }   # 집 환경 이미지는 모두 이 저장소(LAN pmart-<app> 과 분리)
is_jvm() { case " $JVM_APPS " in *" $1 "*) return 0;; esac; return 1; } # ADR-0053 OR-Tools 의존(sync-runtime 이 계산)
# 집 환경에서 만들지 않는 앱: eureka(Native 미지원·집에서 안 씀), mail-provisioner(LAN 메일 서버 전용)
is_skipped() { case $1 in eureka-server|mail-provisioner) return 0;; esac; return 1; }
apps() { grep -vE '^\s*(#|$)' "$W/runtime/profiles.txt" | awk '{print $1}'; }   # config-server 는 infra
need_versions() { [ -n "${IMAGE_TAG:-}" ] || { echo "runtime/versions.env 가 없다 — 먼저 scripts/sync-runtime.sh" >&2; exit 1; }; }
