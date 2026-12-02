#!/bin/bash
# 로컬 환경 센터 — <pmart-project>/pmart-seed/centers(LAN 내보내기)로 MFC 5곳·CDC01·배송 권역·MFC 취급(seed-centers.py).
# 먼저 seed-local.sh(부산진구·카테고리)·seed-products.sh(상품 — MFC 취급에 SKU 목록)가 끝나 있어야 한다. 필요한 묶음: setup + backoffice.
# 다시 돌려도 된다(있는 것은 건너뜀).
set -eu
cd "$(dirname "$0")"
. ../scripts/common.sh
SEED_DIR="${PMART_SEED_DIR:-$(cd "$W/.." && pwd)/pmart-seed}"
[ -f "$SEED_DIR/centers/serviceability-version-5.json" ] || { echo "센터 데이터가 없다: $SEED_DIR/centers"; exit 1; }
O="$W/out/seed-products"; mkdir -p "$O"
docker run --rm --network container:$NETNS -v "$(winpath "$SEED_DIR/centers"):/c:ro" -v "$(winpath "$W/runtime"):/r:ro" -v "$(winpath "$O"):/o:ro" \
  -e PYTHONIOENCODING=utf-8 python:3.12-alpine python -I /r/seed-centers.py /c /o/skus.json
