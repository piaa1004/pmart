# 요청 — 새 RAG(rag-query)에 옛 도우미 서비스 기능 API (고객앱·백오피스)

보낸 앱: customer-app, backoffice (PC 1 프론트)
받는 백엔드 영역: platform
작성: 2026-11-30 — 사용자 "고객앱/백오피스에 필요한 api(이미 이전에 만든 서비스에 있는 api 를 참고해서 만들라고)를 백엔드한테 요청하라고"
BR: `docs/backend-requests.md` BR-115

## 배경
- 옛 도우미 서비스 두 개(ai-assistant 1.5.0 · customer-assistant 0.6.0)는 2026-11-29 중지됐다.
- 새 RAG(rag-query 0.5.0)에는 `POST /rag-searches` 하나뿐이다(질문 하나 = 답 하나, 대화 이력 없음).
- 그래서 앱을 이렇게 바꿨다:
  - 고객앱: AI 상담을 새 RAG 로(`226508e7`).
  - 백오피스: 업무 도우미 기존 화면을 새 RAG 로(커밋 예정).
- 옛 API 에만 있던 기능은 화면에서 숨겼다. 아래 표가 그 목록이다.
- **새 RAG 에 같은 기능의 API 를 만들어 달라.** 옛 계약의 경로·필드를 참고해 같은 뜻으로 만들어 주면 앱은 옛 화면 코드를 거의 그대로 다시 쓸 수 있다.

## 요청 목록 (우선순위 순)

| # | 기능 | 쓰는 화면 (지금 상태) | 옛 API (참고) |
|---|---|---|---|
| 1 | **대화(채팅) 이력 — 이어 묻기** | 백오피스 업무 도우미 오른쪽 "내 채팅", 대화 이어 묻기 (지금: 숨김, 화면 떠나면 사라짐) | ai-assistant `POST /assistant/policy-questions` 의 `sessionId`(있으면 그 채팅에 이어 묻기, 없으면 새 채팅 — 응답에 `sessionId`) · `GET /assistant/chat-sessions`(내 채팅 목록, 마지막 질문 최근 순, cursor) · `GET /assistant/chat-sessions/{sessionId}`(messages 질문 순) · `DELETE /assistant/chat-sessions/{sessionId}`(204, 되돌릴 수 없음) · 보존 14일 |
| 2 | **답변 다시 보기** | 백오피스 업무 도우미 "답변 번호" 링크 (지금: 업무 도우미로 돌려보냄), 결과를 모를 때 다시 확인 | ai-assistant `GET /assistant/policy-questions/{answerId}` · `GET /assistant/question-history` · customer-assistant `GET /customer-assistant/questions/{answerId}` · `GET /customer-assistant/questions` |
| 3 | **고객 자주 묻는 질문(FAQ)** | 고객앱 마이페이지·고객센터 메인 FAQ 구역·문의 내역 (지금: 입구 숨김) | customer-assistant `GET /customer-assistant/faqs`(검색 `q`·분류 `category`, 분류 목록 포함) · `GET /customer-assistant/faqs/{faqId}`(답 마크다운) |
| 4 | **FAQ 답 의견(도움됐어요/아니에요)** | 고객앱 FAQ 답 아래 · 백오피스 고객센터 "FAQ 답 의견"(BR-91) (지금: 고객앱 숨김, 백오피스 화면은 옛 API 라 동작 안 함) | customer-assistant `POST /customer-assistant/faqs/{faqId}/feedback` · `GET /customer-assistant/faq-feedback` |
| 5 | **상담 도우미(상담 접수 옆 안내)** | 백오피스 상담 접수(`/cs-intakes/new`) 오른쪽 칸 (지금: 옛 API 라 동작 안 함) | ai-assistant `GET /assistant/consult-guides`(ADR-0093, `screen=cs-intake`) |
| 6 | **문서 관리(운영자·고객용) + 승인** | 백오피스 업무 도우미 › 문서 관리 (지금: 메뉴 숨김) | ai-assistant `/assistant/knowledge-documents`·`/detail`·`/knowledge-applications`·`/knowledge-drafts`(GET·POST·PUT·DELETE) + approval RAG_DOCUMENT(ADR-0092) · customer-assistant 같은 경로 `/customer-assistant/knowledge-*`(ADR-0094 고객용 탭) |
| 7 | 고객 "주문 건 문의" 최근 주문 고르기 | 고객앱 AI 상담 처음 "일반 문의 / 주문 건에 대한 문의" (지금: 뺌 — 질문으로 대신) | customer-assistant `GET /customer-assistant/recent-orders` + 질문의 `orderId` |
| 8 | 고객 문서 질문의 답 문장 | 고객앱 AI 상담 (지금: 근거 문서 카드만 — 고객은 `answer=null`, 11-29 결정) | customer-assistant 답 `answer` — 결정을 바꿀지 사용자·백엔드 판단 |

- 7·8 은 결정이 필요한 것이라 낮게 뒀다. 필요 없다고 정하면 빼 주면 된다.
- 6 은 이미 새 RAG 설계 쪽에서 계획이 있으면 그 계획을 알려 주면 된다.

## 공통으로 맞춰 줬으면 하는 것
- 변경 요청(질문·지우기·의견·초안)은 지금처럼 `Idempotency-Key`·`X-Source-System`, 같은 키 재전송 = 같은 결과.
- 조회 실패와 빈 목록을 구분할 수 있게(실패는 Problem).
- 범위는 서버가 토큰으로 정한다(고객 자기 것만, 직원 역할별).
- 새 계약 판이 나오면 경로·필드를 알려 주면 앱이 `gen:api`·`gen_api` 로 맞춘다.

## 앱 쪽 지금 상태 (참고)
- 고객앱: `apps/customer_app/lib/features/support/`. FAQ 입구는 `faqEnabledProvider`(false)로만 숨겼고 화면 코드는 남아 있다 — API 가 생기면 켜면 된다.
- 백오피스: `web/backoffice/src/features/assistant/AssistantPage.tsx`(새 RAG). 옛 채팅·답변 주소는 `/assistant` 로 보낸다. 문서 관리·상담 도우미 코드는 남아 있다.
