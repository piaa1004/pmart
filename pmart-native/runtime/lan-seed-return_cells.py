"""[pmart-native 로컬] MFC 5곳에 온도대별 반품 칸 등록(2026-12-13) — 상온 RTN-A-01 · 냉장 RTN-C-01 · 냉동 RTN-F-01.
냉장·냉동 회수품을 상온 반품 칸에 두지 않게 나눈다(mfc-inbound 0.28.0 줄마다 칸, mfc-inventory 0.56.0 온도대 확인).
자리 = 그 센터의 RTN-A-01 과 같은 곳(냉장·냉동은 그 자리의 보냉함). 세종·춘천·부산남구는 위치 파일에 반품 칸이 없어
RTN-A-01 도 없을 수 있다 → 입고칸 RCV-A-01 자리에 셋 다 만든다.
있는 칸은 건드리지 않는다(닫힌 칸은 알려만 준다). 여러 번 돌려도 된다.
앱·서버보다 **먼저** 돌린다 — 새 PDA 는 냉장 상품에 냉장 반품 칸을 찍어야 반입할 수 있다.
사용: ./lan-seed.sh return_cells.py            (할 일만 출력)
      ./lan-seed.sh return_cells.py --apply    (등록)
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mfc_clone_center as c  # noqa: E402  locations_of()
import mfc_layout as v1  # noqa: E402  http()·GW
import staff_auth  # noqa: E402

CELLS = (("RTN-A-01", "AMBIENT"), ("RTN-C-01", "CHILLED"), ("RTN-F-01", "FROZEN"))
apply = "--apply" in sys.argv[1:]
failed = 0
for mfc in staff_auth.MFCS:
    tok, _ = staff_auth.staff_token("claude-mfc-admin", ["MFC_SUPERVISOR"], [mfc])
    have = c.locations_of(mfc, lambda t=tok: t)
    at = next((have[k]["position"] for k in ("RTN-A-01", "RCV-A-01") if (have.get(k) or {}).get("position")), None)
    for code, temp in CELLS:
        cur = have.get(code)
        if cur:
            print(f"{mfc} {code}: 있음({cur['state']})" + ("" if cur["state"] == "ACTIVE" else " — 열려 있지 않다, 센터 관리자가 확인"))
            continue
        if not apply:
            print(f"{mfc} {code}: 만들 칸 {temp} 자리 {at}")
            continue
        body = {"mfcId": mfc, "locationCode": code, "zone": "RETURN", "temperatureZone": temp, "highTurnover": False, "reserveStock": False}
        if at:
            body["position"] = {"xM": at["xM"], "zM": at["zM"]}
        st, b = v1.http("POST", f"{v1.GW}/locations", tok, body)
        ok = st == 201 or (st == 409 and b.get("code") == "LOCATION_CODE_DUPLICATE")
        failed += not ok
        print(f"{mfc} {code}: " + (f"등록 {temp}" if st == 201 else f"HTTP {st} {b.get('code')} {b.get('detail')}"))
sys.exit(1 if failed else 0)
