#!/bin/bash
# 로컬 환경 시험 데이터 — 백엔드 deploy/lan/seed/Seed.java 를 그대로 쓰되(승인 API 로만, ADR-0014), 직원 토큰만 로컬 방식으로 받는다.
# - Seed.java 는 LAN Keycloak 계정(seed-md·seed-approver·claude-dev)과 LAN 비밀 파일로 직원 토큰을 받는다 → 로컬에는 없다.
#   그래서 실행할 때 복사본(out/seed, Git 제외)의 staffToken 앞에 employee-auth local 의 dev-tokens(운영자 ID·역할·센터를 정해 바로 발급)를 끼운다.
#   백엔드 파일은 고치지 않는다(복사본만, 실행마다 새로 만든다).
# - netns 안에서 돈다(게이트웨이 localhost:8080, employee-auth 내부 경로 localhost:8511 — 호스트에는 열지 않는 포트). JDK 는 빌더 이미지.
# - 필요한 묶음: setup + employee-auth(backoffice·mfc·cdc 중 하나). 예) COMPOSE_PROFILES=setup,backoffice ./up.sh up -d
# 사용: ./seed-local.sh [--initial-stock]     (--initial-stock 은 한 번만 — 다시 돌리면 그만큼 재고가 더 들어간다. 나머지 단계는 이미 있으면 건너뛴다)
set -eu
cd "$(dirname "$0")"
. ../scripts/common.sh
B=${BACKEND_DIR:?.env 에 BACKEND_DIR}
O="$W/out/seed"; rm -rf "$O"; mkdir -p "$O/deploy/lan/seed"
# 빌드와 같은 고정 커밋의 seed 를 쓴다(작업 중인 clone 의 변경이 섞이지 않게)
git -C "$B" show "$BACKEND_SHA:deploy/lan/seed/Seed.java" > "$O/deploy/lan/seed/Seed.java"
git -C "$B" show "$BACKEND_SHA:deploy/lan/seed/seed-data.json" > "$O/deploy/lan/seed/seed-data.json"
python -X utf8 - "$(winpath "$O/deploy/lan/seed/Seed.java")" <<'EOF'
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
docker run --rm --network container:$NETNS -v "$(winpath "$O"):/s" -w /s \
  -e PMART_SEED_DEV_TOKENS=1 -e PMART_SEED_KEYCLOAK_ADMIN_PASSWORD=unused -e PMART_SEED_DEV_PASSWORD=unused \
  $BUILDER -c "java -Djava.awt.headless=true deploy/lan/seed/Seed.java --gateway http://localhost:8080 --employee-auth http://localhost:8511 $*"
