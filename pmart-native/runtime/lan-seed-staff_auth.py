"""[pmart-native 로컬] 백엔드 deploy/lan/checks/staff_auth.py 자리에 끼우는 대역(2026-11-30) — LAN seed 스크립트를 로컬에서 그대로 돌리려고.
LAN 은 Keycloak 계정 비밀번호를 정해 직원 토큰을 받지만, 로컬은 employee-auth local 의 dev-tokens 로 운영자 ID·역할·센터를 정해 바로 받는다.
역할·센터를 주지 않으면 계정 이름으로 정한다(LAN 시험 계정 이름 규칙). 토큰은 출력하지 않는다.
"""
import json
import os
import re
import urllib.error
import urllib.parse
import urllib.request
import uuid

GW = os.environ.get("PMART_GATEWAY", "http://localhost:8080/api/v1")
EMPLOYEE_AUTH = os.environ.get("PMART_EMPLOYEE_AUTH", "http://localhost:8511")
KEYCLOAK = os.environ.get("PMART_KEYCLOAK", "http://localhost:8180")
REALM = "pmart-staff"
# LAN 은 deploy/lan/.secrets 의 파일. 로컬은 공개 시험값만 둔다(lan-seed.sh 가 만든다 — 시험 직원 공용 비밀번호 = pmart-local)
SECRETS = os.environ.get("PMART_SECRETS", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".secrets"))
KC_ADMIN_PASSWORD = "pmart-local"   # 로컬 Keycloak 관리자(infra.yml KC_BOOTSTRAP_ADMIN_PASSWORD — 공개 시험값)


def _secret(name):
    with open(os.path.join(SECRETS, name), encoding="utf-8") as f:
        return f.read().strip()


def _json(method, url, body=None, headers=None, form=None):
    """(상태, 본문) — LAN staff_auth._json 과 같은 모양. form 이 있으면 x-www-form-urlencoded"""
    h = {"Accept": "application/json"}
    h.update(headers or {})
    data = None
    if form is not None:
        data = urllib.parse.urlencode(form).encode()
        h["Content-Type"] = "application/x-www-form-urlencoded"
    elif body is not None:
        data = json.dumps(body).encode()
        h["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=h, method=method)
    for attempt in range(30):   # 게이트웨이 요청 제한(429) — 기다렸다 다시
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                raw = r.read()
                return r.status, (json.loads(raw) if raw else {})
        except urllib.error.HTTPError as e:
            raw = e.read()
            if e.code == 429:
                import time
                time.sleep(min(0.5 * (attempt + 1), 5))
                continue
            try:
                return e.code, json.loads(raw) if raw else {}
            except ValueError:
                return e.code, {"detail": raw[:200].decode(errors="replace")}
    return 429, {}


def _admin_token():
    st, b = _json("POST", f"{KEYCLOAK}/realms/master/protocol/openid-connect/token",
                  form={"grant_type": "password", "client_id": "admin-cli", "username": "admin", "password": KC_ADMIN_PASSWORD})
    if st != 200:
        raise SystemExit(f"로컬 Keycloak 관리자 토큰 실패 HTTP {st}")
    return b["access_token"]


# LAN 관리자 계정(claude-dev)은 로컬 Keycloak 에 없다 — 이 이름이면 dev-tokens 로 같은 권한(OPERATOR_ADMIN·HR_ADMIN)의 토큰을 준다
LOCAL_ADMINS = {"claude-dev": (["OPERATOR_ADMIN", "HR_ADMIN"], [])}


def _password(username):
    return "local-dev-token" if username in LOCAL_ADMINS else "pmart-local"


def _exchange(username, password):
    """Keycloak 비밀번호 로그인(pmart-dev-cli) → employee-auth 시험용 교환 → (직원 토큰, 운영자 ID). LAN 과 같은 경로
    (LOCAL_ADMINS 는 로컬 dev-tokens)"""
    if username in LOCAL_ADMINS:
        roles, centers = LOCAL_ADMINS[username]
        return staff_token(username, roles, centers)
    st, kc = _json("POST", f"{KEYCLOAK}/realms/{REALM}/protocol/openid-connect/token",
                   form={"grant_type": "password", "client_id": "pmart-dev-cli", "username": kc_username(username), "password": password})
    if st != 200:
        return None, None
    st, b = _json("POST", f"{EMPLOYEE_AUTH}/api/v1/internal/dev-token-exchange", {"keycloakAccessToken": kc["access_token"]},
                  {"Idempotency-Key": str(uuid.uuid4()), "X-Source-System": "pmart-native-lan-seed", "X-Device-Id": "pmart-native-lan-seed"})
    if st != 200:
        return None, None
    t = b.get("tokens") or b
    return t.get("accessToken"), (b.get("session") or b).get("operatorId") or b.get("operatorId") or "?"
MFCS = os.environ.get("PMART_LOCAL_MFCS", "MFC-BJG-01,MFC-MOKPO-01,MFC-SEJ-01,MFC-CHC-01,MFC-BNG-01").split(",")
CDCS = os.environ.get("PMART_LOCAL_CDCS", "CDC01").split(",")
_cache = {}


def kc_username(name):
    return name if "@" in name else name + "@pmart.com"


def _defaults(username):
    if username in LOCAL_ADMINS:   # claude-dev = LAN 관리자(OPERATOR_ADMIN) — backoffice_views_check 등이 역할을 주지 않고 쓴다
        return LOCAL_ADMINS[username]
    u = username.lower()
    if "mfc-sup" in u or u.startswith("mfcw") and "sup" in u:
        return ["MFC_SUPERVISOR"], MFCS
    if "cdc-sup" in u:
        return ["CDC_SUPERVISOR"], CDCS
    if "tms" in u or "fleet" in u or "transport" in u:
        return ["TRANSPORT_PLANNER"], CDCS
    if u in ("admin", "claude-approver") or "hr" in u:
        return ["HR_ADMIN", "MD"], MFCS + CDCS   # claude-approver = LAN 인사 관리자(mfc/cdc_test_workers 가 직원 등록에 쓴다)
    return ["MFC_SUPERVISOR"], MFCS


def _post(url, body):
    req = urllib.request.Request(url, data=json.dumps(body).encode(), method="POST", headers={
        "Content-Type": "application/json", "Accept": "application/json", "Idempotency-Key": str(uuid.uuid4()),
        "X-Source-System": "pmart-native-lan-seed", "X-Device-Id": "pmart-native-lan-seed"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def local_staff_token(operator_id, roles, centers=None, employee_auth=EMPLOYEE_AUTH):
    st, b = _post(f"{employee_auth}/api/v1/internal/dev-tokens", {"operatorId": operator_id, "roles": roles, "centers": centers or []})
    if st != 200:
        raise SystemExit(f"로컬 시험 토큰 실패 {operator_id}: HTTP {st} {b.get('code')} {b.get('detail')}")
    return (b.get("tokens") or b)["accessToken"]


# LAN 시험 작업자 계정 → 로컬에 인사 등록된 같은 역할의 작업자(Keycloak 로그인으로 진짜 직원 토큰 — MFC 작업 배정은 등록된 작업자만 받는다)
LOCAL_ALIASES = {"claude-mfc-wrk": "claude-mfc-wrk"}   # 로컬에도 LAN 과 같이 인사 등록(lan-seed-e2e_worker.py — 모든 업무)


def staff_token(username, roles=None, centers=None):
    """(토큰, 운영자 ID) — LAN staff_auth.staff_token 과 같은 모양."""
    if username in LOCAL_ALIASES:
        tok, op = _exchange(LOCAL_ALIASES[username], "pmart-local")
        if not tok:
            raise SystemExit(f"로컬 작업자 {LOCAL_ALIASES[username]} 로그인 실패 — 먼저 ./lan-seed.sh e2e_worker.py(mail 묶음 필요)")
        return tok, op
    if roles is None:
        roles, dc = _defaults(username)
        centers = centers if centers is not None else dc
    op = "HOME-" + re.sub(r"[^A-Z0-9]+", "-", username.upper()).strip("-")
    key = (op, tuple(sorted(roles)), tuple(sorted(centers or [])))
    tok = local_staff_token(op, list(roles), list(centers or []))
    _cache[key] = tok
    return tok, op
