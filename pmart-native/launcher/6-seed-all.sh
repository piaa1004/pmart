#!/usr/bin/env bash
# [처음 한 번] LAN 과 같은 전체 시험 데이터 — 상품 504·센터 6·MFC 5곳 칸·재고·직원·CDC 칠곡·운송(2026-11-30 PC 6 에서 이 순서로 넣음).
# 원본 데이터: <pmart-project>/pmart-seed(README). LAN 원본 스크립트를 주소·토큰만 로컬로 바꿔 그대로 돌린다(runtime/lan-seed.sh).
# 먼저: ./2-up.sh setup,backoffice,mfc,mail,cdc   (mail = 직원 계정 발급용 메일 서버 — 직원 단계에 꼭 필요)
# 몇 시간 걸린다(칸 약 11만·재고·직원 235). 중간에 멈춰도 다시 돌리면 된 것은 건너뛴다(각 스크립트가 그렇게 만들어짐).
# 단계만 골라 돌리기: ./6-seed-all.sh products display centers mfc-cells mfc-stock staff cdc tms   (기본 = 전부, 이 순서)
#   display = LAN 홈 진열 v18·배너 15·진행 중 행사 8(runtime/seed-display.sh, 2026-12-03) — products 다음
. "$(dirname "$0")/_common.sh"
no_build_running
set -e
cd "$RT"
export PMART_RUN_LIMIT="${PMART_RUN_LIMIT:-86400}"   # lan-seed.sh 의 한 번 실행 시간 한도(사람이 돌릴 때는 사실상 없음)
L=./lan-seed.sh
steps="${*:-base products display centers mfc-cells mfc-stock staff cdc tms}"
has() { case " $steps " in *" $1 "*) return 0;; esac; return 1; }
for a in api-gateway employee-auth-service hr-service product-service mfc-location-service mail-provisioner cdc-location-service fleet-service; do
  ./check-apps.sh 2>/dev/null | grep -q "^$a .* UP " || { echo "$a 가 떠 있지 않다 — 먼저 ./2-up.sh setup,backoffice,mfc,mail,cdc"; exit 1; }
done
d=docs/simulator/mfc

if has base; then echo "== 기본(부산진구 센터·카테고리·권역·시험 상품 7)"; ./seed-local.sh; fi
if has products; then echo "== 상품 504(LAN 정본 seed-v2)"; ./seed-products.sh MFC-BJG-01; fi
if has display; then echo "== 홈 진열·배너·행사(LAN v18 사본)"; ./seed-display.sh; fi
if has centers; then echo "== 센터 6·권역·MFC 취급"; ./seed-centers.sh; ./mail-local.sh; fi

if has mfc-cells; then
  echo "== MFC 칸"
  PMART_TARGET_MFC=MFC-BJG-01 PMART_TARGET_SUP=claude-mfc-sup $L local_clone.py locations --apply
  E=$d/layout-mokpo/export
  PMART_TARGET_MFC=MFC-MOKPO-01 PMART_TARGET_SUP=claude-mfc-sup-mk PMART_POSITIONS=$E/location-positions.json PMART_RESERVE_RACKS=$E/reserve-rack-cells.json PMART_BULK_PALLETS=$E/bulk-pallet-cells.json $L mfc_clone_center.py locations --apply
  for x in "MFC-SEJ-01 claude-mfc-sup-sj sejong" "MFC-CHC-01 claude-mfc-sup-cc chuncheon" "MFC-BNG-01 claude-mfc-sup-bn busan-namgu"; do
    set -- $x; E=$d/layout-$3/export
    PMART_TARGET_MFC=$1 PMART_TARGET_SUP=$2 PMART_POSITIONS=$E/location-positions.json PMART_RESERVE_RACKS=$E/reserve-rack-cells.json PMART_BULK_PALLETS=$E/bulk-pallet-cells.json $L mfc_clone_center.py layout --apply
  done
  $L return_cells.py --apply   # 온도대별 반품 칸(위치 파일에 없음, 2026-12-13)
  # 넓은 칸 랙(재고 전 — LAN 인수인계·시뮬레이터 회신의 자리 그대로)
  PMART_TARGET_MFC=MFC-CHC-01 PMART_TARGET_SUP=claude-mfc-sup-cc PMART_POSITIONS=$d/layout-chuncheon/export/location-positions.json \
    PMART_WIDE_RACKS="A-H1-06=A-H3-02,A-H2-07=A-H3-03" $L mfc_clone_center.py wide --apply
  PMART_TARGET_MFC=MFC-BNG-01 PMART_TARGET_SUP=claude-mfc-sup-bn PMART_POSITIONS=$d/layout-busan-namgu/export/location-positions.json \
    PMART_WIDE_RACKS="A-H1-02=A-H2-01,A-H1-03=A-H2-02,A-H1-04=A-H2-03,A-H1-05=A-H2-04,A-H1-06=A-H3-01,A-H2-07=A-H3-02" $L mfc_clone_center.py wide --apply
fi

if has mfc-stock; then
  echo "== MFC 재고(정식 입고: 예정 → 수령 → 품질검사 → 적치)"
  # stock 은 적치 실패가 하나라도 있으면 0 이 아닌 값으로 끝난다 → set -e 로 멈추지 않게(다음 줄 stock-retry 가 그 몫 — 2026-12-03 VM 에서 부산진 실패 21 로 멈춤)
  PMART_TARGET_MFC=MFC-BJG-01 PMART_TARGET_SUP=claude-mfc-sup $L local_clone.py stock --apply || echo "  적치 실패 있음 — 아래 stock-retry 가 다시 넣는다"
  PMART_TARGET_MFC=MFC-BJG-01 PMART_TARGET_SUP=claude-mfc-sup $L local_clone.py stock-retry --apply || true
  PMART_TARGET_MFC=MFC-MOKPO-01 PMART_TARGET_SUP=claude-mfc-sup-mk $L mfc_clone_center.py stock --apply || echo "  적치 실패 있음 — 아래 stock-retry 가 다시 넣는다"
  PMART_TARGET_MFC=MFC-MOKPO-01 PMART_TARGET_SUP=claude-mfc-sup-mk $L mfc_clone_center.py stock-retry --apply || true
  for x in "MFC-SEJ-01 claude-mfc-sup-sj SEJ sejong -" "MFC-CHC-01 claude-mfc-sup-cc CHC chuncheon A-H1-06=A-H3-02,A-H2-07=A-H3-03" \
           "MFC-BNG-01 claude-mfc-sup-bn BNG busan-namgu A-H1-02=A-H2-01,A-H1-03=A-H2-02,A-H1-04=A-H2-03,A-H1-05=A-H2-04,A-H1-06=A-H3-01,A-H2-07=A-H3-02"; do
    set -- $x; P=$d/layout-$4/export/location-positions.json
    PMART_TARGET_MFC=$1 PMART_TARGET_SUP=$2 PMART_LOT_PREFIX=$3 $L mfc_clone_center.py stock --placement mixed --apply || echo "  적치 실패 있음 — 아래 stock-retry 가 다시 넣는다"
    PMART_TARGET_MFC=$1 PMART_TARGET_SUP=$2 $L mfc_clone_center.py stock-retry --apply || true
    if [ "$5" != - ]; then   # 넓은 칸으로 적치·옮기기(LAN 과 같음)
      PMART_TARGET_MFC=$1 PMART_TARGET_SUP=$2 PMART_POSITIONS=$P PMART_WIDE_RACKS=$5 $L mfc_clone_center.py wide --apply || true
      PMART_TARGET_MFC=$1 PMART_TARGET_SUP=$2 PMART_POSITIONS=$P PMART_WIDE_RACKS=$5 $L mfc_clone_center.py wide-move --apply || true
    fi
  done
fi

if has staff; then
  echo "== 직원(인사 등록 → 사서함 → Keycloak → 안내 메일 → 작업자) — mail 묶음 필요"
  $L mfc_test_workers.py
  for c in mokpo sejong chuncheon busan-namgu; do $L mfc_test_workers.py --center $c; done
  $L cdc_test_workers.py
  # 시뮬레이터(7-sim.sh)가 Keycloak 비밀번호로 쓰는 관리자 계정(claude-mfc-sup·claude-dev 등록, 센터 관리자 비밀번호) + 대기 중인 GRANT 승인(2026-12-01)
  # GRANT 를 승인하지 않으면 인사 등록한 관리자·CDC 직원 토큰에 역할이 비어 있다 — backoffice 묶음(approval-service) 필요
  $L sim_accounts.py
fi

if has cdc; then
  echo "== CDC 칠곡(위치·피킹면·통로 피킹 방식·취급·안전량·시작 재고)"
  mkdir -p "$N/out/seed-cdc"
  docker run --rm --network container:pmart-home-netns-1 -v "$RT:/r:ro" -v "$N/out/seed-cdc:/o" \
    -e PYTHONIOENCODING=utf-8 python:3.12-alpine python -I /r/seed-cdc-approvals.py /o/approvals.env
  . "$N/out/seed-cdc/approvals.env"
  PMART_CDC_LOCATION=http://localhost:8602/api/v1 $L cdc_locations.py --apply --approval-ref "$CENTER"
  PMART_CDC_LOCATION=http://localhost:8602/api/v1 $L cdc_pick_face_settings.py --apply --approval-ref "$CENTER"
  $L cdc_pick_methods.py --apply
  PMART_CDC_INVENTORY=http://localhost:8601/api/v1 $L cdc_stock.py --apply --base-date "$BASE_DATE" --stock-approval "$STOCK" --safety-approval "$SAFETY"
fi

if has tms; then echo "== 운송(칠곡 운송사·차량·기사, 고정 노선)"; $L tms_fleet.py --apply; $L tms_routes.py --apply; fi
echo "끝 — ./3-status.sh 로 상태"
