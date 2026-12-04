<div align="center">

<sub><a href="../README2.md">PMart</a> · 가상 현장 시뮬레이터</sub>

# 📦 PMart MFC Simulation

**도심 MFC 한 곳을 3D 로 짓고, 작업자 · 라이더가 실제 서버 API 로 움직입니다**

<a href="../README2.md"><img src="https://img.shields.io/badge/PMart_%EC%86%8C%EA%B0%9C-7C5CFF?style=for-the-badge&logo=github&logoColor=white" alt="PMart 소개"></a> <a href="../pmart-backend"><img src="https://img.shields.io/badge/%EB%B0%B1%EC%97%94%EB%93%9C-2B3150?style=for-the-badge&logo=springboot&logoColor=white" alt="백엔드"></a> <a href="../pmart-clients"><img src="https://img.shields.io/badge/%EC%95%B1%C2%B7%EC%9B%B9-2B3150?style=for-the-badge&logo=flutter&logoColor=white" alt="앱·웹"></a> <a href="../pmart-cdc-simulation"><img src="https://img.shields.io/badge/DC_%EC%8B%9C%EB%AE%AC%EB%A0%88%EC%9D%B4%ED%84%B0-2B3150?style=for-the-badge&logo=threedotjs&logoColor=white" alt="DC 시뮬레이터"></a> <a href="../pmart-rider-simulation"><img src="https://img.shields.io/badge/%EB%9D%BC%EC%9D%B4%EB%8D%94_%EC%8B%9C%EB%AE%AC%EB%A0%88%EC%9D%B4%ED%84%B0-2B3150?style=for-the-badge&logo=kakaotalk&logoColor=white" alt="라이더 시뮬레이터"></a>

<img src="docs/images/readme/tech-stack.png" width="820" alt="아키텍처 — 기술 스택">

<br>

<img src="docs/images/readme/mfc-hero.webp" width="820" alt="MFC 3D 가상 현장과 MFC 앱 PDA">

</div>

<br>

<p align="center"><img src="docs/images/readme/flow.png" width="820" alt="MFC 출고·입고 흐름"></p>

## 🎬 동작 화면

<div align="center">

**출고 — 실제 PDA 로 피킹하면 3D 현장에 바로 반영**

<img src="docs/images/readme/mfc-pick-sync.webp" width="760" alt="PDA 피킹과 MFC 시뮬레이터">

<br><br>

**입고 — 박스 바코드 스캔 · 검수**

<img src="docs/images/readme/mfc-inbound-sync.webp" width="760" alt="PDA 입고 박스 스캔과 MFC 시뮬레이터">

</div>

## 🏪 어떤 센터인가요

**463평짜리 도심 MFC** 한 곳입니다. 크기와 설비는 PMart 업무 문서에 정한 값을 따랐습니다.

<table>
<tr>
<td width="33%" valign="top">

### 🧊 보관
냉동 · 냉장 · 상온 구역에<br>
**선반 368개**, 상품 **900종**

</td>
<td width="33%" valign="top">

### 📦 포장
**패킹대 4대**(최대 8대)<br>
주문 하나에 피킹 7분 + 포장 4분

</td>
<td width="33%" valign="top">

### 🛵 인계
건물 밖 **출하대기 선반 2개**<br>
라이더는 들어오지 않고 여기서 받음

</td>
</tr>
</table>

바쁜 시간에는 **시간당 40건을 작업자 10명**이 처리한다는 기준으로 돌립니다.<br>
업무 문서에 없는 것(구역 위치 · 통로 배치 · 상품 이름)은 시뮬레이터가 정한 가정값입니다.

## 🚀 실행해 보기

Node.js 가 있으면 서버 없이 바로 띄울 수 있습니다.

```bash
npm install
npm run dev        # 브라우저에서 http://localhost:5180
```

| 명령 | 하는 일 |
|---|---|
| `npm test` | 테스트 — 재고 규칙 검사와 화면 없이 2시간 운영 돌려 보기 |
| `npm run typecheck` | 타입 검사 |
| `npm run build` | 배포용 빌드 (`dist/`) |
| `PMART_GATEWAY=http://<서버>:8080 npm run dev` | 실제 PMart 서버에 붙여서 실행 |

## ⚙️ 두 가지 모드

| | 🧪 혼자 돌리기 (기본) | 🔌 실제 서버에 붙이기 |
|---|---|---|
| **서버** | 필요 없음 — 브라우저 안에서 서버를 흉내 | PMart 백엔드 (게이트웨이) |
| **주문 · 배차** | 시뮬레이터가 주문을 만들고 라이더도 배정 | 실제 서버가 처리 |
| **언제 쓰나** | 화면 구경 · 개발 · 운영 조건 실험 | 실제 PDA 작업을 3D 로 보기 (위 동작 화면) |

## 🖥️ 화면 구성

<p align="center"><img src="docs/images/readme/screen.png" width="820" alt="MFC 시뮬레이터 화면 구성 — 센터·모드, 구역 버튼, 운영 조건, 3D 현장, 작업 상태판, 작업자 클릭"></p>

## 📦 재고는 이렇게 셉니다

서버의 재고 규칙을 그대로 따릅니다.

- **집고 포장하는 동안**에는 재고가 줄지 않습니다. 아직 센터 안에 있으니까요.
- **라이더에게 넘기는 순간** 재고가 줄어듭니다.
- **선반에 상품이 없으면(결품)** 팔 수 있는 수량만 줄이고, 없어진 상품은 따로 추적합니다.
- **입고 · 보충**으로 상품이 칸 사이를 옮겨도 센터 전체 재고는 그대로입니다.

## 📂 코드 구조

```
src/domain/    업무 규칙 · 센터 도면 · 걸어 다닐 길 찾기
src/backend/   서버와 대화하는 부분 (mock: 서버 흉내 / http: 실제 서버)
src/sim/       시뮬레이션 엔진 — 시계 · 주문 · 작업 배정 · 작업자 · 라이더 · 입고
src/render/    3D 화면 (Three.js)
src/ui/        패널 · PDA 화면 · 로그
test/          테스트 (Vitest)
```

## 📑 설계 · 개발 기록

| 문서 | 볼 수 있는 것 |
|---|---|
| [OR-Tools 작업자 배정](docs/OR-Tools_개념과_바로픽_작업자배정_적용.md) | 최적화로 작업자에게 일을 나누는 방법 |
| [백엔드 협업 요청서](docs/backend-requests.md) | 서버에 필요한 것과 시뮬레이터가 정한 값 |
| [작업 일지](docs/worklog/) | 날마다 무엇을 만들고 어떻게 검증했는지 |

<details>
<summary><b>📜 예전 README 에서 옮긴 내용</b> — 새로 꾸미며 본문에서 뺀 자세한 설명</summary>

<br>

#### 두 흐름 (자세히)

- **출고**: 작업자가 피킹 → 패킹 → 외부 출하대기 랙 적재를 하고, 라이더가 QR 스캔으로 인계받는다.
- **입고**: 입고 차량 도착 → 하차·검수 → 수령 등록(TIN) → 적치(피킹 칸, 남는 수량은 보충재고 팔레트) → 칸이 최소량 이하가 되면 보충재고에서 칸으로 보충(MOV).

현장 행동은 모두 [`pmart-backend/contracts/openapi/mfc-fulfillment-service.yaml`](../pmart-backend/contracts/openapi/mfc-fulfillment-service.yaml) 의 API 호출로 표현한다. 그래서 백엔드 이행 기능이 구현되면 같은 흐름이 실서버를 상대로 돈다.

`npm test` 는 계약 의미(fence·멱등·결품·재고 불변식)와 화면 없는 2시간 운영을 시험한다. 실서버 모드의 게이트웨이 주소는 `PMART_GATEWAY` 로 바꾼다(예전 기본값 `http://D603-16:8080` — 학원 LAN).

#### 화면 (자세히)

- **위**: 시계, 배속(일시정지~120×), 구역 버튼(전체/냉동 A/냉장 B/상온 C~H/입고창고/입고·검수/패킹/출하대기), 벽 숨김. 구역 바닥을 클릭해도 그 구역으로 확대된다. 확대하면 그 구역 카드(랙·칸·SKU 수, 선반 충족률, 보충 필요 칸)가 뜬다.
- **랙**: 칸마다 실제 선반 수량만큼 상품 박스가 쌓인다. 피킹하면 앞줄부터 빠지고, 적치·보충하면 다시 찬다. 칸을 클릭하면 통로 안 시점으로 붙고 로케이션 카드(선반/칸 한도/최소, 보충재고, 미적치, H/E/R/A)가 뜬다.
- **로케이션 번호**: 랙 위 노란 번호판(그룹-랙, 예 `C01-03`)은 늘 보이고, 가까이 확대하면 선반 빔 앞면에 칸 번호(예 `C01-03-205`)가 붙는다. 위쪽 "번호 / 랙만 / 끔"으로 바꾼다. 칸 정면 보기는 맞은편 랙을 근접 클리핑으로 잘라 보여 준다.
- **보충재고 팔레트**: 입고창고(상온, 24자리)와 저온실 안쪽(AR·BR)에 있다. 박스 더미 높이가 보충재고 수량을 따른다.
- **왼쪽**: 운영 조건(시간당 주문, 작업자 수, 가동 패킹대 1~8, 결품률, 피킹 순서 — 실행 중에 바꿀 수 있다), 실서버 연결 점검.
- **오른쪽**: 지표(접수→출하준비 평균·p90, 피킹·패킹대 대기, 가동률 등), 작업 상태판, 로그 탭(API 호출 / 계약 이벤트 / 현장 사건 / 재고 H·E·R·A).
- **작업자 클릭**: PDA 화면과 이동 경로. PDA 화면은 현재·예정 로케이션, 상품, 바코드, 지시수량을 보여 준다(MFC 문서 8-1).

#### 모드 (자세히)

| 모드 | 하는 일 |
|---|---|
| MOCK 백엔드 (기본) | 계약 의미를 브라우저 안에서 흉내 낸다. 주문 유입·재고 예약·작업 배정·라이더 배차처럼 다른 서비스가 하는 일도 시뮬레이터가 대신한다. 이 역할 분담은 [`src/sim/simulation.ts`](src/sim/simulation.ts) 머리 주석에 정리되어 있다. |
| 실서버 | 게이트웨이 `/api/v1` 를 실제로 부른다. 2026-10-31 기준 백엔드 이행 기능(슬라이스 6)이 501이라 연결·인증 점검까지만 됐다. 필요한 백엔드 변경은 [docs/backend-requests.md](docs/backend-requests.md)에 있다. |

#### 근거와 가정

| 구분 | 내용 | 근거 |
|---|---|---|
| 업무 문서 | 면적 463평, 구역별 평수, 랙 규격 2,100×1,250×450mm | [`pmart-backend/docs/business/MFC-business-logic.md`](../pmart-backend/docs/business/MFC-business-logic.md) 1장 |
| 업무 문서 | 랙 계획 수 냉동 105·냉장 125·상온 138 | 같은 문서 1장 |
| 업무 문서 | 패킹대 기본 4대·최대 8대, 1.6×0.8m 상판 | 같은 문서 1장 |
| 업무 문서 | 출하대기 외부 랙 2개, 라이더 내부 출입 없음 | 같은 문서 1장 |
| 업무 문서 | 기준 운영값: 주문당 피킹 7분 + 패킹 4분, 피크 40건/시간에 10명 | 같은 문서 7장(가정) |
| 시뮬 가정 | 구역 위치·문·통로 배치 | 문서에 실측 도면이 없음(7-5) |
| 시뮬 가정 | 로케이션 코드 형식 | 문서 8-2 가설 |
| 시뮬 가정 | SKU 900개와 이름 | 실제 상품 마스터가 아님 |
| 시뮬 가정 | fence 유효시간, 라이더 도착 시간 | [`src/config.ts`](src/config.ts) 에 근거 표기와 함께 모아 둠 |
| 재고 규칙 | 피킹·패킹은 H/E/R를 바꾸지 않고, 인계 때 H·E·R가 같은 사건에서 줄어든다(IV-07, IV-08) | [`src/backend/mock/inventory.ts`](src/backend/mock/inventory.ts) |
| 재고 규칙 | 결품은 H를 그대로 두고 E·R를 줄인 뒤 D로 추적한다(IV-09) | 같은 파일 |
| 재고 규칙 | 위치 축: H = 미적치 + 선반 + 보충재고 + 피킹 + 포장 + D. 적치·보충(MOV)은 H를 바꾸지 않는다(IV-03/04) | 같은 파일 |
| 업무 문서 | 입고 인원 기준 3명, 매일 오전 차량, 보충 산식 floor(min(N,S,V)/u)×u | MFC 10장, IV-04 |

#### 코드 구조 (파일 단위)

```
src/domain/contract.ts        계약 타입 사본 (상태값·필드명 그대로)
src/domain/layout.ts          평면·랙·로케이션·패킹대·출하대기 배치
src/domain/navgrid.ts         보행 격자(0.25m) A* + 경로 다듬기
src/backend/port.ts           FulfillmentPort — 계약 API 1:1
src/backend/mock/             MockBackend(작업·출하·포장·fence) + InventoryLedger(H/Q/E/R)
src/backend/http/             HttpBackend(게이트웨이 실호출, Idempotency-Key·X-Source-System)
src/sim/                      시계·주문 유입·배정·작업자/라이더 스크립트·지표
src/sim/inbound.ts            입고 작업자: 하차·검수·수령 등록·적치·보충(MOV)
src/render/view3d.ts          Three.js 장면
src/ui/                       패널·PDA·로그
test/                         vitest
```

</details>
