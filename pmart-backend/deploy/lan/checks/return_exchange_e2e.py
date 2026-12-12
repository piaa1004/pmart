"""고객 앱 반품·교환 스모크(claim 0.22.0 — 실제 API·게이트웨이). 서버 반영 직후 "제대로 반영됐나"를 본다. 토큰·주소·전화는 출력하지 않는다.

기본(아무것도 만들지 않음 — 거절되는 요청만 보낸다):
  1. 시험 고객 토큰(auth `POST /internal/dev-customer-tokens` — 허용 목록 PMART_DEV_CUSTOMER_ACCOUNTS 의 기존 고객)
  2. 배달 완료 주문 중 앱 반품을 받을 수 있는 것(returnAllowed)을 찾아 자격 조회 — 회수비 일부·전체가 주문당 한도(합 9,000)를 적용한 값인지,
     줄 changeOfMindAllowed 가 있는지. 받을 수 있는 주문이 없으면 접수 검사를 못 했다고 알리고 실패(종료 코드 1)로 끝낸다
  3. 빈 lines 400(0.22.0), 고객이 faultCode 를 보내면 400, 하자 사유에 사진 없으면 422 EVIDENCE_REQUIRED
  4. 냉장·냉동 품목이 있으면 변심 반품 422 FRESH_FAULT_ONLY(없으면 SKIP)
  5. 증빙 사진 올리기 201(claim 사진 버킷 `pmart-claim` 설정 확인 — 안 붙은 사진은 24시간 뒤 서버가 지운다)
--create 를 주면 실제 반품을 만든다(그 주문의 수량을 쓴다):
  6. 하자 반품 1개(사진·회수 요청사항) → IN_PROGRESS·faultCode DEFECTIVE·회수비 0·회수 요청됨
  7. 변심 반품 1개 → 회수비 = 남는 수량이 없으면 자격 조회의 전체 값, 아니면 일부 값. 0 보다 크면 FEE_PENDING(결제하지 않으면 24시간 뒤 서버가
     취소), 한도를 채워 0 이면 결제 없이 IN_PROGRESS·회수 요청

실행(VM): runtime/lan-seed.sh return_exchange_e2e.py [--account 고객ID] [--order 주문ID] [--create]
  계정은 --account 또는 PMART_DEV_CUSTOMER_ACCOUNTS 의 첫 값(auth-service 허용 목록과 같아야 한다).
  주소: PMART_GATEWAY(게이트웨이, lan-seed.sh 가 넣음), PMART_AUTH(auth-service 직접 — 기본 netns localhost:8501).
표준 라이브러리만 쓴다. 2026-12-12 처음 작성(claim 0.21.0 고객 앱 반품 반영 확인용), 같은 날 0.22.0(주문당 회수비 한도·빈 행 400)에 맞춤.
"""
import base64
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
import uuid

GW = os.environ.get("PMART_GATEWAY", "http://localhost:8080/api/v1")
AUTH = os.environ.get("PMART_AUTH", "http://localhost:8501/api/v1")
SRC = "return-exchange-e2e"
DEVICE = "return-exchange-e2e"
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
FRESH = {"CHILLED", "FROZEN"}
PARTIAL_FEE, ORDER_FEE_CAP = 4500, 9000
results = []
skipped = []
sys.stdout.reconfigure(encoding="utf-8")


def arg(name, default=None):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default


def check(name, ok, detail=""):
    results.append((name, ok))
    print(("  OK   " if ok else "  FAIL ") + name + (f" — {detail}" if detail else ""), flush=True)
    return ok


def skip(name, why):
    skipped.append(name)
    print(f"  SKIP {name} — {why}", flush=True)


def summary():
    bad = [n for n, ok in results if not ok]
    print(f"\n결과: {len(results) - len(bad)}/{len(results)} 통과" + (" — 실패: " + ", ".join(bad) if bad else "")
          + (f" — 건너뜀 {len(skipped)}: " + ", ".join(skipped) if skipped else ""))
    return not bad


def need(name, ok, detail=""):
    """실패하면 멈춘다. detail 은 실패 안내라 통과면 찍지 않는다."""
    if not check(name, ok, "" if ok else detail):
        summary()
        sys.exit(1)


def call(method, url, token=None, body=None, raw=None, content_type=None):
    headers = {"Accept": "application/json, application/problem+json", "X-Device-Id": DEVICE}
    if token:
        headers["Authorization"] = "Bearer " + token
    data = None
    if raw is not None:
        data, headers["Content-Type"] = raw, content_type
    elif body is not None:
        data, headers["Content-Type"] = json.dumps(body).encode(), "application/json"
    if method != "GET":
        headers["Idempotency-Key"] = str(uuid.uuid4())
        headers["X-Source-System"] = SRC
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            text = r.read().decode() or "{}"
            return r.status, json.loads(text)
    except urllib.error.HTTPError as e:
        text = e.read().decode() or "{}"
        try:
            return e.code, json.loads(text)
        except ValueError:
            return e.code, {"raw": text[:200]}
    except urllib.error.URLError as e:
        return 0, {"raw": str(e.reason)[:200]}


def api(method, path, token, **kw):
    return call(method, GW + path, token, **kw)


def customer_token(account):
    s, b = call("POST", AUTH + "/internal/dev-customer-tokens", body={"accountId": account})
    need("시험 고객 토큰(dev-customer-tokens)", s == 200 and bool(b.get("accessToken")),
         f"HTTP {s} {b.get('code', '')} — 허용 목록(PMART_DEV_CUSTOMER_ACCOUNTS)·auth 다시 빌드 여부 확인" if s != 200 else "")
    return b["accessToken"]


def find_order(token, order_id):
    """배달 완료 주문 중 앱 반품을 받을 수 있는 것(자격 조회 returnAllowed). 없으면 자격 조회가 된 첫 주문."""
    if order_id:
        ids = [order_id]
    else:
        ids = []
        for status in ("COMPLETED", "PARTIALLY_DELIVERED"):
            q = {"status": status, "size": 20}
            s, b = api("GET", "/orders?" + urllib.parse.urlencode(q), token)
            need(f"주문 목록({status})", s == 200, f"HTTP {s}")
            ids += [o["orderId"] for o in b.get("items") or []]
    first = None
    for oid in ids:
        s, e = api("GET", "/claims/exchange-eligibility?orderId=" + urllib.parse.quote(oid), token)
        if s != 200:
            continue
        first = first or (oid, e)
        if not e.get("returnAllowed"):
            print(f"  (주문 {oid} 앱 반품 불가 — {e.get('returnNotAllowedReason')})", flush=True)
        if e.get("returnAllowed") and e.get("lines"):
            return oid, e
    return first or (None, None)


def return_body(order_id, line, reason, **extra):
    b = {"orderId": order_id, "type": "RETURN", "channel": "CUSTOMER_APP", "reason": reason,
         "lines": [{"orderLineId": line["orderLineId"], "qty": line.get("bundleSize") or 1}]}
    b.update(extra)
    return b


def expected_fees(e, qty):
    """이 주문에서 qty 개를 변심 반품할 때 나올 수 있는 회수비들(자격 조회 값 — 주문당 한도 적용됨).

    전체 = 이 접수 뒤 전달 완료 수량이 하나도 남지 않을 때. 기한이 지난 품목처럼 신청할 수 없는 수량도 남는 것으로 센다.
    묶음 배수로 내려 조회에 보이지 않는 나머지가 있을 수 있는 줄이 있으면 어느 쪽인지 알 수 없어 둘 다 받는다.
    """
    lines, unavailable = e.get("lines") or [], e.get("unavailable") or []
    partial, full = e["returnFeePartial"], e["returnFeeFull"]
    left = sum(l.get("requestableQty") or 0 for l in lines) - qty
    if left > 0 or any(u.get("reason") == "WINDOW_EXPIRED" for u in unavailable):
        return {partial}
    hidden = any((l.get("bundleSize") or 1) > 1 and (l.get("requestableQty") or 0) < (l.get("handedOverQty") or 0)
                 for l in lines) or any(u.get("reason") == "ALREADY_CLAIMED" for u in unavailable)
    return {partial, full} if hidden else {full}


def upload_photo(token):
    boundary = "----e2e" + uuid.uuid4().hex
    body = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"e2e.png\"\r\n"
            f"Content-Type: image/png\r\n\r\n").encode() + PNG + f"\r\n--{boundary}--\r\n".encode()
    return api("POST", "/claims/evidence-photos", token, raw=body,
               content_type="multipart/form-data; boundary=" + boundary)


def main():
    account = arg("--account") or (os.environ.get("PMART_DEV_CUSTOMER_ACCOUNTS") or "").split(",")[0].strip()
    if not account:
        print("시험 고객 계정이 없다 — --account <고객ID> 또는 PMART_DEV_CUSTOMER_ACCOUNTS")
        sys.exit(2)
    create = "--create" in sys.argv
    print(f"반품·교환 스모크 — 게이트웨이 {GW}, {'실제 반품 만듦' if create else '아무것도 만들지 않음'}")
    token = customer_token(account)

    order_id, e = find_order(token, arg("--order"))
    need("배달 완료 주문의 자격 조회", order_id is not None, "배달 완료 주문이 없다 — 앱으로 주문해 배달까지 끝내거나 --order")
    print(f"  주문 {order_id}")
    need("회수비 칸(returnFeePartial·returnFeeFull — claim 0.21.0 부터)", "returnFeePartial" in e and "returnFeeFull" in e,
         "칸이 없다 — claim 이미지가 0.21.0 전 판")
    partial, full = e["returnFeePartial"], e["returnFeeFull"]
    check("반품 회수비 일부·전체가 주문당 한도 안(전체 0~9,000, 일부 = 4,500 과 전체 중 작은 값)",
          isinstance(full, int) and 0 <= full <= ORDER_FEE_CAP and partial == min(PARTIAL_FEE, full),
          f"일부 {partial}, 전체 {full}" + (" — 앞선 반품이 한도를 쓴 주문" if full != ORDER_FEE_CAP else ""))
    lines = e.get("lines") or []
    if lines:
        check("줄마다 changeOfMindAllowed", all("changeOfMindAllowed" in l for l in lines), f"{len(lines)}줄")
    else:
        skip("줄마다 changeOfMindAllowed", "신청할 수 있는 줄이 없다")
    fresh_lines = [l for l in lines if l.get("storageType") in FRESH]
    if fresh_lines:
        check("냉장·냉동 줄은 변심 불가(changeOfMindAllowed false·기한 null)",
              all(not l.get("changeOfMindAllowed") and l.get("changeOfMindDeadlineAt") is None for l in fresh_lines),
              f"{len(fresh_lines)}줄")
    else:
        skip("냉장·냉동 줄은 변심 불가", "이 주문에 냉장·냉동 품목이 없다")

    # 없는 주문 번호로 보낸다 — 0.22.0 은 주문 조회 전에 400, 그 전 판은 404(빈 클레임이 만들어지지 않게)
    s, b = api("POST", "/claims", token, body={"orderId": "E2E-NO-SUCH-ORDER", "type": "RETURN",
                                               "channel": "CUSTOMER_APP", "reason": "CHANGE_OF_MIND", "lines": []})
    check("빈 lines 반품 400 VALIDATION_FAILED(claim 0.22.0)", s == 400 and b.get("code") == "VALIDATION_FAILED",
          f"HTTP {s} {b.get('code', '')}" + (" — claim 이미지가 0.22.0 전 판" if s == 404 else ""))

    if not (e.get("returnAllowed") and lines):
        skip("접수·사진·반품 만들기 검사 전부", "앱 반품을 받을 수 있는 주문이 없다")
        check("앱 반품을 받을 수 있는 주문", False,
              f"주문 {order_id}: {e.get('returnNotAllowedReason')} — 받은 지 7일 안인 주문을 만들거나 --order 로 준다")
        return summary()

    ambient = [l for l in lines if l.get("changeOfMindAllowed")]
    fresh = [l for l in lines if not l.get("changeOfMindAllowed")]
    any_line = (ambient or lines)[0]

    s, b = api("POST", "/claims", token, body=return_body(order_id, any_line, "DEFECT", faultCode="DEFECTIVE",
                                                          reasonDetail="e2e", evidenceRefs=[]))
    check("고객이 faultCode 를 보내면 400", s == 400, f"HTTP {s} {b.get('code', '')}")
    s, b = api("POST", "/claims", token, body=return_body(order_id, any_line, "DEFECT"))
    check("하자 사유에 사진·내용 없으면 422 EVIDENCE_REQUIRED", s == 422 and b.get("code") == "EVIDENCE_REQUIRED",
          f"HTTP {s} {b.get('code', '')}")
    if fresh:
        s, b = api("POST", "/claims", token, body=return_body(order_id, fresh[0], "CHANGE_OF_MIND"))
        check("냉장·냉동 변심 반품 422 FRESH_FAULT_ONLY", s == 422 and b.get("code") == "FRESH_FAULT_ONLY",
              f"HTTP {s} {b.get('code', '')}")
    else:
        skip("냉장·냉동 변심 반품 거절", "이 주문에 냉장·냉동 품목이 없다")

    s, photo = upload_photo(token)
    check("증빙 사진 올리기(pmart-claim 버킷)", s == 201 and bool(photo.get("photoId")),
          f"HTTP {s} {photo.get('code', '')} — 503 이면 버킷·자격 증명 설정" if s != 201 else "")

    if not create:
        print("  (실제 반품은 만들지 않았다 — 만들어 보려면 --create)")
        return summary()

    if not photo.get("photoId"):
        skip("하자 반품 만들기", "사진을 못 올렸다")
    else:
        body = return_body(order_id, any_line, "DEFECT", reasonDetail="e2e 포장 파손",
                           evidenceRefs=[photo["photoId"]], pickupNote="e2e 문 앞")
        s, c = api("POST", "/claims", token, body=body)
        ok = check("하자 반품 접수 201", s == 201, f"HTTP {s} {c.get('code', '')} {c.get('detail', '')}"[:200])
        if ok:
            print(f"  하자 반품 {c.get('claimId')}")
            check("상태 IN_PROGRESS(회수비 없이 바로 회수)", c.get("state") == "IN_PROGRESS", str(c.get("state")))
            check("면제 사유 DEFECTIVE(서버가 사유로 정함)", c.get("faultCode") == "DEFECTIVE", str(c.get("faultCode")))
            check("회수비 0", (c.get("fees") or {}).get("returnPickupFee") == 0, str((c.get("fees") or {}).get("returnPickupFee")))
            check("사진 1장 붙음", len(c.get("evidenceRefs") or []) == 1)
            s, d = api("GET", f"/claims/{c['claimId']}", token)
            check("회수 요청됨(pickup 상태 있음)", s == 200 and bool((d.get("pickup") or {}).get("state")),
                  str((d.get("pickup") or {}).get("state")))

    s, e2 = api("GET", "/claims/exchange-eligibility?orderId=" + urllib.parse.quote(order_id), token)
    left = [l for l in (e2.get("lines") or []) if l.get("changeOfMindAllowed")] if s == 200 else []
    if not left:
        skip("변심 반품 만들기", "변심으로 반품할 수 있는 품목이 남지 않았다")
        return summary()
    line = left[0]
    qty = line.get("bundleSize") or 1
    expect = expected_fees(e2, qty)
    s, c = api("POST", "/claims", token, body=return_body(order_id, line, "CHANGE_OF_MIND", pickupNote="e2e"))
    if check("변심 반품 접수 201", s == 201, f"HTTP {s} {c.get('code', '')} {c.get('detail', '')}"[:200]):
        fee = (c.get("fees") or {}).get("returnPickupFee")
        print(f"  변심 반품 {c.get('claimId')}" + (" — 결제하지 않으면 24시간 뒤 서버가 취소" if fee else ""))
        check("회수비 " + " 또는 ".join(f"{x:,}원" for x in sorted(expect)), fee in expect, str(fee))
        if fee:
            check("상태 FEE_PENDING(회수비 결제 대기)", c.get("state") == "FEE_PENDING", str(c.get("state")))
        else:
            check("한도를 채워 결제 없이 IN_PROGRESS", c.get("state") == "IN_PROGRESS" and not c.get("feePayment"),
                  str(c.get("state")))
            check("면제 사유는 비어 있음", c.get("faultCode") is None, str(c.get("faultCode")))
            s, d = api("GET", f"/claims/{c['claimId']}", token)
            check("회수 요청됨(pickup 상태 있음)", s == 200 and bool((d.get("pickup") or {}).get("state")),
                  str((d.get("pickup") or {}).get("state")))
    return summary()


if __name__ == "__main__":
    sys.exit(0 if main() else 1)
