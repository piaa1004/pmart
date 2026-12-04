"""Keycloak 직원 로그인 확인 — 브라우저 대신 전체 흐름을 돈다(표준 라이브러리만). GCP VM(2026-12-02): 게이트웨이 HTTPS https://<VM IP>:8443.
게이트웨이 로그인 시작 → Keycloak 로그인 화면(게이트웨이 /iam) → 아이디·비밀번호 → employee-auth 콜백 → 티켓 → PMart 직원 토큰.
사용: python3 keycloak-login-test.py [사용자] [비밀번호] [앱]     기본 staff1@pmart.com pmart-local backoffice
환경: PMART_PUBLIC_HOST(VM 고정 IP — 없으면 runtime/.env), PMART_CA(VM 루트 CA 인증서 — 기본 <pmart-native 부모>/.pmart-tls/ca/pmart-vm-root-ca.crt)
VM 에서도, CA 를 받은 PC 에서도 돈다(방화벽이 그 IP 를 받아야 한다 — ops/run-vm.sh 는 VM 자기 IP 도 넣는다).
먼저 직원 묶음(backoffice·mfc·cdc 중 하나)을 띄우고 ./keycloak-staff.sh 를 한다.
"""
import base64, hashlib, html, http.cookiejar, json, os, re, secrets, ssl, sys, urllib.parse, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
def env_file(k):
    try:
        for line in open(os.path.join(HERE, ".env"), encoding="utf-8"):
            if line.startswith(k + "="):
                return line.split("=", 1)[1].split("#")[0].strip()
    except OSError:
        pass
    return ""
HOST = os.environ.get("PMART_PUBLIC_HOST") or env_file("PMART_PUBLIC_HOST")
assert HOST, "PMART_PUBLIC_HOST 가 없다(runtime/.env)"
CA = os.environ.get("PMART_CA") or os.path.join(HERE, "..", "..", ".pmart-tls", "ca", "pmart-vm-root-ca.crt")
USER = sys.argv[1] if len(sys.argv) > 1 else "staff1@pmart.com"
PW = sys.argv[2] if len(sys.argv) > 2 else "pmart-local"
APP = sys.argv[3] if len(sys.argv) > 3 else "backoffice"
GW = f"https://{HOST}:8443/api/v1"
PORT = {"backoffice": "", "hr-backoffice": ":8444", "mfc-backoffice": ":8445", "rider-backoffice": ":8446", "cdc-backoffice": ":8447"}[APP]
RETURN = f"https://{HOST}{PORT}/auth/callback"

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k): return None
jar = http.cookiejar.CookieJar()
op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), NoRedirect,
                                 urllib.request.HTTPSHandler(context=ssl.create_default_context(cafile=CA)))

def go(url, data=None, headers=None):
    req = urllib.request.Request(url, data=data, headers=headers or {})
    try:
        r = op.open(req, timeout=15); return r.status, r.headers, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.headers, e.read().decode("utf-8", "replace")

verifier = secrets.token_urlsafe(48)
challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
q = urllib.parse.urlencode({"app": APP, "deviceId": "home-test", "codeChallenge": challenge,
                            "codeChallengeMethod": "S256", "returnUri": RETURN})
s, h, b = go(f"{GW}/employee-auth/logins?{q}")
print("1 로그인 시작", s, (h.get("Location") or b)[:120])
assert s == 302 and h["Location"].startswith(f"https://{HOST}:8443/iam/"), "Keycloak(게이트웨이 /iam)으로 가지 않았다 — employee-auth 설정·Keycloak KC_HOSTNAME 확인"
s, h, b = go(h["Location"])
m = re.search(r'action="([^"]+)"', b)
print("2 Keycloak 로그인 화면", s, "form" if m else "form 없음")
assert s == 200 and m
s, h, b = go(html.unescape(m.group(1)), urllib.parse.urlencode({"username": USER, "password": PW}).encode(),
             {"Content-Type": "application/x-www-form-urlencoded"})
loc = h.get("Location") or ""
print("3 아이디·비밀번호", s, loc[:120])
assert s == 302 and "/employee-auth/logins/callback" in loc, "로그인 실패(아이디·비밀번호 또는 콜백 주소)"
s, h, b = go(loc)
loc = h.get("Location") or ""
print("4 employee-auth 콜백", s, re.sub(r"ticket=[^&]+", "ticket=…", loc)[:160])
ticket = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query).get("ticket", [None])[0]
assert s == 302 and ticket, "티켓이 없다: " + loc
s, h, b = go(f"{GW}/employee-auth/tokens", json.dumps({"ticket": ticket, "codeVerifier": verifier}).encode(),
             {"Content-Type": "application/json", "Idempotency-Key": secrets.token_hex(8),
              "X-Source-System": "pmart-native-home", "X-Device-Id": "home-test"})
print("5 티켓 → 직원 토큰", s)
assert s == 200, b[:300]
d = json.loads(b)
tok = (d.get("tokens") or {}).get("accessToken", "")
claims = json.loads(base64.urlsafe_b64decode(tok.split(".")[1] + "==")) if tok.count(".") == 2 else {}
print("   운영자", d.get("operatorId"), "역할", d.get("roles"), "센터", d.get("centers"), "| 토큰 iss", claims.get("iss"), "sub", claims.get("sub"))
assert d.get("operatorId") and tok, "토큰이 없다"
print("OK — Keycloak 로그인으로 PMart 직원 토큰을 받았다")
