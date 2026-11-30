"""로컬 환경 센터 — LAN 센터 내보내기(<pmart-project>/pmart-seed/centers, PC 1 2026-11-30)로 MFC 5곳·CDC01 을 승인 경로로 맞춘다.

  1) 센터: 없으면 CREATE(+ 고객 주문 시간표), 있는데 이름·주소·좌표가 다르면 UPDATE_PROFILE — center-master 변경 승인(CENTER_MASTER)
  2) 직원 근무 시간표(STAFF): 없으면 UPDATE_CALENDAR
     시간표는 내보낸 7일치(날짜별)에서 요일별 운영 구간을 읽는다(LAN 은 매일 같은 구간). CDC01 은 LAN 에도 시간표가 없다.
  3) 배송 권역: 지금 로컬 발효 판의 권역(zoneId·mfcId·경계)이 LAN 판 5 와 다르면 새 판 초안 → 승인
  4) MFC 취급: MFC 마다 상품 전부 ON(LAN 도 504 중 503~504 ON) — SKU 는 seed-products 가 남긴 out/seed-products/skus.json
승인은 Seed.java 와 같다(변경 요청 → 제출 → 다른 직원이 결정). netns 안에서 돈다. 토큰·비밀은 출력하지 않는다.
사용: python seed-centers.py <centers 폴더> [skus.json]
"""
import datetime
import glob
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import importlib.util  # noqa: E402

_spec = importlib.util.spec_from_file_location("sp", os.path.join(os.path.dirname(os.path.abspath(__file__)), "seed-products.py"))
sp = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sp)
GW, http, must, token, await_ = sp.GW, sp.http, sp.must, sp.token, sp.await_
DAYS = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]
PROFILE_KEYS = ("type", "name", "state", "address", "coordinates", "temperatureZones", "floors", "phone", "accessPoints",
                "inboundConditions", "closureObligations")


class Centers:
    def __init__(self, ids):
        self.md = token("HOME-SEED-MD", ["MD"], ids)
        self.approver = token("HOME-SEED-APPROVER", ["CENTER_MASTER_APPROVER", "SERVICEABILITY_APPROVER"], [])
        self.s = sp.Seeder.__new__(sp.Seeder)   # approve() 만 빌려 쓴다
        self.s.md, self.s.approver = self.md, self.approver

    def change(self, cid, lines, what):
        body = {"type": "CENTER_MASTER", "targetService": "center-master-service",
                "targetRef": f"CENTER-{cid}-{int(time.time() * 1000)}", "allowedActions": ["APPLY_CENTER_CHANGE"],
                "summary": f"pmart-native LAN 센터 {cid} {what}", "lines": lines}
        self.s.approve(body, f"센터 {cid} {what}")

    @staticmethod
    def weekly(days):
        """{날짜: {open, ranges}} → 요일별 구간. 하루도 열려 있지 않으면 None"""
        by = {}
        for d, x in (days or {}).items():
            if x and x.get("open") and x.get("ranges"):
                by[DAYS[datetime.date.fromisoformat(d).weekday()]] = x["ranges"]
        if not by:
            return None
        return [{"dayOfWeek": d, "ranges": by[d]} for d in DAYS if d in by]

    def calendar_ok(self, cid, kind):
        today = datetime.date.today().isoformat()
        return http("GET", f"{GW}/centers/{cid}/calendar?date={today}&kind={kind}", self.md)[0] == 200

    def center(self, d):
        c = d["center"]
        cid = c["centerId"]
        profile = {k: c[k] for k in PROFILE_KEYS if c.get(k) is not None}
        st, cur = http("GET", f"{GW}/centers/{cid}", self.md)
        lines = []
        if st == 404:
            lines.append({"lineKey": f"{cid}:CREATE", "attributes": {"changeType": "CREATE", "centerId": cid, "profile": profile}})
        else:
            must(f"센터 조회 {cid}", st, cur, 200)
            diff = {k: profile[k] for k in ("name", "address", "coordinates") if cur.get(k) != profile.get(k)}
            if diff:
                lines.append({"lineKey": f"{cid}:PROFILE", "attributes": {"changeType": "UPDATE_PROFILE", "centerId": cid,
                                                                       "profile": {k: profile[k] for k in ("name", "address", "coordinates")}}})
        for kind in ("CUSTOMER_ORDER", "STAFF"):
            w = self.weekly(d.get("calendars", {}).get(kind))
            if w and (st == 404 or not self.calendar_ok(cid, kind)):
                lines.append({"lineKey": f"{cid}:{kind}", "attributes": {"changeType": "UPDATE_CALENDAR", "centerId": cid,
                                                                      "calendar": {"kind": kind, "weekly": w, "holidays": []}}})
        if not lines:
            print(f"센터 {cid}: 있음(정보·시간표 같음) → 건너뜀")
            return
        what = "+".join(l["lineKey"].split(":")[1] for l in lines)
        # 한 승인에 CREATE 와 시간표를 같이 — 시간표 줄은 센터가 생긴 뒤 적용돼야 하므로 CREATE 가 있으면 둘로 나눈다
        if lines[0]["attributes"]["changeType"] == "CREATE" and len(lines) > 1:
            self.change(cid, lines[:1], "생성")
            await_(f"센터 {cid} 생성", lambda: http("GET", f"{GW}/centers/{cid}", self.md)[0] == 200, timeout=120)
            self.change(cid, lines[1:], "시간표")
        else:
            self.change(cid, lines, what)
        for kind in ("CUSTOMER_ORDER", "STAFF"):
            if any(l["lineKey"].endswith(kind) for l in lines):
                await_(f"센터 {cid} {kind} 시간표 발효", lambda k=kind: self.calendar_ok(cid, k), timeout=120)
        await_(f"센터 {cid} 반영", lambda: http("GET", f"{GW}/centers/{cid}", self.md)[0] == 200, timeout=120)
        print(f"센터 {cid}({c['type']} {c['name']}): {what}")

    def zones(self, lan):
        want = sorted((z["zoneId"], z["mfcId"], json.dumps(z["geometry"], sort_keys=True)) for z in lan["zones"])
        # 지금 발효 판: 첫 권역 안쪽 점으로 판정해 판 번호를 얻는다(Seed.java 와 같은 방법)
        ring = lan["zones"][0]["geometry"]["coordinates"][0]
        lat = sum(p[1] for p in ring[:-1]) / (len(ring) - 1)
        lng = sum(p[0] for p in ring[:-1]) / (len(ring) - 1)
        st, b = http("GET", f"{GW}/serviceability?lat={lat}&lng={lng}", self.md)
        if st == 200 and b.get("mappingVersion"):
            cur = must("발효 중 권역 판", *http("GET", f"{GW}/serviceability-versions/{b['mappingVersion']}", self.md), 200)
            have = sorted((z["zoneId"], z["mfcId"], json.dumps(z["geometry"], sort_keys=True)) for z in cur.get("zones") or [])
            if have == want:
                print(f"배송 권역: 로컬 발효 판 {b['mappingVersion']} 이 LAN 판 {lan['version']} 과 같음(권역 {len(want)}) → 건너뜀")
                return
        tests = []
        for z in lan["zones"]:
            r = z["geometry"]["coordinates"][0][:-1]
            tests.append({"label": f"{z['name']} 가운데", "lat": sum(p[1] for p in r) / len(r), "lng": sum(p[0] for p in r) / len(r),
                          "expectedResult": "SERVICEABLE", "expectedMfcId": z["mfcId"]})
        tests.append({"label": "바다(권역 밖)", "lat": 33.0, "lng": 125.0, "expectedResult": "OUT_OF_AREA"})
        draft = {"zones": [{k: z[k] for k in ("zoneId", "mfcId", "name", "geometry")} for z in lan["zones"]],
                 "changeSummary": f"pmart-native LAN 권역 판 {lan['version']} 과 같게({len(lan['zones'])}개)", "testAddresses": tests}
        created = must("권역 판 초안", *http("POST", f"{GW}/serviceability-versions", self.md, draft), 201)
        self.s.approve(created["approvalRequest"], "배송 권역")
        print(f"배송 권역: LAN 판 {lan['version']} 과 같은 권역 {len(lan['zones'])}개 승인")

    def handling(self, mfc, skus):
        st, b = http("GET", f"{GW}/mfcs/{mfc}/sku-handlings?size=1", self.md)
        if st == 200 and (b.get("page") or {}).get("totalCount", -1) >= len(skus):
            print(f"MFC 취급 {mfc}: 이미 {b['page']['totalCount']} → 건너뜀")
            return
        for i in range(0, len(skus), 200):
            body = {"reason": "pmart-native LAN 정본 상품(LAN 도 거의 전부 ON)", "items": [{"sku": s, "enabled": True} for s in skus[i:i + 200]]}
            must(f"MFC 취급 {mfc}", *http("POST", f"{GW}/mfcs/{mfc}/sku-handling-batches", self.md, body), 200, 201, 202)
        print(f"MFC 취급 {mfc}: {len(skus)}개 ON")


def main():
    folder = sys.argv[1]
    files = sorted(glob.glob(os.path.join(folder, "center-*.json")))
    data = [json.load(open(f, encoding="utf-8")) for f in files]
    ids = [d["center"]["centerId"] for d in data]
    c = Centers(ids)
    for d in sorted(data, key=lambda x: (x["center"]["type"] != "MFC", x["center"]["centerId"])):
        c.center(d)
    c.zones(json.load(open(os.path.join(folder, "serviceability-version-5.json"), encoding="utf-8")))
    if len(sys.argv) > 2 and os.path.exists(sys.argv[2]):
        skus = json.load(open(sys.argv[2]))
        for d in data:
            if d["center"]["type"] == "MFC":
                c.handling(d["center"]["centerId"], skus)


if __name__ == "__main__":
    main()
