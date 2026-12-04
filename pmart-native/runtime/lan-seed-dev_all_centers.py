"""[pmart-native 로컬] claude-dev(운영 관리자) 한 계정으로 백오피스 5개를 다 보게 센터 권한을 더한다(2026-12-04 사용자
"라이더, mfc, 통합, 인사, dc 전부 다 볼 수 있는 계정 하나만"). OPERATOR_ADMIN 은 센터가 없어 DC 백오피스(세션 centers 중 DC 만 고른다)·
MFC 센터 화면이 비어 보인다 → 권한 요청(hr-service grant-requests, 인사 관리자 claude-approver) CDC_SUPERVISOR·모든 DC + MFC_SUPERVISOR·모든 MFC
→ GRANT 승인(approval-service). 이미 있으면(409 GRANT_ALREADY_ACTIVE) 건너뛴다. 센터 목록은 center-master 에서 읽는다.
사용: ./lan-seed.sh dev_all_centers.py   (적용은 다시 로그인한 뒤 — 토큰에 역할·센터가 실린다)
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mfc_test_workers as m  # noqa: E402
import staff_auth  # noqa: E402

MAIL_ID = "claude-dev"
hr, _ = staff_auth.staff_token("claude-approver")


def centers(kind):
    st, b = m.call("GET", f"/centers?type={kind}&size=100", hr)
    items = b.get("items", b if isinstance(b, list) else []) if st == 200 else []
    codes = sorted({c.get("centerId") or c.get("code") or c.get("id") for c in items} - {None})
    print(f"{kind} 센터 {len(codes)}개: {', '.join(codes)}" if codes else f"{kind} 센터 목록 실패: HTTP {st} {b.get('code', '')}")
    return codes


cdcs, mfcs = centers("CDC"), centers("MFC")
e = m.find_employee(hr, MAIL_ID)
if not e:
    raise SystemExit(f"{MAIL_ID} 인사 등록 없음 — 먼저 ./lan-seed.sh sim_accounts.py")
op = e["operatorId"]
st, cur = m.call("GET", f"/hr/employees/{op}", hr)
# 서버 규칙(employee-auth 0.11.1 CENTER_ROLE_MIX): 한 계정 안에서 센터 지정 역할 하나하나의 센터가 계정의 센터 전체와 같아야 한다
# → CDC_SUPERVISOR·MFC_SUPERVISOR 둘 다 DC+MFC 모든 센터로. 다른 센터 묶음으로 이미 있으면 회수(즉시) 뒤 다시 요청
ALL = sorted(set(cdcs) | set(mfcs))
ROLES = ["CDC_SUPERVISOR", "MFC_SUPERVISOR"]
# 승인: 운영 관리자(dev-tokens claude-dev = HOME-CLAUDE-DEV — 요청자 claude-approver 와 다르다).
# 직원 한 명에 결정 안 된 요청은 하나만(409 GRANT_REQUEST_PENDING) → 역할마다 요청 → 승인함에 뜰 때까지 기다림 → 승인 → 다음 역할
adm, _ = staff_auth.staff_token("claude-dev")


def approve_pending(wait=30):
    for _ in range(wait):
        st, b = m.call("GET", "/approvals?type=GRANT&decidableByMe=true&size=100", adm)
        items = [a for a in (b.get("items", []) if st == 200 else []) if a.get("targetRef") == op]
        if items:
            for a in items:
                st, d = m.call("POST", f"/approvals/{a['approvalId']}/decisions", adm, {"decision": "APPROVE", "comment": "pmart-native 로컬 시험 계정 권한"},
                               key=str(m.uuid.uuid5(m.NS, "dev-all-approve:" + a["approvalId"])))
                print(f"  승인 {a.get('summary', '')[:40]}: HTTP {st} {d.get('code', '') if isinstance(d, dict) else ''}")
            return True
        m.time.sleep(1)
    return False


def account():
    st, a = m.call("GET", f"/employee-auth/employees/{op}", adm)
    return a if st == 200 else {}


def wait_applied(role, limit=30):
    for _ in range(limit):
        if any(g.get("role") == role and sorted(g.get("centers", [])) == ALL for g in account().get("grants", [])):
            return True
        m.time.sleep(1)
    return False


approve_pending(3)   # 지난번에 걸어 둔 요청이 있으면 먼저
for g in account().get("grants", []):
    if g.get("role") in ROLES and sorted(g.get("centers", [])) != ALL:
        st, b = m.call("POST", f"/employee-auth/employees/{op}/grant-revocations", adm,
                       {"grantId": g["grantId"], "reason": "pmart-native 로컬 — 모든 센터 묶음으로 다시 요청"})
        print(f"회수 {g['role']} {','.join(g.get('centers', []))}: HTTP {st} {b.get('code', '') if isinstance(b, dict) else ''}")
for role in ROLES:
    if wait_applied(role, 1):
        print(f"{role} 모든 센터 {len(ALL)}곳 — 이미 있음")
        continue
    st, cur = m.call("GET", f"/hr/employees/{op}", hr)
    st, b = m.call("POST", f"/hr/employees/{op}/grant-requests", hr,
                   {"grants": [{"role": role, "centers": ALL}], "reason": "pmart-native 로컬 — 운영 관리자 한 계정으로 백오피스 전부 보기"},
                   version=cur.get("version"), key=str(m.uuid.uuid4()))
    code = b.get("code", "") if isinstance(b, dict) else ""
    print(f"{role} {len(ALL)}곳 요청: HTTP {st} {code} {b.get('detail', '') if code else ''}")
    if st in (200, 201, 202) and approve_pending():
        print("  반영 " + ("됨" if wait_applied(role) else "안 됨(30초) — 다시 돌리면 이어서"))
a = account()
print(f"지금 역할 {a.get('effectiveRoles')} 센터 {a.get('effectiveCenters')}")
tok, o = staff_auth._exchange(MAIL_ID, "pmart-local")
print(f"다시 로그인: {'OK' if tok else '실패'} — {o if o else ''}")
