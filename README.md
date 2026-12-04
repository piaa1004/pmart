<div align="center">

<sub><a href="https://github.com/code-and-pick">PMart</a> · 가상 현장 시뮬레이터</sub>

# 📦 PMart MFC Simulation

**도심 MFC 한 곳을 3D 로 짓고, 작업자 · 라이더가 실제 서버 API 로 움직입니다**

<a href="https://github.com/code-and-pick"><img src="https://img.shields.io/badge/PMart_%EC%86%8C%EA%B0%9C-7C5CFF?style=for-the-badge&logo=github&logoColor=white" alt="PMart 소개"></a> <a href="https://github.com/code-and-pick/pmart-backend"><img src="https://img.shields.io/badge/%EB%B0%B1%EC%97%94%EB%93%9C-2B3150?style=for-the-badge&logo=springboot&logoColor=white" alt="백엔드"></a> <a href="https://github.com/code-and-pick/pmart-clients"><img src="https://img.shields.io/badge/%EC%95%B1%C2%B7%EC%9B%B9-2B3150?style=for-the-badge&logo=flutter&logoColor=white" alt="앱·웹"></a> <a href="https://github.com/code-and-pick/pmart-cdc-simulation"><img src="https://img.shields.io/badge/DC_%EC%8B%9C%EB%AE%AC%EB%A0%88%EC%9D%B4%ED%84%B0-2B3150?style=for-the-badge&logo=threedotjs&logoColor=white" alt="DC 시뮬레이터"></a> <a href="https://github.com/code-and-pick/pmart-rider-simulation"><img src="https://img.shields.io/badge/%EB%9D%BC%EC%9D%B4%EB%8D%94_%EC%8B%9C%EB%AE%AC%EB%A0%88%EC%9D%B4%ED%84%B0-2B3150?style=for-the-badge&logo=kakaotalk&logoColor=white" alt="라이더 시뮬레이터"></a>

<img src="docs/images/readme/tech-stack.png" width="820" alt="아키텍처 — 기술 스택">

<br>

<img src="docs/images/readme/mfc-hero.gif" width="820" alt="MFC 3D 가상 현장과 MFC 앱 PDA">

</div>

<br>

> **MFC** 는 동네에 있는 소형 물류센터입니다. 고객 주문이 들어오면 여기서 상품을 꺼내 포장하고 라이더에게 넘깁니다.<br>
> 이 시뮬레이터는 그 현장을 3D 로 돌려, 서버가 실제 현장처럼 동작하는지 확인합니다.

<sub>📖 <b>PDA</b> 작업자용 스캐너 단말 &nbsp;·&nbsp; <b>적치</b> 받은 상품을 선반 칸에 넣기 &nbsp;·&nbsp; <b>보충</b> 칸이 비면 예비 재고에서 다시 채우기</sub>

<table>
<tr>
<td align="center" width="50%">

### 📤 출고
**피킹** ➜ **패킹** ➜ **출하대기 랙** ➜ **라이더 QR 인계**<br>
<sub>주문 상품을 선반에서 꺼내 포장하고 라이더에게 넘김</sub>

</td>
<td align="center" width="50%">

### 📥 입고
**차량 도착** ➜ **하차 · 검수** ➜ **적치** ➜ **보충**<br>
<sub>DC 에서 온 상품을 받아 선반에 채움</sub>

</td>
</tr>
</table>

> [!TIP]
> 작업자가 상품을 집고, 포장하고, 라이더에게 넘기는 모든 동작이 **실제 서버 API 호출**입니다. 그래서 시뮬레이터에서 돌린 흐름이 실제 서버에서도 똑같이 돕니다.

## 🎬 동작 화면

<div align="center">

**출고 — 실제 PDA 로 피킹하면 3D 현장에 바로 반영**

<img src="docs/images/readme/mfc-pick-sync.gif" width="760" alt="PDA 피킹과 MFC 시뮬레이터">

<br><br>

**입고 — 박스 바코드 스캔 · 검수**

<img src="docs/images/readme/mfc-inbound-sync.gif" width="760" alt="PDA 입고 박스 스캔과 MFC 시뮬레이터">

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
라이더는 안에 들어오지 않고 여기서 받아 감

</td>
</tr>
</table>

바쁜 시간에는 **시간당 40건을 작업자 10명**이 처리한다는 기준으로 돌립니다. 업무 문서에 없는 것(구역 위치 · 통로 배치 · 상품 이름)은 시뮬레이터가 정한 가정값입니다.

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

- **위** — 시계, 배속(멈춤 ~ 120배), 구역 버튼(냉동 · 냉장 · 상온 · 입고 · 패킹 · 출하대기)
  - 구역을 누르면 그 구역으로 확대되고, 선반 수 · 채워진 정도 · 보충이 필요한 칸이 뜹니다
- **선반** — 칸마다 실제 수량만큼 상자가 쌓여 있습니다
  - 피킹하면 빠지고, 입고 · 보충하면 다시 찹니다
  - 칸을 누르면 통로 안으로 들어가 그 칸의 재고를 보여 줍니다
- **왼쪽** — 운영 조건: 시간당 주문 수, 작업자 수, 패킹대 수, 결품률, 피킹 순서 *(돌리는 중에도 바꿀 수 있음)*
- **오른쪽** — 지표(주문 접수부터 출하 준비까지 걸린 시간 등), 작업 상태판, 로그
- **작업자를 클릭**하면 그 사람의 PDA 화면과 걸어가는 경로가 보입니다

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
