"""칠곡 CDC 시드에 넣을 승인 번호(2026-11-30) — LAN cdc_locations.py·cdc_pick_face_settings.py·cdc_stock.py 는 승인 번호를 지어내지 않고 인자로 받는다.
LAN 기록(PC1 백엔드 회신): 위치 = CENTER_MASTER, 시작 재고 = INITIAL_STOCK, 안전량 = 옛 승인 재사용(유형 기록 없음). 모두 MD 요청 → 승인자 승인.
로컬: 위치·피킹면 = CDC01 센터 생성 승인(center-master 의 approvalRef — 실제 승인), 시작 재고·안전량 = INITIAL_STOCK 승인을 새로(안전량 유형은 추정).
CDC 서비스는 승인 사건을 구독하지 않아 이 승인은 기록용이다(로컬 approval-ref RECORD_ONLY). 한 번 만든 번호는 파일에 두고 다시 쓴다.
사용: python seed-cdc-approvals.py <출력 파일(approvals.env)>   → CENTER=… STOCK=… SAFETY=… BASE_DATE=…
"""
import datetime
import importlib.util
import os
import sys
import time

spec = importlib.util.spec_from_file_location("sp", os.path.join(os.path.dirname(os.path.abspath(__file__)), "seed-products.py"))
sp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sp)

out = sys.argv[1]
have = {}
if os.path.exists(out):
    for line in open(out, encoding="utf-8"):
        k, _, v = line.strip().partition("=")
        if k:
            have[k] = v
s = sp.Seeder.__new__(sp.Seeder)
s.md = sp.token("HOME-SEED-MD", ["MD"], ["CDC01"])
s.approver = sp.token("HOME-SEED-APPROVER", ["INVENTORY_APPROVER", "CENTER_MASTER_APPROVER"], [])
if not have.get("CENTER"):
    c = sp.must("CDC01 센터", *sp.http("GET", f"{sp.GW}/centers/CDC01", s.md), 200)
    have["CENTER"] = c["approvalRef"]


def make(what, line):
    body = {"type": "INITIAL_STOCK", "targetService": "cdc-inventory-service", "targetRef": f"CDC01-{what}-{int(time.time())}",
            "allowedActions": ["APPLY_INITIAL_STOCK"],
            "summary": f"pmart-native 칠곡 CDC01 시드 — {line} (LAN cdc_stock.py 와 같은 흐름, 승인은 기록용)",
            "lines": [{"lineKey": "CDC01", "attributes": {"cdcId": "CDC01", "note": line}}]}
    return s.approve(body, f"CDC01 {line}")


if not have.get("STOCK"):
    have["STOCK"] = make("INITIAL-BALANCE", "시작 재고(초기 보유)")
if not have.get("SAFETY"):
    have["SAFETY"] = make("SAFETY-STOCK", "안전량 0")
have.setdefault("BASE_DATE", datetime.date.today().isoformat())   # cdc_stock.py 멱등 키·소비기한 기준일 — 이어서 돌릴 때 같은 날
with open(out, "w", encoding="utf-8") as f:
    for k in ("CENTER", "STOCK", "SAFETY", "BASE_DATE"):
        f.write(f"{k}={have[k]}\n")
print("승인 번호:", " ".join(f"{k}={have[k]}" for k in ("CENTER", "STOCK", "SAFETY", "BASE_DATE")))
