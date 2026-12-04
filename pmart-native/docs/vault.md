# Vault — 로컬(네이티브) 환경 정본

- 상태: 2026-11-30 **로컬 환경에 붙이는 코드를 넣었다(아직 실행하지 않음)** — `runtime/infra.yml` vault, `runtime/vault-local.sh`, config-server `local,vault`(Native 다시 빌드 필요). 아래 §1 의 "로컬 환경에서 띄울 때"는 구현 전에 받은 안내다. 아래 §1·§2 는 PC1 백엔드가 사용자 요청으로 전해 온 내용을 옮긴 것이고, 근거는 pmart-backend 의 `deploy/vault/`·`docs/vault/vault-server.md`(Vault 구성·운영 정본, 옛 `pc1-vault-operations.md`)·ADR-0100·0101.
- 배경·미결 결정(서버 위치, 못 닿을 때, `{cipher}` 등): `docs/handover/2026-11-28-vault.md`.
- 값(unseal 키·root 토큰·secret-id·비밀)은 이 문서·Git·일지·세션 메시지에 넣지 않는다.
- **기동 순서·자동 unseal·네이티브는 Eum 방식 결정(2026-11-29)**: `docs/archive/pc6-setup.md` §4-1.

---

## 1. Vault 는 빌드하지 않는다 — 공식 이미지를 그대로 받아 띄운다

- 지금 LAN Vault(**pc2**, 192.168.0.34)는 HashiCorp 공식 이미지 **`hashicorp/vault:1.21.4`**(Docker Hub — 우리 레지스트리 아님)를 백엔드 `deploy/vault/compose.yaml` 로 띄운 것이다.
- Vault 는 **Go 실행 파일**이라 GraalVM 네이티브 대상이 아니다. `scripts/native-build.sh`·`build-all.sh`·`images.env` 에 넣지 않는다. `heeji4445/pmart-native-*` 로 다시 올리지도 않는다.

### 로컬 환경에서 띄울 때
- **이미지**: 같은 compose 로 공식 이미지. **태그 대신 digest 고정 권장**(`hashicorp/vault@sha256:…`).
- **볼륨**: `config/vault.hcl`·리스너 설정·`policies/`·데이터(`/vault/file`, Raft)·감사 로그(`/vault/logs`).
- **데이터 — 두 가지**:
  - **LAN 스냅샷 복원**(예 `pmart-vault-20261129-115440.snap`) → **기존 unseal 키 3개 중 아무 2개**로 풀린다. 비밀·정책·AppRole 이 그대로 온다.
  - **새로 시작** → `init` → setup → 비밀 넣기.
- **주소**:
  - 같은 PC·같은 Docker 네트워크면 내부 주소 `http://vault:8200`. 이 저장소의 로컬 환경은 모든 컨테이너가 netns 를 함께 쓰므로(`network_mode: service:netns`) Vault 도 netns 안에 두면 `http://localhost:8200` 이 된다 — 어느 쪽으로 할지는 붙일 때 정한다.
  - PC 밖으로 열 때만 그 PC 주소로 **인증서를 새로** 만든다(지금 인증서는 192.168.0.34 용). 로컬 환경 규칙상 호스트 포트는 `127.0.0.1` 에만(예 `127.0.0.1:18200:8200`).
- **config-server**: `SPRING_PROFILES_ACTIVE=git,vault`, `PMART_VAULT_HOST`·`PMART_VAULT_PORT`(+ https/http)만 새 주소로. AppRole **`config-server`**(정책 `config-server-read`, IP 묶음 없음) 그대로.
  - ⚠ 로컬 config-server 는 지금 `--spring.profiles.active=local` + `native` 파일 저장소(`/config-repo`·`/config-home`)다. `git,vault` 로 바꾸는 것은 로컬 구조 변경이고, config-server 는 **Native 이미지라 28208a39e(vault 프로필·`VaultTrustStorePostProcessor`·spring.factories) 이후 코드로 다시 빌드**해야 한다(일지 2026-11-28 "28208a39e" 항목의 확인 항목).
- **운영 스크립트**: 백엔드 `deploy/vault/vault-remote.sh`(옛 이름 `vault-pc1.sh`) 는 **pc2·ssh 전용**. 같은 PC 에서 Vault 를 돌리면 `deploy/vault/vault.sh` 를 직접 쓴다.

---

## 2. config-server secret-id 는 만료 없음 → 발급할 때마다 Vault 데이터에 쌓인다

- **결정(2026-11-29 사용자)**: config-server AppRole 의 `secret_id_ttl=0`(만료 없음). 이유: 같은 LAN 을 다시 못 갖출 수 있어 "90일 안에 재배포" 전제를 둘 수 없다. 백엔드 커밋 **780676f42**(앞의 #569 "90일" 을 대체, main 에 들어감).
- **쌓이는 곳**: Vault 서버 데이터 볼륨 **`pmart-vault_data`**(컨테이너 `/vault/file`, Raft).
- **쌓이는 때 = secret-id 를 새로 발급할 때.**
  - LAN: render·`lan.sh deploy` 마다.
  - 컨테이너 재시작·`docker start` 는 같은 secret-id 를 다시 쓰므로 **쌓이지 않는다**.
  - **로컬 환경 주의**: 기동 스크립트(`runtime/up.sh` 등)가 기동할 때마다 새로 발급하게 만들면 **기동마다 쌓인다** → 로컬에서는 한 번 발급한 secret-id 를 재사용하는 쪽으로 만든다(보관 위치는 Git 밖, 값은 남기지 않는다).
- **크기**: 원값이 아니라 HMAC·메타데이터만, 하나에 수백 바이트. 스냅샷에도 함께 들어가 복원하면 같이 온다. 감사 로그에는 발급 기록(HMAC)만.
- **정리**: 관리자 토큰으로
  - `auth/approle/role/config-server/secret-id-accessor/list` → 안 쓰는 것을
  - `auth/approle/role/config-server/secret-id-accessor/destroy`.
  - **노출되면 바로 지운다.**

---

## 3. 로컬 환경에 붙이기 전에 정할 것(이 저장소)
1. ~~로컬 PC 에 직접 띄울지 / 팀 공용 서버(LAN pc2)를 읽을지~~ → **정함(2026-11-29 사용자): 네이티브(로컬)는 Eum 방식 — 그 PC 에 Vault 를 띄우고, 처음 한 번 init(키·토큰 로컬 파일), 켤 때마다 키 파일로 unseal 한 뒤 원본 파일로 비밀을 다시 채움(정본은 그 PC 의 평문 파일). LAN 은 구글 드라이브 링크로 unseal.** 자세히: `docs/archive/pc6-setup.md` §4-1 "결정". (앞의 B안 "팀 공용 서버" 는 LAN 쪽 이야기로 남는다.)
2. ~~config-server 가 읽을지 / `up.sh` 가 환경변수로 넘길지~~ → **정함(2026-11-30): config-server 가 읽는다** — Spring 프로필 `local,vault`(파일 저장소 + Vault), 경로 `config/<앱>,home`, 필드 이름 = 설정의 `${PMART_…}` 이름. 앱 환경변수에서 키를 뺐다.
3. ~~Vault 를 안 켰을 때 지금 방식으로 돌아가게 할지~~ → **정함(2026-11-29 사용자): Vault 는 항상 켠다.** 같은 PC 의 Vault 라 "LAN 없이 혼자 돈다" 원칙과 맞는다.
4. 메모리: Vault 컨테이너는 수백 MB 로 **추정**(실측 없음) — Docker 8GB PC 에서 profile 하나와 같이 들어가는지 `measure-profiles.sh` 로 잰다.
