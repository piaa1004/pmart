"""[pmart-native 로컬] LAN 확인 스크립트(mfc_e2e.py)가 쓰는 시험 작업자 claude-mfc-wrk 를 로컬에 LAN 과 같은 경로로 등록한다(2026-12-01).
인사 등록(hr-service) → 사서함·Keycloak·안내 메일(mail 묶음 필요) → MFC 작업자 → 자격·업무 = 모든 작업 유형(피킹·포장·입고·적치·검사·이동·보충·반품).
mfc_test_workers.py 의 함수를 그대로 쓴다(스크립트 본문은 고치지 않는다). 비밀번호 = 로컬 공개 시험값 pmart-local.
사용: PMART_MFC_CENTER=MFC-BJG-01 python lan-seed-e2e_worker.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mfc_test_workers as m  # noqa: E402
import staff_auth  # noqa: E402

m.MFC = os.environ.get("PMART_MFC_CENTER", "MFC-BJG-01")
ALL = ["PICK", "PACK", "RECEIVE", "PUTAWAY", "INSPECT", "MOVE", "REPLENISH", "RETURN"]
hr, _ = staff_auth.staff_token("claude-approver")
sup, _ = staff_auth.staff_token("claude-mfc-sup", ["MFC_SUPERVISOR"], ["MFC-BJG-01", "MFC-MOKPO-01", "MFC-SEJ-01", "MFC-CHC-01", "MFC-BNG-01"])
p = {"mailId": "claude-mfc-wrk", "name": "MFC시험 e2e 작업자", "employmentType": "REGULAR", "taskTypes": ALL}
e, how = m.register(hr, p)
op = e["operatorId"]
e = m.wait_done(hr, op, p["mailId"])
m.set_password(e["mailAddress"], m.shared_password())
m.set_types(sup, op, ALL)
tok, op2 = staff_auth._exchange("claude-mfc-wrk", m.shared_password())
print(f"claude-mfc-wrk {op} ({how}) — 업무 {'+'.join(ALL)}, 로그인 {'OK' if tok else '실패'}")
