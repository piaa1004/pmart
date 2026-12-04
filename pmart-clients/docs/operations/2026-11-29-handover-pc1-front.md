# 인계 — PC1 "PC1 프론트" 세션 → 다른 계정의 새 세션 (2026-11-29)

- 보내는 세션: PC 1(192.168.0.32) "PC1 프론트" — Claude Code 세션. 원래 고객앱(`apps/customer_app`) 담당이고, 11-28 에는 사용자 지시로 백오피스 웹(`web/backoffice`)과 웹 공통 설정도 고쳤다.
- 받는 세션: 같은 PC 1, 같은 저장소 `C:\development\pmart-project\pmart-clients`, 다른 계정.
- 앞 세션의 기억 파일(`~/.claude*/projects/…/memory/`)은 계정별이라 새 세션에서 보이지 않는다. 필요한 것은 이 문서와 아래 문서에 다 있다.

## 0. 처음 할 일
1. **규칙·사용자 선호**는 `docs/operations/customer-app-handover.md` **§1** 을 그대로 따른다. 특히 이것들:
   - 말한 것만 한다.
   - 커밋·푸시는 사용자가 말할 때만.
   - 폰 설치는 매번 묻는다.
   - 레퍼런스 캡처 비교 방법.
   - 서브에이전트·워크플로를 쓰지 않는다.
   - 같은 문서 §4(저장소 상태)·§5(남은 일)는 11-26 기준이라 오래됐다. 저장소 상태는 이 문서 §2 가 최신이다.
2. `git status -sb && git log --oneline -5` 로 §2 와 같은지 본다.
3. §4 남은 일은 **사용자가 고를 때까지 시작하지 않는다.**

## 1. 11-28 에 한 일 (자세한 것은 각 일지)
1. **업무 도우미 문서 관리 + 상담 도우미**(백엔드 요청서 ADR-0092·0093) — 백오피스에 목 모드로 구현. 커밋 `579c1f31`. 일지 `docs/worklog/backoffice/2026-11-28.md`.
   - 문서 관리(업무 도우미 › 문서 관리)
     - 화면 주소: `/assistant/documents`, `/assistant/documents/view`, `/assistant/documents/new`, `/assistant/documents/drafts/:draftId`
     - 코드: `web/backoffice/src/features/knowledge/`
     - 승인함 상세에서 RAG_DOCUMENT 를 비교해 보여 주는 부분: `KnowledgeParts.tsx` 의 `KnowledgeDraftReview`
   - 상담 도우미 칸: `/cs-intakes/new` 오른쪽, `web/backoffice/src/features/csIntakes/ConsultGuide.tsx`.
   - 공용 부품(백오피스 안): `shared/Markdown.tsx`(HTML 해석 없음), `shared/lineDiff.ts`, 문구 `shared/messagesKnowledge.ts`.
   - 목: `mocks/knowledgeHandlers.ts`. 목 계정에 두 번째 운영 관리자 `op-admin-2`("총괄 오", 시험 `as.admin2`)를 넣었다 — 자기 승인 금지 확인용.
   - 계약: 백엔드 cf1a1f810 으로 웹 타입을 다시 만들었다(`contracts.lock` web 항목).
     - 백엔드 작업 폴더가 다른 시점이면 `git -C ../pmart-backend archive <sha> contracts` 를 푼다.
     - 그 폴더를 `PMART_CONTRACTS_DIR`, 커밋 번호를 `PMART_CONTRACTS_SHA` 로 넘겨 `npm run gen:api -w web/backoffice` 를 돌린다.
2. **웹 다섯 앱 `dev:local` 고침**(PC1 백엔드 세션 요청, 사용자 승인) — 커밋 `75ab809b`. 일지 `docs/worklog/web-common/2026-11-28.md`.
   - Vite 8.3.5 가 mode 이름 "local" 을 막아 `dev:local` 이 원래 안 떴다. 안쪽 mode 를 `gateway` 로 바꿨고, 명령 이름은 그대로다.
   - 프록시 주소는 `PMART_GATEWAY`(기본 `http://localhost:8080`).
   - PC 6 집 Native 환경: `PMART_GATEWAY=http://localhost:18080 npm run dev:local -w web/<앱>`.
3. **고객앱 시연 녹화 작업(11-27, 미커밋)을 저장소 밖으로 옮김**(사용자 지시)
   - 옮긴 곳: `C:\development\pmart-project\_archive\2026-11-27-고객앱-시연녹화\`, 되살리는 법은 그 폴더의 `되살리는-법.md`.
   - 시연 영상은 이 PC 에 없다(폰 화면 녹화 방식).
   - 같은 `_archive` 의 `2026-11-27-정리\`(예전 로그·패치)는 사용자가 그대로 두라고 했다.
4. "네이티브 작업" 세션에 PC 6 에서 따로 옮겨야 할 Git 밖 파일 목록을 회신했다. 값은 보내지 않고 이름·위치만 보냈다:
   - `apps/customer_app/.secrets/customer.env`, 두 앱의 `google-services.json`, `~/.android/debug.keystore`
   - 시뮬레이터가 읽는 `PMART_SECRETS_DIR` 파일 이름들, `pmart-rider-simulation/.env.local`
   - rider_app 에는 http 평문 허용 설정이 없다(PC5 확인 필요).

## 2. 저장소 상태 (인계 시점)
- `main` = `origin/main` = `75ab809b`, 커밋 안 한 파일 없음(이 인계서만 새 파일 — 커밋하지 않았다).
- 검증(11-28):
  - 백오피스 typecheck·lint 0건, 시험 873개 통과(+새 시험 29개).
  - 다섯 앱 typecheck 0건.
  - Flutter 는 11-28 에 돌리지 않았다.
- 문서 관리·상담 도우미는 **목 모드로만** 확인했다. LAN 실서버 확인·화면 배포는 하지 않았다(사용자에게 묻고 하기로 함).

## 3. 다른 세션과 주고받은 것 (같은 PC 의 Claude 세션, 메시지로)
- **"PC1 백엔드"**: 백엔드 요청을 보내는 쪽.
  - 받은 답 a: 같은 초안으로 다시 승인 요청하면, 앞 요청이 심사 중일 때 `/submissions` 가 **409 DUPLICATE_APPROVAL** 로 막힌다.
    - 철회는 아직 없다(501).
    - 앞 요청을 다른 관리자가 **반려**하거나, 고친 내용으로 **새 초안**을 만들어야 한다. 새 초안이면 옛 초안은 DELETE 하고, 옛 승인은 승인돼도 DRAFT_CLOSED 로 무시된다.
    - 백엔드 제안 문구: "이전 승인 요청이 심사 중입니다 — 다른 관리자에게 반려를 부탁하거나, 새 초안으로 다시 요청하세요(철회는 아직 없음)."
  - 받은 답 b: 자기 요청을 열면 `viewerDecideBlockedReason` 이 `SELF_APPROVAL` 로 온다. 지금 화면 그대로 쓰면 된다.
  - LAN 화면 확인·배포는 사용자에게 묻고 하기로 했다. web-sync 배포는 PC1 백엔드가 돌린다.
- **"네이티브 작업"**: PC 6 집 Native 환경 준비 쪽.

## 4. 남은 일 (사용자가 고를 때까지 시작하지 않는다)
1. **고객용 탭**(새 요청, ADR-0094) — 사용자 답 대기 중이다. 요청서는 `../pmart-backend/docs/handoff/clients/backoffice/2026-11-28-request-customer-rag-document-tab.md`.
   - 백엔드는 LAN 배포가 끝났다(customer-assistant 0.6.0, approval 0.8.0, 백엔드 main `71291b2a5` 이후).
   - 할 일 요약:
     1. 계약 다시 생성
     2. 문서 관리를 운영자·고객용 탭으로 나눈다. 같은 API 에 주소만 `/customer-assistant/knowledge-*` 다.
     3. 고객용 안은 `customer-app` 16개와 `customer-faq` 13개로 나눈다. FAQ 는 금지 표현 검사를 하지 않는다.
     4. 운영자 탭의 customer_app 문서는 "고객용 탭에서 고침" + 링크를 단다. 판 이력에 op `SYNC` 가 새로 나온다.
     5. 승인함 상세는 `targetService` 로 구분해 "고객용 문서"를 표시하고, 고객이면 비교할 초안을 `/customer-assistant/knowledge-drafts/{targetRef}` 에서 연다.
     6. 목·시험·캡처·일지
   - 지금 코드는 `knowledgeApi.ts` 가 `/assistant/…` 로 고정돼 있다 — 범위(scope)를 받게 바꾸면 된다.
2. **승인 요청 뒤 고친 초안의 다시 요청** — 지금 화면은 "다시 요청" 단추를 보이는데, 앞 요청이 심사 중이면 409 다. 사용자에게 고를 안을 드렸고 답은 아직 없다.
   - ① 안내 문구만 백엔드 제안대로 (추천)
   - ② ①에 더해 "새 초안으로 다시 요청" 단추(새 초안 → 옛 초안 버림 → 승인 요청)
   - 위치: `web/backoffice/src/features/knowledge/KnowledgeEditPages.tsx` `ApprovalBox`, 문구 `shared/messagesKnowledge.ts` `duplicate`·`changedAfter`.
3. **LAN 실서버 확인** — 문서 관리·상담 도우미(+ 고객용 탭을 하면 같이). 사용자 허락 뒤에 한다.
   - `npm run dev:lan -w web/backoffice` 로 띄운다.
   - 로그인 서버(Keycloak)는 비밀번호를 5번 틀리면 계정이 잠긴다.
   - 화면 배포는 따로 허락을 받는다(배포는 PC1 백엔드의 web-sync).
4. hr·mfc·rider·cdc 백오피스 담당(PC 2·3·5)에 `dev:local` 변경(75ab809b)을 알릴지 사용자에게 묻는다.
5. 고객앱 남은 일 — `customer-app-handover.md` §5(11-26 기준). 진행 여부는 `docs/worklog/customer-app/` 최신 일지로 확인한다.

## 5. 알아 둘 것
- 백오피스 캡처: 목 dev 서버(`npm run dev -w web/backoffice -- --port <포트>`) + headless Edge(`--remote-debugging-port`, 전용 프로필)를 CDP 로 움직여 찍었다.
  - 목 데이터는 브라우저 메모리라 새로 고침하면 사라진다. 그래서 계정을 바꿔 승인하는 장면은 시험으로만 확인했다.
  - 로그인 화면은 묶음 접기라 "이름·사번으로 찾기" 칸에 계정 이름을 넣고 누른다.
  - 끝나면 vite·Edge 를 꼭 끈다. 백그라운드 작업을 멈춰도 vite 가 남은 적이 있다 — 포트로 찾아 끈다.
- 명령이 끝나면 뜨는 공통 토스트 "반영됐어요" 는 초안 저장·승인 요청에도 뜬다. 기존 동작이라 바꾸지 않았다.
- 웹 시험은 앞에서 직접 돌린다(백그라운드 금지). 백오피스 전체 시험은 몇 분 걸린다.

## 6. 시작할 때 확인할 것
```bash
cd /c/development/pmart-project/pmart-clients
git status -sb && git log --oneline -5
git -C ../pmart-backend fetch -q origin && git -C ../pmart-backend log --oneline -3 origin/main
ls ../pmart-backend/docs/handoff/clients/backoffice/ | tail -5      # 백오피스 새 요청·알림
ls ../pmart-backend/docs/handoff/clients/customer-app/ | tail -5    # 고객앱 회신
tail -20 docs/worklog/backoffice/2026-11-28.md
```
