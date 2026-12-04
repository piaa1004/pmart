#!/usr/bin/env bash
# 빌드 VM(GCP 기본 c3-highcpu-22 Spot · 디스크 100GB, Ubuntu 24.04) — 쓸 때만 만들고 끝나면 지운다(2026-12-02 사용자 "빌드 위치는 별도 빌드 VM").
# 개발자 PC(Windows Git Bash)에서 돌린다. 절차는 인수인계서 2026-12-02 §9-2 를 스크립트로 옮긴 것. 이미지는 docker.io/piaa73(사용자 본인 계정)
# 사용: ops/build-vm.sh create     VM 만들기  ※ 비용 — 사용자가 정해서
#       ops/build-vm.sh upload     한 저장소(piaa1004/pmart — .git·pmart-native·pmart-backend·pmart-config·pmart-clients·시뮬레이터 3개)를 tar 로 올리고 빌드 .env 를 만든다
#       ops/build-vm.sh login      Docker Hub 로그인 — 토큰은 PC 의 ~/.pmart-cloud/dockerhub-token/pmart-token.txt(PMART_DH_TOKEN_FILE)에서 stdin 으로(화면·파일에 남기지 않는다)
#       ops/build-vm.sh run [앱 …]  sync-runtime → setup-workspace → build-all → web-build → sim-build 를 nohup 으로(VM 에서 계속 돈다)
#                                  앱을 주면 그것만 다시 빌드 — 예: ops/build-vm.sh run api-gateway web (piaa73 에 53+4개가 이미 있다)
#       기본은 Spot·디스크 100GB(비용). 일반 요금 PMART_SPOT=0, 디스크 PMART_BUILD_DISK=, 머신 PMART_BUILD_TYPE=
#       ops/build-vm.sh status     진행(logs/summary.txt 끝)
#       ops/build-vm.sh push       scripts/push.sh(Docker Hub API 로 있는 태그는 건너뜀)  ※ 사용자가 요청할 때만
#       ops/build-vm.sh fetch      images.env·versions.env 와 sync-runtime 이 바꾼 runtime 파일을 PC 로 받는다 → runtime/gen-apps.sh && gen-compose.sh
#       ops/build-vm.sh delete     VM·디스크 삭제 후 instances·disks·addresses 목록 확인(fetch 를 먼저!)
set -eu
. "$(dirname "$0")/_gcp.sh"
VM="${PMART_BUILD_VM:-pmart-build}"; IP() { ip_of "$VM"; }   # 고정 IP 없음 — 끄고 켜면 바뀐다(§9-3)
DH_USER="${PMART_DH_USER:-piaa73}"; DH_TOKEN_FILE="${PMART_DH_TOKEN_FILE:-$HOME/.pmart-cloud/dockerhub-token/pmart-token.txt}"
case "${1:-}" in
  create)
    s="$(startup_file)"
    # 머신(2026-12-03 사용자 "vm 조금 더 빠른 걸로"): c3-highcpu-22(22 vCPU·44GB, 서울 Spot 약 $0.40/h — C3 할당량 24, 전체 리전 CPU 32).
    #   Native 빌드 하나 최대 약 9GB 라 44GB 면 넉넉하다. 2026-12-02·03 은 e2-standard-8 Spot(약 $0.19/h)으로 Native 하나 7~10분. 다른 머신은 PMART_BUILD_TYPE=
    # 비용(2026-12-02 노트북 seo): 기본 Spot(회수되면 정지 — 다시 start 하고 run 하면 된 앱은 건너뛴다), 디스크 100GB(12-01 전체 53개 빌드에 67GB 실측)
    g compute instances create "$VM" --zone="$ZONE" --machine-type="${PMART_BUILD_TYPE:-c3-highcpu-22}" $(spot_flags) \
      --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud --boot-disk-size="${PMART_BUILD_DISK:-100GB}" --boot-disk-type=pd-balanced \
      --metadata-from-file=startup-script="$s"
    rm -f "$s"; echo "IP $(IP) — 몇 분 뒤(Docker 설치) ops/build-vm.sh upload";;
  upload)
    # 한 저장소(2026-12-04): 빌드 스크립트가 저장소 루트의 .git 에서 고정 커밋을 꺼낸다 — .git 을 같이 올린다
    dirs=".git .gitignore pmart-native pmart-backend pmart-config pmart-clients"; for s in pmart-mfc-simulation pmart-rider-simulation pmart-cdc-simulation; do [ -d "$PROJ/$s" ] && dirs="$dirs $s"; done
    upload "$(IP)" $dirs
    # 고정 판 = PC 의 runtime/versions.env(BACKEND_SHA·CONFIG_SHA). 다른 판이면 BACKEND_REF=·CONFIG_REF= 를 주고 upload
    . "$N/runtime/versions.env"; br="${BACKEND_REF:-$BACKEND_SHA}"; cr="${CONFIG_REF:-$CONFIG_SHA}"
    sshv "$(IP)" "printf 'BACKEND_REF=$br\nCONFIG_REF=$cr\nIMAGE_REGISTRY=docker.io/$DH_USER\n' > ~/pmart/pmart-native/.env && cat ~/pmart/pmart-native/.env";;
  login) [ -s "$DH_TOKEN_FILE" ] || { echo "토큰 파일 없음: $DH_TOKEN_FILE"; exit 1; }
    tr -d '\r\n ' < "$DH_TOKEN_FILE" | sshv "$(IP)" "docker login -u $DH_USER --password-stdin";;
  run)
    # 앱을 주면 그것만(piaa73 에 53+4개가 이미 있다 — 비용). 빌드 입력(태그 해시)이 바뀐 앱만 실제로 빌드한다 — 무조건이면 FORCE=1 ops/build-vm.sh run …
    # 웹은 PMART_CLIENTS_REF(pmart-clients 커밋, 기본 HEAD — 2026-12-02 는 f8b244c: 그때 웹 이미지·백엔드 4b03ac0 계약과 맞춘 판)
    # 무엇이 바뀌었는지는 PC 에서 먼저: PLAN=1 scripts/build-all.sh   (2026-12-02: api-gateway·employee-auth-service 2개). web·sim 은 이름으로. 인자 없으면 전부
    shift; apps=""; steps=""; f="${FORCE:+FORCE=1 }"
    for a in "$@"; do case $a in web) steps="$steps; CLIENTS_REF=${PMART_CLIENTS_REF:-HEAD} scripts/web-build.sh";; sim|sim-*) steps="$steps; scripts/sim-build.sh";; *) apps="$apps $a";; esac; done
    if [ -z "$apps$steps" ]; then b="IGNORE_MEM=1 FORCE=1 scripts/build-all.sh; scripts/web-build.sh; scripts/sim-build.sh"
    elif [ -n "$apps" ]; then b="IGNORE_MEM=1 ${f}scripts/build-all.sh$apps$steps"
    else b="${steps#; }"; fi
    echo "빌드: $b"
    # & 는 nohup 하나에만 — 앞의 && 목록 전체에 걸면 그 셸이 ssh 출력을 붙잡아 빌드가 끝날 때까지 안 돌아온다(2026-12-02 실측)
    sshv "$(IP)" "cd ~/pmart/pmart-native && mkdir -p logs && : > logs/summary.txt && { nohup sh -c 'scripts/sync-runtime.sh && scripts/setup-workspace.sh && { $b; }' > logs/run-all.log 2>&1 < /dev/null & } && echo '시작 — ops/build-vm.sh status'";;
  status) sshv "$(IP)" 'cd ~/pmart/pmart-native && tail -n 15 logs/summary.txt; echo ---; tail -n 3 logs/run-all.log; pgrep -f "[b]uild-all.sh|[w]eb-build.sh|[s]im-build.sh" >/dev/null && echo "빌드 중" || echo "빌드 끝(또는 안 돔)"';;
  push) sshv "$(IP)" 'cd ~/pmart/pmart-native && scripts/push.sh';;
  fetch)
    t="$(mktemp -d)"
    sshv "$(IP)" 'cd ~/pmart/pmart-native && tar -czf - runtime/images.env runtime/versions.env runtime/init runtime/connectors runtime/connector-registrar.sh runtime/es-indices runtime/logstash runtime/keycloak runtime/vault runtime/api-docs logs/summary.txt' > "$t/r.tgz"
    ( cd "$N" && tar -xzf "$t/r.tgz" ) && rm -rf "$t"
    echo "받음 — 다음: (cd runtime && ./gen-apps.sh && ./gen-compose.sh), git diff 로 확인";;
  delete)
    g compute instances delete "$VM" --zone="$ZONE" --delete-disks=all --quiet
    g compute instances list; g compute disks list; g compute addresses list;;
  *) sed -n '2,13p' "$0"; exit 1;;
esac
