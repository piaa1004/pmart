<div align="center">

<sub><a href="../README2.md">PMart</a> · 가상 현장 시뮬레이터</sub>

# 🛵 PMart Rider Simulation

**카카오 지도 위에서 가상 라이더가 실제 배송 API 로 달립니다**

<a href="../README2.md"><img src="https://img.shields.io/badge/PMart_%EC%86%8C%EA%B0%9C-7C5CFF?style=for-the-badge&logo=github&logoColor=white" alt="PMart 소개"></a> <a href="../pmart-backend"><img src="https://img.shields.io/badge/%EB%B0%B1%EC%97%94%EB%93%9C-2B3150?style=for-the-badge&logo=springboot&logoColor=white" alt="백엔드"></a> <a href="../pmart-clients"><img src="https://img.shields.io/badge/%EC%95%B1%C2%B7%EC%9B%B9-2B3150?style=for-the-badge&logo=flutter&logoColor=white" alt="앱·웹"></a> <a href="../pmart-mfc-simulation"><img src="https://img.shields.io/badge/MFC_%EC%8B%9C%EB%AE%AC%EB%A0%88%EC%9D%B4%ED%84%B0-2B3150?style=for-the-badge&logo=threedotjs&logoColor=white" alt="MFC 시뮬레이터"></a>

<img src="docs/images/readme/tech-stack.png" width="820" alt="아키텍처 — 기술 스택">

<br>

<img src="docs/images/readme/rider-hero.webp" width="800" alt="라이더 관제 화면과 라이더 앱">

</div>

<br>

## ✨ 무엇을 하나요

<table>
<tr>
<td width="33%" valign="top">

### 🗺️ 실시간 관제
카카오 지도 위에 라이더 위치·배송 상태를 그립니다. 라이더 백오피스 관제 화면과 같은 구성입니다.

</td>
<td width="33%" valign="top">

### 🤖 가상 라이더
여러 라이더가 라이더 앱처럼 API 를 불러 제안 수락부터 전달 완료까지 스스로 움직입니다.

</td>
<td width="33%" valign="top">

### 🔌 실서버 연결
MOCK 으로 혼자 돌거나, 게이트웨이에 붙어 실제 PDA 배차 요청으로 생긴 배송을 처리합니다.

</td>
</tr>
</table>

## 🔄 배송 한 건의 흐름

<div align="center">

**MFC 배차 요청** &nbsp;➜&nbsp; **제안 수락** &nbsp;➜&nbsp; **MFC 이동** &nbsp;➜&nbsp; **QR 인계** &nbsp;➜&nbsp; **고객 이동** &nbsp;➜&nbsp; **전달 완료**

<br>

<img src="docs/images/readme/rider-flow.webp" width="720" alt="라이더 앱 QR 픽업, 고객 앱 실시간 위치, 배달 완료">

</div>

> [!TIP]
> 누구에게 배달을 맡길지는 **서버가 정하고**, 시뮬레이터는 **라이더 역할만** 합니다.<br>
> 픽업 · 배달 완료도 마음대로 정하지 않습니다.<br>
> MFC 가 넘겨줬다고 확인해야 픽업, 사진을 찍고 완료를 눌러야 배달 완료입니다.

## 🗺️ 카카오 API 를 이렇게 씁니다

| API | 쓰는 곳 |
|---|---|
| **카카오맵 JavaScript SDK** | 지도 위에 MFC · 라이더 · 고객 핀과 이동 경로를 그림 |
| **카카오모빌리티 길찾기** | 라이더가 직선이 아니라 **실제 도로를 따라** 달리게 함 |
| **카카오 로컬 주소 검색** | 잘못 배송돼 다시 보낼 때, 고객 주소로 도착 위치를 찾음 |

- 🔑 REST 키는 **개발 서버에만** 두고 브라우저로 보내지 않습니다. 백엔드와도 키를 나눠 쓰지 않습니다.
- 💾 같은 출발 · 도착 경로는 저장해 두고 다시 쓰며, **하루 호출 수에 상한**을 둡니다.
- 🔒 주소 검색에는 도로명 주소만 보내고, 주소 · 좌표는 로그에 남기지 않습니다.
- 🧭 키가 없거나 호출이 막혀도 멈추지 않고 직선 경로 · 좌표 평면으로 계속 돕니다.

## 🚀 실행해 보기

Node.js 가 있으면 서버 없이 바로 띄울 수 있습니다.

```bash
npm install
npm run dev        # 브라우저에서 http://localhost:5181
```

| 명령 | 하는 일 |
|---|---|
| `npm test` | 테스트 실행 |
| `PMART_GATEWAY=http://<서버>:8080 npm run dev` | 실제 PMart 서버에 붙여서 실행 |

> [!NOTE]
> **카카오 지도를 띄우려면** 카카오 개발자 콘솔에서 JavaScript 키를 받아 주세요.<br>
> `.env.local` 에 `VITE_KAKAO_JS_KEY=<키>` 로 넣고, 플랫폼(Web)에 `http://localhost:5181` 을 등록합니다.<br>
> 키가 없으면 지도 대신 좌표 평면으로 돕니다.

## ⚙️ 두 가지 모드

| | 🧪 혼자 돌리기 (기본) | 🔌 실제 서버에 붙이기 |
|---|---|---|
| **서버** | 필요 없음 — 브라우저 안에서 서버를 흉내 | PMart 백엔드 (게이트웨이) |
| **배송** | 시뮬레이터가 주문 · 배차 요청까지 직접 만듦 | 실제 MFC(또는 MFC 시뮬레이터)가 요청한 배송만 처리 |
| **필요한 것** | 없음 | 사내 서버 접속용 비밀 파일 (Git 에 없음) |

## 📂 코드 구조

```
src/domain/    서버 API 규격 사본
src/backend/   서버와 대화하는 부분 (mock: 서버 흉내 / http: 실제 서버)
src/sim/       가상 라이더 — 제안 수락부터 배달 완료까지 순서대로 움직임
src/render/    지도 화면 (카카오맵 / 좌표 평면)
src/app/       화면 갱신 · 진행 타이머
src/ui/        관제 패널 · 목록 · 상세
server/        개발 서버 플러그인 (시험 라이더 로그인 · 경로 · 주소 검색)
test/          테스트 (Vitest)
```

## 📑 설계 · 개발 기록

| 문서 | 볼 수 있는 것 |
|---|---|
| [시뮬레이터 설계](docs/design.md) | 서버와 연결하는 방식, 라이더가 움직이는 순서 |
| [백엔드 협업 요청서](docs/backend-requests.md) | 서버에 필요한 것들 |
| [MFC 시뮬레이터 연동 요청](docs/mfc-simulator-requests.md) | 두 시뮬레이터를 잇기 위해 주고받은 것 |
| [작업 일지](docs/worklog/README.md) | 날마다 무엇을 만들고 어떻게 검증했는지 |

<details>
<summary><b>📜 예전 README 에서 옮긴 내용</b> — 새로 꾸미며 본문에서 뺀 자세한 설명</summary>

<br>

MFC 에서 점원이 배차를 요청하면, 가상 라이더 여러 명이 백엔드 배송 서비스를 라이더 앱처럼 불러 **제안 수락 → MFC 이동 → QR 인계 → 고객 이동 → 전달 완료**를 수행하고, 그 모습을 카카오 지도 위에 그린다(라이더 마커는 입체처럼 꾸밈).
짝 프로젝트 [`../pmart-mfc-simulation`](../pmart-mfc-simulation)(MFC 안 3D)과는 직접 연결하지 않고 백엔드 사건으로 이어진다.

> 상태(2026-11-16): **P2** — MOCK(가상 라이더 운행) + 실서버 읽기(`http://localhost:5181/?mode=http` — 배송·배차 상태, 시뮬레이터 라이더 위치). 실서버 쓰기(가상 라이더 운행)는 P3. 다음 작업은 `docs/worklog/` 최신 일지의 "다음에 할 일".

#### 문서 (더)

| 문서 | 내용 |
|---|---|
| [CLAUDE.md](CLAUDE.md) | 작업 규칙, 다른 PC 에서 시작하는 순서 |
| [docs/backend-handoff.md](docs/backend-handoff.md) | 백엔드에서 무엇을 어디서 읽는지 |

#### 스택

Vite 6 + TypeScript 5 + React 19 + Vitest — `pmart-mfc-simulation` 과 같다. 지도는 카카오맵 웹 JS SDK(지도 화면에는 react-three-fiber 를 쓰지 않음).

#### 실행 메모

- 카카오 지도 JavaScript 키는 Flutter 앱의 네이티브 앱 키와 다른 키다.
- 실서버 모드에는 LAN 비밀 파일(`../pmart-backend/deploy/lan/.secrets/`, Git 아님)이 필요하다 — `PMART_SECRETS_DIR` 로 바꿀 수 있다.

</details>
