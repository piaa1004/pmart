# GCP VM(42GB, Linux)에서 실행하기 — `compose.vm.<묶음>.yml`

fork `piaa1004/pmart-native` 전용(사용자 개인 계정 — 이미지 `docker.io/piaa73`). 팀 저장소(code-and-pick)에는 넣지 않는다.
빌드 기록·gcloud 명령 전부는 `docs/handover/2026-12-02-seo-gcp-run.md`, VM 스크립트는 `docs/handover/2026-12-02-gcp-scripts/`.

> **2026-12-02 현재 이 문서의 절차는 아직 해 보지 않았다**(VM 0대). compose 파일은 노트북에서 `docker compose config -q` 16/16 통과, 이미지 53개가 모두 piaa73 인 것까지만 확인했다. 처음 해 볼 때 실측을 일지와 이 문서에 적는다.

## 1. 파일
| 파일 | 내용 |
|---|---|
| `runtime/compose.vm.<묶음>.yml` 12개 | setup·shop·checkout·delivery·mfc·cdc·backoffice·search·ai·mail·first·all — 노트북용 `compose.<묶음>.yml` 과 같은 서비스(묶음 12개 그대로, 2026-12-02 사용자 결정) |
| `runtime/compose.vm.{web,sim-mfc,sim-cdc,sim-rider}.yml` | 덧붙여 켜는 화면(웹 nginx·시뮬레이터) |
| 만드는 법 | `cd runtime && ./gen-apps.sh && ./gen-compose.sh` — 노트북용과 VM 용을 한 번에 만든다(VM 만: `GEN_MODES=vm`). 손으로 고치지 않는다 |

노트북용과 다른 점(모두 `${변수:-기본값}` 의 기본값만 바뀜 → `runtime/.env` 로 다시 바꿀 수 있다):

| 항목 | 노트북 `compose.*.yml` | VM `compose.vm.*.yml` | 이유 |
|---|---|---|---|
| 이미지 계정 `IMAGE_REGISTRY` | `docker.io/heeji4445` | **`docker.io/piaa73`** | 내 계정 이미지(공개 — 로그인 불필요). 태그는 `runtime/images.env`(piaa73 53 + web·sim 4) |
| 키 폴더 `SECRETS_DIR` | `C:/pmart-keys` | **`../../pmart-keys`** = `~/pmart-project/pmart-keys` | Windows 경로는 Linux 에서 vault-setup 이 `invalid volume specification`(2026-12-01 빌드 VM 실측) |
| Elasticsearch `ES_HEAP` | 512m | 1g | 42GB 여유 — **추정**, VM 실측 없음 |
| Kafka `KAFKA_HEAP` / Connect `CONNECT_HEAP` | 768m | 1g(시작 512m) | 같음 |
| Logstash `LOGSTASH_HEAP` | 256m | 512m | 같음 |
| 앱 힙 `APP_XMX`·`PMART_CONTENT_XMX`·`JVM_XMX` | 256m·1g·512m | 그대로 | 노트북 실측으로 정한 값 |
| 포트 | `127.0.0.1` 에만 | 그대로 | VM 방화벽을 열지 않고 SSH 터널로 쓴다(§5) |

메모리(추정): `all`(앱 52 + 인프라, 서비스 73) 12~16GB — 노트북 실측 delivery+ai(컨테이너 46개) 13,047MiB(2026-12-01). 42GB 면 `all` 을 한 번에 켜도 남는다(실측 전).

## 2. VM 만들기(노트북 PowerShell — Git Bash 의 gcloud 는 안 됨)
**만들기 직전에 시간당 가격을 조회해 사용자에게 알리고 확인받는다**(무료 체험 크레딧 없음 — 유료).
```powershell
gcloud compute instances create pmart-run --project=pmart-123 --zone=asia-northeast3-a `
  --machine-type=e2-custom-6-43008 --provisioning-model=SPOT --instance-termination-action=STOP `
  --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud --boot-disk-size=60GB --boot-disk-type=pd-balanced
```
- e2-custom 은 vCPU 하나에 최대 8GB → 42GB(43008MB)는 6 vCPU 이상. 서울 E2 할당량 24 안.
- 디스크 60GB(추정): 이미지 69개 + 시험 데이터 약 2GB + Docker 볼륨. 빌드 VM 의 이미지 합은 23GB 였다.
- 공통 옵션 `$Z = --project=pmart-123 --zone=asia-northeast3-a --quiet`. 정지·시작하면 외부 IP 가 바뀐다 → ssh·scp 에 `--strict-host-key-checking=no`.

## 3. VM 준비
1. apt 가 `security.ubuntu.com` 에서 멈추면(빌드 VM 에서 겪음) 먼저:
   `sudo sed -i 's#http://security.ubuntu.com#http://asia-northeast3.gce.archive.ubuntu.com#' /etc/apt/sources.list.d/ubuntu.sources` + `vm-fix.sh`(대기 15초).
2. `vm-setup.sh` — Docker·Compose·git·python. 끝나면 ssh 를 다시 붙어야 `docker` 그룹이 먹는다.
3. 저장소: 노트북에서 `gcloud compute scp` 로 토큰을 올려 `gh auth login --with-token` 후 바로 지우고 `gh repo clone piaa1004/pmart-native ~/pmart-project/pmart-native`
   (gh 가 없으면 GitHub CLI apt 저장소를 더하거나, 노트북에서 `git bundle create pmart-native.bundle --all` → scp → `git clone`).
4. 저장소에 없는 것 — 노트북에서 scp(값은 화면에 찍지 않는다):

   | 노트북 | VM | 비고 |
   |---|---|---|
   | `C:\pmart-keys\` | `~/pmart-project/pmart-keys/` | 외부 키(Toss·Kakao·FCM 등). 없으면 그 기능만 꺼진다 |
   | `pmart-native-pre\runtime\pmart-config\`(631KB, CONFIG_SHA 7fb2c63) | `~/pmart-project/pmart-native/runtime/pmart-config/` | VM 에서 `./fetch-config.sh` 는 code-and-pick 비공개 저장소 권한이 있어야 한다 |
   | `C:\development\pmart-project\pmart-seed\`(970MB)·`pmart-product-seed\`(942MB) | `~/pmart-project/` 아래 같은 이름 | 시험 데이터 넣기(§4 의 6-seed-all)와 sim-mfc 라벨. 크다 — tar 로 묶어 보낸다(scp 약 4.3MB/s 실측 → 각 4분 안팎, 추정) |

5. `runtime/.env`(Git 제외) — VM 에서 만든다. 기본값이 이미 VM 용이라 키 값만 넣으면 된다:
   ```
   IMAGE_REGISTRY=docker.io/piaa73
   # SECRETS_DIR=            # 기본 ~/pmart-project/pmart-keys. 다른 곳이면 Linux 절대 경로로
   ```
   Vault 열쇠 폴더는 VM 에서 처음 켤 때 `~/pmart-project/.pmart-vault` 에 새로 생긴다(노트북 것을 옮기지 않는다 — Vault 데이터 볼륨이 다르다). 지우지 않는다.

## 4. 켜기(VM, `~/pmart-project/pmart-native/runtime` 에서)
```bash
docker compose -f compose.vm.first.yml pull          # 처음 한 번 — 노트북(집 회선) 실측 shop 23분, VM 은 더 빠를 것(추정)
docker compose -f compose.vm.first.yml up -d         # 첫 기동 = setup,backoffice,mfc,mail,cdc. Vault init·풀기는 vault-setup 이 먼저
../launcher/6-seed-all.sh                            # 전체 시험 데이터(몇 시간 — 도구 10분 한도면 단계별로: 6-seed-all.sh products …)
docker compose -f compose.vm.all.yml up -d --remove-orphans    # 또는 compose.vm.<묶음>.yml
docker compose -f compose.vm.web.yml up -d           # 화면(묶음 파일로 켠 뒤, --remove-orphans 없이)
./check-apps.sh                                      # 앱 UP 확인
```
- 묶음 바꾸기: 다른 `compose.vm.<묶음>.yml` 로 `up -d --remove-orphans`(빠진 앱은 내려가고 데이터는 볼륨에 남는다). 끄기: `docker compose -f <파일> down`(-v 를 붙이면 데이터가 지워진다).
- Spot VM 이 회수돼 정지됐다가 다시 켜지면, 같은 파일로 `up -d` 를 한 번 더 한다(앱은 `restart: on-failure` 라 재부팅 뒤 저절로 다 뜬다고 보장하지 않는다).

## 5. 노트북·폰에서 쓰기 — SSH 터널(방화벽 안 엶)
```powershell
gcloud compute ssh pmart-run --project=pmart-123 --zone=asia-northeast3-a -- -N `
  -L 18080:localhost:18080 -L 18180:localhost:18180 -L 18190:localhost:18190 -L 19411:localhost:19411 `
  -L 5173:localhost:5173 -L 5174:localhost:5174 -L 5175:localhost:5175 -L 5176:localhost:5176 -L 5177:localhost:5177 `
  -L 15180:localhost:15180 -L 15181:localhost:15181 -L 15182:localhost:15182
```
- 18080 게이트웨이, 18180 Keycloak(토큰 iss 가 `http://localhost:18180` 이라 노트북에서도 같은 주소로 보여야 한다), 18190 웹메일, 19411 zipkin, 5173~5177 백오피스 웹, 15180~15182 시뮬레이터.
- 폰: 노트북에 무선 adb + `launcher/8-app.sh reverse`(폰 → 노트북 → 터널 → VM). **해 보지 않았다.**

## 6. 재기·끄기
- 묶음별 메모리 `runtime/measure-profiles.sh`, 한 번 보기 `runtime/mem-snapshot.sh`. 실측과 추정을 나눠 적는다.
- 안 쓰면 바로 정지: `gcloud compute instances stop pmart-run $Z`. 사용자 답을 기다릴 때도 먼저 끈다. 꺼져도 디스크 요금이 나간다 — 오래 안 쓰면 사용자에게 묻고 삭제.
