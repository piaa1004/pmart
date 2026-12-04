#!/bin/bash
# GitHub 인증(토큰은 ~/.git-credentials, 600) + 저장소 clone + 빌드 .env
set -eo pipefail
[ -s ~/.gh-token ] || { echo "토큰 파일 없음"; exit 1; }
umask 077
printf 'https://piaa1004:%s@github.com\n' "$(tr -d '\r\n ' < ~/.gh-token)" > ~/.git-credentials
rm -f ~/.gh-token
chmod 600 ~/.git-credentials
git config --global credential.helper store
umask 022
P=~/pmart-project; mkdir -p $P; cd $P
for r in pmart-native pmart-backend; do
  [ -d $r/.git ] || git clone -q https://github.com/code-and-pick/$r.git
done
[ -d pmart-backend/deploy/lan/.config-repo/.git ] || git clone -q https://github.com/code-and-pick/pmart-config.git pmart-backend/deploy/lan/.config-repo
for d in pmart-native pmart-backend pmart-backend/deploy/lan/.config-repo; do printf '%-40s %s\n' "$d" "$(git -C $d log -1 --format='%h %ci %s' | cut -c1-90)"; done
cat > pmart-native/.env <<EOF
BACKEND_DIR=$P/pmart-backend
BACKEND_REF=HEAD
CONFIG_REF=HEAD
IMAGE_REGISTRY=docker.io/piaa73
EOF
echo "== .env"; cat pmart-native/.env
echo "== 자격 파일 권한"; ls -l ~/.git-credentials | cut -c1-10; ls ~/.gh-token 2>&1 | tail -1
du -sh pmart-native pmart-backend
