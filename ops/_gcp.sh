# ops/ 공통 — 개발자 PC(Windows Git Bash)에서 GCP VM 을 다룬다. 직접 부르지 않는다.
# 인수인계서 2026-12-02 §10-4: gcloud 는 전체 경로로, ssh·scp 는 gcloud compute ssh 대신 OpenSSH + ~/.ssh/google_compute_engine(사용자 SEO — 이 PC 의 Windows 사용자 이름, GCP 프로젝트 메타데이터에 키가 있다).
# 비용이 드는 명령(create·start·delete)은 사용자가 정해서 직접 돌린다 — Claude 는 승인 없이 부르지 않는다.
G="${GCLOUD:-$LOCALAPPDATA/Google/Cloud SDK/google-cloud-sdk/bin/gcloud.cmd}"
[ -f "$G" ] || G=gcloud
# 이 PC 에는 Python 이 없다(Store 별칭만) — gcloud 에 딸린 Python 을 쓴다
_bp="$LOCALAPPDATA/Google/Cloud SDK/google-cloud-sdk/platform/bundledpython/python.exe"
[ -z "${CLOUDSDK_PYTHON:-}" ] && [ -f "$_bp" ] && export CLOUDSDK_PYTHON="$_bp"
PROJECT_ID="${PMART_GCP_PROJECT:-pmart-123}"
ZONE="${PMART_GCP_ZONE:-asia-northeast3-a}"; REGION="${ZONE%-*}"
SSH_USER="${PMART_VM_USER:-SEO}"; KEY="${PMART_SSH_KEY:-$HOME/.ssh/google_compute_engine}"
OPS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; N="$(cd "$OPS/.." && pwd)"; PROJ="$(cd "$N/.." && pwd)"
g() { "$G" --project="$PROJECT_ID" "$@"; }
# Spot VM(2026-12-02 노트북 seo — 무료 크레딧 전 비용 줄이기): 기본 켬, 회수되면 STOP(디스크·데이터 남음). 끄려면 PMART_SPOT=0
spot_flags() { [ "${PMART_SPOT:-1}" = 0 ] || echo "--provisioning-model=SPOT --instance-termination-action=STOP"; }
ip_of() { g compute instances describe "$1" --zone="$ZONE" --format='value(networkInterfaces[0].accessConfigs[0].natIP)' 2>/dev/null | tr -d '\r'; }
# PMART_SSH_ALIAS(ops/run-vm.sh 가 VM 이름으로 준다): 호스트 키를 IP 대신 이 이름으로 기억 — 임시 IP 가 바뀌어도 막히지 않게(2026-12-03)
sshv() { local ip="$1"; shift; ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ${PMART_SSH_ALIAS:+-o HostKeyAlias=$PMART_SSH_ALIAS} -o ServerAliveInterval=30 "$SSH_USER@$ip" "$@"; }
scpv() { scp -i "$KEY" -o StrictHostKeyChecking=accept-new ${PMART_SSH_ALIAS:+-o HostKeyAlias=$PMART_SSH_ALIAS} "$@"; }
# VM 에 Docker·python3(sync-runtime·seed)·git 을 넣는 시작 스크립트(12-01 빌드 VM 과 같음)
startup_file() { local f; f="$(mktemp)"; cat > "$f" <<'S'
#!/bin/bash
[ -f /var/lib/pmart-ready ] && exit 0
curl -fsSL https://get.docker.com | sh
U=$(ls /home | head -1); [ -n "$U" ] && usermod -aG docker "$U"
apt-get install -y git python-is-python3 python3-yaml openssl >/dev/null
touch /var/lib/pmart-ready
S
echo "$f"; }
# 저장소를 tar 로 올린다(VM 에서 새로 clone 하지 않는다 — 인수인계서 §9-3: 커밋이 어긋났다). 인자: 대상 IP, 올릴 폴더들(PROJ 기준)
upload() { local ip="$1"; shift; local t; t="$(mktemp -d)"
  ( cd "$PROJ" && tar --exclude='pmart-native/logs' --exclude='pmart-native/out' --exclude='pmart-native/.env' --exclude='pmart-native/runtime/.env' \
      --exclude='*/node_modules' --exclude='*/.dart_tool' --exclude='*/build/app' -czf "$t/up.tgz" "$@" ) || return 1
  sshv "$ip" 'mkdir -p ~/pmart' && scpv "$t/up.tgz" "$SSH_USER@$ip:pmart/up.tgz" && sshv "$ip" 'cd ~/pmart && tar -xzf up.tgz && rm up.tgz && git config --global --add safe.directory "*"'
  rm -rf "$t"; echo "올림: $* → $ip:~/pmart"; }
