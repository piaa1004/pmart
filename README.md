<div align="center">

<sub><a href="https://github.com/code-and-pick">PMart</a> · 앱 · 웹</sub>

# 📱 PMart Clients

**고객 · 라이더 · MFC 현장 앱과 운영 백오피스 웹 — 한 저장소에서**

<a href="https://github.com/code-and-pick"><img src="https://img.shields.io/badge/PMart_%EC%86%8C%EA%B0%9C-7C5CFF?style=for-the-badge&logo=github&logoColor=white" alt="PMart 소개"></a> <a href="https://github.com/code-and-pick/pmart-backend"><img src="https://img.shields.io/badge/%EB%B0%B1%EC%97%94%EB%93%9C-2B3150?style=for-the-badge&logo=springboot&logoColor=white" alt="백엔드"></a> <a href="https://github.com/code-and-pick/pmart-backend/tree/main/contracts/openapi"><img src="https://img.shields.io/badge/API_%EA%B3%84%EC%95%BD-2B3150?style=for-the-badge&logo=openapiinitiative&logoColor=white" alt="API 계약"></a>

<img src="docs/images/readme/tech-stack.png" width="820" alt="아키텍처 — 기술 스택">

<br>

<img src="docs/images/readme/clients-hero.webp" width="820" alt="백오피스와 고객 앱·라이더 앱">

</div>

<br>

> **PMart** 는 동네 소형 물류센터(MFC)에서 바로 꺼내 배달하는 퀵 커머스입니다.<br>
> 이 저장소는 그 과정에서 **사람이 손에 쥐는 화면 전부**입니다.

<sub>📖 <b>MFC</b> 동네 소형 물류센터 &nbsp;·&nbsp; <b>DC</b> 중앙 물류센터(MFC 에 재고를 채움) &nbsp;·&nbsp; <b>PDA</b> 작업자용 스캐너 단말</sub>

<table>
<tr>
<td align="center" width="200">

### 🛒 주문
**고객 앱**<br>
<sub>상품 고르고 결제</sub>

</td>
<td align="center" width="200">

### 📦 피킹 · 포장
**MFC 앱 (PDA)**<br>
<sub>바코드 찍으며 담기</sub>

</td>
<td align="center" width="200">

### 🛵 배달
**라이더 앱**<br>
<sub>QR 로 받아 집 앞까지</sub>

</td>
<td align="center" width="200">

### 🖥️ 운영
**백오피스 웹 5종**<br>
<sub>본사 · MFC · DC · 라이더 · 인사</sub>

</td>
</tr>
</table>

> [!TIP]
> 앱과 웹이 서버를 부르는 코드는 **사람이 직접 쓰지 않습니다.** 백엔드의 API 규격 문서(OpenAPI)에서 자동으로 만들어서, 서버가 바뀌어도 앱과 어긋나지 않습니다.

## 📱 고객 앱

<table>
<tr>
<td width="55%" align="center"><img src="docs/images/readme/customer-pair.webp" width="420" alt="고객 앱 주문·결제와 배송 현황"></td>
<td valign="top">

고객이 장을 보고 주문하는 앱입니다.

- 🔑 Google · 카카오 · 네이버 로그인
- 📍 주소를 정하면 가까운 MFC 상품만 표시
- 💳 토스페이먼츠로 결제
- 🗺️ 배달 중엔 라이더 위치를 지도로 확인
- 💬 리뷰 · 쿠폰 · AI 상담

<sub>Flutter (Android) · [`apps/customer_app`](apps/customer_app)</sub>

</td>
</tr>
</table>

## 🛵 라이더 앱

<table>
<tr>
<td valign="top">

라이더가 배달을 받아 처리하는 앱입니다.

- 🔔 출근하면 서버가 가까운 배달을 배정하고, 라이더가 수락
- 📦 MFC에서 포장QR을 찍으면 상품 인계 완료
- 📸 문 앞에 두고 사진을 찍으면 배달 완료
- 🗺️ 여러 라이더를 지도로 돌려 보려면 → [라이더 시뮬레이터](https://github.com/code-and-pick/pmart-rider-simulation)

<sub>Flutter (Android) · [`apps/rider_app`](apps/rider_app)</sub>

</td>
<td width="50%" align="center"><img src="docs/images/readme/rider-flow.webp" width="440" alt="라이더 앱 QR 픽업, 고객 앱 실시간 위치, 배달 완료"></td>
</tr>
</table>

## 📦 MFC 앱

센터 작업자가 손에 드는 **스캐너 단말(PDA)** 용 앱입니다. 화면이 "어디로 가서 무엇을 몇 개" 집을지 알려 주고, 작업자는 **선반과 상품 바코드를 찍어** 맞는지 확인합니다.

- 📤 **출고** — 주문 상품 집기 → 포장 → 라이더에게 넘기기
- 📥 **입고** — DC 에서 온 박스 찍기 → 검수 → 선반에 넣기
- 🏭 DC 작업자도 같은 앱으로 일합니다

> [!TIP]
> 실제 PDA 로 찍은 작업이 [MFC 시뮬레이터](https://github.com/code-and-pick/pmart-mfc-simulation)의 3D 현장에 그대로 반영됩니다.

<div align="center">

**📤 출고 — 선반에서 집고 포장**

<img src="docs/images/readme/mfc-pick-sync.webp" width="760" alt="MFC 앱 피킹 — PDA 와 MFC 시뮬레이터">

<br><br>

**📥 입고 — 박스를 찍고 검수**

<img src="docs/images/readme/mfc-inbound-sync.webp" width="760" alt="MFC 앱 입고 — 박스 스캔과 시뮬레이터">

</div>

<sub>Flutter (PDA) · [`apps/mfc_app`](apps/mfc_app)</sub>

## 🏭 DC

**DC(중앙 물류센터)** 는 여러 MFC 에 상품을 채워 주는 큰 창고입니다. 관리자는 **웹에서 어느 MFC 로 무엇을 보낼지** 지켜보고, 작업자는 **PDA 로 박스를 찍으며** 담고 싣습니다.

<div align="center">

<img src="docs/images/readme/dc-pair.webp" width="760" alt="CDC 백오피스 출고 관제와 DC 작업자 PDA">

</div>

<sub>백오피스 웹 [`web/cdc-backoffice`](web/cdc-backoffice) · 시뮬레이터 [pmart-cdc-simulation](https://github.com/code-and-pick/pmart-cdc-simulation)</sub>

## 🖥️ 백오피스 (웹 5종)

본사와 센터 직원이 쓰는 관리용 웹으로 **한 번만 로그인하면 다섯 웹을 오갈 수 있고**, 직원 역할에 따라 보이는 메뉴가 다릅니다.

<div align="center">

<img src="docs/images/readme/backoffice-sso.webp" width="760" alt="통합 백오피스에서 MFC·DC·라이더·인사 백오피스로 전환">

<br><br>

<img src="docs/images/readme/bo-pair.webp" width="760" alt="MFC 백오피스와 라이더 운영 백오피스 대시보드">

</div>

| 웹 | 누가 쓰나 | 무엇을 하나 |
|---|---|---|
| 🏢 [통합 백오피스](web/backoffice) | 본사 운영자 | 주문 · 고객 · 상품 · 승인 · 문의 관리 |
| 📦 [MFC 백오피스](web/mfc-backoffice) | 동네 센터 관리자 | 작업자 · 작업 배정 · 입고 · 재고 |
| 🏭 [DC 백오피스](web/cdc-backoffice) | 중앙 물류센터 관리자 | 출고 관제 · MFC 로 보낼 재고 · 재고 실사 |
| 🛵 [라이더 운영 백오피스](web/rider-backoffice) | 라이더 운영팀 | 라이더 위치 관제 · 배송 현황 |
| 👤 [인사 백오피스](web/hr-backoffice) | 인사팀 | 직원 등록 · 계정 발급 · 퇴사 처리 |

## 🧱 함께 쓰는 코드

앱 3개와 웹 5개가 같은 일을 각자 만들지 않도록 공통 코드로 묶었습니다.

| 폴더 | 무엇이 들어 있나 |
|---|---|
| [`packages/pmart_core`](packages/pmart_core) | 앱 공통 — 서버 통신 · 로그인 토큰 · 오류 처리 · 환경 설정 |
| [`packages/pmart_ui`](packages/pmart_ui) | 앱 공통 화면 부품 |
| [`packages/pmart_api`](packages/pmart_api) | 서버 API 코드 — 백엔드 규격에서 **자동 생성** |
| [`web/core`](web/core) · [`web/ui`](web/ui) | 웹 공통 — 로그인 · 서버 통신 · 화면 부품 |

## 🚀 시작하기

Flutter 3.47 과 Node 24 가 필요하고, [백엔드 저장소](https://github.com/code-and-pick/pmart-backend)를 **옆 폴더에** 받아 둡니다. 서버 API 코드는 Git 에 없어서 처음에 한 번 만들어야 합니다.

**📱 앱 — 서버 없이 가짜 데이터로 띄우기**

```bash
dart tools/gen_api.dart          # 서버 API 코드 만들기 (처음 한 번, 몇 분 걸림)
flutter pub get
cd apps/customer_app && flutter run --dart-define=PMART_ENV=mock
```

**🖥️ 웹 — 서버 없이 가짜 데이터로 띄우기**

```bash
npm install
npm run gen:api -w web/backoffice    # 서버 API 코드 만들기
npm run dev -w web/backoffice        # 가짜 서버(MSW)로 실행
```

> [!NOTE]
> 다른 웹은 `-w` 뒤 이름만 바꾸면 됩니다 — `web/mfc-backoffice`, `web/cdc-backoffice`, `web/rider-backoffice`, `web/hr-backoffice`.<br>
> 코드를 새로 받은 뒤 화면이 안 맞으면 서버 API 코드를 다시 만들어 보세요. 자세한 방법: [앱](apps/README.md) · [웹](web/README.md)

## 📂 폴더 구성

```
apps/       Flutter 앱 — 고객 · 라이더 · MFC
packages/   앱이 함께 쓰는 코드
web/        React 웹 — 백오피스 5종 + 웹 공통 코드
tools/      서버 API 코드 생성 도구
docs/       설계 · 앱별 화면 규칙 · 백엔드 요청
```

## 📑 설계 · 개발 기록

| 문서 | 볼 수 있는 것 |
|---|---|
| [클라이언트 설계](docs/architecture/client-architecture.md) | 앱 · 웹 구조와 서버 연동 방식 |
| [앱별 화면 설계](docs/apps/) | 앱마다 화면 흐름과 지켜야 할 규칙 |
| [결정 기록(ADR)](docs/adr/) | 앱 구성 · 기술 선택의 이유 |
| [개발 로드맵](docs/roadmap.md) | 어떤 순서로 만들었는지 |
| [백엔드 협업 요청서](docs/backend-requests.md) | 앱에 필요한 API 를 백엔드 팀과 주고받은 기록 |

## 👥 팀

| 이름 | 맡은 화면 |
|---|---|
| 배희지 | 고객 앱, 로그인·세션 공통 코드 |
| 윤서영 | 라이더 앱, 라이더 백오피스 |
| 이유현 | MFC 앱, MFC 백오피스 |
| 이종근 | 통합·인사 백오피스, 웹 공통 코드 |

서버 담당까지 넣은 전체 팀 구성은 [code-and-pick](https://github.com/code-and-pick#팀) 에 있습니다.
