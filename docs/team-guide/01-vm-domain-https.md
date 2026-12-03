# 01. VM 주소를 무료 도메인으로 — DuckDNS + Let's Encrypt (2026-12-03)

> **사람은 [00-시작하기.md](00-시작하기.md) 만 보면 돼요.** 이 문서는 Claude 가 읽고 실행하거나 문제를 풀 때 쓰는 참고서예요.
> 표시: 🙋 사용자가 직접 · 🤖 Claude 가 실행

## 한눈에
- **고정 IP 를 쓰지 않아요.** 고정 IP 는 VM 을 꺼 둔 동안에도 요금이 붙어요. 임시 IP 는 끄면 요금이 없어요.
- 대신 임시 IP 는 켤 때마다 바뀌어요. 그래서 주소를 **도메인** `pmart-<이름>.duckdns.org` 로 써요.
  - **DuckDNS**(무료): VM 이 켜질 때와 5분마다 "지금 내 IP" 를 DuckDNS 에 알려요. 켠 뒤 1~2분이면 반영돼요.
  - **Let's Encrypt**(무료 공인 인증서): 브라우저와 폰이 이미 믿는 인증서라 CA 설치가 필요 없어요. 90일짜리고 하루 한 번 자동 갱신해요.
- 예전 방식(고정 IP + VM 사설 CA + PC 마다 CA 설치)은 더 쓰지 않아요.

```
VM 부팅 ─▶ pmart-ddns.timer(20초 뒤·5분마다) ─▶ DuckDNS "pmart-<이름> = 지금 IP"
브라우저·폰 ─▶ https://pmart-<이름>.duckdns.org:<포트> ─▶ GCP 방화벽(내 IP 만) ─▶ VM ─▶ nginx·게이트웨이·시뮬레이터
```

---

## 1. 🙋 DuckDNS 도메인 만들기 (처음 한 번)
1. https://www.duckdns.org 에 구글(또는 GitHub) 계정으로 로그인해요.
2. **sub domain** 에 `pmart-<이름>` 을 넣고 **add domain** 을 눌러요.
3. 화면 위 **token** 을 복사해서 노트북 키 폴더에 `duckdns-token` 파일로 저장해요(확장자 없음, [02](02-vault-key-bundle.md) §2 주의 참고).
   - 토큰이 있으면 그 계정 도메인을 아무 IP 로나 돌릴 수 있어요. **채팅에 쓰지 않아요.**
4. 도메인 **이름**만 팀에 알려요. 카카오·네이버 앱 주인이 등록에 써요([03](03-social-login-requests.md)). 토큰은 알리지 않아요.

**도메인 하나 = VM 하나.** 두 사람이 같은 도메인을 쓰면 나중에 켠 VM 이 도메인을 가져가요(남의 서버로 로그인하게 돼요).
- 예외: 네이버 Callback URL 은 앱당 5개뿐이라 6명이면 한 명은 둘 중 하나를 골라요.
  ① 네이버 로그인 없이 쓰기
  ② 두 사람이 한 도메인을 **동시에 켜지 않는 조건**으로 같이 쓰기 — 다 쓰면 VM 을 꺼요(`ops/run-vm.sh stop`). 토큰은 그 도메인만 있는 별도 DuckDNS 계정으로 해요.

## 2. 🤖 VM 만들기 — 고정 IP 없이 (처음 한 번 · 비용이 생겨요, 사용자 승인 뒤)
노트북 Git Bash:
```bash
cd /c/development/pmart-project/pmart-native
ops/run-vm.sh create     # 방화벽(내 IP 만: 443 8443~8447 8090 3000 5601 15180-15182) + VM(임시 공개 IP). 고정 IP 예약 없음
ops/run-vm.sh upload     # 저장소를 tar 로 올림
```
- VM 첫 설정(`.env`, 이미지 등)은 `docs/vm-setup.md` 를 따라요.
- SSH 는 호스트 키를 IP 대신 **VM 이름**으로 기억해요(`HostKeyAlias`). IP 가 바뀌어도 "호스트 키 바뀜" 경고로 막히지 않아요.
- **이미 고정 IP 로 만든 VM 이 있으면**: §3 도메인 전환이 다 끝난 뒤 `ops/run-vm.sh release-static` 으로 임시 IP 로 바꾸고 예약 IP 를 반납해요.
  **되돌릴 수 없어요**(같은 주소는 다시 못 받음). `yes` 를 입력해야 진행되고, 실행 직전에 사용자에게 한 번 더 물어요.

## 3. 🤖 VM 안에서 도메인과 인증서 켜기 (처음 한 번)
전제: VM 키 폴더에 `~/pmart/pmart-keys/duckdns-token` 이 있어야 해요([02](02-vault-key-bundle.md) §5 까지 끝난 상태).
`ops/run-vm.sh ssh` 로 들어가서:
```bash
cd ~/pmart/pmart-native/runtime
# 1) .env 주소를 도메인으로 (백업 먼저)
cp .env .env.bak-$(date +%Y%m%d)
sed -i "s/^PMART_PUBLIC_HOST=.*/PMART_PUBLIC_HOST=pmart-<이름>.duckdns.org/" .env
grep -q '^PMART_DUCKDNS_DOMAIN=' .env && sed -i "s/^PMART_DUCKDNS_DOMAIN=.*/PMART_DUCKDNS_DOMAIN=pmart-<이름>/" .env || echo "PMART_DUCKDNS_DOMAIN=pmart-<이름>" >> .env

# 2) DNS 를 지금 IP 로 갱신하고 반영될 때까지 기다림(최대 3분)
tls/ddns.sh update && tls/ddns.sh wait

# 3) 자동 갱신 타이머 설치 — 부팅 20초 뒤·5분마다 DNS, 하루 한 번 인증서 (sudo)
tls/ddns.sh install

# 4) Let's Encrypt 인증서 받기 (2~3분) → ~/pmart/.pmart-tls/server/{cert,key,ca}.pem
tls/tls.sh public

# 5) 스택을 도메인 주소로 다시 올림 (Keycloak·CORS·직원 로그인 콜백·네이버 콜백이 도메인으로 바뀜)
cd ../launcher && ./2-up.sh <지금 쓰는 묶음들>     # 예: setup,backoffice,mfc,mail,cdc,shop,checkout,delivery
./7-web.sh up                                     # 웹 화면(nginx)도 새 인증서·주소로

# 6) Keycloak realm 안의 주소 고치기 (realm 은 처음 한 번만 import 되기 때문. 이미 있는 직원 계정은 그대로)
../runtime/keycloak/set-host.sh
```
- 🙋 확인: 노트북 브라우저에서 `https://pmart-<이름>.duckdns.org` 가 **경고 없이** 열리고 백오피스에 로그인돼요.
- `tls/tls.sh public` 은 사설 CA 시절 인증서를 `server/private-ca-backup/` 에 남겨요.
- 예전에 PC 에 넣은 VM 사설 CA 는 이제 지워도 돼요: Windows "사용자 인증서 관리" → 신뢰할 수 있는 루트 → "PMart VM Dev Root CA".

## 4. 시뮬레이터와 폰 앱도 도메인으로 (localhost·터널 안 씀)
**시뮬레이터** (MFC 15180 · 라이더 15181 · CDC 15182)
- 🤖 켜기(VM): `cd ~/pmart/pmart-native/launcher && ./7-sim.sh up rider` → `https://pmart-<이름>.duckdns.org:15181`
- 라이더 시뮬레이터의 카카오 지도·길찾기 키는 키 폴더의 `kakao-sim-js-key`·`kakao-sim-rest-key` 예요([03](03-social-login-requests.md)). `7-sim.sh` 가 읽어서 넘겨요.
- ⚠️ 시뮬레이터는 모든 요청을 "이 PC" 에서 온 것으로 보고 **전체 권한**(토큰 발급·라이더 조작)을 줘요. 그래서 **방화벽(내 IP 만)이 유일한 보호**예요. 방화벽에 다른 IP 를 함부로 넣지 않아요.

**폰 앱**
- 노트북 `C:\development\pmart-project\.pmart-vault\vm-host` 파일에 도메인 한 줄(`pmart-<이름>.duckdns.org`)을 두면, `ops/app.sh customer|rider` 가 서버 주소를 `https://<도메인>:8443/api/v1` 로 빌드해요(adb reverse·터널 필요 없음).
- 폰도 방화벽을 통과해야 해서 **노트북과 같은 와이파이**(같은 공인 IP)에서 써요. 모바일 데이터로 쓰려면 8443 을 전체 공개해야 해서 권하지 않아요.

**SSH 터널**(`ops/run-vm.sh tunnel`)은 Keycloak 관리 화면(18180)·Prometheus·Zipkin·웹메일 같은 **관리용으로만** 남아요. 사용자에게 주소를 안내할 때는 도메인 주소로 해요.

## 5. 평소 쓰기 (노트북)
| 할 일 | 명령 | 자동으로 되는 것 |
|---|---|---|
| VM 켜기 | `ops/run-vm.sh start` | 새 임시 IP · 방화벽 갱신 · SSH 될 때까지 기다림 · DuckDNS 갱신과 반영 기다림 |
| VM 끄기 | `ops/run-vm.sh stop` | 끄면 VM·IP 요금 없음(디스크만) |
| 지금 VM IP | `ops/run-vm.sh ip` | — |
| 내 IP 가 바뀜(와이파이·장소 변경) | `ops/run-vm.sh myip` | 방화벽 허용 IP 를 지금 IP 로 |
| VM 접속 | `ops/run-vm.sh ssh` | — |
- 켠 뒤 백엔드 묶음은 VM 에서 `launcher/2-up.sh <묶음>` 으로 올려요. VM 이 Spot 이라 회수되면 꺼질 수 있어요. 그러면 다시 켜고 up 해요.

## 6. 문제 해결
| 증상 | 원인 → 조치 |
|---|---|
| 모든 주소가 응답 없음(브라우저 시간 초과, curl `000`) | 내 공인 IP 가 바뀜 → `ops/run-vm.sh myip`. 또는 VM 이 꺼짐(Spot 회수) → `start` |
| 도메인이 옛 IP 로 감 | DNS 반영 전 → 1~2분 기다리거나 VM 에서 `runtime/tls/ddns.sh update`. PC 캐시는 `ipconfig /flushdns` |
| `ddns.sh update` 가 "거절(KO)" | 도메인 이름(`PMART_DUCKDNS_DOMAIN` 에 `.duckdns.org` 빼고) 또는 토큰 파일 확인 |
| `tls.sh public` 실패 | 토큰 파일·도메인 확인. Let's Encrypt 는 같은 도메인 **주 5장** 한도라 반복 발급하지 않아요(이미 유효하면 "다시 받지 않음") |
| 443·8444~8447 만 안 열림(8443 은 됨) | netns 를 다시 만든 뒤 웹 컨테이너가 옛 네트워크에 남음 → `launcher/7-web.sh up`. 시뮬레이터도 `7-sim.sh up <이름>` |
| 직원 로그인 "redirect_uri 오류" | Keycloak realm 주소가 옛 IP → `runtime/keycloak/set-host.sh` |
| 직원 로그인 "사용자 없음"(Keycloak 로그 `user_not_found`) | VM 의 Keycloak 은 새 DB 라 학원 LAN 계정이 없어요. 시험 계정 `<아이디>@pmart.com` / `pmart-local`(launcher/README.md), 새 계정은 `launcher/4-staff.sh` |
| 시뮬레이터 "Blocked request. This host is not allowed" | Vite 6 가 모르는 Host 를 막음. `infra.yml` 시뮬레이터 환경 `__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS: ${PMART_PUBLIC_HOST}` 확인 → `7-sim.sh up` |
| 인증서 만료 임박 | `systemctl list-timers 'pmart-*'` 로 타이머 확인. 수동 갱신은 `runtime/tls/tls.sh renew`(바뀌면 웹·게이트웨이·Grafana·Kibana·시뮬레이터 재시작) |

---

## 부록. 이 저장소(vm-refactor)에서 바꾸고 만든 파일
| 파일 | 역할 |
|---|---|
| `runtime/tls/ddns.sh` | DuckDNS `update`·`wait`·`status`·`install`(systemd 타이머 2개). 토큰은 표준입력으로 curl 에 넘겨 명령 인자·로그에 안 남아요 |
| `runtime/tls/tls.sh` | `public`(Let's Encrypt, acme.sh 컨테이너 `dns_duckdns`) · `renew` · (예전) `issue` 사설 CA |
| `runtime/keycloak/set-host.sh` | realm `pmart-staff` 의 employee-auth-service redirect·로그아웃 주소를 지금 도메인으로(kcadm) |
| `runtime/sim/entrypoint-tls.sh` | 시뮬레이터 HTTPS. 컨테이너 안 socat 이 같은 인증서로 TLS 를 받아 vite 로 넘겨요(시뮬레이터 코드·이미지는 그대로) |
| `runtime/infra.yml` | 시뮬레이터 포트 공개·entrypoint·인증서 마운트·Vite Host 허용·카카오 키 환경변수 |
| `ops/run-vm.sh` · `ops/_gcp.sh` | 임시 IP(`vm_ip`), `start` 의 방화벽·DNS 기다림, `release-static`, 방화벽 포트 15180-15182, SSH `HostKeyAlias` |
| `ops/app.sh` | `.pmart-vault/vm-host` 가 있으면 폰 앱 서버 = 도메인 HTTPS |
| `runtime/.env.example` | `PMART_PUBLIC_HOST`(도메인)·`PMART_DUCKDNS_DOMAIN` |
| `docs/vm-setup.md` | 운용 문서(이 내용의 요약) |
