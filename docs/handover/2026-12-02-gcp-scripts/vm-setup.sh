#!/bin/bash
# pmart-builder VM 첫 준비: Docker(공식 apt 저장소) + 빌드 스크립트가 쓰는 도구
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y -qq ca-certificates curl gnupg git zip unzip wget python-is-python3 >/dev/null
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
. /etc/os-release
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $VERSION_CODENAME stable" | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
sudo apt-get update -qq
sudo apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin >/dev/null
sudo usermod -aG docker "$USER"
mkdir -p ~/pmart-project
echo "== 버전"
sudo docker version --format 'docker {{.Server.Version}}'
sudo docker compose version
git --version; python --version
echo "== 자원"; nproc; free -g | sed -n 2p; df -h / | tail -1
