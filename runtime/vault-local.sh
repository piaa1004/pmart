#!/bin/bash
# 로컬 Vault 준비 — up.sh 가 `up` 때마다 부른다(직접 부르지 않는다). 2026-11-29 사용자 결정(Eum 방식, docs/pc6-setup.md §4-1):
#   처음 한 번 init(키·토큰은 로컬 파일) → 켤 때마다 키 파일로 unseal → 원본 파일로 비밀을 다시 채운다(정본은 파일).
# 파일(Git 밖, PMART_VAULT_DIR — 기본 <pmart-project>/.pmart-vault):
#   init.json(init 결과 전체) · unseal-keys(키 2개, entrypoint-unseal.sh 가 읽음) · root-token
#   config-server/(AppRole role-id·secret-id — config-server 에만 마운트, 한 번 발급해 재사용)
# 비밀 원본: SECRETS_DIR 의 키 파일 → 환경변수 → runtime/.env. 넣는 곳 config/<앱>,home, 필드 이름 = 설정의 ${PMART_…} 이름.
# PMART_VAULT_NO_SECRETS=1: 원본을 읽지 않는다(빌드 — AOT·공개 이미지에 비밀이 닿지 않게).
# 값은 화면·명령줄 인자에 내지 않는다(표준입력·환경변수로만). 화면에는 필드 이름만.
set -eu
cd "$(dirname "$0")"
export MSYS_NO_PATHCONV=1
VDIR="${PMART_VAULT_DIR:-$(cd ../.. && pwd)/.pmart-vault}"
RID="$VDIR/config-server/spring.cloud.config.server.vault.app-role.role-id"
SID="$VDIR/config-server/spring.cloud.config.server.vault.app-role.secret-id"
die() { echo "[vault] $*" >&2; exit 1; }
dc() { docker compose -f infra.yml -f apps.yml "$@"; }          # up.sh 와 같은 파일 — netns 가 다시 만들어지지 않게
vx() { dc exec -T vault "$@" </dev/null; }
vt() { dc exec -T -e VAULT_TOKEN vault "$@"; }                  # 표준입력을 넘긴다
state() { local rc=0; vx vault status >/dev/null 2>&1 || rc=$?; echo "$rc"; }   # 0 풀림 · 2 sealed 또는 미초기화 · 1 응답 없음

if [ ! -d "$VDIR" ]; then
  mkdir -p "$VDIR"
  # 드라이브 루트에서 물려받은 권한(모든 로그인 사용자 수정)을 끊는다
  if command -v icacls >/dev/null 2>&1; then
    icacls "$(cygpath -w "$VDIR")" /inheritance:r /grant:r "${USERNAME}:(OI)(CI)F" "SYSTEM:(OI)(CI)F" >/dev/null || die "$VDIR 권한 설정 실패"
  else chmod 700 "$VDIR"; fi
fi
mkdir -p "$VDIR/config-server"

dc up -d netns vault
i=0; while [ "$(state)" = 1 ]; do i=$((i + 1)); [ "$i" -lt 60 ] || die "응답 없음 — docker logs pmart-home-vault-1"; sleep 1; done

init_rc=0; vx vault operator init -status >/dev/null 2>&1 || init_rc=$?
if [ "$init_rc" = 2 ]; then
  # 데이터 볼륨이 새 것(처음 또는 down -v 뒤). 예전 파일은 지우지 않고 옆에 둔다
  [ -f "$VDIR/init.json" ] && mv "$VDIR/init.json" "$VDIR/init.json.$(date +%Y%m%d-%H%M%S).old"
  (umask 077; vx vault operator init -key-shares=3 -key-threshold=2 -format=json > "$VDIR/init.json")
  flat="$(tr -d ' \r\n' < "$VDIR/init.json")"
  (umask 077
   printf '%s\n' "$flat" | sed -n 's/.*"unseal_keys_b64":\["\([^"]*\)","\([^"]*\)".*/\1\n\2/p' > "$VDIR/unseal-keys"   # 끝 줄바꿈 — 없으면 read 가 마지막 키를 놓친다
   printf '%s' "$flat" | sed -n 's/.*"root_token":"\([^"]*\)".*/\1/p' > "$VDIR/root-token")
  flat=
  [ "$(grep -c . "$VDIR/unseal-keys")" = 2 ] && [ -s "$VDIR/root-token" ] || die "init 결과를 읽지 못했다 — $VDIR/init.json 을 확인"
  echo "[vault] 처음 init — 키·토큰을 $VDIR 에 저장(화면에는 내지 않음)"
elif [ "$init_rc" != 0 ]; then die "init 상태를 알 수 없다(rc=$init_rc)"; fi

# 다시 시작한 컨테이너는 entrypoint-unseal.sh 가 스스로 푼다 → 잠깐 기다리고, 안 되면(처음 init 직후) 여기서 푼다
i=0; while [ "$(state)" != 0 ] && [ "$i" -lt 5 ]; do i=$((i + 1)); sleep 1; done
if [ "$(state)" != 0 ]; then
  [ -r "$VDIR/unseal-keys" ] || die "sealed 인데 $VDIR/unseal-keys 가 없다"
  vx vault operator unseal -reset >/dev/null 2>&1 || true       # 중간 진행분(예: 1/2)을 지우고 처음부터
  while read -r k || [ -n "$k" ]; do
    [ -n "$k" ] && printf '{"key":"%s"}' "${k%$'\r'}" | dc exec -T vault vault write -format=json sys/unseal - >/dev/null || true
  done < "$VDIR/unseal-keys"
  k=
  [ "$(state)" = 0 ] || die "unseal 실패 — 키 파일이 이 데이터 볼륨의 것인지 확인($VDIR)"
fi

[ -s "$VDIR/root-token" ] || die "$VDIR/root-token 이 없다"
VAULT_TOKEN="$(tr -d '\r\n' < "$VDIR/root-token")"; export VAULT_TOKEN
# 마운트·정책·AppRole(여러 번 돌려도 같다)
vt sh -eu -c '
  vault secrets list -format=json | grep -q "\"config/\"" || vault secrets enable -path=config -version=2 kv >/dev/null
  vault policy write config-server-read /vault/policies/config-server-read.hcl >/dev/null
  vault auth list -format=json | grep -q "\"approle/\"" || vault auth enable approle >/dev/null
  vault write auth/approle/role/config-server token_policies=config-server-read token_ttl=1h token_max_ttl=24h secret_id_ttl=0 secret_id_num_uses=0 >/dev/null
' </dev/null

# secret-id 는 재사용한다(발급할 때마다 Vault 데이터에 쌓인다 — docs/vault.md §2). 로그인이 안 되면 새로 발급
login_ok() { [ -s "$RID" ] && [ -s "$SID" ] && printf '{"role_id":"%s","secret_id":"%s"}' "$(cat "$RID")" "$(cat "$SID")" | dc exec -T vault vault write -format=json auth/approle/login - >/dev/null 2>&1; }
if ! login_ok; then
  vt vault read -field=role_id auth/approle/role/config-server/role-id </dev/null | tr -d '\r\n' > "$RID"
  vt vault write -f -field=secret_id auth/approle/role/config-server/secret-id </dev/null | tr -d '\r\n' > "$SID"
  login_ok || die "config-server AppRole 로그인 실패"
  echo "[vault] config-server secret-id 새로 발급"
fi

# ---- 비밀 다시 채우기 ----
dotenv() { [ -f .env ] && sed -n "s/^$1=//p" .env | tail -1 | sed -e 's/[[:space:]]#.*$//' -e 's/^#.*$//' -e 's/[[:space:]]*$//' | tr -d '\r' || true; }
value() { # <필드 이름> <키 파일 glob 들|-> [기본값]
  local name=$1 globs=$2 def=${3:-} v="" f
  if [ -z "${PMART_VAULT_NO_SECRETS:-}" ]; then
    if [ -n "${SECRETS_DIR:-}" ] && [ "$globs" != - ]; then
      for f in $(cd "$SECRETS_DIR" 2>/dev/null && ls -d $globs 2>/dev/null); do v="$(tr -d '\r\n' < "$SECRETS_DIR/$f")"; [ -n "$v" ] && break; done
    fi
    [ -n "$v" ] || v="${!name:-}"
    [ -n "$v" ] || v="$(dotenv "$name")"
  fi
  printf '%s' "${v:-$def}"
}
filled=""
seed() { # <앱> 그리고 세 개씩: <필드> <키 파일 glob|-> <기본값|"">
  local path="config/$1,home" op=put v; shift
  vt vault kv metadata delete "$path" >/dev/null </dev/null     # 원본에서 없어진 값이 남지 않게
  while [ $# -ge 3 ]; do
    v="$(value "$1" "$2" "$3")"
    if [ -n "$v" ]; then printf '%s' "$v" | vt vault kv "$op" "$path" "$1=-" >/dev/null; op=patch; filled="$filled $1"; fi
    shift 3
  done
  v=
}
seed payment-service                 PMART_TOSS_SECRET_KEY toss-secret-key ""  PMART_TOSS_CLIENT_KEY toss-client-key ""
seed delivery-serviceability-service PMART_KAKAO_REST_API_KEY kakao-rest-api-key ""
seed delivery-tracking-service       PMART_KAKAO_MOBILITY_REST_API_KEY kakao-mobility-rest-api-key ""
seed auth-service                    PMART_KAKAO_ADMIN_KEY kakao-admin-key.txt ""
seed rider-auth-service              PMART_KAKAO_RIDER_ADMIN_KEY kakao-rider-admin-key.txt ""
seed customer-service                PMART_OCTOMO_API_KEY octomo-api-key.txt ""
seed rider-service                   PMART_OCTOMO_API_KEY octomo-api-key.txt ""  PMART_RIDER_LICENSE_HASH_KEY rider-license-hash-key pmart-local-home-rider-license-hash-key
seed notification-service            PMART_FCM_SERVICE_ACCOUNT_JSON 'fcm-service-account.json pmart-123-firebase-adminsdk-*.json' ""
seed search-service                  PMART_SEARCH_SEARCHER_HASH_KEY search-searcher-hash-key pmart-local-home-searcher-hash-key
seed employee-auth-service           PMART_EMPLOYEE_AUTH_CSRF_KEY employee-auth-csrf-key pmart-local-home-employee-auth-csrf-key-32b
# 라이더 토큰 서명키(2026-12-01) — 로컬 전용, 처음 한 번 이 PC 에서 만들어 $VDIR/rider-auth 에 둔다(LAN 키 아님).
# 설정(local 프로필)은 ephemeral 임시 키라 재시작마다 바뀌고 확인 스크립트가 시험 라이더 토큰을 만들 수 없다 → 고정 키를 Vault 에 속성 이름 그대로 넣는다
# (config-home 에 yml 을 더하면 빌드 입력이 바뀌어 rider-auth 를 다시 빌드해야 한다). lan-seed.sh 가 같은 파일을 .secrets 로 복사해 rider_*_e2e.py 가 쓴다.
if [ -z "${PMART_VAULT_NO_SECRETS:-}" ]; then
  RK="$VDIR/rider-auth"
  if [ ! -s "$RK/rider-auth-signing-key.pem" ]; then
    mkdir -p "$RK"
    # -out 은 쓰지 않는다: Windows openssl 이 MSYS 경로(/d/…)를 못 열고도 0 을 돌려준다(2026-12-01 실측) → 표준출력으로 받아 bash 가 쓴다
    (umask 077; openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 2>/dev/null > "$RK/rider-auth-signing-key.pem")
    grep -q "BEGIN PRIVATE KEY" "$RK/rider-auth-signing-key.pem" 2>/dev/null || { rm -f "$RK/rider-auth-signing-key.pem"; die "openssl 로 라이더 서명키를 만들지 못했다(PKCS#8 PEM 아님)"; }
    printf 'pmart-local-rider-%s' "$(date +%Y%m%d%H%M)" > "$RK/rider-auth-signing-kid"
    echo "[vault] 라이더 서명키 새로 만듦($RK)"
  fi
  rp="config/rider-auth-service,home"; kid="pmart.rider-auth.signing.keys[0].kid=$(tr -d '\r\n' < "$RK/rider-auth-signing-kid")"
  vt vault kv patch "$rp" "$kid" </dev/null >/dev/null 2>&1 || vt vault kv put "$rp" "$kid" </dev/null >/dev/null
  vt vault kv patch "$rp" "pmart.rider-auth.signing.keys[0].private-key=-" < "$RK/rider-auth-signing-key.pem" >/dev/null
  filled="$filled rider-auth-signing-key"; kid=
fi
unset VAULT_TOKEN
echo "[vault] unsealed, 채운 필드:${filled:- 없음}"
