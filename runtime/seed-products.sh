#!/bin/bash
# 로컬 환경 상품 — <pmart-project>/pmart-seed/products/*.zip(LAN 상품 정본 seed-v2, 504개)을 백오피스 일괄 등록과 같은 API 로 넣는다(seed-products.py).
# 먼저 seed-local.sh(센터·카테고리 트리 v1·권역)가 끝나 있어야 한다. 필요한 묶음: setup + backoffice(employee-auth). MFC 취급은 센터마다.
# 사용: ./seed-products.sh [mfcId,...]   기본 MFC-BJG-01. 다시 돌려도 된다(같은 상품은 새 버전).
#       STEPS=contents,prices,handling ./seed-products.sh   — 상품까지 된 뒤 남은 단계만(상품 단계가 남긴 out/seed-products/skus.json 을 쓴다)
set -eu
cd "$(dirname "$0")"
. ../scripts/common.sh
SEED_DIR="${PMART_SEED_DIR:-$(cd "$W/.." && pwd)/pmart-seed}"
ls "$SEED_DIR"/products/*.zip >/dev/null 2>&1 || { echo "상품 zip 이 없다: $SEED_DIR/products"; exit 1; }
O="$W/out/seed-products"; mkdir -p "$O"   # 발급 SKU 목록(skus.json) — 뒤 단계만 다시 돌릴 때(STEPS=contents,prices,handling)
docker run --rm --network container:$NETNS -v "$(winpath "$SEED_DIR/products"):/p:ro" -v "$(winpath "$W/runtime"):/r:ro" -v "$(winpath "$O"):/o" \
  -e PYTHONIOENCODING=utf-8 -e STEPS="${STEPS:-}" python:3.12-alpine python -I /r/seed-products.py /p "${1:-MFC-BJG-01}" /o
