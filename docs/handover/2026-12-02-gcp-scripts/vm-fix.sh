#!/bin/bash
# 멈춘 apt 정리 + 연결 대기 시간 짧게 + 저장소 연결 확인
sudo pkill -f vm-setup.sh; sudo pkill -f apt-get; sleep 2
sudo tee /etc/apt/apt.conf.d/99pmart-timeout >/dev/null <<'EOF'
Acquire::http::Timeout "15";
Acquire::https::Timeout "15";
Acquire::Retries "1";
EOF
for u in http://security.ubuntu.com/ubuntu/ http://asia-northeast3.gce.archive.ubuntu.com/ubuntu/ https://download.docker.com/linux/ubuntu/; do
  printf '%s -> ' "$u"; timeout 20 curl -s -o /dev/null -w '%{http_code}\n' "$u" || echo "실패($?)"
done
grep -h '^URIs' /etc/apt/sources.list.d/ubuntu.sources
