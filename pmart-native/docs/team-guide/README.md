# 팀원용 — 각자 GCP VM 으로 PMart 백엔드 돌리기 (2026-12-03)

팀 프로젝트가 끝나 **각자 집에서 개별 개발**한다. 학원 LAN(공용 PC 5대) 대신 **각자 GCP VM 한 대**에 백엔드 전체를 띄우고, 노트북은 IDE·폰 앱 빌드만 한다.
이 폴더는 그렇게 바꾼 과정을 **다른 팀원이 자기 PC 에서 Claude 에게 읽히고 그대로 적용**할 수 있게 정리한 것이다.

> 👉 **사람은 [00-시작하기.md](00-시작하기.md) 한 장만 위에서부터 따라 하면 된다** — 내가 직접 할 일 / Claude 에게 할 말 / 앱 주인에게 보낼 것을 시간 순서로.
> 아래 01~03 은 Claude 가 읽는 참고서(세부 절차·원리·문제 해결).

| 문서 | 내용 |
|---|---|
| [00-시작하기.md](00-시작하기.md) | **사람용 한 장** — 시간 순서, 단계마다 누가 하는지(🙋 직접 · 🤖 Claude 에게 할 말 · 📨 앱 주인에게) |
| [01-vm-domain-https.md](01-vm-domain-https.md) | 고정 IP 없이 임시 IP + **DuckDNS 무료 도메인**(VM 이 켜질 때마다 자동 갱신) + **Let's Encrypt** 공인 인증서. 평소 쓰기·문제 해결 |
| [02-vault-key-bundle.md](02-vault-key-bundle.md) | 비밀 키 모으기 → **암호 묶음(pack)** → **내 구글 드라이브** → VM **Vault**. 키 바꿀 때·문제 해결 |
| [03-social-login-requests.md](03-social-login-requests.md) | 카카오·네이버 **앱 주인에게 보낼 요청 문구**, Google 로그인·Firebase 를 **내 계정 프로젝트로**, 폰 앱 빌드 값 |

> 하는 순서는 00 이 정한다(준비 → 요청 보내기 → 키 모으기 → pack 한 번 → 이미지 빌드 → VM → 폰 앱). 01~03 번호는 주제 번호다.

## 이 저장소를 DM 으로 받은 팀원 PC 라면 (Claude 가 먼저 읽을 것)
- 저장소는 GitHub 이 아니라 **`pmart-native-vm-refactor.bundle` 파일**로 받는다(2026-12-04 — 원래 주인이 push 하지 않고 DM 으로 보냄). 받기:
  `git clone -b vm-refactor pmart-native-vm-refactor.bundle pmart-native`. 이미 `pmart-native` 가 있으면 덮지 말고, 사용자 작업을 확인한 뒤 `git fetch <bundle 경로> vm-refactor:vm-refactor` 로 브랜치만 가져온다.
- **루트 `CLAUDE.md` 와 `docs/vm-setup.md`·`docs/handover/`·`docs/worklog/` 에 적힌 개인 값은 원래 주인 것이다**: GCP 프로젝트 `pmart-123`, SSH 사용자 `SEO`, Docker Hub `piaa73`, 그 사람의 IP·도메인. 이 팀원 PC 에서는 **쓰지 않고**, 아래 환경변수와 `runtime/.env` 의 그 사람 값으로 바꿔 쓴다. CLAUDE.md 의 "piaa73 로만" 규칙은 이 PC 에서는 "**이 사람의 Docker Hub 계정으로만**" 으로 읽는다.
- 이미지는 **각자 빌드**한다(2026-12-04 결정) — 남의 Docker Hub 이미지를 받아 쓰지 않는다. 빌드 VM 절차 `docs/vm-setup.md` §5.
- 시험 데이터(`6-seed-all.sh`)는 디스크 비용 때문에 **각자 알아서** — 사용자가 시킬 때만, 시킨 단계만.
- 원래 주인 PC 의 Claude 메모리는 따라오지 않는다. 이 폴더와 `CLAUDE.md` 에 적힌 것이 전부다.

## 전제
- 저장소: `pmart-native` 의 **`vm-refactor` 브랜치**(이 문서·스크립트가 들어 있는 브랜치). 백엔드(`pmart-backend`)·클라이언트(`pmart-clients`) clone 이 같은 상위 폴더에 있다. 이미지 빌드에 두 저장소와 시뮬레이터(`pmart-*-simulation`, 쓸 것만)가 필요하다:
  ```
  C:\development\pmart-project\
    pmart-native\      ← 이 저장소(vm-refactor)
    pmart-backend\     ← 읽기 전용
    pmart-clients\     ← 폰 앱 빌드
    .pmart-vault\      ← 저장소 밖(Git 에 안 들어감) — 비밀 키 폴더 keys\, 묶음 .enc, 앱 ID 파일, vm-host
  ```
- 노트북: Windows + **Git Bash**, gcloud CLI(`gcloud auth login` 완료), Android Studio·Flutter(폰 앱), JDK(keytool).
- GCP: **각자 자기 계정의 프로젝트**에 실행 VM 을 만든다(`docs/vm-setup.md` §2 — 6 vCPU·42GB Spot, 비용 확인 후). 남의 프로젝트·키를 쓰지 않는다.
  - 노트북 Git Bash 에 내 값으로 둘 환경변수(`~/.bashrc`):
    ```bash
    export PMART_GCP_PROJECT=<내 GCP 프로젝트 ID>
    export PMART_VM_USER=<내 Windows 사용자 이름>   # VM SSH 사용자(gcloud 가 만든 키 ~/.ssh/google_compute_engine 의 사용자)
    # export PMART_RUN_VM=<VM 이름>                # 기본 pmart-run
    export PMART_DH_USER=<내 Docker Hub 아이디>    # 빌드 VM 이 이미지를 올릴 곳(ops/build-vm.sh, 기본값은 원래 주인 piaa73 — 꼭 바꾼다)
    # Docker Hub 토큰 파일(Read & Write): ~/.pmart-cloud/dockerhub-token/pmart-token.txt (다른 곳이면 PMART_DH_TOKEN_FILE=)
    ```
- 이미지: **내 Docker Hub** `docker.io/<내 아이디>/pmart-native-<앱>`. 빌드 VM 에서 빌드·push(`docs/vm-setup.md` §5) 한 뒤, 실행 VM 의 `runtime/.env` 에 `IMAGE_REGISTRY=docker.io/<내 아이디>` 를 꼭 넣는다(안 넣으면 compose 기본값이 원래 주인 `piaa73` 이다).

## 이렇게 하면 결과가 이렇다
| 무엇 | 주소(예: 도메인 `pmart-<이름>.duckdns.org`) |
|---|---|
| 백오피스 / 인사 / MFC / 라이더 / DC 백오피스 | `https://<도메인>` / `:8444` / `:8445` / `:8446` / `:8447` |
| 게이트웨이(브라우저·폰 앱 공통) | `https://<도메인>:8443` |
| 시뮬레이터 MFC / 라이더 / CDC | `https://<도메인>:15180` / `:15181` / `:15182` |
| Swagger / Grafana / Kibana | `https://<도메인>:8090` / `:3000` / `:5601` |
- 모두 **Let's Encrypt 공인 인증서** — PC·폰에 CA 를 설치하지 않는다. GCP 방화벽은 **내 IP 만** 허용.
- VM 을 켤 때마다 IP 가 바뀌어도 **할 일 없음**(VM 이 DuckDNS 를 스스로 갱신, `ops/run-vm.sh start` 가 방화벽·DNS 반영까지 기다림).

## 이 문서를 읽는 Claude 에게
- **비밀값(토큰·키·암호·Client Secret·Vault unseal 키·root 토큰)은 화면·채팅·Git·문서·명령 인자에 내지 않는다.** 파일 위치와 길이·형식만 확인한다(`wc -c`, 형식 정규식 등).
- 문서의 `<…>` · `xxxx` 값은 **자리표시**다. 그 사람의 실제 값으로 바꾸되, 비밀은 사용자가 파일로 직접 넣게 한다.
- **비용이 드는 일**(VM 만들기·켜기)은 사용자 승인 뒤에만. **되돌릴 수 없는 일**(고정 IP 반납, 볼륨 삭제 `down -v`)은 직전에 한 번 더 묻는다.
- 숨김 입력이 필요한 명령(`0-keys-save.sh`, `native-secrets.sh pack` 의 암호)은 **사용자가 자기 터미널에서** 직접 돌리게 안내한다(Claude 의 도구로 돌리지 않는다).
- 주소를 안내할 때는 **도메인 주소**로 한다(`localhost`·SSH 터널 주소로 안내하지 않는다 — 터널은 Prometheus·Keycloak 관리 화면 같은 관리용만).
- 팀 공용 저장소(code-and-pick)에 개인 값(도메인·IP·프로젝트 ID)을 올리지 않는다. 개인 값은 VM 의 `runtime/.env` 와 `.pmart-vault` 에만.
- 키 파일을 메모장으로 만들면 **`.txt` 가 붙는다** — 확인해서 이름을 바꾼다(02 문서 §2 참고). 길이가 0 인 파일(저장 안 됨)도 확인한다.
