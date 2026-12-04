#!/bin/bash
# 로컬 환경 시험 데이터 — 백엔드 deploy/lan/seed/Seed.java 를 그대로 쓰되(승인 API 로만, ADR-0014), 직원 토큰만 로컬 방식으로 받는다.
# - Seed.java 는 LAN Keycloak 계정(seed-md·seed-approver·claude-dev)과 LAN 비밀 파일로 직원 토큰을 받는다 → 로컬에는 없다.
#   그래서 실행할 때 복사본(out/seed, Git 제외)의 staffToken 앞에 employee-auth local 의 dev-tokens(운영자 ID·역할·센터를 정해 바로 발급)를 끼운다.
#   백엔드 파일은 고치지 않는다(복사본만, 실행마다 새로 만든다).
# - netns 안에서 돈다(게이트웨이 localhost:8080, employee-auth 내부 경로 localhost:8511 — 호스트에는 열지 않는 포트). JDK 는 eclipse-temurin:21-jdk(백엔드와 같은 Java 21, 글꼴 포함 — 상품 대표 이미지를 그릴 때 libfreetype 가 필요해 빌더 이미지로는 안 된다, 2026-11-30).
# - 필요한 묶음: setup + employee-auth(backoffice·mfc·cdc 중 하나). 예) COMPOSE_PROFILES=setup,backoffice ./up.sh up -d
# 사용: ./seed-local.sh [--initial-stock]   (모든 단계가 이미 있으면 건너뛴다. --initial-stock 은 seed-stock.py 로 MFC 칸·재고까지 — 재고가 이미 있는 SKU 는 건너뜀)
# 데이터 폴더(2026-11-30 사용자 "pmart-project 에 폴더 하나 만들어서 데이터 관련된거 모아줘"): <pmart-project>/pmart-seed
#   test-minimal/Seed.java·seed-data.json, mfc/busanjin/seed-template-2026-11-24.json 이 있으면 그것을 쓴다(백엔드 clone 없이 된다).
#   없으면 백엔드 clone 의 고정 커밋(versions.env BACKEND_SHA)에서 꺼낸다. 바꾸려면 PMART_SEED_DIR.
set -eu
cd "$(dirname "$0")"
. ../scripts/common.sh
SEED_DIR="${PMART_SEED_DIR:-$(cd "$W/.." && pwd)/pmart-seed}"
O="$W/out/seed"; rm -rf "$O"; mkdir -p "$O/deploy/lan/seed"
seed_file() { # <데이터 폴더 안 경로> <백엔드 안 경로> <놓을 곳>
  if [ -f "$SEED_DIR/$1" ]; then cp "$SEED_DIR/$1" "$3"
  else local bt; bt=$(src_tree "$BACKEND_DIR" "$BACKEND_SHA") || { echo "pmart-seed 폴더에도 저장소(pmart-backend)에도 없다: $1" >&2; return 1; }
    git -C "$(src_top "$BACKEND_DIR")" show "$bt:$2" > "$3"; fi
}
seed_file test-minimal/Seed.java deploy/lan/seed/Seed.java "$O/deploy/lan/seed/Seed.java"
seed_file test-minimal/seed-data.json deploy/lan/seed/seed-data.json "$O/deploy/lan/seed/seed-data.json"
[ -f "$SEED_DIR/test-minimal/Seed.java" ] && echo "데이터: $SEED_DIR" || echo "데이터: 백엔드 ${BACKEND_SHA:0:7}"
python3 - "$O/deploy/lan/seed/Seed.java" <<'EOF'
import io, sys
p = sys.argv[1]; s = io.open(p, encoding="utf-8").read()
sig = "  String staffToken(String username, List<String> roles, List<String> centers) throws Exception {\n"
mark = "  // ---------- 승인 ----------\n"
assert s.count(sig) == 1 and s.count(mark) == 1, "Seed.java 구조가 바뀌었다 — seed-local.sh 를 맞춘다"
s = s.replace(sig, sig + '    if (System.getenv("PMART_SEED_DEV_TOKENS") != null) {\n      return devToken(username, roles, centers);\n    }\n')
s = s.replace(mark, '''  /** 로컬(pmart-native seed-local.sh): employee-auth local 의 dev-tokens 로 시험 직원 토큰을 바로 받는다(계정이 없으면 만든다). */
  String devToken(String username, List<String> roles, List<String> centers) throws Exception {
    String op = "HOME-" + username.toUpperCase();
    Res r = raw("POST", employeeAuth + "/api/v1/internal/dev-tokens", null, null,
        Map.of("operatorId", op, "roles", roles, "centers", centers),
        Map.of("Idempotency-Key", UUID.randomUUID().toString(), "X-Source-System", SOURCE, "X-Device-Id", SOURCE));
    r.expect("직원 시험 토큰(dev-tokens) " + username, 200);
    Map<String, Object> m = r.map();
    say("직원 시험 토큰 " + username + " = " + op + " " + roles + " " + centers);
    return str(m.get("tokens") instanceof Map ? map(m, "tokens") : m, "accessToken");
  }

''' + mark)
io.open(p, "w", encoding="utf-8", newline="\n").write(s)
EOF
docker run --rm --network container:$NETNS -v "$O:/s" -w /s \
  -e PMART_SEED_DEV_TOKENS=1 -e PMART_SEED_KEYCLOAK_ADMIN_PASSWORD=unused -e PMART_SEED_DEV_PASSWORD=unused \
  --entrypoint sh eclipse-temurin:21-jdk -c "java -Djava.awt.headless=true -Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8 deploy/lan/seed/Seed.java --gateway http://localhost:8080 --employee-auth http://localhost:8511"

# 시험 재고(2026-11-30) — Seed.java 의 --initial-stock 은 옛 흐름(승인 → 바로 반영)이라 지금 백엔드에서는 입고 예정에서 멈춘다.
# 대신 seed-stock.py 가 MFC 칸을 만들고 정식 입고 흐름(예정 → 수령 → 품질검사 → 적치)으로 넣는다. mfc 묶음(mfc-location)이 떠 있어야 한다.
if [ "${1:-}" = --initial-stock ]; then
  seed_file mfc/busanjin/seed-template-2026-11-24.json deploy/lan/seed/seed-template-2026-11-24.json "$O/seed-template.json"
  cp seed-stock.py "$O/seed-stock.py"
  docker run --rm --network container:$NETNS -v "$O:/s" -w /s -e PYTHONIOENCODING=utf-8 \
    python:3.12-alpine python -I /s/seed-stock.py /s/seed-template.json /s/deploy/lan/seed/seed-data.json
fi
