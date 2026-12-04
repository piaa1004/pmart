"""[pmart-native 로컬] 시뮬레이터(launcher/7-sim.sh)가 Keycloak 비밀번호로 로그인하는 시험 관리자 계정을 로컬에 LAN 과 같은 경로로 맞춘다(2026-12-01).
LAN 은 이 계정들이 이미 있고 비밀번호가 .secrets 파일에 있다. 로컬은
  - claude-mfc-sup(다섯 MFC 센터 관리자)·claude-dev(운영 관리자 — 라이더 시뮬 관제)가 인사 등록돼 있지 않고
  - mfc/cdc_test_workers.py 가 등록한 센터 관리자(claude-mfc-sup-mk·-sj·-cc·-bn, claude-cdc-sup)는 비밀번호를 정하지 않았다(LAN staff_auth 가 자기 파일로 하던 일).
→ 없으면 인사 등록(hr-service → 사서함·Keycloak·안내 메일, mail 묶음 필요) → DONE 기다림 → 비밀번호 = 로컬 공개 시험값 pmart-local.
mfc_test_workers.py 의 함수를 그대로 쓴다(스크립트 본문은 고치지 않는다).
사용: ./lan-seed.sh sim_accounts.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mfc_test_workers as m  # noqa: E402
import staff_auth  # noqa: E402

MFCS = ["MFC-BJG-01", "MFC-MOKPO-01", "MFC-SEJ-01", "MFC-CHC-01", "MFC-BNG-01"]
PW = "pmart-local"
# (mailId, 이름, 소속 센터, 역할, 센터들) — 이미 있으면 등록은 건너뛰고 비밀번호만
NEW = [
    ("claude-mfc-sup", "MFC시험 센터관리자 5곳", "MFC-BJG-01", "MFC_SUPERVISOR", MFCS),
    ("claude-dev", "시험 운영 관리자", "MFC-BJG-01", "OPERATOR_ADMIN", []),
    # 2026-12-04: MFC 시뮬레이터의 관찰(읽기) 계정 — config.ts observerAccount. LAN 은 MFC_WORKER·MFC-SEED-01. 없으면 시뮬레이터 실서버 조회가 401(KEYCLOAK_LOGIN_FAILED)
    ("claude-mfc-wrk", "MFC 시뮬레이터 관찰", "MFC-BJG-01", "MFC_WORKER", MFCS),
]
EXISTING = ["claude-mfc-sup-mk", "claude-mfc-sup-sj", "claude-mfc-sup-cc", "claude-mfc-sup-bn", "claude-cdc-sup"]

hr, _ = staff_auth.staff_token("claude-approver")
for mail_id, name, home, role, centers in NEW:
    e = m.find_employee(hr, mail_id)
    how = "있음"
    if not e:
        body = {"name": name, "mailId": mail_id, "employmentType": "REGULAR", "affiliation": {"type": "CENTER", "code": home},
                "startDate": m.TODAY, "requestedGrants": [{"role": role, **({"centers": centers} if centers else {}), "reason": "로컬 시뮬레이터 시험 계정(pmart-native)"}]}
        st, e = m.call("POST", "/hr/employees", hr, body, key=str(m.uuid.uuid5(m.NS, "sim-register:" + mail_id)))
        if st not in (200, 201):
            print(f"{mail_id} 등록 실패: HTTP {st} {e.get('code', '')} {e.get('detail', '')}")
            continue
        how = "등록"
    m.wait_done(hr, e["operatorId"], mail_id)
    m.set_password(e.get("mailAddress") or mail_id + "@pmart.com", PW)
    tok, op = staff_auth._exchange(mail_id, PW)
    print(f"{mail_id} {e['operatorId']} ({how}) — 로그인 {'OK' if tok else '실패'}")
for mail_id in EXISTING:
    try:
        m.set_password(mail_id + "@pmart.com", PW)
    except SystemExit as x:
        print(f"{mail_id}: {x}")
        continue
    tok, op = staff_auth._exchange(mail_id, PW)
    print(f"{mail_id} 비밀번호 맞춤 — 로그인 {'OK' if tok else '실패'}")

# 인사 등록의 요청 권한은 GRANT 승인(approval-service, 승인 역할 OPERATOR_ADMIN·요청자와 다른 사람)이 나야 효력이 생긴다 — LAN 은 사람이 승인했다.
# 로컬: dev-tokens 운영 관리자(대역 staff_auth 의 claude-dev — 요청자 claude-approver 와 다름)로 지금 결정할 수 있는 GRANT 를 모두 승인(로컬 시험 데이터뿐).
# MFC 작업자(자기 센터)는 자동 승인 규칙이라 여기 오지 않는다. 승인 뒤 토큰을 새로 받아야 역할이 실린다.
adm, _ = staff_auth.staff_token("claude-dev")
st, b = m.call("GET", "/approvals?type=GRANT&decidableByMe=true&size=100", adm)
items = b.get("items", []) if st == 200 else []
if st != 200:
    print(f"GRANT 승인함 조회 실패: HTTP {st} {b.get('code', '')}")
n = 0
for a in items:
    st, d = m.call("POST", f"/approvals/{a['approvalId']}/decisions", adm, {"decision": "APPROVE", "comment": "pmart-native 로컬 시험 계정 권한(시뮬레이터)"},
                   key=str(m.uuid.uuid5(m.NS, "grant-approve:" + a["approvalId"])))
    n += st in (200, 201, 202)
    if st not in (200, 201, 202):
        print(f"  {a['approvalId']} 승인 실패: HTTP {st} {d.get('code', '')} {d.get('detail', '')}")
print(f"GRANT 승인 {n}/{len(items)}")
