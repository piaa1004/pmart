"""Keycloak 토글 확인 — 브라우저 대신 직원 로그인 전체를 돈다(표준 라이브러리만).
게이트웨이 로그인 시작 → Keycloak 로그인 화면 → 아이디·비밀번호 → employee-auth 콜백 → 티켓 → PMart 직원 토큰.
사용: python keycloak-login-test.py [사용자] [비밀번호] [앱]     기본 staff1@pmart.com pmart-local backoffice
먼저 COMPOSE_PROFILES=<직원 profile>,keycloak ./up.sh up -d 와 ./keycloak-staff.sh 를 한다.
"""
import base64, hashlib, html, http.cookiejar, json, re, secrets, sys, urllib.parse, urllib.request

USER = sys.argv[1] if len(sys.argv) > 1 else "staff1@pmart.com"
PW = sys.argv[2] if len(sys.argv) > 2 else "pmart-local"
APP = sys.argv[3] if len(sys.argv) > 3 else "backoffice"
GW = "http://localhost:18080/api/v1"
RETURN = {"backoffice": "http://localhost:5173/auth/callback", "hr-backoffice": "http://localhost:5174/auth/callback",
          "mfc-backoffice": "http://localhost:5175/auth/callback", "rider-backoffice": "http://localhost:5176/auth/callback",
          "cdc-backoffice": "http://localhost:5177/auth/callback"}[APP]

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k): return None
jar = http.cookiejar.CookieJar()
op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), NoRedirect)

def go(url, data=None, headers=None):
    req = urllib.request.Request(url, data=data, headers=headers or {})
    try:
        r = op.open(req, timeout=15); out = r.status, r.headers, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        out = e.code, e.headers, e.read().decode("utf-8", "replace")
    # Keycloak 쿠키는 Secure 다. 브라우저는 localhost 를 안전한 곳으로 보고 http 로도 보내지만 파이썬은 안 보낸다 → 브라우저처럼 보낸다
    for c in jar:
        c.secure = False
    return out

verifier = secrets.token_urlsafe(48)
challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
q = urllib.parse.urlencode({"app": APP, "deviceId": "home-test", "codeChallenge": challenge,
                            "codeChallengeMethod": "S256", "returnUri": RETURN})
s, h, b = go(f"{GW}/employee-auth/logins?{q}")
print("1 로그인 시작", s, (h.get("Location") or b)[:120])
assert s == 302 and h["Location"].startswith("http://localhost:18180/"), "Keycloak 으로 가지 않았다(토글이 꺼졌거나 설정 문제)"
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
