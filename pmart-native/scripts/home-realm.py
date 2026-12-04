"""백엔드 LAN realm(deploy/lan/keycloak/pmart-staff-realm.json) → VM 환경용 realm. sync-runtime.sh 가 부른다(stdin → stdout).

바꾸는 것(2026-11-28, 로컬 Keycloak 토글):
- 클라이언트 비밀: LAN 은 render.sh 가 .secrets 값으로 바꾼다 → 로컬은 고정값(pmart-local 과 같은 취급, 비밀 아님)
- employee-auth-service 클라이언트: 콜백 = 게이트웨이 https://${PMART_PUBLIC_HOST}:8443(VM, 2026-12-02), 백채널 로그아웃 = netns 안 localhost:8511,
  ${PMART_PUBLIC_HOST} 는 Keycloak 이 realm import 때 자기 환경변수(infra.yml keycloak)로 채운다 — 파일에는 자리만
  로그아웃 뒤 돌아갈 주소는 VM 백오피스 5개(443·8444~8447)의 /login
- 메일 서버 설정 제거(로컬에는 메일 서버가 없다 — 비밀번호 설정 메일은 못 보낸다)
- 시험 직원 사용자 추가(비밀번호 pmart-local, pmart_operator_id 연결). 역할·센터는 Keycloak 이 아니라 employee-auth 계정에 있다
  → keycloak-staff.sh 가 dev-tokens 로 계정을 만든다
"""
import json
import sys

EMPLOYEE_AUTH_SECRET = "pmart-local-employee-auth"
HR_PROVISIONER_SECRET = "pmart-local-hr-provisioner"
HOST = "${PMART_PUBLIC_HOST}"
CALLBACK = f"https://{HOST}:8443/api/v1/employee-auth/logins/callback"
LOGOUT_BACK = [f"https://{HOST}/login"] + [f"https://{HOST}:{p}/login" for p in (8444, 8445, 8446, 8447)]
BACKCHANNEL = "http://localhost:8511/api/v1/internal/keycloak-logouts"
# (사용자 이름, 이름, 운영자 ID) — 운영자 ID 는 employee-auth 계정과 같은 값
TEST_STAFF = [
    ("staff1@pmart.com", "시험직원1", "HOME-STAFF-1"),
    ("staff2@pmart.com", "시험직원2", "HOME-STAFF-2"),
]

r = json.load(sys.stdin)
# 메일(2026-11-30 사용자 "a로"): LAN 과 같은 SMTP(인증·TLS 없음, no-reply@pmart.com) — 주소만 같은 netns 의 메일 서버(mail 묶음)
r["smtpServer"] = {"host": "localhost", "port": "25", "from": "no-reply@pmart.com", "fromDisplayName": "PMart",
                   "ssl": "false", "starttls": "false", "auth": "false"}
for c in r["clients"]:
    if c.get("secret") == "__PMART_KEYCLOAK_EMPLOYEE_AUTH_SECRET__":
        c["secret"] = EMPLOYEE_AUTH_SECRET
    if c.get("secret") == "__PMART_KEYCLOAK_HR_PROVISIONER_SECRET__":
        c["secret"] = HR_PROVISIONER_SECRET
    if c["clientId"] == "employee-auth-service":
        c["redirectUris"] = [CALLBACK]
        a = c.setdefault("attributes", {})
        a["backchannel.logout.url"] = BACKCHANNEL
        uris = LOGOUT_BACK
        a["post.logout.redirect.uris"] = "##".join(uris)
left = [c["clientId"] for c in r["clients"] if str(c.get("secret", "")).startswith("__")]
if left:
    sys.exit(f"home-realm: 바꾸지 못한 비밀 자리: {left}")
users = r.setdefault("users", [])
for name, first, op in TEST_STAFF:
    users.append({
        "username": name, "email": name, "emailVerified": True, "enabled": True, "firstName": first,
        "attributes": {"pmart_operator_id": [op]},
        "credentials": [{"type": "password", "value": "pmart-local", "temporary": False}],
    })
json.dump(r, sys.stdout, ensure_ascii=False, indent=2)
sys.stdout.write("\n")
