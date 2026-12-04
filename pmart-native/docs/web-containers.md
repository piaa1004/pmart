# 백오피스 웹 컨테이너 (2026-12-01 작성, 2026-12-02 GCP VM 으로 다시 씀)

pmart-clients 의 백오피스 웹 5개(`web/backoffice`·`hr-`·`mfc-`·`rider-`·`cdc-backoffice`)를 빌드한 정적 파일 + **nginx 한 컨테이너**로 띄운다. Swagger UI(api-docs)도 같은 컨테이너다.
- 결정: 사용자 2026-12-01 "웹도 컨테이너로", 2026-12-02 **"nginx 를 프록시로 쓰지 않는다"** — nginx 는 정적 파일만 주고, CORS 는 api-gateway 가 처리한다. 클라이언트 코드는 고치지 않는다(pmart-clients 는 읽기만).
- 상태: 설정·Dockerfile·빌드 스크립트 작성, nginx 설정은 이 PC 에서 `nginx -t`·정적 응답·자리 바꾸기 확인(2026-12-02). **새 이미지 빌드·VM 기동 시험은 아직**(빌드 VM — 사용자 지시 후).

## 1. 방식
| | 내용 |
|---|---|
| 형태 | `npm run build`(mode production) 결과 + nginx:1.29-alpine. LAN 배포(`deploy/lan/backoffice/nginx.conf`)와 같은 형태·같은 보안 헤더 |
| 포트 | **443 backoffice · 8444 hr · 8445 mfc · 8446 rider · 8447 cdc · 8090 Swagger UI** — LAN 과 같은 배치. 앱마다 다른 출처라 localStorage·쿠키가 섞이지 않는다 |
| TLS | VM 서버 인증서(`runtime/tls/tls.sh issue` → `/etc/pmart-tls`). 직원 refresh 쿠키가 `Secure`·`SameSite=Strict` 라 HTTPS 여야 로그인이 이어진다 |
| API | **브라우저가 게이트웨이 `https://<IP>:8443/api/v1` 을 직접 부른다**(다른 출처 → CORS). 앱 코드가 이미 읽는 빌드 값 `VITE_PMART_API_BASE` 로 넣는다 |
| CORS | 게이트웨이 `runtime/config-home/api-gateway-home.yml` — 허용 출처 = 위 5개 + Swagger(8090), 쿠키 허용 = 5개 백오피스 |
| IP | 이미지에는 자리 `__PMART_PUBLIC_HOST__` 로 넣고(`VITE_PMART_API_BASE=https://__PMART_PUBLIC_HOST__:8443/api/v1`), nginx 가 JS 를 내줄 때 접속 호스트(`$host`)로 바꾼다(`webs/pmart/host.conf`, sub_filter). **IP 가 바뀌어도 이미지를 다시 빌드하지 않는다.** CSP `connect-src`·`img-src` 도 `https://$host:8443` |
| Swagger | swagger-ui-dist 5.17.14(LAN api-docs 와 같은 판) + 명세 `runtime/api-docs`(백엔드 고정 커밋의 contracts/openapi — `sync-runtime.sh`, servers 의 게이트웨이 주소도 같은 자리) |

- API 타입(`src/api/generated`, Git 밖)은 이미지 빌드 때 만든다 — 계약은 **백엔드 고정 커밋**(`runtime/versions.env` BACKEND_SHA). rider-backoffice 는 `copy-generated.mjs` 단계가 더 있다.
- 카카오 지도 키(`VITE_KAKAO_JS_KEY`)는 넣지 않는다 — 공개 이미지에 키가 굳는다. 없으면 라이더 관제가 표로 보인다.
- 빌드는 결과물에 자리 `__PMART_PUBLIC_HOST__` 가 없으면 실패한다(앱이 `VITE_PMART_API_BASE` 를 안 읽게 바뀐 경우를 잡는다).

## 2. 파일
| 파일 | 내용 |
|---|---|
| `webs/Dockerfile` | 빌드(node:22-slim — npm ci, gen:api, 5개 build, `VITE_PMART_API_BASE` 자리) + swagger-ui-dist → nginx:1.29-alpine |
| `webs/default.conf` | 443·8444~8447 → 앱 폴더(map), SPA(index.html), `/assets/` 장기 캐시, CSP 등 보안 헤더. 8090 Swagger UI. **`/api` 중계 없음** |
| `webs/pmart/` | `tls.conf`(인증서) · `host.conf`(자리 → `$host`) · `headers.conf`(보안 헤더) |
| `webs/swagger-initializer.js` | Swagger UI 설정(`/specs/swagger-config.json`) |
| `scripts/web-build.sh` | pmart-clients HEAD + 백엔드 고정 커밋 계약으로 빌드. 태그 `<clients 7>-b<백엔드 7>-w<webs 해시>`(`runtime/images.env` 의 `web`) |
| `runtime/infra.yml` | 서비스 `web`(profile `web`) — 인증서·`runtime/api-docs` 를 붙인다 |
| `launcher/7-web.sh` | `up`·`down`·`status` |

## 3. 켜기 (VM)
```bash
cd ~/pmart/pmart-native/launcher
./2-compose.sh backoffice   # 화면이 부를 서비스
./7-web.sh up               # → https://<IP> 등
# compose 파일로: (runtime) docker compose -f compose.web.yml up -d   (--remove-orphans 없이)
```
| 화면 | 같이 켤 묶음 |
|---|---|
| backoffice(승인·사건·감사) | `backoffice` (+ 상품·가격 화면은 `setup`) |
| hr-backoffice(인사) | `backoffice` (+ 계정 발급 메일은 `mail`) |
| mfc-backoffice | `mfc` |
| rider-backoffice | `delivery` + `backoffice` |
| cdc-backoffice | `cdc` |

## 4. 확인 (2026-12-02, 이 PC — 임시 인증서·빈 화면 파일로)
- `nginx -t` 통과.
- `https://localhost/assets/app.js`(Host 34.1.2.3) → 자리가 `https://34.1.2.3:8443/api/v1` 로 바뀌어 나감.
- `https://localhost:8444/some/route` → hr 앱 index.html(SPA).
- `https://localhost/api/v1/x` → index.html(200) — **게이트웨이로 넘기지 않는다**.
- CSP 에 `connect-src … https://34.1.2.3:8443`. Swagger 명세 `servers` 도 `https://34.1.2.3:8443/…`.
- 안 한 것: 실제 웹 이미지 빌드, VM 에서 브라우저 직원 로그인·CORS 사전 요청(`curl -X OPTIONS -H 'Origin: https://<IP>:8445' https://<IP>:8443/api/v1/...`).

## 기록
- 2026-12-01~02(32GB PC): 5173~5177 포트, nginx 가 `/api` 를 게이트웨이로 넘기고 Origin 을 지웠다(그때 기동 시험 — 이미지 `f8b244c-b4b03ac0`). 2026-12-02 사용자가 nginx 프록시를 반대해 VM 판에서 없앴다.
