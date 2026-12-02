#!/bin/bash
# bundle 로 clone → origin 은 GitHub 주소(토큰이 승인되면 git pull 로 바로 (가) 방식) → 빌드 .env
set -eo pipefail
P=~/pmart-project; B=~/bundles; mkdir -p $P; cd $P
get() { local name=$1 dir=$2
  if [ -d "$dir/.git" ]; then git -C "$dir" fetch -q "$B/$name.bundle" main && git -C "$dir" checkout -q main && git -C "$dir" reset -q --hard FETCH_HEAD
  else git clone -q -b main "$B/$name.bundle" "$dir"; fi
  git -C "$dir" remote set-url origin "https://github.com/code-and-pick/$name.git"; }
get pmart-native pmart-native
get pmart-backend pmart-backend
get pmart-config pmart-backend/deploy/lan/.config-repo
for d in pmart-native pmart-backend pmart-backend/deploy/lan/.config-repo; do printf '%-40s %s\n' "$d" "$(git -C $d log -1 --format='%h %s' | cut -c1-70)"; done
cat > pmart-native/.env <<EOF
BACKEND_DIR=$P/pmart-backend
BACKEND_REF=HEAD
CONFIG_REF=HEAD
IMAGE_REGISTRY=docker.io/piaa73
EOF
echo "== .env"; cat pmart-native/.env
rm -rf $B
echo "== origin"; git -C pmart-native remote get-url origin
