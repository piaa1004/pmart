"""[pmart-native 로컬] claude-mfc-sup(MFC 5곳 센터 관리자)이 PDA 앱에서 MFC 업무를 전부 할 수 있게(2026-12-04 사용자 "claude-mfc-sup에 다 넣어줘").
mfc-capacity 작업자 = 센터마다 한 줄(workerId = 운영자 ID). 지금 유효 업무 = 업무(duty) ∩ 자격(qualification) → 둘 다 작업 유형 전부로.
없으면 작업자 등록, 있으면 자격 변경 → 업무 변경. 바꾸는 사람 = 로컬 dev-tokens 센터 관리자(대상과 다른 사람).
사용: ./lan-seed.sh mfc_sup_all_duties.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mfc_test_workers as m  # noqa: E402
import staff_auth  # noqa: E402

TARGET = "claude-mfc-sup"
ALL = ["PICK", "PACK", "RETURN", "DISPATCH", "RECEIVE", "INSPECT", "PUTAWAY", "REPLENISH", "MOVE",
       "RETURN_RECEIPT", "RETURN_INSPECT", "CYCLE_COUNT", "DISPOSAL_EXECUTE"]  # QUARANTINE_MOVE 는 지정 불가(만들 때 담당이 정해짐)
REASON = "pmart-native 로컬 — 센터 관리자 한 계정으로 MFC 업무 전부 시험"

_, op = staff_auth._exchange(TARGET, "pmart-local")
if not op:
    raise SystemExit(f"{TARGET} 로그인 실패")
adm, _ = staff_auth.staff_token("claude-dev")   # 로컬 dev-tokens 운영 관리자 — 대상 계정의 센터 조회
st, b = m.call("GET", "/employee-auth/employees/" + op, adm)
mfcs = [c for c in (b.get("effectiveCenters") or b.get("centers") or []) if c.startswith("MFC")] if st == 200 else []
# 바꾸는 사람: 로컬 dev-tokens 의 그 센터들 MFC_SUPERVISOR(대상과 다른 사람 — sim_accounts·LAN staff_auth 와 같은 방식)
sup, _ = staff_auth.staff_token("claude-mfc-admin", ["MFC_SUPERVISOR"], mfcs)
print(f"{TARGET} {op} 센터 {mfcs}")
for mfc in mfcs:
    base = f"/mfcs/{mfc}/workers/{op}"
    st, w = m.call("GET", base, sup)
    if st == 404:
        st, w = m.call("POST", f"/mfcs/{mfc}/workers", sup,
                       {"workerId": op, "displayName": "MFC시험 센터관리자", "employmentType": "REGULAR",
                        "qualification": {"taskTypes": ALL}, "duty": {"taskTypes": ALL}},
                       key=str(m.uuid.uuid5(m.NS, f"sup-all-register:{mfc}:{op}")))
        print(f"{mfc} 등록: HTTP {st} {w.get('code', '') if isinstance(w, dict) else ''} {w.get('detail', '') if isinstance(w, dict) else ''}")
    elif st == 200:
        q = (w.get("qualification") or {})
        if sorted(q.get("taskTypes") or []) != sorted(ALL):
            st, r = m.call("POST", base + "/qualification-changes", sup, {"taskTypes": ALL, "reason": REASON},
                           version=q.get("qualificationVersion"), key=str(m.uuid.uuid4()))
            print(f"{mfc} 자격: HTTP {st} {r.get('code', '') if isinstance(r, dict) else ''} {r.get('detail', '') if isinstance(r, dict) else ''}")
            st, w = m.call("GET", base, sup)
        d = (w.get("duty") or {})
        if sorted(d.get("taskTypes") or []) != sorted(ALL):
            st, r = m.call("POST", base + "/duty-changes", sup, {"taskTypes": ALL, "reason": REASON},
                           version=d.get("dutyVersion"), key=str(m.uuid.uuid4()))
            print(f"{mfc} 업무: HTTP {st} {r.get('code', '') if isinstance(r, dict) else ''} {r.get('detail', '') if isinstance(r, dict) else ''}")
    else:
        print(f"{mfc} 조회 실패: HTTP {st} {w.get('code', '') if isinstance(w, dict) else ''}")
        continue
    st, w = m.call("GET", base, sup)
    print(f"  {mfc} 상태 {w.get('state')} 고를 수 있는 업무 {w.get('workAreas')}" if st == 200 else f"  {mfc} 확인 실패 HTTP {st}")
