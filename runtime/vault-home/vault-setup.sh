#!/bin/sh
# 로컬 Vault 준비 — compose 의 한 번 도는 컨테이너(infra.yml vault-setup)가 `up` 때마다 돈다. 2026-12-01 사용자 "compose 파일로 기동시키게, sh 말고"
# (전에는 호스트에서 runtime/vault-local.sh 가 docker compose exec 로 했다 — 같은 일을 컨테이너 안에서. 결정은 2026-11-29 Eum 방식, docs/archive/pc6-setup.md §4-1)
#   처음 한 번 init(키·토큰은 /vdir = <pmart-project>/.pmart-vault) → 풀기 → config/ 마운트·정책·AppRole → secret-id 재사용 → 비밀 다시 채우기
# 비밀 원본: /keys(SECRETS_DIR — 키 파일) → 환경변수(compose 가 셸·runtime/.env 에서 넘김). 넣는 곳 config/<앱>,home, 필드 이름 = 설정의 ${PMART_…}
# PMART_VAULT_NO_SECRETS=1: 원본을 읽지 않는다(빌드 — AOT·공개 이미지에 비밀이 닿지 않게). 값은 화면에 내지 않는다(필드 이름만).
set -eu
export VAULT_ADDR=http://127.0.0.1:8200
V=/vdir; RID="$V/config-server/spring.cloud.config.server.vault.app-role.role-id"; SID="$V/config-server/spring.cloud.config.server.vault.app-role.secret-id"
die() { echo "[vault] $*" >&2; exit 1; }
state() { rc=0; vault status >/dev/null 2>&1 || rc=$?; echo "$rc"; }   # 0 풀림 · 2 sealed 또는 미초기화 · 1 응답 없음
umask 077
mkdir -p "$V/config-server"

i=0; while [ "$(state)" = 1 ]; do i=$((i + 1)); [ "$i" -lt 90 ] || die "응답 없음 — docker logs pmart-home-vault-1"; sleep 1; done

init_rc=0; vault operator init -status >/dev/null 2>&1 || init_rc=$?
if [ "$init_rc" = 2 ]; then
  # 데이터 볼륨이 새 것(처음 또는 down -v 뒤). 예전 파일은 지우지 않고 옆에 둔다
  [ -f "$V/init.json" ] && mv "$V/init.json" "$V/init.json.$(date +%Y%m%d-%H%M%S).old"
  vault operator init -key-shares=3 -key-threshold=2 -format=json > "$V/init.json"
  flat="$(tr -d ' \r\n' < "$V/init.json")"
  printf '%s\n' "$flat" | sed -n 's/.*"unseal_keys_b64":\["\([^"]*\)","\([^"]*\)".*/\1\n\2/p' > "$V/unseal-keys"
  printf '%s' "$flat" | sed -n 's/.*"root_token":"\([^"]*\)".*/\1/p' > "$V/root-token"
  flat=
  [ "$(grep -c . "$V/unseal-keys")" = 2 ] && [ -s "$V/root-token" ] || die "init 결과를 읽지 못했다 — .pmart-vault/init.json 을 확인"
  echo "[vault] 처음 init — 키·토큰을 .pmart-vault 에 저장(화면에는 내지 않음). 이 폴더는 지우지 않는다"
elif [ "$init_rc" != 0 ]; then die "init 상태를 알 수 없다(rc=$init_rc)"; fi

# 다시 시작한 vault 는 entrypoint-unseal.sh 가 스스로 푼다 → 잠깐 기다리고, 안 되면(처음 init 직후) 여기서 푼다
i=0; while [ "$(state)" != 0 ] && [ "$i" -lt 5 ]; do i=$((i + 1)); sleep 1; done
if [ "$(state)" != 0 ]; then
  [ -r "$V/unseal-keys" ] || die "sealed 인데 .pmart-vault/unseal-keys 가 없다"
  vault operator unseal -reset >/dev/null 2>&1 || true
  while IFS= read -r k || [ -n "$k" ]; do
    k=$(printf '%s' "$k" | tr -d '\r'); [ -n "$k" ] && printf '{"key":"%s"}' "$k" | vault write -format=json sys/unseal - >/dev/null || true
  done < "$V/unseal-keys"
  k=
  [ "$(state)" = 0 ] || die "unseal 실패 — 키 파일이 이 데이터 볼륨의 것인지 확인(.pmart-vault)"
fi

[ -s "$V/root-token" ] || die ".pmart-vault/root-token 이 없다"
VAULT_TOKEN="$(tr -d '\r\n' < "$V/root-token")"; export VAULT_TOKEN
vault secrets list -format=json | grep -q '"config/"' || vault secrets enable -path=config -version=2 kv >/dev/null
vault policy write config-server-read /vault/policies/config-server-read.hcl >/dev/null
vault auth list -format=json | grep -q '"approle/"' || vault auth enable approle >/dev/null
vault write auth/approle/role/config-server token_policies=config-server-read token_ttl=1h token_max_ttl=24h secret_id_ttl=0 secret_id_num_uses=0 >/dev/null

# secret-id 는 재사용한다(발급할 때마다 Vault 데이터에 쌓인다 — docs/vault.md §2). 로그인이 안 되면 새로 발급
login_ok() { [ -s "$RID" ] && [ -s "$SID" ] && printf '{"role_id":"%s","secret_id":"%s"}' "$(cat "$RID")" "$(cat "$SID")" | VAULT_TOKEN= vault write -format=json auth/approle/login - >/dev/null 2>&1; }
if ! login_ok; then
  vault read -field=role_id auth/approle/role/config-server/role-id | tr -d '\r\n' > "$RID"
  vault write -f -field=secret_id auth/approle/role/config-server/secret-id | tr -d '\r\n' > "$SID"
  login_ok || die "config-server AppRole 로그인 실패"
  echo "[vault] config-server secret-id 새로 발급"
fi
chmod 644 "$RID" "$SID"   # config-server 컨테이너가 읽는다(.pmart-vault/config-server 는 config-server 에만 붙인다)
# 폴더도 연다 — 위 umask 077 로 700(root)이면 config-server(사용자 1000)가 AccessDeniedException(2026-12-02 빌드 VM, Linux 에서만 드러남)
chmod 755 "$V/config-server"

# ---- 비밀 다시 채우기 ----
value() { # <필드 이름> <키 파일 glob 들|-> [기본값]
  name=$1; globs=$2; def=${3:-}; v=""
  if [ -z "${PMART_VAULT_NO_SECRETS:-}" ]; then
    if [ -d /keys ] && [ "$globs" != - ]; then
      for f in $(cd /keys 2>/dev/null && ls -d $globs 2>/dev/null); do v="$(tr -d '\r\n' < "/keys/$f")"; [ -n "$v" ] && break; done
    fi
    [ -n "$v" ] || v="$(printenv "$name" 2>/dev/null || true)"
  fi
  printf '%s' "${v:-$def}"
}
filled=""
seed() { # <앱> 그리고 세 개씩: <필드> <키 파일 glob|-> <기본값|"">
  path="config/$1,home"; op=put; shift
  vault kv metadata delete "$path" >/dev/null 2>&1 || true   # 원본에서 없어진 값이 남지 않게
  while [ $# -ge 3 ]; do
    v="$(value "$1" "$2" "$3")"
    if [ -n "$v" ]; then printf '%s' "$v" | vault kv "$op" "$path" "$1=-" >/dev/null; op=patch; filled="$filled $1"; fi
    shift 3
  done
  v=
}
seed payment-service                 PMART_TOSS_SECRET_KEY toss-secret-key ""  PMART_TOSS_CLIENT_KEY toss-client-key ""
seed delivery-serviceability-service PMART_KAKAO_REST_API_KEY kakao-rest-api-key ""
seed delivery-tracking-service       PMART_KAKAO_MOBILITY_REST_API_KEY kakao-mobility-rest-api-key ""
# 카카오·네이버 소셜 로그인(2026-12-03 — 공용 앱 유지, 주소만 VM 도메인). client-ids 는 공개값(ID 토큰 aud — 설정 저장소 -lan.yml 과 같은 앱),
# Client Secret 은 키 폴더 naver-{customer,rider}-client-secret(비밀), callback-url = https://<PMART_PUBLIC_HOST>:8443/…(네이버 콘솔 Callback URL 과 같아야 한다)
CB="${PMART_PUBLIC_HOST:+https://$PMART_PUBLIC_HOST:8443/api/v1/auth/oauth-callbacks/naver}"
seed auth-service                    PMART_KAKAO_ADMIN_KEY kakao-admin-key.txt "" \
                                     pmart.auth.customer.kakao.client-ids - "${PMART_KAKAO_CUSTOMER_CLIENTIDS:-4cb5da1f6f2a798ee135c072a8ebffe2}" \
                                     pmart.auth.customer.naver.client-ids - "${PMART_NAVER_CUSTOMER_CLIENTIDS:-GKQjIobmiGjOTQDdCcIV}" \
                                     pmart.auth.customer.naver.client-secret 'naver-customer-client-secret naver-customer-client-secret.txt' "" \
                                     pmart.auth.customer.naver.callback-url - "${CB:+$CB/customer}"
seed rider-auth-service              PMART_KAKAO_RIDER_ADMIN_KEY kakao-rider-admin-key.txt "" \
                                     pmart.rider-auth.kakao.client-ids - "${PMART_KAKAO_RIDER_CLIENTIDS:-588337f9dd5f17ecd2c8ebf6177793ee}" \
                                     pmart.rider-auth.naver.client-ids - "${PMART_NAVER_RIDER_CLIENTIDS:-Q5oG3DT3P0u5127ohMGB}" \
                                     pmart.rider-auth.naver.client-secret 'naver-rider-client-secret naver-rider-client-secret.txt' "" \
                                     pmart.rider-auth.naver.callback-url - "${CB:+$CB/rider}"
seed customer-service                PMART_OCTOMO_API_KEY octomo-api-key.txt ""
seed rider-service                   PMART_OCTOMO_API_KEY octomo-api-key.txt ""  PMART_RIDER_LICENSE_HASH_KEY rider-license-hash-key pmart-local-home-rider-license-hash-key
# 알림 키(2026-12-03 앱별 Firebase 프로젝트로 나눔 — 코드는 처음부터 라이더·고객 키를 따로 받는다). 라이더 = 예전 이름(PMART_FCM_…, config-home 자리표시),
# 고객 = 속성 이름 그대로(Vault 가 config-home 을 이긴다 — 빌드 입력을 바꾸지 않게). 고객 파일이 없으면 예전처럼 라이더 키를 같이 쓴다
seed notification-service            PMART_FCM_SERVICE_ACCOUNT_JSON 'fcm-rider-service-account.json fcm-service-account.json pmart-123-firebase-adminsdk-*.json' ""                                      pmart.notification.fcm.customer-service-account-json fcm-customer-service-account.json ""
# RAG 문서 파이프라인(pmart-all-docs → integration → chunking → embedding, 2026-12-03 VM 에서 처음 켬). 속성 이름 그대로(빌드 입력 안 바뀜). 키 파일은 묶음에 원래 있던 것
seed integration-service            pmart.integration.docs.webhook-secret rag-docs-webhook-secret ""  pmart.integration.docs.github-token rag-docs-github-token ""
seed search-service                  PMART_SEARCH_SEARCHER_HASH_KEY search-searcher-hash-key pmart-local-home-searcher-hash-key
seed employee-auth-service           PMART_EMPLOYEE_AUTH_CSRF_KEY employee-auth-csrf-key pmart-local-home-employee-auth-csrf-key-32b
# 라이더 토큰 서명키(로컬 전용 — 앞 컨테이너 vault-keys 가 처음 한 번 .pmart-vault/rider-auth 에 만든다). 속성 이름 그대로 넣는다(빌드 입력을 바꾸지 않게)
RK="$V/rider-auth"
if [ -z "${PMART_VAULT_NO_SECRETS:-}" ] && [ -s "$RK/rider-auth-signing-key.pem" ]; then
  rp="config/rider-auth-service,home"; kid="pmart.rider-auth.signing.keys[0].kid=$(tr -d '\r\n' < "$RK/rider-auth-signing-kid")"
  vault kv patch "$rp" "$kid" >/dev/null 2>&1 || vault kv put "$rp" "$kid" >/dev/null
  vault kv patch "$rp" "pmart.rider-auth.signing.keys[0].private-key=-" < "$RK/rider-auth-signing-key.pem" >/dev/null
  filled="$filled rider-auth-signing-key"; kid=
fi
# 라이더 Google 로그인 client id(공개값 — runtime/.env PMART_RIDER_GOOGLE_CLIENTIDS, 2026-12-03 앱별 GCP 프로젝트). 비우면 설정 저장소의 예전 값
if [ -z "${PMART_VAULT_NO_SECRETS:-}" ] && [ -n "${PMART_RIDER_GOOGLE_CLIENTIDS:-}" ]; then
  gp="config/rider-auth-service,home"; gv="pmart.rider-auth.google.client-ids=$PMART_RIDER_GOOGLE_CLIENTIDS"
  vault kv patch "$gp" "$gv" >/dev/null 2>&1 || vault kv put "$gp" "$gv" >/dev/null
  filled="$filled rider-google-client-ids"; gv=
fi
unset VAULT_TOKEN
echo "[vault] unsealed, 채운 필드:${filled:- 없음}"
