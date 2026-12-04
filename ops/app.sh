#!/usr/bin/env bash
# [폰 앱 — 개발자 PC 에서] 안드로이드 폰(무선 디버깅 또는 USB)·에뮬레이터를 VM 환경에 붙이고 앱(고객·라이더·MFC)을 설치한다 — 안내 launcher/app-connect.md
# 길: 폰 localhost:18080 →(adb reverse)→ PC localhost:18080 →(SSH 터널, ops/run-vm.sh tunnel 을 다른 창에 켜 둔다)→ VM 127.0.0.1:18080(게이트웨이 HTTP)
#   폰 debug 빌드는 VM CA 를 믿지 않아 HTTPS 8443 대신 터널의 HTTP 를 쓴다. 직원 앱(MFC)의 Keycloak 로그인 화면은 https://<VM IP>:8443/iam 이라 폰에서는 열리지 않는다
# 사용:  ops/app.sh pair <IP:페어링포트>      처음 한 번 — 폰 "페어링 코드로 기기 페어링" 화면의 주소. 6자리 코드를 물어본다
#        ops/app.sh connect <IP:포트>         폰을 다시 켰을 때마다 — 무선 디버깅 화면 맨 위의 주소(페어링 포트와 다름)
#        ops/app.sh customer [run|install]    포트 연결(adb reverse) + 앱 빌드·설치. run(기본) = 설치 후 실행·로그 보기(Ctrl+C 로 빠져도 앱은 남음), install = 설치만
#        ops/app.sh rider|mfc [run|install]   다른 앱도 같게
#        ops/app.sh <앱> build                빌드만(폰 없이 — 2026-12-04). 나중에 install 이 같은 캐시로 빨리 끝난다
#        ops/app.sh reverse                   포트 연결만 다시(앱은 이미 설치됨 — "응답 없음"일 때)
#        ops/app.sh status                    연결된 기기·포트 연결 상태
# 기기가 둘 이상이면 PMART_ADB_SERIAL=<adb devices 의 이름> 을 앞에 붙인다.
# PC 의 18080·18180 은 SSH 터널(ops/run-vm.sh tunnel)이 VM 으로 잇는다 — VM 의 이 포트는 공개하지 않는다.
. "$(dirname "$0")/_gcp.sh"
CLIENTS="${PMART_CLIENTS_DIR:-$PROJ/pmart-clients}"

# adb 찾기: PATH → ANDROID_HOME → 기본 설치 위치
ADB=""
for c in adb "${ANDROID_HOME:-}/platform-tools/adb" "${ANDROID_SDK_ROOT:-}/platform-tools/adb" "${LOCALAPPDATA:-}/Android/Sdk/platform-tools/adb"; do
  command -v "$c" >/dev/null 2>&1 && { ADB="$c"; break; }
  [ -x "$c.exe" ] && { ADB="$c.exe"; break; }
done
need_adb() {
  [ -n "$ADB" ] && return 0
  echo "adb 가 없다 — Android SDK 가 이 PC 에 없다(app-connect.md §1 준비)."
  echo "  Android Studio 를 설치하거나(SDK 포함), SDK Platform-Tools 만 받아 PATH 에 넣는다. 앱 빌드까지 하려면 Android Studio 쪽이 쉽다."
  exit 1
}
adbx() { if [ -n "${PMART_ADB_SERIAL:-}" ]; then "$ADB" -s "$PMART_ADB_SERIAL" "$@"; else "$ADB" "$@"; fi; }
one_device() {
  local n; n=$("$ADB" devices | tr -d '\r' | awk 'NR>1 && $2=="device"' | wc -l)
  [ "$n" -ge 1 ] || { echo "연결된 기기가 없다 — ops/app.sh connect <IP:포트>(무선) 또는 USB 를 꽂고 폰에서 'USB 디버깅 허용'"; exit 1; }
  [ "$n" -eq 1 ] || [ -n "${PMART_ADB_SERIAL:-}" ] || { echo "기기가 $n 개다 — PMART_ADB_SERIAL=<이름> 을 앞에 붙인다:"; "$ADB" devices; exit 1; }
}
do_reverse() {
  adbx reverse tcp:18080 tcp:18080 >/dev/null && adbx reverse tcp:18180 tcp:18180 >/dev/null || { echo "adb reverse 실패"; exit 1; }
  echo "포트 연결: 폰 localhost:18080(게이트웨이)·18180(Keycloak) → 이 PC → (터널) VM"
  [ "$(curl -s -o /dev/null -m 3 -w '%{http_code}' http://localhost:18080/ 2>/dev/null)" != 000 ] || echo "[경고] PC localhost:18080 이 응답하지 않는다 — 다른 창에서 ops/run-vm.sh tunnel, VM 에서 launcher/2-up.sh shop(또는 checkout·delivery)"
}

case "${1:-}" in
  pair)    need_adb; [ -n "${2:-}" ] || { echo "사용: ops/app.sh pair <IP:페어링포트>"; exit 1; }; "$ADB" pair "$2";;
  connect) need_adb; [ -n "${2:-}" ] || { echo "사용: ops/app.sh connect <IP:포트>"; exit 1; }; "$ADB" connect "$2" && "$ADB" devices;;
  reverse) need_adb; one_device; do_reverse;;
  status)  need_adb; "$ADB" devices; echo "포트 연결:"; adbx reverse --list 2>/dev/null || true;;
  customer|rider|mfc)
    need_adb; [ "${2:-run}" = build ] || one_device
    command -v flutter >/dev/null 2>&1 || { echo "flutter 가 없다 — app-connect.md §1"; exit 1; }
    app="$1"; mode="${2:-run}"; dir="$CLIENTS/apps/${app}_app"
    [ -f "$dir/pubspec.yaml" ] || { echo "앱이 없다: $dir (pmart-clients clone 먼저)"; exit 1; }
    # 서버 주소(2026-12-03 사용자 "로컬 안 씀"): <pmart-project>/.pmart-vault/vm-host(예 pmart-seo.duckdns.org)가 있으면 도메인 게이트웨이 HTTPS
    #   (Let's Encrypt 공인 인증서 — 폰이 그대로 믿는다. 방화벽이 사용자 IP 만이라 폰은 PC 와 같은 와이파이). 없으면 예전처럼 터널 localhost:18080
    vmhost="$(tr -d '\r\n ' < "$PROJ/.pmart-vault/vm-host" 2>/dev/null || true)"
    if [ -n "$vmhost" ]; then api="https://$vmhost:8443/api/v1"; echo "서버: $api (도메인 — 터널 필요 없음)"; else do_reverse; api=http://localhost:18080/api/v1; fi
    args=(--dart-define=PMART_ENV=local --dart-define=PMART_API_BASE_URL=$api)
    # Google 로그인 웹 클라이언트 ID(공개값 — 각자 GCP 프로젝트, 2026-12-03 앱별 고객·라이더). <pmart-project>/.pmart-vault/app-ids.json
    #   {"PMART_GOOGLE_SERVER_CLIENT_ID": "…", "PMART_RIDER_GOOGLE_SERVER_CLIENT_ID": "…"} — 없으면 앱 코드의 기본값(예전 공용 프로젝트, 지워짐)
    ids="$PROJ/.pmart-vault/app-ids.json"; [ -f "$ids" ] && { args+=(--dart-define-from-file="$(cygpath -w "$ids" 2>/dev/null || echo "$ids")"); echo "Google ID 파일: .pmart-vault/app-ids.json"; }
    # 카카오 네이티브 앱 키·네이버 Client ID·네이버 redirect(공개값, 2026-12-03 VM 도메인): <pmart-project>/.pmart-vault/app-<앱>.json — 앱마다 값이 달라 파일을 나눈다
    ids="$PROJ/.pmart-vault/app-$app.json"; [ -f "$ids" ] && { args+=(--dart-define-from-file="$(cygpath -w "$ids" 2>/dev/null || echo "$ids")"); echo "카카오·네이버 ID 파일: .pmart-vault/app-$app.json"; }
    # 소셜 로그인·지도 키 등(각자 파일, Git 밖 — 값은 보지 않는다): 앱 폴더 .secrets/<앱>.env, 없으면 pmart-clients/.secrets/<앱>.env
    for f in "$dir/.secrets/$app.env" "$CLIENTS/.secrets/$app.env"; do [ -f "$f" ] && { args+=(--dart-define-from-file="$(cygpath -w "$f" 2>/dev/null || echo "$f")"); echo "키 파일: ${f#$PROJ/}"; break; }; done
    serial="${PMART_ADB_SERIAL:-$("$ADB" devices | tr -d '\r' | awk 'NR>1 && $2=="device" {print $1; exit}')}"
    unset MSYS_NO_PATHCONV
    # API 생성 코드(packages/pmart_api/gen)는 Git 에 없다 — PC 마다 만든다(PC1 프론트 2026-12-01, pmart-clients docs/operations/update-old-pc.md).
    # 지금 계약과 같은지 먼저 보고(1~2초), 다르거나 없으면 전부 다시 만든다(약 6분, 서비스 이름이 한 줄씩 찍히는 것이 정상)
    ( cd "$CLIENTS" && dart tools/gen_api.dart --check --app="$app" ) || {
      echo "API 생성 코드가 없거나 계약과 다르다 — 다시 만든다(약 6분)"
      ( cd "$CLIENTS" && dart tools/gen_api.dart && dart tools/gen_api.dart --check --app="$app" ) || { echo "생성 실패 — pmart-clients docs/operations/update-old-pc.md"; exit 1; }
    }
    cd "$dir"
    # 빌드 종류(2026-12-03): 기본 debug. PMART_APP_BUILD=release 로 바꿀 수 있지만 지금 노트북에서는 release 빌드의
    #   lintVitalAnalyzeRelease 가 lint 자체 오류로 실패한다(사용자 결정 전 — 건너뛰는 설정은 넣지 않았다). 서버 연결(PMART_ENV=local)은 둘이 같다.
    bt="${PMART_APP_BUILD:-debug}"; echo "빌드: $bt"
    if [ "$mode" = build ]; then
      flutter build apk --"$bt" "${args[@]}" && echo "$app 빌드 끝 — build/app/outputs/flutter-apk/app-$bt.apk (폰을 연결하고 ops/app.sh $app install)"
    elif [ "$mode" = install ]; then
      flutter build apk --"$bt" "${args[@]}" || exit 1
      adbx install -r "build/app/outputs/flutter-apk/app-$bt.apk" && echo "$app 설치 끝 — 폰에서 앱을 연다"
    else
      echo "$app 빌드·설치·실행(처음은 몇 분) — 끝나면 이 창에 로그가 나온다. Ctrl+C 로 빠져도 앱은 폰에 남는다"
      exec flutter run -d "$serial" --"$bt" "${args[@]}"
    fi;;
  *) sed -n '2,10p' "$0"; exit 1;;
esac
