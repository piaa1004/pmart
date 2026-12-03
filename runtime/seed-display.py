"""로컬 환경 홈 진열·배너·행사 — LAN 게시본(pmart-seed/display, layoutVersion 18)을 백오피스와 같은 API 로 넣는다(2026-12-03 사용자 "넣어줘").

순서(pmart-seed/display/README.md "로컬에 넣는 순서"):
  1) layout: 배너 그림 15장 올리기(새 imageId) → 본문 imageId 바꾸기 → 테마 productIds 를 LAN 상품 ID → 로컬 상품 ID 로
     (products/lan-sku-map.json: LAN productId → seedProductId, out/seed-products/idmap.json: seedProductId → 로컬 SKU, GET /skus/{sku} → productId)
     → 초안 만들기 → 제출 → 변경 요청(DISPLAY) → 승인 → storefront 가 게시
  2) promotions: promotions.json 의 진행 중(RUNNING) 행사만 — 초안 → 제출 → 변경 요청(PROMOTION) → 승인. 시작 시각이 지났으면 지금 + 2분으로
승인은 seed-products.py 와 같다(자기승인 금지 — 만든 사람과 승인자를 다른 운영자 ID 로).
다시 돌려도 된다: 같은 표시(note)의 게시본이 있으면 진열을 건너뛰고, 같은 이름의 진행·승인 행사가 있으면 그 행사를 건너뛴다.
netns 안에서 돈다(seed-display.sh 가 부른다). 토큰은 employee-auth local 의 dev-tokens. 토큰·비밀은 출력하지 않는다.
사용: [STEPS=layout,promotions] python seed-display.py <display 폴더> <lan-sku-map.json> <idmap.json>
"""
import datetime
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid

GW = "http://localhost:8080/api/v1"
EA = "http://localhost:8511/api/v1"
SRC = "pmart-native-seed"
MARK = "pmart-native: LAN 게시 편성 v18 사본(pmart-seed/display)"


def http(method, url, token=None, body=None, version=None, image=None):
    for attempt in range(30):   # 429(요청 제한) — 기다렸다 다시
        h = {"Accept": "application/json, application/problem+json"}
        if token:
            h["Authorization"] = "Bearer " + token
        if method != "GET":
            h.update({"Idempotency-Key": str(uuid.uuid4()), "X-Source-System": SRC, "X-Device-Id": SRC})
        if version is not None:
            h["X-Expected-Version"] = str(version)
        data = None
        if image is not None:   # (경로, contentType) — multipart, 필드 이름 file
            path, ctype = image
            boundary = "----pmart-native-" + uuid.uuid4().hex
            with open(path, "rb") as f:
                payload = f.read()
            data = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{os.path.basename(path)}\"\r\n"
                    f"Content-Type: {ctype}\r\n\r\n").encode() + payload + f"\r\n--{boundary}--\r\n".encode()
            h["Content-Type"] = "multipart/form-data; boundary=" + boundary
        elif body is not None:
            h["Content-Type"] = "application/json"
            data = json.dumps(body).encode()
        req = urllib.request.Request(url, data=data, headers=h, method=method)
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                raw = r.read()
                return r.status, (json.loads(raw) if raw else {})
        except urllib.error.HTTPError as e:
            raw = e.read()
            if e.code == 429:
                time.sleep(min(0.5 * (attempt + 1), 5))
                continue
            try:
                return e.code, json.loads(raw)
            except ValueError:
                return e.code, {"detail": raw[:300].decode(errors="replace")}
    return 429, {}


def must(what, st, b, *ok):
    if st not in ok:
        raise SystemExit(f"{what} 실패: HTTP {st} {b.get('code')} {b.get('detail')} "
                         f"{json.dumps(b.get('details') or b.get('errors') or '', ensure_ascii=False)[:800]}")
    return b


def token(op, roles):
    b = must(f"시험 토큰 {op}", *http("POST", EA + "/internal/dev-tokens", None, {"operatorId": op, "roles": roles, "centers": []}), 200)
    print(f"직원 시험 토큰 {op} {roles}")
    return (b.get("tokens") or b)["accessToken"]


def await_(what, fn, timeout=120, every=2):
    end = time.time() + timeout
    while True:
        r = fn()
        if r:
            return r
        if time.time() > end:
            raise SystemExit(f"{what}: {timeout}초 안에 확인되지 않았다")
        time.sleep(every)


class Seeder:
    def __init__(self):
        self.md = token("HOME-SEED-MD", ["MD", "MARKETING"])
        self.approver = token("HOME-SEED-APPROVER", ["DISPLAY_APPROVER", "OPERATOR_ADMIN"])

    def approve(self, body, what):
        cr = must(f"{what} 변경 요청", *http("POST", GW + "/change-requests", self.md, body), 201)
        sub = must(f"{what} 변경 요청 제출", *http("POST", f"{GW}/change-requests/{cr['changeRequestId']}/submissions", self.md,
                                              None, cr.get("version")), 200, 202)
        aid = sub["resultId"]
        must(f"{what} 승인", *http("POST", f"{GW}/approvals/{aid}/decisions", self.approver,
                                  {"decision": "APPROVE", "comment": "pmart-native 시험 데이터(LAN 홈 진열 v18 사본)"}), 200, 201, 202)
        print(f"  승인 {what} → {aid}")
        return aid

    # 1) 홈 진열
    def layout(self, d, skumap_p, idmap_p):
        st, lst = http("GET", GW + "/storefront/layout-drafts?state=PUBLISHED", self.md)
        must("게시 편성 목록", st, lst, 200)
        if any(MARK in (x.get("note") or "") for x in lst.get("items") or []):
            print(f"진열: 이미 넣음(note 표시) — 건너뜀. 지금 게시 버전 {lst.get('currentLayoutVersion')}")
            return
        src = json.load(open(os.path.join(d, "layout-v18.json"), encoding="utf-8"))
        body = src["body"]
        # 배너 그림
        index = json.load(open(os.path.join(d, "banner-images", "index.json"), encoding="utf-8"))
        newid = {}
        for old, meta in index.items():
            b = must(f"배너 그림 {old}", *http("POST", GW + "/storefront/banner-images", self.md,
                                            image=(os.path.join(d, meta["file"]), meta["contentType"])), 201)
            newid[old] = b["imageId"]
        print(f"배너 그림: {len(newid)}장 올림")
        for bn in body.get("banners") or []:
            if bn.get("imageId"):
                if bn["imageId"] not in newid:
                    raise SystemExit(f"배너 {bn.get('bannerId')} 그림 {bn['imageId']} 가 index.json 에 없다")
                bn["imageId"] = newid[bn["imageId"]]
        # 상품 ID
        m = json.load(open(skumap_p, encoding="utf-8"))
        lan = {x["productId"]: x for x in (m["items"] if isinstance(m, dict) else m)}
        idmap = json.load(open(idmap_p))
        cache, miss = {}, []

        def local(pid):
            if pid in cache:
                return cache[pid]
            x = lan.get(pid)
            sku = idmap.get(x["seedProductId"]) if x else None
            r = None
            if sku:
                st, s = http("GET", f"{GW}/skus/{sku}", self.md)
                r = s.get("productId") if st == 200 else None
            cache[pid] = r
            if not r:
                miss.append(f"{pid}({x['name'] if x else 'lan-sku-map 에 없음'})")
            return r
        n = 0
        for t in body.get("themes") or []:
            ids = []
            for pid in t.get("productIds") or []:
                q = local(pid)
                if q and q not in ids:
                    ids.append(q)
                n += 1
            t["productIds"] = ids
        print(f"테마 상품: {n}개 중 로컬로 바꿈 {n - len(miss)}" + (f", 못 바꿔 뺌 {len(miss)}: {miss[:8]}" if miss else ""))
        for bn in body.get("banners") or []:   # 상품으로 가는 배너도 LAN 상품 ID
            if bn.get("linkType") == "PRODUCT" and bn.get("linkRef"):
                q = local(bn["linkRef"])
                if not q:
                    raise SystemExit(f"배너 {bn.get('bannerId')} 링크 상품 {bn['linkRef']} 를 로컬 상품으로 못 바꿨다")
                bn["linkRef"] = q
                print(f"배너 {bn['bannerId']}: 링크 상품 → {q}")
        body["note"] = ((body.get("note") or "") + " | " + MARK).strip(" |")
        dr = must("진열 초안", *http("POST", GW + "/storefront/layout-drafts", self.md, body), 201)
        did = dr["draftId"]
        for w in dr.get("warnings") or []:
            print(f"  경고 {json.dumps(w, ensure_ascii=False)[:200]}")
        sub = must("진열 제출", *http("POST", f"{GW}/storefront/layout-drafts/{did}/submissions", self.md), 200)
        self.approve(sub["approvalRequest"], "홈 진열")

        def published():
            st2, x = http("GET", f"{GW}/storefront/layout-drafts/{did}", self.md)
            return x if st2 == 200 and x.get("state") == "PUBLISHED" else None
        x = await_("진열 게시", published)
        st3, home = http("GET", GW + "/storefront/home")
        print(f"진열: 게시 {did} layoutVersion {x.get('layoutVersion')} "
              f"(홈 응답 HTTP {st3}, 배너 {len(body.get('banners') or [])}·테마 {len(body.get('themes') or [])}·탭 {len(body.get('tabs') or [])})")

    # 2) 행사
    def promotions(self, d):
        src = json.load(open(os.path.join(d, "promotions.json"), encoding="utf-8"))["items"]
        have = set()
        cursor = None
        while True:
            st, b = http("GET", GW + "/promotions?size=100" + (f"&cursor={cursor}" if cursor else ""), self.md)
            must("행사 목록", st, b, 200)
            for p in b.get("items") or []:
                if p.get("state") in ("SUBMITTED", "APPROVED") and p.get("phase") not in ("FINISHED", "ENDED"):
                    have.add(p.get("name"))
            cursor = (b.get("page") or {}).get("nextCursor")
            if not cursor:
                break
        cats = json.dumps(http("GET", GW + "/categories/tree", self.md)[1], ensure_ascii=False)
        now = datetime.datetime.now(datetime.timezone.utc)
        done = 0
        for p in src:
            if p.get("phase") != "RUNNING":
                continue
            if p["name"] in have:
                print(f"행사 {p['name']}: 이미 있음 — 건너뜀")
                continue
            inp = {k: p[k] for k in ("kind", "name", "startsAt", "endsAt", "discount", "targets", "coupon", "offer") if p.get(k) is not None}
            if p.get("targets"):
                inp["targets"] = [{k: v for k, v in t.items() if v is not None} for t in p["targets"]]
                for t in inp["targets"]:
                    if t.get("type") == "CATEGORY" and f'"{t["id"]}"' not in cats:
                        print(f"  참고: 카테고리 {t['id']} 가 로컬 트리에 안 보인다")
            if inp.get("coupon"):
                inp["coupon"] = {k: v for k, v in inp["coupon"].items() if v is not None}
            if datetime.datetime.fromisoformat(p["startsAt"].replace("Z", "+00:00")) < now:
                inp["startsAt"] = (now + datetime.timedelta(minutes=2)).replace(microsecond=0).isoformat().replace("+00:00", "Z")
            pr = must(f"행사 초안 {p['name']}", *http("POST", GW + "/promotions", self.md, inp), 201)
            if pr.get("problems"):
                print(f"  검사 걸림 {json.dumps(pr['problems'], ensure_ascii=False)[:300]}")
            sub = must(f"행사 제출 {p['name']}", *http("POST", f"{GW}/promotions/{pr['promotionId']}/submissions", self.md), 200)
            self.approve(sub["approvalRequest"], f"행사 {p['name']}")
            done += 1
            print(f"행사 {p['name']}: {pr['promotionId']} 시작 {inp['startsAt']} 끝 {inp['endsAt']}")
        print(f"행사: {done}건 넣음")


def main():
    d, skumap, idmap = sys.argv[1:4]
    steps = set((os.environ.get("STEPS") or "layout,promotions").split(","))
    s = Seeder()
    if "layout" in steps:
        s.layout(d, skumap, idmap)
    if "promotions" in steps:
        s.promotions(d)


if __name__ == "__main__":
    main()
