#!/bin/bash
# LAN seed 스크립트를 로컬에서 그대로 돌린다(2026-11-30 사용자 "추천으로" — 부산진구 11-24 고정본, MFC 5곳 모두).
# - 원본: <pmart-project>/pmart-seed(백엔드 1e70bed5f 의 deploy/lan/seed·docs/simulator 사본)를 out/lan-seed/w 에 백엔드와 같은 구조로 펼친다.
# - 바꾸는 것 둘만: ① checks/staff_auth.py → lan-seed-staff_auth.py(로컬 dev-tokens) ② 재고 고정본의 LAN SKU → 로컬 SKU
#   (products/lan-sku-map.json 의 seedProductId 로 seed-products 가 남긴 out/seed-products/idmap.json 과 잇는다). 스크립트 본문은 고치지 않는다.
# - 주소: PMART_GATEWAY=게이트웨이(netns localhost:8080), PMART_INVENTORY=mfc-inventory 내부(8301). 요청 제한(직원당 20/s)은 그대로 받는다.
# - 포그라운드 10분 한도(CLAUDE.md): PMART_RUN_LIMIT 초(기본 480 — 준비 시간까지 10분 안) 뒤 멈춘다 — 다시 돌리면 이미 된 것은 건너뛴다(원본 스크립트가 그렇게 만들어짐).
# 사용: [환경 PMART_TARGET_MFC=… 등] ./lan-seed.sh <스크립트.py> [인자...]
#   예) PMART_TARGET_MFC=MFC-BJG-01 ./lan-seed.sh mfc_clone_center.py locations --apply
set -eu
cd "$(dirname "$0")"
. ../scripts/common.sh
SEED_DIR="${PMART_SEED_DIR:-$(cd "$W/.." && pwd)/pmart-seed}"
S="$W/out/lan-seed/w"
if [ ! -f "$S/.ready" ] || [ "$SEED_DIR" -nt "$S/.ready" ] || [ lan-seed.sh -nt "$S/.ready" ] || [ lan-seed-local_clone.py -nt "$S/.ready" ] || [ lan-seed-e2e_worker.py -nt "$S/.ready" ] || [ lan-seed-sim_accounts.py -nt "$S/.ready" ] || [ lan-seed-dev_all_centers.py -nt "$S/.ready" ] || [ lan-seed-mfc_sup_all_duties.py -nt "$S/.ready" ] || [ lan-seed-return_cells.py -nt "$S/.ready" ] || [ lan-seed-staff_auth.py -nt "$S/.ready" ]; then
  rm -rf "$W/out/lan-seed"; mkdir -p "$S/deploy/lan/seed" "$S/deploy/lan/checks" "$S/docs/simulator/mfc" "$S/docs/simulator/cdc"
  cp "$SEED_DIR"/mfc/scripts/*.py "$SEED_DIR"/cdc/scripts/*.py "$SEED_DIR"/tms/scripts/*.py "$SEED_DIR"/reviews/*.py "$S/deploy/lan/seed/"
  cp "$SEED_DIR/mfc/busanjin/wide-cells-2026-11-18.json" "$S/deploy/lan/seed/"
  cp -r "$SEED_DIR/mfc/busanjin/labels" "$S/deploy/lan/seed/labels"
  mkdir -p "$S/deploy/lan/.secrets"; for f in keycloak-mfc-test-workers-password keycloak-cdc-test-workers-password; do printf pmart-local > "$S/deploy/lan/.secrets/$f"; done   # 시험 직원 공용 비밀번호 = 로컬 공개 시험값
  cp lan-seed-staff_auth.py "$S/deploy/lan/checks/staff_auth.py"; cp lan-seed-local_clone.py "$S/deploy/lan/seed/local_clone.py"; cp lan-seed-e2e_worker.py "$S/deploy/lan/seed/e2e_worker.py"; cp lan-seed-sim_accounts.py "$S/deploy/lan/seed/sim_accounts.py"; cp lan-seed-dev_all_centers.py "$S/deploy/lan/seed/dev_all_centers.py"; cp lan-seed-mfc_sup_all_duties.py "$S/deploy/lan/seed/mfc_sup_all_duties.py"; cp lan-seed-return_cells.py "$S/deploy/lan/seed/return_cells.py"
  cp -r "$SEED_DIR/mfc/busanjin/layout" "$S/docs/simulator/mfc/layout"
  cp -r "$SEED_DIR/mfc/busanjin/layout-r45" "$S/docs/simulator/mfc/layout-busanjin-r45"
  for c in busan-namgu mokpo sejong changwon chuncheon; do cp -r "$SEED_DIR/mfc/centers/$c" "$S/docs/simulator/mfc/layout-$c"; done
  cp -r "$SEED_DIR/mfc/layout-tools" "$S/docs/simulator/mfc/layout-tools"
  cp -r "$SEED_DIR/cdc/chilgok/." "$S/docs/simulator/cdc/"
  python3 - "$SEED_DIR" "$W/out/seed-products/idmap.json" "$S/deploy/lan/seed/seed-template-2026-11-24.json" <<'EOF'
import json, sys
seed, idmap_p, out = sys.argv[1:4]
lan = json.load(open(seed + "/products/lan-sku-map.json", encoding="utf-8"))
lan = lan["items"] if isinstance(lan, dict) else lan
idmap = json.load(open(idmap_p))
to_local = {x["sku"]: idmap[x["seedProductId"]] for x in lan if x["seedProductId"] in idmap}
t = json.load(open(seed + "/mfc/busanjin/seed-template-2026-11-24.json", encoding="utf-8"))
miss = sorted({s["sku"] for s in t["stock"] if s["sku"] not in to_local})
if miss:
    raise SystemExit(f"로컬 SKU 로 못 바꾼 LAN SKU {len(miss)}: {miss[:5]}")
for s in t["stock"]:
    s["lanSku"], s["sku"] = s["sku"], to_local[s["sku"]]
t["note"] = (t.get("note") or "") + " | pmart-native: stock.sku 를 로컬 SKU 로 바꿈(lanSku 에 원래 값)"
json.dump(t, open(out, "w", encoding="utf-8"), ensure_ascii=False)
print(f"재고 고정본: LAN SKU {len(to_local)} → 로컬 SKU, 줄 {len(t['stock'])}")
EOF
  # 백엔드 LAN 확인 스크립트(deploy/lan/checks/*_e2e.py 등) — 업무 흐름 시험용. 고정 커밋 판(백엔드 clone 이 있을 때)
  if BT=$(src_tree "$BACKEND_DIR" "$BACKEND_SHA" 2>/dev/null) && [ -n "$BT" ]; then   # 한 저장소(2026-12-04) — common.sh src_tree
    BTOP=$(src_top "$BACKEND_DIR")
    for f in $(git -C "$BTOP" ls-tree --name-only "$BT" deploy/lan/checks/ | grep -E '\.py$' | grep -v staff_auth.py); do
      git -C "$BTOP" show "$BT:$f" > "$S/$f"
    done
  fi
  touch "$S/.ready"
fi
d=deploy/lan/seed; [ -f "$S/$d/$1" ] || d=deploy/lan/checks
[ -f "$S/$d/$1" ] || { echo "스크립트가 없다: $1"; exit 1; }
# 라이더 시험 토큰 서명키 — 로컬 Vault 에 넣은 것과 같은 로컬 전용 키(vault-local.sh 가 만든다). rider_*_e2e.py 가 .secrets 에서 읽는다(2026-12-01)
RK="${PMART_VAULT_DIR:-$(cd "$W/.." && pwd)/.pmart-vault}/rider-auth"
[ -s "$RK/rider-auth-signing-key.pem" ] && { mkdir -p "$S/deploy/lan/.secrets"; cp "$RK/rider-auth-signing-key.pem" "$RK/rider-auth-signing-kid" "$S/deploy/lan/.secrets/"; }
# PMART_PIP="cryptography" — 표준 라이브러리 밖 모듈이 필요한 스크립트(rider_*_e2e.py 는 cryptography)
run=(timeout "${PMART_RUN_LIMIT:-480}" python -I -B "$d/$1" "${@:2}")
[ -n "${PMART_PIP:-}" ] && run=(sh -c 'pip install -q --root-user-action=ignore --disable-pip-version-check $PMART_PIP && exec "$@"' sh "${run[@]}")
envs=(); for v in $(env | grep -oE '^PMART_[A-Z_]+' | grep -vE '^PMART_(SEED_DIR|RUN_LIMIT|GATEWAY|INVENTORY)$' || true); do envs+=(-e "$v"); done
docker run --rm --init --network container:$NETNS -v "$S:/w" -w /w -e PYTHONIOENCODING=utf-8 -e PYTHONUNBUFFERED=1 -e PYTHONDONTWRITEBYTECODE=1 \
  -e PMART_GATEWAY=http://localhost:8080/api/v1 -e PMART_INVENTORY=http://localhost:8301/api/v1 -e PMART_RIDER_ISSUER=http://localhost:8510 "${envs[@]}" \
  python:3.12-alpine "${run[@]}" || { rc=$?; { [ $rc = 124 ] || [ $rc = 143 ]; } && echo "[lan-seed] ${PMART_RUN_LIMIT:-480}초 — 여기서 멈춤. 같은 명령을 다시 돌리면 이어서 한다"; exit $rc; }
