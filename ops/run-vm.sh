#!/usr/bin/env bash
# 실행 VM(GCP e2 맞춤형 6 vCPU · 42GB, Ubuntu 24.04) — 개발자 PC(Windows Git Bash)에서 돌린다. docs/vm-setup.md
# 사용: ops/run-vm.sh create        고정 IP 예약 + 방화벽(내 IP 만, 공개 포트) + VM 만들기  ※ 비용 — 사용자가 정해서
#       ops/run-vm.sh start|stop    켜기·끄기(끄면 VM 요금 없음 — 디스크·고정 IP 요금은 나간다)
#       ops/run-vm.sh ip            고정 IP
#       ops/run-vm.sh myip          방화벽의 "내 IP" 를 지금 IP 로(집·카페가 바뀌었을 때). PMART_MY_IP=<IP> 로 줄 수도 있다
#       ops/run-vm.sh upload        pmart-native(+ pmart-seed 가 있으면)를 tar 로 올린다(VM 에서 clone 하지 않는다)
#       ops/run-vm.sh ssh [명령]     VM 접속(OpenSSH)
#       ops/run-vm.sh tunnel        SSH 터널 — 공개하지 않는 포트를 PC localhost 로: 게이트웨이 HTTP 18080 · Keycloak 관리 18180 ·
#                                   Prometheus 19090 · Alertmanager 19095 · Zipkin 19411 · 웹메일 18190 · 시뮬레이터 15180~15182 (Ctrl+C 로 끝)
#       ops/run-vm.sh ca            VM 루트 CA 인증서를 PC 로 받는다(~/.pmart-vm-ca.crt) → ops/trust-ca.ps1
#       ops/run-vm.sh delete        VM·디스크·고정 IP·방화벽 삭제  ※ 데이터(DB 볼륨)도 지워진다
set -eu
. "$(dirname "$0")/_gcp.sh"
VM="${PMART_RUN_VM:-pmart-run}"; ADDR="$VM-ip"; FW="$VM-allow"; TAG="$VM"
PORTS="tcp:443,tcp:8443,tcp:8444,tcp:8445,tcp:8446,tcp:8447,tcp:8090,tcp:3000,tcp:5601"   # runtime/infra.yml netns 의 공개 포트와 같게
static_ip() { g compute addresses describe "$ADDR" --region="$REGION" --format='value(address)' 2>/dev/null | tr -d '\r'; }
my_ip() { [ -n "${PMART_MY_IP:-}" ] && { echo "$PMART_MY_IP"; return; }; curl -s -m 5 https://checkip.amazonaws.com | tr -d '\r\n '; }
sources() { local me vm; me="$(my_ip)"; vm="$(static_ip)"; [ -n "$me" ] || { echo "내 IP 를 못 찾았다 — PMART_MY_IP=<IP>" >&2; exit 1; }
  # VM 자기 IP 도 넣는다 — VM 안에서 https://<고정 IP>:8443 을 부르는 시험(keycloak-login-test.py)
  echo "$me/32${vm:+,$vm/32}"; }
case "${1:-}" in
  create)
    g compute addresses describe "$ADDR" --region="$REGION" >/dev/null 2>&1 || g compute addresses create "$ADDR" --region="$REGION"
    ip="$(static_ip)"; echo "고정 IP: $ip"
    if g compute firewall-rules describe "$FW" >/dev/null 2>&1; then g compute firewall-rules update "$FW" --source-ranges="$(sources)"
    else g compute firewall-rules create "$FW" --network=default --direction=INGRESS --allow="$PORTS" --target-tags="$TAG" --source-ranges="$(sources)"; fi
    s="$(startup_file)"
    # 비용(2026-12-02 노트북 seo): 기본 Spot(회수되면 정지 — start 뒤 같은 compose 로 up -d). 일반 요금은 PMART_SPOT=0
    g compute instances create "$VM" --zone="$ZONE" --custom-vm-type=e2 --custom-cpu=6 --custom-memory=42GB $(spot_flags) \
      --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud --boot-disk-size="${PMART_RUN_DISK:-100GB}" --boot-disk-type=pd-balanced \
      --address="$ip" --tags="$TAG" --metadata-from-file=startup-script="$s"
    rm -f "$s"
    echo "다음: ops/run-vm.sh upload → ops/run-vm.sh ssh → docs/vm-setup.md §3(.env 에 PMART_PUBLIC_HOST=$ip, 인증서, 기동)";;
  start) g compute instances start "$VM" --zone="$ZONE"; echo "IP $(static_ip) (고정)";;
  stop) g compute instances stop "$VM" --zone="$ZONE" --quiet;;
  ip) static_ip;;
  myip) g compute firewall-rules update "$FW" --source-ranges="$(sources)"; echo "방화벽 허용: $(sources)";;
  upload) dirs=pmart-native; [ -d "$PROJ/pmart-seed" ] && dirs="$dirs pmart-seed"; upload "$(static_ip)" $dirs;;
  ssh) shift; sshv "$(static_ip)" "$@";;
  tunnel)
    echo "터널: localhost 18080 18180 19090 19095 19411 18190 15180 15181 15182 → VM (Ctrl+C 로 끝)"
    L=(); for p in 18080 18180 19090 19095 19411 18190 15180 15181 15182; do L+=(-L "$p:127.0.0.1:$p"); done
    ssh -i "$KEY" -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 -N "${L[@]}" "$SSH_USER@$(static_ip)";;
  ca) scpv "$SSH_USER@$(static_ip):pmart/.pmart-tls/ca/pmart-vm-root-ca.crt" "$HOME/.pmart-vm-ca.crt" && echo "받음: $HOME/.pmart-vm-ca.crt → powershell -File ops/trust-ca.ps1";;
  delete)
    g compute instances delete "$VM" --zone="$ZONE" --delete-disks=all --quiet || true
    g compute addresses delete "$ADDR" --region="$REGION" --quiet || true
    g compute firewall-rules delete "$FW" --quiet || true
    g compute instances list; g compute disks list; g compute addresses list;;
  *) sed -n '2,15p' "$0"; exit 1;;
esac
