# 02. 비밀 키 → 암호 묶음 → 내 구글 드라이브 → VM Vault (2026-12-03)

> **사람은 [00-시작하기.md](00-시작하기.md) 만 보면 돼요.** 이 문서는 Claude 가 읽고 실행하거나 문제를 풀 때 쓰는 참고서예요.
> 표시: 🙋 사용자가 직접 · 🤖 Claude 가 실행

## 한눈에
- 외부 API 키(토스·카카오·네이버·Firebase·DuckDNS 등)는 **각자 자기 구글 드라이브**에 둬요(교수님 권고: 개별 개발이면 비밀은 각자 보관).
- 드라이브에는 **암호 건 파일 하나**만 올려요. 링크가 새어도 암호 없이는 못 열어요.
- 키를 다 모은 다음 **pack 을 한 번만** 해요. 키가 나중에 더 오면 §6 으로 추가해요.

```
노트북  .pmart-vault\keys\  (키 파일, 한 파일 = 값 하나)
   │  ① 🙋 pack: tar → openssl AES-256(PBKDF2 60만 회)로 바로 암호화 (평문 묶음 파일은 안 만듦)
   ▼
노트북  .pmart-vault\pmart-native-secrets.enc
   │  ② 🙋 내 구글 드라이브에 업로드, 공유 = "링크가 있는 모든 사용자 · 뷰어"
   ▼
VM     ③ 🙋 0-keys-save.sh  링크와 암호를 VM 에 한 번 저장 (실제로 풀어 본 뒤)
       ④ 🤖 1-keys-fetch.sh 내려받아 복호화·해시 대조 → ~/pmart/pmart-keys/
       ⑤ 🤖 2-up.sh <묶음>  Vault 를 풀고 키 폴더 값을 Vault 에 채움 → config-server 가 앱에 설정으로 줌
```

## 1. Claude 가 지킬 것
- 키 값·묶음 암호·드라이브 링크는 화면·채팅·Git·문서·명령 인자에 내지 않아요. 파일 이름·길이·형식만 확인해요.
- **암호를 묻는 명령**(`native-secrets.sh pack`, `0-keys-save.sh`)은 Claude 도구로 돌리지 않아요. 사용자가 자기 터미널에서 직접 하게 안내해요.

## 2. 🙋 키 파일 모으기 (노트북)
폴더: `C:\development\pmart-project\.pmart-vault\keys\` (없으면 만들어요. Git 밖이에요).
**파일 하나에 값 하나**, 이름은 아래 표 그대로 써요. `.txt` 가 붙어야 하는 것은 표에 이미 붙어 있어요.

| 파일 이름 | 무엇 | 누구에게 받나 | 필수 |
|---|---|---|---|
| `toss-secret-key` · `toss-client-key` | 토스 결제 테스트 키 | 토스페이먼츠 개발자센터(각자 테스트 키) 또는 팀에서 쓰던 값 | 필수 |
| `kakao-rest-api-key` | 카카오 REST(주소 → 좌표, 배송 가능 지역) | 그 키를 발급한 카카오 앱 주인 | 필수 |
| `kakao-mobility-rest-api-key` | 카카오모빌리티(배송 경로) | 앱 주인 | 필수 |
| `kakao-admin-key.txt` | 고객 카카오 앱 Admin 키(탈퇴 때 연결 끊기) | 고객 카카오 앱 주인 | 필수 |
| `kakao-rider-admin-key.txt` | 라이더 카카오 앱 Admin 키 | 라이더 카카오 앱 주인 | 필수 |
| `octomo-api-key.txt` | 문자 인증(옥토모) | 팀에서 쓰던 값을 가진 사람 | 필수 |
| `fcm-customer-service-account.json` · `fcm-rider-service-account.json` | Firebase 알림 서버 키 | **내 Firebase 프로젝트**에서 직접 발급([03](03-social-login-requests.md) §2) | 필수 |
| `duckdns-token` | DuckDNS 토큰 | **내 DuckDNS 계정**([01](01-vm-domain-https.md) §1) | 필수 |
| `naver-customer-client-secret` · `naver-rider-client-secret` | 네이버 로그인 Client Secret | 각 네이버 앱 주인 | 선택(없으면 네이버 로그인만 안 됨) |
| `kakao-sim-js-key` · `kakao-sim-rest-key` | 라이더 시뮬레이터 카카오 지도(JS 키)·길찾기(REST 키) | 시뮬레이션 카카오 앱 주인 | 선택(없으면 대체 지도·백엔드 모빌리티 키) |
| `rag-db-embedding-password` · `rag-docs-github-token` · `rag-docs-webhook-secret` · `rag-docs-smee-url` | RAG 문서 파이프라인 | 쓰는 사람만 | 선택 |

**메모장으로 만들 때 주의**
- 메모장은 저장할 때 **`.txt` 를 붙여요**. 표에 `.txt` 가 없는 이름이면 저장 창에서 **파일 형식 = 모든 파일(*.*)** 로 바꾸고 저장해요. 이미 붙었으면 `mv duckdns-token.txt duckdns-token`.
  - `.txt` 가 붙은 채 pack 하면 필수 파일은 "원본에 없거나 빈 파일 … 중단" 이 나오고, 선택 파일은 **조용히 빠져요**.
- 붙여 넣고 **Ctrl+S** 했는지 확인해요. 0바이트 파일이 생기기 쉬워요.
- 값 앞뒤 공백·줄바꿈은 스크립트가 지워요.

🤖 확인(값은 안 보이고 이름과 글자 수만):
```bash
cd /c/development/pmart-project/.pmart-vault/keys && for f in *; do printf '%-40s %s자\n' "$f" "$(tr -d '\r\n ' < "$f" | wc -c)"; done
```

## 3. 🙋 pack — 암호 묶음 만들기 (노트북 Git Bash)
```bash
cd /c/development/pmart-project/pmart-native
bash launcher/native-secrets.sh pack ../.pmart-vault/keys ../.pmart-vault/pmart-native-secrets.enc
```
- **묶음 암호를 두 번** 물어요(화면에 안 보여요). **12자 이상**이에요.
- 이 암호를 잊으면 묶음을 못 열어요. 비밀번호 관리자 등에 따로 적어 두고, 채팅·문서에는 적지 않아요.
- 같은 이름의 `.enc` 가 있으면 묻지 않고 새것으로 바꿔요.
- 끝에 **묶은 파일 이름 목록**이 찍혀요. 넣은 선택 파일이 목록에 없으면 이름에 `.txt` 가 붙었거나 빈 파일이에요.

## 4. 🙋 내 구글 드라이브에 올리기 (처음 한 번)
1. drive.google.com(**내 계정**) → 새로 만들기 → 파일 업로드 → `pmart-native-secrets.enc`.
2. 파일 오른쪽 클릭 → **공유** → 일반 액세스 = **링크가 있는 모든 사용자**, 역할 **뷰어** → **링크 복사**.
   - 링크만으로는 못 열지만, 그래도 공개된 곳에 올리지 않아요.

## 5. VM 에서 받기 (처음 한 번)
🙋 링크와 암호는 숨김 입력이라 사용자가 직접 넣어요. 노트북 Git Bash:
```bash
cd /c/development/pmart-project/pmart-native && ops/run-vm.sh ssh
```
VM 안에서:
```bash
cd ~/pmart/pmart-native/launcher
./0-keys-save.sh        # 🙋 링크(§4) 붙여 넣기 → 묶음 암호. 실제로 내려받아 풀어 본 뒤 맞으면 저장
```
그다음은 🤖 Claude 가 해요:
```bash
cd ~/pmart/pmart-native/launcher
./1-keys-fetch.sh       # 묶음을 받아 ~/pmart/pmart-keys/ 를 채움
./2-up.sh setup,backoffice,mfc,mail,cdc    # 처음이면 Vault init 도 여기서 저절로 (부록 참고)
```
- 링크·암호는 `~/pmart/.pmart-vault/native-secrets-url`·`-pass`(본인만 읽기)에 저장돼서, 다음부터 `1-keys-fetch.sh` 가 묻지 않아요.
- `0-keys-save.sh` 에서 **Permission denied**(`~/pmart/.pmart-vault/native-secrets-url`): 폴더가 root 소유예요. `sudo chown "$USER:$USER" ~/pmart/.pmart-vault` 후 다시 해요. 폴더만 바꾸고 안의 Vault 키 파일 권한은 건드리지 않아요.

## 6. 키를 바꾸거나 새 키를 추가할 때
1. 🙋 노트북 키 폴더의 파일을 고치거나 추가해요(§2 주의).
2. 🙋 **같은 암호로** 다시 pack 해요(§3).
3. 🙋 드라이브에서 기존 파일 오른쪽 클릭 → **파일 정보 → 버전 관리 → 새 버전 업로드** → 새 `.enc`.
   새 파일로 올리면 링크가 바뀌어요. 그러면 VM 에서 `0-keys-save.sh` 를 다시 해야 해요.
4. 🤖 VM:
   ```bash
   cd ~/pmart/pmart-native/launcher
   # 1-keys-fetch 는 "이미 있는데 내용이 다른 파일" 은 덮어쓰지 않아요 → 값을 바꾼 파일은 먼저 지워요 (새로 추가한 파일은 그냥 받아져요)
   rm ~/pmart/pmart-keys/<바뀐 파일 이름>
   ./1-keys-fetch.sh                 # "받음: 새로 N개 · 이미 같음 M개"
   ./2-up.sh <지금 쓰는 묶음들>        # Vault 다시 채움
   docker restart pmart-home-<그 키를 쓰는 앱>-1   # 앱은 시작할 때만 설정을 읽어요
   ```

## 7. 확인과 문제 해결
| 확인 | 명령(VM) | 정상 |
|---|---|---|
| 묶음이 열리나(키 폴더 안 건드림) | `t=$(mktemp -d); bash ~/pmart/pmart-native/launcher/native-secrets.sh fetch "$t/k"; ls "$t/k" \| wc -l` | 파일 수가 노트북 키 폴더와 같음 |
| Vault 에 채워졌나 | `docker logs pmart-home-vault-setup-1 2>&1 \| tail -1` | `채운 필드:` 에 필요한 이름 |
| 앱이 새 값을 읽었나 | `docker logs --since 5m pmart-home-<앱>-1 2>&1 \| grep Started` | 바꾼 뒤 시각 |
- `native-secrets.sh fetch` 를 launcher 밖에서 직접 부를 때는 앞에 `PMART_NATIVE_URL_FILE=~/pmart/.pmart-vault/native-secrets-url PMART_NATIVE_PASS_FILE=~/pmart/.pmart-vault/native-secrets-pass` 를 붙여요.
- pack 때 "원본에 없거나 빈 파일 … 중단" → §2 주의(`.txt`, 0바이트).

## 8. 하지 말 것
- 키 값·묶음 암호·드라이브 링크를 채팅·Git·문서·명령 인자에 쓰지 않아요(파일로만).
- 다른 사람의 묶음·암호를 받아 쓰지 않아요. 공용 앱 키(카카오·네이버)는 **값만** 앱 주인에게 받아 내 묶음에 넣어요.
- VM 의 `~/pmart/.pmart-vault` 안 unseal 키·root 토큰을 복사해 나르지 않아요.
- `docker compose down -v`(볼륨 삭제)는 Vault·DB 데이터를 지워요. 쓰지 않아요(`down` 만).
- 구글 드라이브 데스크톱 앱(폴더 자동 동기화)은 쓰지 않아요. ① 리눅스(VM)용이 없고 ② 키가 **평문**으로 올라가고 ③ 파일이 바뀌어도 Vault 다시 채우기·앱 재시작은 어차피 필요해요.

---

## 부록. Vault 는 어떻게 돌아가나 (손댈 것 없음)
- Vault 는 compose 컨테이너 하나예요(`runtime/infra.yml` `vault`).
- 처음 `2-up.sh` 때 `vault-setup` 이 **init** 해요(unseal 키 3개 중 2개 필요). 결과는 VM 의 `~/pmart/.pmart-vault/`(Git 밖)에 남아요:
  `unseal-keys`·`root-token`·`init.json`·`config-server/`(AppRole)·`rider-auth/`(로컬 라이더 토큰 서명키)·`sim-secrets/`.
  **이 폴더는 VM 밖으로 내보내거나 지우지 않아요.** 지우면 Vault 데이터를 못 열어서 처음부터 다시 init 해야 해요.
- `2-up.sh` 할 때마다: unseal → 정책·AppRole 확인 → **키 폴더 값을 Vault `config/<앱>,home` 에 다시 채움**(`runtime/vault-home/vault-setup.sh` 의 `seed` 줄 — 어느 키 파일이 어느 앱의 어느 설정이 되는지 여기 있어요). 로그 마지막 줄 `[vault] unsealed, 채운 필드: …` 에 **이름**만 나와요(값 없음).
- 공개값(구글·카카오·네이버 Client ID, 네이버 콜백 주소)도 Vault 로 들어가요. `runtime/.env` 와 `vault-setup.sh` 기본값에서 와요([03](03-social-login-requests.md)).
- 같은 설정이 여러 곳에 있으면 **Vault 가 이겨요**(config-server 순서: config-ollama → 설정 저장소 → config-home, 그 위에 Vault).
- 관련 파일: `launcher/native-secrets.sh`(pack·fetch·save 본체, 묶을 파일 목록 `FILES`), `launcher/0-keys-save.sh`, `launcher/1-keys-fetch.sh`, `runtime/vault-home/vault-setup.sh`.
