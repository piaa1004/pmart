<div align="center">

<br>

<img src="pmart-native/docs/images/readme/logo.webp" width="420" alt="PMart 로고">

# PMart

**우리 동네 MFC 재고로 주문받아, 라이더가 바로 가져다주는 퀵 이커머스 서비스**

주문 버튼을 누르는 순간부터 문 앞에 도착하기까지 —<br>그 사이의 **앱 · 웹 · 서버 · 물류 현장 시뮬레이터**를 6명이 6주 동안 직접 만들었습니다.

<a href="#-팀"><img src="https://img.shields.io/badge/%ED%8C%80%EC%9B%90_%C2%B7_%EB%8B%B4%EB%8B%B9-7C5CFF?style=for-the-badge&logo=github&logoColor=white" alt="팀원 · 담당"></a> <a href="pmart-backend"><img src="https://img.shields.io/badge/%EB%B0%B1%EC%97%94%EB%93%9C-2B3150?style=for-the-badge&logo=springboot&logoColor=white" alt="백엔드"></a> <a href="pmart-clients"><img src="https://img.shields.io/badge/%EC%95%B1%C2%B7%EC%9B%B9-2B3150?style=for-the-badge&logo=flutter&logoColor=white" alt="앱·웹"></a> <a href="#-가상-현장-시뮬레이터"><img src="https://img.shields.io/badge/%EC%8B%9C%EB%AE%AC%EB%A0%88%EC%9D%B4%ED%84%B0-2B3150?style=for-the-badge&logo=threedotjs&logoColor=white" alt="시뮬레이터"></a>

<sub>개발 기간 2026.10.23 ~ 2026.12.04</sub><br>
<a href=".github/workflows/ci.yml"><img src="https://github.com/piaa1004/pmart/actions/workflows/ci.yml/badge.svg" alt="CI"></a>

<br>

<img src="pmart-native/docs/images/readme/stack.png" width="820" alt="기술 스택 — 서버 · 앱 · 웹 · 시뮬레이터">

<br>

<img src="pmart-native/docs/images/readme/org-hero.webp" width="820" alt="MFC 3D 가상 현장과 고객 앱">


</div>

<br>

## ✨ 주요 기능

<table>
<tr>
<td width="33%" valign="top">

### 📱 고객 앱
동네 MFC 상품을 골라 **결제**하고, 배달 중인 **라이더 위치를 지도로** 봅니다.<br><sub>소셜 로그인 · 검색 · 쿠폰 · 리뷰 · AI 상담</sub>

</td>
<td width="33%" valign="top">

### 🛵 라이더 앱
배정된 배달을 수락하고, MFC 에서 **QR 을 찍어 상품을 받아** 집 앞까지 갑니다.<br><sub>길 안내 · 완료 사진 · 정산</sub>

</td>
<td width="33%" valign="top">

### 📦 MFC 앱 (PDA)
센터 작업자가 **바코드를 찍으며** 상품을 담고 · 포장하고 · 라이더에게 넘깁니다.<br><sub>입고 · 선반 채우기 · 재고 실사</sub>

</td>
</tr>
<tr>
<td width="33%" valign="top">

### 🏭 DC 백오피스
큰 창고(DC)에서 **어느 MFC 로 무엇을 보낼지** 관리하고 출고를 지켜봅니다.<br><sub>출고 관제 · 재고 · 실사</sub>

</td>
<td width="33%" valign="top">

### 🖥️ 운영 백오피스
본사 · MFC · DC · 라이더 · 인사 웹 다섯 개를 **한 번 로그인으로** 오갑니다.<br><sub>주문 · 고객 · 상품 · 승인 · 문의</sub>

</td>
<td width="33%" valign="top">

### 🧪 가상 현장
센터와 라이더를 **3D · 지도로 가상 운영**해, 실제 서버가 현장처럼 도는지 확인합니다.<br><sub>MFC 3D · DC 3D · 라이더 지도</sub>

</td>
</tr>
</table>

## 🔄 주문 하나가 집 앞까지

<div align="center">

**결제** &nbsp;➜&nbsp; **MFC 피킹·포장** &nbsp;➜&nbsp; **라이더 QR 픽업** &nbsp;➜&nbsp; **실시간 위치** &nbsp;➜&nbsp; **배달 완료**

<br>

<img src="pmart-native/docs/images/readme/order-flow.webp" width="820" alt="고객 주문, MFC PDA 피킹, 라이더 픽업, 고객 앱 실시간 위치">

</div>

## 🚚 DC → MFC 재고 이동

<div align="center">

동네 MFC 재고가 떨어지면 큰 창고(DC)가 **상품을 담아 트럭으로 보내고**, MFC 가 받아 선반에 넣으면 **재고에 바로 반영**됩니다.

<br>

<img src="pmart-native/docs/images/readme/transfer.webp" width="760" alt="DC Wave 피킹·상차부터 MFC 입고·재고 반영까지">

</div>

## 🖥️ 백오피스 5종 — 한 번 로그인으로

<div align="center">

통합 · MFC · DC · 라이더 · 인사 백오피스를 **로그인 한 번으로** 메뉴에서 바로 오갑니다.

<br>

<img src="pmart-native/docs/images/readme/backoffice-sso.webp" width="760" alt="백오피스 5종 SSO 전환">

</div>

## 🧪 가상 현장 시뮬레이터

<div align="center">

<img src="pmart-native/docs/images/readme/sims-trio.webp" width="820" alt="MFC 3D, DC 3D, 라이더 지도 시뮬레이터">

[MFC 3D](pmart-mfc-simulation) &nbsp;·&nbsp; [DC 3D](pmart-cdc-simulation) &nbsp;·&nbsp; [라이더 지도](pmart-rider-simulation)

</div>

## 🧩 프로젝트 구조

```mermaid
flowchart LR
    APP["고객 · 라이더 · MFC 앱<br/>백오피스 웹 5종"] --> GW["API Gateway<br/>인증 · 요청 제한"]
    GW --> SVC["업무 서비스 50개<br/>(MSA)"]
    SVC <-->|이벤트| K[("Kafka")]
    SVC --> DB[("PostgreSQL<br/>서비스마다 따로")]
```

| 폴더 | 내용 |
|---|---|
| [pmart-backend](pmart-backend) | 백엔드 서비스, 공통 라이브러리, API·이벤트 계약, 설계 문서, 배포 스크립트 |
| [pmart-clients](pmart-clients) | Flutter 앱(고객·라이더·MFC)과 React 백오피스 웹 5종 |
| [pmart-config](pmart-config) | 서비스 설정(Spring Cloud Config) |
| [pmart-mfc-simulation](pmart-mfc-simulation) | MFC 현장 시뮬레이터 |
| [pmart-cdc-simulation](pmart-cdc-simulation) | 중앙 물류센터(CDC) 시뮬레이터 |
| [pmart-rider-simulation](pmart-rider-simulation) | 라이더 배달 시뮬레이터 |
| [pmart-native](pmart-native) | GCP VM 실행 · Native 이미지 빌드(개인 개발 환경) |
| [pmart-all-docs](pmart-all-docs) | 문서(RAG 원본) |
| [pmart-native-check](pmart-native-check) | Native 이미지 크기·실행 검증 기록(2026-11-06 실측, pmart-native 빌더·패치의 출발점) |

## 🚀 실행해 보기

**1️⃣ 화면만 보기 — 서버 없이 가짜 데이터로** (Node.js 22.12 이상)

백오피스 웹 5종은 브라우저 안의 가짜 서버(MSW)로 모든 화면이 돌아갑니다. 로그인 화면에서 시험 계정을 고르면 됩니다.

```bash
git clone https://github.com/piaa1004/pmart.git && cd pmart/pmart-clients
npm install && npm install --prefix tools/web-tools
npm run gen:api -w web/rider-backoffice      # 계약(pmart-backend/contracts) → 화면 타입
npm run dev -w web/backoffice                # 통합 백오피스 http://localhost:5173
#  다른 웹: -w web/mfc-backoffice(5175) · web/rider-backoffice(5176) · web/cdc-backoffice(5177) · web/hr-backoffice(5174)
```

시뮬레이터(MFC·DC 3D, 라이더 관제)도 MOCK 모드로 서버 없이 돌아갑니다 — 각 폴더 README.

**2️⃣ 서버 하나 시험하기** (JDK 21 · Docker)

```bash
cd pmart/pmart-backend
./gradlew :services:delivery-execution-service:check   # 단위 + 통합(Testcontainers PostgreSQL·Kafka) + 계약 검사
```

**3️⃣ 전체 실행 — 서버 50여 개 + DB·Kafka·ES·Keycloak**

한 대에 모두 띄우는 개인 실행 환경(GCP VM 42GB, GraalVM Native 이미지)은 [pmart-native](pmart-native) — 실행 순서는 [docs/vm-setup.md](pmart-native/docs/vm-setup.md).

## 🧭 범위 — 일부러 넣지 않은 것

| 빠진 것 | 이유 |
|---|---|
| 공급사 → DC 입고(발주·ASN·검수) | 업무 범위 결정: DC 는 개시 재고에서 출발해 MFC 공급만 다룬다([WMS 업무 로직](pmart-backend/docs/business/WMS-business-logic.md)) |
| DC 수동 보충 지시 | 피킹 선반 최소·목표로 자동 보충만 — 사람이 따로 보충 작업을 만들지 않는다 |
| 반품 "심사 결정" 단계 | 상담원이 접수하며 자격을 확인하고, 회수 → MFC 검수 수량만큼 환불(심사 단계를 두지 않기로 결정) |
| 간선 기사 앱·실시간 차량 위치 | 운행 상태는 DC 직원·시뮬레이터가 넣고, 예상 도착은 서버가 계산 |
| iOS 앱 | Android 만(Flutter) |

## 🤝 일하는 방식

- 📜 서버 API 를 바꿀 때는 **규격(OpenAPI) 부터** 고치고, 서버·앱·웹·게이트웨이 허용 목록을 같은 작업에서 맞춥니다.
- 🧪 [CI](.github/workflows/ci.yml) 가 푸시마다 웹 5종(타입·lint·시험)과 백엔드(형식·단위 시험)를 돌립니다.
- 🗂️ 결정은 ADR(`*/docs/adr/`), 매일 한 일은 작업 일지(`*/docs/worklog/`)로 남깁니다.
- 팀 시절(2026.10~12)에는 저장소마다 브랜치 → PR 로 합쳤고, 다른 팀 서비스에 필요한 것은 요청서(`docs/handoff/`)로 주고받았습니다.

## 👥 팀


### 비즈니스 로직

| 이름 | 담당 |
|---|---|
| 배희지 | Commerce |
| 오화실 | SCM |
| 윤서영 | Delivery, TMS, MFC·DC 규모 |
| 이유현 | MFC |
| 이종근 | WMS |
| 전소영 | OMS |

### 개발

<table>
<tr><th width="80">이름</th><th>담당</th></tr>
<tr><td align="center">배희지</td><td>플랫폼(로그인·인증, 인사, 승인, API 게이트웨이, 공통 라이브러리, LAN 배포)과 커머스·주문·결제·검색 서비스, 고객 앱, RAG</td></tr>
<tr><td align="center">오화실</td><td>AI 상담(RAG): 운영자·고객 상담 서비스, 지식 색인과 평가</td></tr>
<tr><td align="center">윤서영</td><td>라스트마일 배송(배송 지역·배차·배송·추적·라이더) 서비스, CDC(중앙 물류센터)·간선 운송(운송 계획·운행·차량) 서비스, 라이더 앱, 라이더·DC 백오피스 웹, MFC·DC 3D·라이더 관제 시뮬레이터, 개인 실행 환경(GCP VM·Native 이미지)</td></tr>
<tr><td align="center">이유현</td><td>MFC 서비스(재고·피킹/포장·입고·작업 배정·위치·품질), MFC 앱, MFC 백오피스 웹</td></tr>
<tr><td align="center">이종근</td><td>백오피스 서버(backoffice-bff)·상담/사건 서비스, 통합·인사 백오피스 웹, 웹 공통 코드, Vault</td></tr>
<tr><td align="center">전소영</td><td>AI 상담(RAG): 운영자·고객 상담 서비스, 지식 색인과 평가</td></tr>
</table>
<details>
<summary><b>🗂️ 이 저장소에 대해</b> — 팀 저장소들을 폴더로 합친 개인 개발 저장소</summary>

<br>

팀 프로젝트(code-and-pick)의 저장소들을 폴더로 합친 저장소입니다(2026-12-04). 각 폴더의 예전 커밋 이력은 `git subtree add`로 그대로 들어와 있어서,
예전 커밋 번호(예: 백엔드 `862a102`, config `147f141`)도 이 저장소 안에서 찾을 수 있습니다.

| 폴더 | 원래 저장소 | 가져온 판 |
|---|---|---|
| `pmart-native/` | piaa1004/pmart-native (`vm-refactor`) | GCP VM 실행·Native 이미지 빌드 |
| `pmart-backend/` | piaa1004/pmart-backend (`main`) | 백엔드 |
| `pmart-clients/` | piaa1004/pmart-clients (`main` + `vm-fixes-2026-12-04`) | 앱·웹 |
| `pmart-config/` | piaa1004/pmart-config (`main`) | config-server 설정(예전 `pmart-backend/deploy/lan/.config-repo`) |
| `pmart-mfc-simulation/`, `pmart-rider-simulation/`, `pmart-cdc-simulation/` | piaa1004/pmart-*-simulation (`main`) | 시뮬레이터 |
| `pmart-all-docs/` | piaa1004/pmart-all-docs (`main`) | 문서(RAG 원본) |
| `pmart-native-check/` | code-and-pick/pmart-native-check (`main`, 2026-12-07) | Native 검증 기록 |

- 합치지 않은 예전 브랜치는 `archive/<폴더>/<브랜치>` 로 보관했습니다(폴더 없이 예전 저장소 모양 그대로).
- 팀 저장소(code-and-pick) 변경 받기: `pmart-native/ops/upstream-pull.sh <폴더>` (`git subtree pull`, `--squash` 쓰지 않음).
- 저장소 밖 자료(`.pmart-vault/`, `pmart-seed/`, `data/` 등)는 `.gitignore` 에 있습니다.

</details>
