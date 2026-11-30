"""로컬 환경 시험 재고 — MFC 칸 + 정식 입고 흐름(2026-11-30, PC1 백엔드 안내·백엔드 deploy/lan/seed/mfc_clone_center.py 의 locations·run_load 와 같은 순서).

백엔드 Seed.java 의 --initial-stock 은 옛 흐름(승인 → 바로 반영) 기준이라 지금 백엔드에서는 입고 예정(EXPECTED)에서 멈춘다.
지금 흐름: 입고 예정 → 현장 수령(RCV 칸) → 품질검사(INSPECT) → 적치(PUTAWAY). 적치까지 해야 피킹(주문)에 쓰인다.

1) 칸: seed-template(1호점 고정본)에서 시험 SKU 가 있던 선반 + 수령·포장·카트·출고 대기 등 작업 칸(ACTIVE)만 만든다(이미 있으면 건너뜀).
2) 재고: 온도대별로(한 수령 = 한 칸) [시험 전용] POST /dev-initial-stock-loads → 수령 → 검사(NORMAL) → 적치(서버 추천 칸).
   이미 그 SKU 재고가 있으면 건너뛴다(mfc-inventory 내부 스냅숏) — 다시 돌려도 두 번 넣지 않는다.
netns 안에서 돈다(seed-local.sh 가 부른다): 게이트웨이 localhost:8080, employee-auth·mfc-inventory 내부 경로는 그 서비스 포트.
토큰은 employee-auth local 의 dev-tokens(MFC_SUPERVISOR, 센터 범위). 토큰·비밀은 출력하지 않는다.
사용: python seed-stock.py <seed-template.json> <seed-data.json>
"""
import datetime
import json
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

GW = "http://localhost:8080/api/v1"
EA = "http://localhost:8511/api/v1"
INV = "http://localhost:8301/api/v1"
SRC = "pmart-native-seed"
WORK_ZONES = {"RECEIVING", "PACKING", "CART", "DISPATCH_STAGING", "QUARANTINE", "RETURN", "PICKING"}
RCV = {"AMBIENT": "RCV-A-01", "CHILLED": "RCV-C-01", "FROZEN": "RCV-F-01"}
SHELF_LIFE_DAYS = {"AMBIENT": 365, "CHILLED": 14, "FROZEN": 180}


def http(method, url, token=None, body=None):
    # 게이트웨이 요청 제한(429 RATE_LIMITED) — 처리되지 않은 요청이라 잠시 기다렸다 다시 보낸다(Retry-After 를 따른다)
    for attempt in range(20):
        st, b, retry = _http(method, url, token, body)
        if st != 429:
            return st, b
        time.sleep(retry or min(0.5 * (attempt + 1), 5))
    return st, b


def _http(method, url, token=None, body=None):
    h = {"Accept": "application/json"}
    if token:
        h["Authorization"] = "Bearer " + token
    data = None
    if method != "GET":
        h.update({"Idempotency-Key": str(uuid.uuid4()), "X-Source-System": SRC, "X-Device-Id": SRC})
    if body is not None:
        h["Content-Type"] = "application/json"
        data = json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else {}), 0
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            retry = float(e.headers.get("Retry-After") or 0)
        except ValueError:
            retry = 0
        try:
            return e.code, json.loads(raw), retry
        except ValueError:
            return e.code, {"detail": raw[:200].decode(errors="replace")}, retry


def must(what, st, b, *ok):
    if st not in ok:
        raise SystemExit(f"{what} 실패: HTTP {st} {b.get('code')} {b.get('detail')} {b.get('details') or ''}")
    return b


def token(mfc):
    st, b = http("POST", EA + "/internal/dev-tokens", None,
                 {"operatorId": "HOME-SEED-MFC-SUP", "roles": ["MFC_SUPERVISOR"], "centers": [mfc]})
    b = must("MFC 센터 관리자 시험 토큰", st, b, 200)
    print(f"직원 시험 토큰 HOME-SEED-MFC-SUP [MFC_SUPERVISOR] [{mfc}]")
    return (b.get("tokens") or b)["accessToken"]


def locations(mfc, tok):
    out, cursor = {}, None
    while True:
        u = f"{GW}/locations?mfcId={mfc}&size=200" + (f"&cursor={urllib.parse.quote(cursor)}" if cursor else "")
        b = must("칸 목록", *http("GET", u, tok), 200)
        for it in b.get("items", []):
            out[it["locationCode"]] = it
        cursor = (b.get("page") or {}).get("nextCursor")
        if not cursor:
            return out


def body_for(mfc, src):
    b = {"mfcId": mfc, "locationCode": src["locationCode"], "zone": src["zone"], "temperatureZone": src["temperatureZone"],
         "highTurnover": bool(src.get("highTurnover")), "reserveStock": bool(src.get("reserveStock"))}
    for k in ("areaCode", "pickSequence", "categoryId", "dimensions", "position"):
        if src.get(k) is not None:
            b[k] = src[k]
    return b


def snapshot(mfc):
    rows, cursor = [], None
    while True:
        u = f"{INV}/internal/snapshots?mfcId={mfc}&size=100" + (f"&cursor={urllib.parse.quote(cursor)}" if cursor else "")
        b = must("재고 스냅숏", *http("GET", u), 200)
        rows += b.get("items", [])
        cursor = (b.get("page") or {}).get("nextCursor")
        if not cursor:
            return rows


def wait_tasks(mfc, tok, rid, task_type, n, timeout=180):
    end = time.time() + timeout
    while True:
        u = f"{GW}/inbound-tasks?mfcId={mfc}&receiptId={urllib.parse.quote(rid)}&taskType={task_type}&state=READY&withLabels=false"
        st, b = http("GET", u, tok)
        items = b.get("items", []) if st == 200 else []
        if len(items) >= n or time.time() > end:
            return items
        time.sleep(2)


def main():
    template = json.load(open(sys.argv[1], encoding="utf-8"))
    data = json.load(open(sys.argv[2], encoding="utf-8"))
    mfc, qty = data["mfcId"], int(data["initialStockPerSku"])
    tok = token(mfc)

    # 시험 SKU: seed 결과(상품 바코드 키 → SKU)는 Seed.java 가 찍는다 — 여기서는 seed-data 의 바코드·온도대로 SKU 를 찾는다
    skus = {}  # sku → 온도대
    for p in data["products"]:
        st, b = http("GET", f"{GW}/barcodes/{urllib.parse.quote(p['barcode'])}", tok)   # Seed.java 와 같은 조회
        if st != 200 or not b.get("sku"):
            raise SystemExit(f"상품 {p['key']} 를 찾지 못했다(HTTP {st} {b.get('code')}) — 먼저 seed(상품) 를 끝낸다")
        skus[b["sku"]] = p["storageType"]
    print("시험 SKU:", ", ".join(f"{s}({t[0]})" for s, t in skus.items()))

    # 1) 칸
    src = template["locations"]
    have_cells = {}
    for s in template["stock"]:
        if s["sku"] in skus:
            have_cells.setdefault(s["locationCode"], True)
    want = sorted(c for c, v in src.items() if v.get("state") == "ACTIVE" and (c in have_cells or v["zone"] in WORK_ZONES))
    now = locations(mfc, tok)
    todo = [c for c in want if c not in now]
    made = 0
    for c in todo:
        st, b = http("POST", f"{GW}/locations", tok, body_for(mfc, src[c]))
        if st == 201 or (st == 409 and b.get("code") == "LOCATION_CODE_DUPLICATE"):
            made += st == 201
        else:
            raise SystemExit(f"칸 등록 실패 {c}: HTTP {st} {b.get('code')} {b.get('detail')}")
    now = locations(mfc, tok)
    states = {}
    for c in want:
        states[now[c]["state"]] = states.get(now[c]["state"], 0) + 1
    print(f"칸: 필요 {len(want)}(선반 {len(have_cells)} + 작업 칸 {len(want) - len(have_cells)}), 새로 {made}, 상태 {states}")

    # 2) 재고
    have = {}
    for r in snapshot(mfc):
        if r.get("qty", 0) > 0:
            have[r["sku"]] = have.get(r["sku"], 0) + r["qty"]
    groups = {}
    for sku, t in skus.items():
        if have.get(sku, 0) > 0:
            continue
        groups.setdefault(t, []).append(sku)
    if not groups:
        print(f"재고: 시험 SKU 모두 이미 있음 → 건너뜀 {dict(sorted(have.items()))}")
        return
    today = datetime.date.today()
    placed = left = 0
    for t, group in groups.items():
        lines = [{"sku": s, "qty": qty} for s in group]
        b = must(f"시험 입고 예정 {t}", *http("POST", f"{GW}/dev-initial-stock-loads", tok, {"mfcId": mfc, "lines": lines}), 201)
        rid = b["receiptId"]
        must(f"수령 {t} → {RCV[t]}", *http("POST", f"{GW}/initial-stock-loads/{rid}/receipts", tok,
                                            {"toLocationCode": RCV[t], "lines": [{"sku": s, "receivedQty": qty} for s in group]}), 202)
        tasks = wait_tasks(mfc, tok, rid, "INSPECT", len(group))
        if len(tasks) < len(group):
            raise SystemExit(f"품질검사 작업이 다 생기지 않음 {rid}: {len(tasks)}/{len(group)} — 전기 대기일 수 있다. 잠시 뒤 다시 돌린다")
        by_sku = {x["sku"]: x for x in tasks}
        for s in group:
            res = {"qty": qty, "resultQuality": "NORMAL", "sourceLotRef": f"HOME-SEED-{s}",
                   "manufactureDate": (today - datetime.timedelta(days=1)).isoformat(),
                   "expiryDate": (today + datetime.timedelta(days=SHELF_LIFE_DAYS[t])).isoformat()}
            st, b = http("POST", f"{GW}/inbound-tasks/{by_sku[s]['taskId']}/inspections", tok, {"results": [res]})
            if b.get("code") == "NOT_ASSIGNEE":
                raise SystemExit(f"작업 {by_sku[s]['taskId']} 에 담당이 있다(NOT_ASSIGNEE) — 시뮬레이터 가상 작업자를 끄고 다시")
            if st != 200 or b.get("applyStatus") != "APPLIED":
                raise SystemExit(f"품질검사 실패 {s}: HTTP {st} {b.get('code') or b.get('applyStatus')} {b.get('detail') or b.get('rejectReason')}")
            put = (b.get("createdTaskIds") or [None])[0]
            st, task = http("GET", f"{GW}/inbound-tasks/{put}", tok)
            rest = qty
            for p in (task.get("suggestedPlacements") or []) if st == 200 else []:
                if rest <= 0:
                    break
                q = min(p["qty"], rest)
                st, pb = http("POST", f"{GW}/inbound-tasks/{put}/putaways", tok, {"toLocationCode": p["locationCode"], "qty": q})
                if st == 200 and pb.get("applyStatus") == "APPLIED":
                    rest -= q
                    placed += q
                else:
                    print(f"  적치 실패 {s} {p['locationCode']} {q}: HTTP {st} {pb.get('code') or pb.get('applyStatus')} {pb.get('detail') or pb.get('rejectReason')}")
            left += rest
            print(f"  {t} {s}: 수령 {qty} → 검사 NORMAL → 적치 {qty - rest}" + (f", 수령 칸에 남음 {rest}" if rest else ""))
    print(f"재고: 적치 {placed}" + (f", 적치 못 함 {left}(수령 칸에 남음 — 추천 칸이 모자람)" if left else "") + f" — {mfc}")


if __name__ == "__main__":
    main()
