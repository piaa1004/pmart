#!/usr/bin/env bash
# 실행 VM(GCP e2 맞춤형 6 vCPU · 42GB, Ubuntu 24.04) — 개발자 PC(Windows Git Bash)에서 돌린다. docs/vm-setup.md
# 사용: ops/run-vm.sh create        방화벽(내 IP 만, 공개 포트) + VM 만들기(공개 IP = 임시, 2026-12-03 — 주소는 DuckDNS 도메인)  ※ 비용 — 사용자가 정해서
#       ops/run-vm.sh start|stop    켜기(새 임시 IP — 방화벽 갱신·DuckDNS 반영까지 기다림)·끄기(끄면 VM·IP 요금 없음 — 디스크만)
#       ops/run-vm.sh ip            지금 임시 IP
#       ops/run-vm.sh release-static 예전 고정 IP VM 을 임시 IP 로 바꾸고 예약 IP 반납(되돌릴 수 없음 — yes 확인)
#       ops/run-vm.sh myip          방화벽의 "내 IP" 를 지금 IP 로(집·카페가 바뀌었을 때). PMART_MY_IP=<IP> 로 줄 수도 있다
#       ops/run-vm.sh upload        pmart-native(+ pmart-seed·pmart-all-docs 가 있으면)를 tar 로 올린다(VM 에서 clone 하지 않는다)
#       ops/run-vm.sh ssh [명령]     VM 접속(OpenSSH)
#       ops/run-vm.sh tunnel        SSH 터널 — 공개하지 않는 포트를 PC localhost 로: 게이트웨이 HTTP 18080 · Keycloak 관리 18180 ·
#                                   Prometheus 19090 · Alertmanager 19095 · Zipkin 19411 · 웹메일 18190 · 시뮬레이터 15180~15182 (Ctrl+C 로 끝)
#       ops/run-vm.sh ca            VM 루트 CA 인증서를 PC 로 받는다(~/.pmart-vm-ca.crt) → ops/trust-ca.ps1
#       ops/run-vm.sh delete        VM·디스크·(남아 있으면)고정 IP·방화벽 삭제  ※ 데이터(DB 볼륨)도 지워진다
set -eu
. "$(dirname "$0")/_gcp.sh"
VM="${PMART_RUN_VM:-pmart-run}"; ADDR="$VM-ip"; FW="$VM-allow"; TAG="$VM"
PORTS="tcp:443,tcp:8443,tcp:8444,tcp:8445,tcp:8446,tcp:8447,tcp:8090,tcp:3000,tcp:5601"   # runtime/infra.yml netns 의 공개 포트와 같게. 시뮬레이터 15180~15182 는 뺐다(2026-12-11 S-12 — Tailscale 주소로만)
static_ip() { g compute addresses describe "$ADDR" --region="$REGION" --format='value(address)' 2>/dev/null | tr -d '\r'; }
# 2026-12-03 사용자 "고정 IP 쓰지마" → 임시 IP(켤 때마다 바뀜) + DuckDNS 도메인. VM 의 지금 IP 는 그때그때 읽는다
vm_ip() { local ip; ip="$(ip_of "$VM")"; [ -n "$ip" ] || { echo "VM $VM 의 공개 IP 가 없다(꺼져 있나? ops/run-vm.sh start)" >&2; exit 1; }; echo "$ip"; }
export PMART_SSH_ALIAS="$VM"   # ssh 호스트 키를 IP 가 아니라 VM 이름으로 기억(IP 가 바뀌어도 "호스트 키 바뀜" 으로 막히지 않게 — _gcp.sh sshv)
my_ip() { [ -n "${PMART_MY_IP:-}" ] && { echo "$PMART_MY_IP"; return; }; curl -s -m 5 https://checkip.amazonaws.com | tr -d '\r\n '; }
sources() { local me vm; me="$(my_ip)"; vm="$(ip_of "$VM")"; [ -n "$me" ] || { echo "내 IP 를 못 찾았다 — PMART_MY_IP=<IP>" >&2; exit 1; }
  # VM 자기 IP 도 넣는다 — VM 안에서 https://<고정 IP>:8443 을 부르는 시험(keycloak-login-test.py)
  echo "$me/32${vm:+,$vm/32}"; }
case "${1:-}" in
  create)
    s="$(startup_file)"
    # 비용(2026-12-02 노트북 seo): 기본 Spot(회수되면 정지 — start 뒤 같은 compose 로 up -d). 일반 요금은 PMART_SPOT=0
    g compute instances create "$VM" --zone="$ZONE" --custom-vm-type=e2 --custom-cpu=6 --custom-memory=42GB $(spot_flags) \
      --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud --boot-disk-size="${PMART_RUN_DISK:-100GB}" --boot-disk-type=pd-balanced \
      --tags="$TAG" --metadata-from-file=startup-script="$s"   # 공개 IP = 임시(고정 IP 예약 없음 — 꺼 둔 동안 IP 요금 없음)
    rm -f "$s"; ip="$(vm_ip)"; echo "임시 IP: $ip (켤 때마다 바뀜 — 브라우저·콘솔은 DuckDNS 도메인으로)"
    if g compute firewall-rules describe "$FW" >/dev/null 2>&1; then g compute firewall-rules update "$FW" --allow="$PORTS" --source-ranges="$(sources)"
    else g compute firewall-rules create "$FW" --network=default --direction=INGRESS --allow="$PORTS" --target-tags="$TAG" --source-ranges="$(sources)"; fi
    echo "다음: ops/run-vm.sh upload → ops/run-vm.sh ssh → docs/vm-setup.md §3(.env 에 PMART_PUBLIC_HOST=$ip, 인증서, 기동)";;
  start)
    g compute instances start "$VM" --zone="$ZONE"; ip="$(vm_ip)"; echo "임시 IP: $ip"
    g compute firewall-rules update "$FW" --allow="$PORTS" --source-ranges="$(sources)" >/dev/null && echo "방화벽 허용: $(sources)"
    # VM 이 부팅 때 DuckDNS 를 스스로 갱신한다(runtime/tls/ddns.sh install). 여기서는 SSH 가 될 때 한 번 더 갱신하고 DNS 반영을 기다린다
    for i in $(seq 1 30); do sshv "$ip" true 2>/dev/null && break; sleep 5; done
    sshv "$ip" 'cd ~/pmart/pmart-native/runtime && if grep -q "^PMART_DUCKDNS_DOMAIN=." .env 2>/dev/null; then tls/ddns.sh update && tls/ddns.sh wait; else echo "(DuckDNS 설정 전 — 주소는 IP)"; fi' || true;;
  stop) g compute instances stop "$VM" --zone="$ZONE" --quiet;;
  ip) vm_ip;;
  release-static)   # 2026-12-03: 고정 IP → 임시 IP 로 바꾸고 예약 IP 를 반납한다(되돌릴 수 없다 — 같은 주소는 다시 못 받는다). VM 이 켜져 있어야 한다
    old="$(static_ip)"; [ -n "$old" ] || { echo "예약된 고정 IP 가 없다"; exit 0; }
    read -rp "고정 IP $old 를 반납하고 임시 IP 로 바꾼다(되돌릴 수 없음). 계속하려면 yes: " a; [ "$a" = yes ] || { echo "취소"; exit 1; }
    ac="$(g compute instances describe "$VM" --zone="$ZONE" --format='value(networkInterfaces[0].accessConfigs[0].name)' | tr -d '\r')"
    g compute instances delete-access-config "$VM" --zone="$ZONE" --access-config-name="$ac"
    g compute instances add-access-config "$VM" --zone="$ZONE" --access-config-name="$ac"
    g compute addresses delete "$ADDR" --region="$REGION" --quiet
    echo "새 임시 IP: $(vm_ip)"; g compute firewall-rules update "$FW" --allow="$PORTS" --source-ranges="$(sources)" >/dev/null; g compute addresses list;;
  myip) g compute firewall-rules update "$FW" --allow="$PORTS" --source-ranges="$(sources)"; echo "방화벽 허용: $(sources)";;
  upload) dirs=pmart-native; for d in pmart-seed pmart-all-docs; do [ -d "$PROJ/$d" ] && dirs="$dirs $d"; done; upload "$(vm_ip)" $dirs;;
  ssh) shift; sshv "$(vm_ip)" "$@";;
  tunnel)
    echo "터널: localhost 18080 18180 19090 19095 19411 18190 15180 15181 15182 → VM (Ctrl+C 로 끝)"
    L=(); for p in 18080 18180 19090 19095 19411 18190 15180 15181 15182; do L+=(-L "$p:127.0.0.1:$p"); done
    ssh -i "$KEY" -o StrictHostKeyChecking=accept-new -o HostKeyAlias="$VM" -o ServerAliveInterval=30 -N "${L[@]}" "$SSH_USER@$(vm_ip)";;
  ca) scpv "$SSH_USER@$(vm_ip):pmart/.pmart-tls/ca/pmart-vm-root-ca.crt" "$HOME/.pmart-vm-ca.crt" && echo "받음: $HOME/.pmart-vm-ca.crt → powershell -File ops/trust-ca.ps1";;
  delete)
    g compute instances delete "$VM" --zone="$ZONE" --delete-disks=all --quiet || true
    g compute addresses delete "$ADDR" --region="$REGION" --quiet || true
    g compute firewall-rules delete "$FW" --quiet || true
    g compute instances list; g compute disks list; g compute addresses list;;
  *) sed -n '2,15p' "$0"; exit 1;;
esac
