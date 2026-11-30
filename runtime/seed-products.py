"""로컬 환경 상품 — LAN 상품 정본 seed-v2(seed-v1 형식 zip, 상품 504개)를 백오피스 일괄 등록과 같은 API 로 넣는다(2026-11-30).

순서(백엔드 docs/architecture/product-registration-design.md §3, 계약 product·product-content·pricing):
  1) 카테고리: POST /category-tree-addition-uploads(zip — 지금 발효 트리에 없는 노드만 더함) → 승인 → 발효
  2) 상품: POST /product-import-batches(zip) → 제출(VALID 초안 잠금) → 승인 → SKU 발급(id-map)
  3) 콘텐츠·이미지: POST /content-import-batches(zip) → 제출 → DISPLAY 승인 → 게시
  4) 가격: POST /price-import-batches(zip) → (SKU 발급 뒤) 대조 → 제출 → 승인
  5) MFC 취급: 센터마다 POST /mfcs/{mfcId}/sku-handling-batches
승인은 Seed.java 와 같다: 정본 서비스가 준 승인 요청 본문 → POST /change-requests(MD) → 제출 → 결정 APPROVE(승인자, 자기승인 금지).
zip 은 4개를 차례로(하나 300MB 제한). 같은 (sourceSystem, seedProductId) 를 다시 올리면 새 상품이 아니라 새 버전 — 다시 돌려도 된다.
netns 안에서 돈다(seed-local.sh 가 부른다). 토큰은 employee-auth local 의 dev-tokens. 토큰·비밀은 출력하지 않는다.
사용: [STEPS=categories,products,contents,prices,handling] python seed-products.py <zip 폴더> <mfcId,...> [출력 폴더]
"""
import glob
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

GW = "http://localhost:8080/api/v1"
EA = "http://localhost:8511/api/v1"
SRC = "pmart-native-seed"
# 큰 zip 업로드(일괄 등록 3가지)는 게이트웨이를 거치지 않고 netns 안에서 서비스로 바로 보낸다(2026-11-30) — 게이트웨이 응답 제한 10s
# (api-gateway.yml httpclient.response-timeout)보다 처리가 길어 504 가 나지만 서비스는 끝까지 처리했다. 서비스가 토큰을 직접 검증하는 것은 같다
PRODUCT = "http://localhost:8101/api/v1"
CONTENT = "http://localhost:8102/api/v1"
PRICING = "http://localhost:8107/api/v1"


def http(method, url, token=None, body=None, version=None, files=None):
    for attempt in range(30):   # 429(요청 제한)는 처리되지 않은 요청 — 기다렸다 다시
        st, b, retry = _http(method, url, token, body, version, files)
        if st != 429:
            return st, b
        time.sleep(retry or min(0.5 * (attempt + 1), 5))
    return st, b


def _http(method, url, token, body, version, files):
    h = {"Accept": "application/json, application/problem+json"}
    if token:
        h["Authorization"] = "Bearer " + token
    if method != "GET":
        h.update({"Idempotency-Key": str(uuid.uuid4()), "X-Source-System": SRC, "X-Device-Id": SRC})
    if version is not None:
        h["X-Expected-Version"] = str(version)
    data = None
    if files is not None:   # 파일 하나: multipart/form-data, 필드 이름 file
        boundary = "----pmart-native-" + uuid.uuid4().hex
        name = os.path.basename(files)
        with open(files, "rb") as f:
            payload = f.read()
        data = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{name}\"\r\n"
                f"Content-Type: application/zip\r\n\r\n").encode() + payload + f"\r\n--{boundary}--\r\n".encode()
        h["Content-Type"] = "multipart/form-data; boundary=" + boundary
    elif body is not None:
        h["Content-Type"] = "application/json"
        data = json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=900) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else {}), 0
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            retry = float(e.headers.get("Retry-After") or 0)
        except ValueError:
            retry = 0
        try:
            return e.code, json.loads(raw), retry
        except ValueError:
            return e.code, {"detail": raw[:300].decode(errors="replace")}, retry


def must(what, st, b, *ok):
    if st not in ok:
        raise SystemExit(f"{what} 실패: HTTP {st} {b.get('code')} {b.get('detail')} {json.dumps(b.get('details') or b.get('errors') or '', ensure_ascii=False)[:600]}")
    return b


def token(op, roles, centers):
    b = must(f"시험 토큰 {op}", *http("POST", EA + "/internal/dev-tokens", None,
                                       {"operatorId": op, "roles": roles, "centers": centers}), 200)
    print(f"직원 시험 토큰 {op} {roles} {centers}")
    return (b.get("tokens") or b)["accessToken"]


def await_(what, fn, timeout=300, every=3):
    end = time.time() + timeout
    while True:
        r = fn()
        if r:
            return r
        if time.time() > end:
            raise SystemExit(f"{what}: {timeout}초 안에 확인되지 않았다")
        time.sleep(every)


class Seeder:
    def __init__(self, mfcs):
        self.mfcs = mfcs
        self.md = token("HOME-SEED-MD", ["MD"], mfcs)
        self.approver = token("HOME-SEED-APPROVER",
                              ["PRODUCT_APPROVER", "DISPLAY_APPROVER", "PRICE_APPROVER", "CENTER_MASTER_APPROVER"], [])

    def approve(self, body, what):
        cr = must(f"{what} 변경 요청", *http("POST", GW + "/change-requests", self.md, body), 201)
        sub = must(f"{what} 제출", *http("POST", f"{GW}/change-requests/{cr['changeRequestId']}/submissions", self.md,
                                        None, cr.get("version")), 200, 202)
        aid = sub["resultId"]
        must(f"{what} 승인", *http("POST", f"{GW}/approvals/{aid}/decisions", self.approver,
                                  {"decision": "APPROVE", "comment": "pmart-native 시험 데이터(LAN 상품 정본 seed-v2)"}), 200, 201, 202)
        print(f"  승인 {what} → {aid}")
        return aid

    # 1) 카테고리
    def categories(self, zip_path):
        st, b = http("POST", PRODUCT + "/category-tree-addition-uploads", self.md, files=zip_path)
        if st in (409, 422) and b.get("code") in ("NOTHING_TO_ADD",):
            print("카테고리: 더할 노드 없음 → 건너뜀")
            return
        b = must("카테고리 추가 초안", st, b, 201)
        print(f"카테고리: 초안 버전 {b['version']} (기준 {b.get('baseVersion')}, 새 노드 {len(b.get('addedCategoryIds') or [])},"
              f" 건너뛴 경로 {len(b.get('skippedPaths') or [])})")
        self.approve(b["approvalRequest"], "카테고리 트리")
        await_("카테고리 트리 발효", lambda: http("GET", GW + "/categories/tree", self.md)[1].get("version") == b["version"])

    # 2) 상품
    def products(self, zip_path):
        name = os.path.basename(zip_path)
        b = must(f"상품 일괄 업로드 {name}", *http("POST", PRODUCT + "/product-import-batches", self.md, files=zip_path), 201)
        bid = b["batchId"]
        print(f"상품 {name}: 배치 {bid} 상품 {b['productCount']} VALID {b['validCount']} INVALID {b['invalidCount']}")
        if b["invalidCount"]:
            bad = {}
            for d in b.get("drafts") or []:
                for e in (d.get("errors") or d.get("validationErrors") or []):
                    c = e.get("code") if isinstance(e, dict) else str(e)
                    bad[c] = bad.get(c, 0) + 1
            print(f"  INVALID 사유: {bad}")
        if not b["validCount"]:
            return bid, None
        sub = must(f"상품 제출 {name}", *http("POST", f"{GW}/product-import-batches/{bid}/submissions", self.md), 200)
        print(f"  제출 {len(sub['submittedDraftIds'])} · 뺌 {len(sub.get('excludedDraftIds') or [])}")
        self.approve(sub["approvalRequest"], f"상품 {name}")

        def applied():
            st, x = http("GET", f"{GW}/product-import-batches/{bid}", self.md)
            return x if st == 200 and x.get("state") in ("APPLIED", "PARTIALLY_APPLIED") else None
        x = await_(f"상품 반영 {name}", applied, timeout=600)
        idmap = must("id-map", *http("GET", f"{GW}/product-import-batches/{bid}/id-map", self.md), 200)
        entries = idmap.get("entries") or idmap.get("products") or []
        print(f"  반영 {x['state']}, SKU 발급 {sum(1 for e in entries if e.get('sku') or e.get('skus'))}/{len(entries)}")
        return bid, entries

    # 3) 콘텐츠·이미지
    def contents(self, zip_path):
        name = os.path.basename(zip_path)
        b = must(f"콘텐츠 일괄 업로드 {name}", *http("POST", CONTENT + "/content-import-batches", self.md, files=zip_path), 201)
        bid = b["batchId"]
        print(f"콘텐츠 {name}: 배치 {bid} 상품 {b['productCount']} 새로 {b.get('createdCount')} 고침 {b.get('updatedCount')}"
              f" 같음 {b.get('unchangedCount')} 이미지 {b.get('imageCount')}(새로 올림 {b.get('uploadedImageCount')})")
        st, sub = http("POST", f"{GW}/content-import-batches/{bid}/submissions", self.md)
        if st == 200:
            self.approve(sub["approvalRequest"], f"콘텐츠 {name}")

            def done():
                st2, x = http("GET", f"{GW}/content-import-batches/{bid}", self.md)
                return x if st2 == 200 and x.get("state") in ("PUBLISHED", "PARTIALLY_PUBLISHED") else None
            x = await_(f"콘텐츠 게시 {name}", done, timeout=600)
            print(f"  게시 {x['state']}")
        else:
            print(f"  콘텐츠 제출 없음: HTTP {st} {sub.get('code')} {sub.get('detail')}")

    # 4) 가격
    def prices(self, zip_path):
        name = os.path.basename(zip_path)
        b = must(f"가격 일괄 업로드 {name}", *http("POST", PRICING + "/price-import-batches", self.md, files=zip_path), 201)
        bid = b["batchId"]

        def ready():
            st, x = http("POST", f"{GW}/price-import-batches/{bid}/refreshes", self.md, None, x_ver[0])
            if st != 200:
                st, x = http("GET", f"{GW}/price-import-batches/{bid}", self.md)
            x_ver[0] = x.get("version")
            notfound = sum(1 for ln in x.get("lines") or [] if ln.get("status") == "SKU_NOT_FOUND")
            return x if notfound == 0 else None
        x_ver = [b.get("version")]
        try:
            x = await_(f"가격 SKU 대조 {name}", ready, timeout=30, every=5)
        except SystemExit:
            x = http("GET", f"{GW}/price-import-batches/{bid}", self.md)[1]
            print(f"  SKU 를 못 찾은 행이 남음 — 찾은 행만 제출")
        lost = [ln for ln in x.get("lines") or [] if ln.get("status") == "SKU_NOT_FOUND"]
        print(f"가격 {name}: 배치 {bid} 행 {x['lineCount']} 제출 가능 {x['submittableCount']} SKU 못 찾음 {len(lost)}")
        if x["submittableCount"]:
            sub = must(f"가격 제출 {name}", *http("POST", f"{GW}/price-import-batches/{bid}/submissions", self.md, {}, x.get("version")), 200)
            self.approve(sub["approvalRequest"], f"가격 {name}")
        return lost

    # 4-2) 가격 일괄 등록이 SKU 를 못 찾은 상품 — 묶음 안 출처(source.system)가 여럿인데(bmart-capture 486·pmart-reference 10·pmart-seed 7·
    #      pmart-backoffice 1) 가격 배치는 출처 하나로 대조한다(2026-11-30 실측). 상품 id-map 으로 SKU 를 찾아, 지금 가격이 없을 때만
    #      Seed.java 의 기본가와 같은 PRICE 승인으로 넣는다
    def price_fallback(self, lost, idmap):
        lines = []
        for ln in lost:
            sku = idmap.get(ln.get("seedProductId"))
            amount = ln.get("basePrice") or ln.get("bundlePrice")
            if not sku or not amount:
                print(f"  가격 못 넣음 {ln.get('seedProductId')}: SKU {sku} 가격 {amount}")
                continue
            if http("GET", f"{GW}/prices/{sku}", self.md)[0] == 200:
                continue   # 이미 가격 있음(예: 로컬 시험 상품 SEED-00x)
            lines.append({"lineKey": sku, "requestedAmount": amount, "attributes": {"sku": sku, "basePrice": amount}})
        if not lines:
            print("가격(출처가 다른 상품): 넣을 것 없음")
            return
        body = {"type": "PRICE", "targetService": "pricing-service", "targetRef": "PRICE-NATIVE-SEED-" + time.strftime("%Y%m%d%H%M%S"),
                "allowedActions": ["APPLY_PRICE_VERSION"], "summary": f"pmart-native 기본가(출처가 다른 상품) {len(lines)}건", "lines": lines}
        self.approve(body, f"기본가 {len(lines)}건")
        await_("기본가 발효", lambda: all(http("GET", f"{GW}/prices/{l['lineKey']}", self.md)[0] == 200 for l in lines), timeout=120)
        print(f"가격(출처가 다른 상품): {len(lines)}건 넣음")

    # 5) MFC 취급
    def handling(self, skus):
        for mfc in self.mfcs:
            for i in range(0, len(skus), 200):
                part = skus[i:i + 200]
                body = {"reason": "pmart-native 시험 데이터(LAN 상품 정본 seed-v2)", "items": [{"sku": s, "enabled": True} for s in part]}

                def send():
                    st, b = http("POST", f"{GW}/mfcs/{mfc}/sku-handling-batches", self.md, body)
                    if st == 422:
                        return None   # SKU 투영 전 — 잠시 뒤
                    must(f"MFC 취급 {mfc}", st, b, 200, 201, 202)
                    return True
                await_(f"MFC 취급 {mfc}", send, timeout=180, every=5)
            print(f"MFC 취급: {mfc} 에 {len(skus)}개 ON")


def main():
    zips = sorted(glob.glob(os.path.join(sys.argv[1], "*.zip")))
    if not zips:
        raise SystemExit(f"zip 이 없다: {sys.argv[1]}")
    mfcs = sys.argv[2].split(",")
    out = sys.argv[3] if len(sys.argv) > 3 else "."
    steps = set((os.environ.get("STEPS") or "categories,products,contents,prices,handling").split(","))
    skus_file = os.path.join(out, "skus.json")   # 상품 단계가 발급받은 SKU — 뒤 단계만 다시 돌릴 때 쓴다(상품을 다시 올리면 새 버전이 생긴다)
    s = Seeder(mfcs)
    if "categories" in steps:
        s.categories(zips[0])            # categories.json 은 zip 마다 같다
    skus, idmap = [], {}
    idmap_file = os.path.join(out, "idmap.json")   # seedProductId → sku (가격 대체 경로용)
    if "products" in steps:
        for z in zips:
            _, entries = s.products(z)
            for e in entries or []:
                if e.get("seedProductId") and e.get("sku"):
                    idmap[e["seedProductId"]] = e["sku"]
                for k in ([e.get("sku")] if e.get("sku") else [x.get("sku") for x in (e.get("skus") or []) if isinstance(x, dict)]):
                    if k:
                        skus.append(k)
        json.dump(sorted(set(skus)), open(skus_file, "w"))
        json.dump(idmap, open(idmap_file, "w"))
    elif os.path.exists(skus_file):
        skus = json.load(open(skus_file))
        idmap = json.load(open(idmap_file)) if os.path.exists(idmap_file) else {}
    print(f"상품: SKU {len(set(skus))}개")
    if "contents" in steps:
        for z in zips:
            s.contents(z)
    if "prices" in steps:
        lost = []
        for z in zips:
            lost += s.prices(z) or []
        if lost:
            s.price_fallback(lost, idmap)
    if "handling" in steps and skus:
        s.handling(sorted(set(skus)))


if __name__ == "__main__":
    main()
