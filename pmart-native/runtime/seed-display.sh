#!/bin/bash
# 로컬 환경 홈 진열·배너·행사 — LAN 게시본 사본(<pmart-project>/pmart-seed/display, layoutVersion 18)을 넣는다(2026-12-03 사용자 "넣어줘").
# - 상품이 먼저 들어가 있어야 한다(seed-products — out/seed-products/idmap.json 으로 LAN 상품 → 로컬 상품을 잇는다).
# - 필요한 묶음: setup(storefront·promotion·approval·product) + employee-auth(backoffice 등). 예) docker compose -f compose.first.yml up -d
# - netns 안에서 돈다(게이트웨이 localhost:8080, employee-auth dev-tokens localhost:8511). 다시 돌려도 된다(이미 넣은 것은 건너뜀).
# 사용: [STEPS=layout,promotions] ./seed-display.sh
set -eu
cd "$(dirname "$0")"
. ../scripts/common.sh
SEED_DIR="${PMART_SEED_DIR:-$(cd "$W/.." && pwd)/pmart-seed}"
[ -f "$SEED_DIR/display/layout-v18.json" ] || { echo "없다: $SEED_DIR/display/layout-v18.json"; exit 1; }
[ -f "$W/out/seed-products/idmap.json" ] || { echo "없다: out/seed-products/idmap.json — 상품을 먼저 넣는다(launcher/6-seed-all.sh)"; exit 1; }
docker run --rm --network container:$NETNS -e PYTHONIOENCODING=utf-8 -e STEPS="${STEPS:-layout,promotions}" \
  -v "$(winpath "$SEED_DIR"):/seed:ro" -v "$(winpath "$W/out/seed-products"):/ids:ro" -v "$(winpath "$W/runtime/seed-display.py"):/s/seed-display.py:ro" \
  python:3.12-alpine python -I /s/seed-display.py /seed/display /seed/products/lan-sku-map.json /ids/idmap.json
