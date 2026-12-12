# 인수인계서 — 2026-12-12 저녁 (반품 검토 뒤 고침: 회수비 한도 · 라이더 요청사항 · 시뮬레이터 수령 순서)

다음 작업은 **이 문서 → `2026-12-12-return-deploy.md`(서버 반영 상태·배운 것·미룬 녹화) → `docs/worklog/2026-12-12.md`** 순서로 읽는다.

## 0. 한눈에

| 항목 | 코드 | 서버(VM)·폰 |
|---|---|---|
| claim 0.22.0(빈 반품 거절·주문당 회수비 한도·주문일 기한) | 완료 | **반영 안 함** |
| dispatch 0.21.0(반품 회수 요청사항) | 완료 | **반영 안 함** |
| 고객 앱(신청 중 잠금·회수비 0원 표시·문구) | 완료 | APK 다시 만들어야 함 |
| 라이더 앱(회수 요청사항 칸) | 완료 | APK 다시 만들어야 함 |
| MFC·DC 시뮬레이터(수령 순서·안내 글) | 완료 | 이미지 다시 만들어야 함 |
| AI 상담 문서(`pmart-all-docs`) | 완료 | **색인 안 함** |
| 백오피스 | 목·문구만 | 급하지 않음(문구 반영은 web 이미지) |

VM 은 이번에 켜지 않았다. 서버 이미지·고정 판(`runtime/versions.env` 8b1c610)은 그대로다.

## 1. 바뀐 규칙

- **회수비 한도**: 한 주문의 반품 회수비 합은 9,000원까지. 4,500원을 낸 뒤 나머지를 모두 반품하면 4,500원, 9,000원을 채우면 0원.
  - 세는 것: 낸 회수비(돌려주기로 한 것은 제외)와 결제 대기. 교환 배달비는 세지 않는다(`ClaimStore.returnFeesCharged`).
  - 0원이면 결제 단계 없이 바로 회수를 요청한다. `faultCode` 는 비어 있고 `feeWaived` 는 false.
  - 자격 조회의 `returnFeePartial`·`returnFeeFull` 은 한도를 적용한 값(0 가능). 새 칸은 없다.
- **받은 시각 기록이 없는 옛 주문**: 고객 앱 반품은 주문 확정일(`confirmedAt`) + 7일. 교환·고객센터 반품은 그대로.
- **빈 `lines` 반품**은 400.
- **반품 회수 요청사항**: dispatch 가 반품도 저장하고 `Delivery.pickupNote`·제안 `summary.pickupNote` 로 준다. 이미 만들어진 회수 배송에는 채워지지 않는다.
- DB 마이그레이션은 늘지 않았다(claim V11, dispatch V20 그대로).

## 2. 시험 결과

| 대상 | 결과 |
|---|---|
| claim·dispatch `spotlessCheck`·단위 시험 | 통과 |
| 고객 앱 전체 | 1,018 통과 |
| 라이더 앱 전체 | 281 통과 |
| 본사 백오피스 | 887 통과 |
| MFC 백오피스 | 341 통과 |
| MFC 시뮬레이터 · DC 시뮬레이터 | 250 · 62 통과 |
| **통합 시험(Testcontainers)** | **안 돌림** — 컴파일만 확인 |
| 스모크 `return_exchange_e2e.py` | 고친 뒤 실서버에서 안 돌림 |

서버 반영 전에 먼저 돌릴 통합 시험: claim `ExchangeClaimFlowIT`·`ReturnClaimFlowIT`, dispatch `DispatchFlowIT`. 회수비 합을 구하는 SQL 은 이 시험에서만 확인된다.

## 3. 서버에 반영할 때

1. 위 통합 시험.
2. `runtime/versions.env` 고정 판 갱신 → `PLAN=1 scripts/build-all.sh` 로 다시 빌드할 앱 확인(빌드 VM 은 가격을 먼저 알린다).
3. claim·dispatch 를 앱보다 먼저 반영한다(새 앱은 옛 서버에서도 동작 — 요청사항 칸만 안 보인다).
4. 시뮬레이터 이미지 `scripts/sim-build.sh` → `launcher/7-sim.sh`.
5. 문서 업로드 뒤 `launcher/8-rag-docs.sh`. **12-11 교환 문서부터 색인한 기록이 없다** — 서버 AI 는 옛 정책으로 답할 수 있다.
6. 스모크 `runtime/lan-seed.sh return_exchange_e2e.py`. 이제 반품할 수 있는 주문을 못 찾으면 종료 코드 1(SKIP)이다.
7. 고객·라이더 APK 다시 빌드(`ops/app.sh`). 라이더 앱은 빌드 전에 `pmart-clients` 에서 `dart tools/gen_api.dart --only=delivery-dispatch`.

## 4. 알아 둘 것

- MFC 백오피스 시험은 노트북에서 코어 수만큼 함께 돌리면 실행마다 다른 시험이 시간을 넘겨 실패했다(수정 전 코드도 같음) → `vite.config.ts` 에 `maxWorkers: 4`.
- vitest 는 `afterEach` 를 등록 역순으로 돌린다. 기다림은 같은 `afterEach` 안에서 `cleanup()` 뒤에 둔다.
- 1+1 을 1개만 받은 줄이 섞인 주문은 앱 미리보기가 전체(9,000), 서버가 일부(4,500)로 다를 수 있다. 실제 청구는 서버 값.
- 앞 반품이 결제 대기일 때 정해진 회수비는 앞 반품이 미결제로 취소돼도 다시 계산하지 않는다.
- 받은 시각이 있는 품목과 없는 품목이 섞인 주문은, 자격 조회에 나온 품목도 접수에서 기한 지남(422)이 될 수 있다.

## 5. 정할 것 · 남은 일

- `pmart-all-docs/operator/commerce/02-pricing-promotions.md` 제5조와 `operator/common/02-business-overview.md` 제6조 5항은 1+1·2+1 을 "운영하지 않는다"고 적지만 기능은 있다(ADR-0090) — 어느 쪽이 맞는지 정해야 한다.
- 화면 녹화·백오피스 claim 화면 확인은 `2026-12-12-return-deploy.md` §6 그대로 남았다.
