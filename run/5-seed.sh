#!/usr/bin/env bash
# [처음 한 번] 시험 데이터(센터·카테고리·권역·상품 7개·가격·MFC 취급 + 초기 재고). 승인 API 로만 넣는다.
# 먼저: ./2-up.sh setup,backoffice,mfc
# 다시 돌려도 이미 있는 단계는 건너뛴다(재고도 이미 있는 SKU 는 건너뜀). 재고 단계는 mfc 묶음이 떠 있어야 한다 — ./2-up.sh setup,backoffice,mfc
. "$(dirname "$0")/_common.sh"
no_build_running
cd "$RT" || exit 1
if [ "${1:-}" = nostock ]; then ./seed-local.sh; else ./seed-local.sh --initial-stock; fi
