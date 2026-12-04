# 로컬(네이티브) 비밀 — 구글 드라이브 링크로 받기

- 상태: 2026-11-29. **PC 6 에서는 아직 실행해 보지 않았다.** PC 1 에서는 실제 드라이브 링크로 받기 성공(12개가 원본과 같음 — PC1 백엔드 쪽 확인).
- 정본: pmart-backend `deploy/vault/native-secrets.sh`, `docs/vault/native-secrets-usage.md`(백엔드 `b539d0699` 에 들어옴, 2026-11-29 `5778503c` 에서 읽음). 이 문서는 받는 PC 쪽 쓰는 법이다. 다르면 백엔드 정본을 따른다.
- **링크·암호·값은 문서·일지·Git·세션 메시지·Claude 대화에 남기지 않는다.**

## 1. 무엇인가
PC 1 이 비밀 파일 12개를 **암호화한 묶음 하나**(`pmart-native-secrets.enc`)로 만들어 구글 드라이브에 올리고, 받는 PC 가 **링크 + 암호**로 받아 `SECRETS_DIR` 에 푼다. 푼 파일은 평문이고, `runtime/up.sh` 가 지금처럼 읽는다.

- **처음 한 번 받고, 값이 바뀌면 다시 받는다.** 켤 때마다 받는 것이 아니다.
- 이미지 빌드에는 필요 없다. **실행할 때** 필요하다(이미지에 넣지 않는다).
- 네이티브 Vault 를 만들면 이 받은 파일을 원본으로 쓰는 것을 생각 중이다(**결정 전**, `docs/vault.md` §3).

## 2. 묶음에 든 것(12개)
| 파일 | 용도 | 지금 `up.sh` 가 읽나 |
|---|---|---|
| `toss-secret-key`, `toss-client-key` | 토스 결제(테스트) | 읽음 |
| `kakao-rest-api-key`, `kakao-mobility-rest-api-key` | 카카오 주소·경로 | 읽음 |
| `kakao-admin-key.txt`, `kakao-rider-admin-key.txt` | 카카오 Admin | 읽음 |
| `octomo-api-key.txt` | 휴대폰 번호 확인 | 읽음 |
| `pmart-123-firebase-adminsdk-*.json` | 푸시(FCM) | 읽음 |
| `rag-db-embedding-password`, `rag-docs-github-token`, `rag-docs-webhook-secret`, `rag-docs-smee-url` | RAG | **안 읽음**(새 RAG 4개는 로컬에 아직 없음) |

**들어 있지 않은 것**: LAN 전용 비밀(DB 비밀번호·서명키·인증서 등), `appconfig-bundle`, Vault 키·토큰, 앱 파일(`customer.env`·`google-services.json`·`rider.env`·`debug.keystore` — `docs/archive/pc6-setup.md` §5-1 대로 따로 옮긴다).

## 3. 받기
필요한 것: Git Bash(`bash`·`openssl`·`curl`·`tar`·`sha256sum`)와 스크립트 파일 하나.
- 스크립트 위치: pmart-backend 를 pull 했으면 `deploy/vault/native-secrets.sh`. PC 6 에는 `D:\pmart-keys\native-secrets.sh` 사본도 있다(2026-11-29 커밋본과 같음).
- **따로 연 Git Bash 창에서 사용자가 직접 실행한다.** 링크·암호를 터미널에서 숨김 입력받으므로 Claude 세션의 `!` 로는 실행하지 않는다.

```bash
bash ~/pmart/pmart-backend/deploy/vault/native-secrets.sh fetch ~/pmart/pmart-keys   # VM(2026-12-02~). 보통은 launcher/1-keys-fetch.sh 가 부른다
```
1. `구글 드라이브 파일 링크` — `.enc` **파일**의 링크(공유 "링크가 있는 모든 사용자 — 뷰어"). 폴더 링크는 안 된다.
2. `묶음 암호` — 묶음을 만들 때 정한 암호(링크와 다른 곳에 보관).

성공하면 `받음: 새로 N개 · 이미 같음 M개 → <폴더>`.
- 이미 있는데 **내용이 다른** 파일은 덮어쓰지 않고 이름만 알려 준다(지우고 다시 받으면 바뀐다).
- 받은 뒤: VM 기본 키 폴더는 `~/pmart/pmart-keys`(`runtime/.env` 의 `SECRETS_DIR` 기본값 `../../pmart-keys`) — 다른 곳이면 `SECRETS_DIR=<받은 폴더>`. (PC 6 기록: `D:/pmart-keys`)

## 4. PC 6 에서 받기 시험만 할 때
`D:\pmart-keys` 에는 이미 같은 파일이 있으므로 **빈 폴더**로 받고, 확인 뒤 **반드시 지운다**(평문).
```bash
bash /d/pmart-keys/native-secrets.sh fetch /d/fetch-test
cd /d/fetch-test && for f in *; do cmp -s "$f" "/d/pmart-keys/$f" && echo "같음 $f" || echo "다름 $f"; done   # 값은 출력되지 않는다
cd /d && rm -rf /d/fetch-test
```

## 5. 값이 바뀌면
PC 1 에서 다시 `pack` → 드라이브의 **같은 파일에 새 버전**으로 올림(링크 유지) → 받는 PC 에서 바뀐 파일을 지우고 `fetch`.
묶음 만들기(PC 1 쪽)는 백엔드 정본 §1·§2.

## 6. 안 될 때
| 메시지 | 원인 |
|---|---|
| `폴더 링크다` | 파일을 우클릭해 링크를 복사한다(`/file/d/`) |
| `구글 드라이브 링크가 아니다` | `https://drive.google.com/` 으로 시작하는 링크가 아님 |
| `내려받기 실패` | 인터넷·공유 설정 |
| `받은 것이 묶음 파일이 아니다` | 공유가 "제한됨"이라 로그인 화면이 받아짐 |
| `풀 수 없다` | 암호가 틀렸거나 파일이 깨짐(편집기에서 저장 등) |
| `해시 대조 실패` | 묶음이 깨짐 — 아무것도 저장되지 않음 |
