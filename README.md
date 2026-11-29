# pmart-rag-docs — PMart RAG 문서 teest

운영 도우미(운영자 RAG, `ai-assistant-service`)와 고객 앱 AI 상담(고객 RAG, `customer-assistant-service`)이 답할 때 근거로 쓰는 문서입니다.
2026-11-28 `pmart-backend` 의 `docs/rag/rag-docs/**`·`docs/business/customer-faq/**` 에서 옮겼습니다.

## 폴더
| 폴더 | 내용 | 쓰는 RAG |
|---|---|---|
| `operator/<영역>/` | 직원용 정책 문서(backoffice·order_claim·mfc·delivery·commerce·cdc_wms·tms·scm·rider_app·common) | 운영자 RAG |
| `customer/customer_app/` | 고객 앱 안내 문서 — **운영자·고객 RAG 가 같이 쓴다**(원본 하나) | 고객 RAG + 운영자 RAG |
| `customer/faq/` | 고객센터 FAQ(질문마다 `## 질문 [확정 정책]` + 답) — FAQ 목록 화면 원본 | 고객 RAG |

각 폴더의 `README.md` 는 작성 규칙·근거이고 색인하지 않습니다.

## 반영 (ES-First 하이브리드 — 계획)
- 이 저장소에 **push(추가·수정)·삭제**하면 GitHub 웹훅으로 RAG 서비스가 받아 그 문서만 다시 색인합니다(로컬 사본 없음 — 파일 내용은 GitHub API 로 그 커밋의 판을 읽음).
- 색인 흐름은 Spring Integration, 마크다운 나누기는 Spring AI `MarkdownDocumentReader`, 검색은 Elasticsearch BM25 먼저 → 부족하면 pgvector.
- 작성 규칙: 첫 줄 `# 제목`, 조는 `## 제N조 (제목)`. `operator/`·`customer/customer_app/` 에는 "가정"·"설계안"·"확정 정책" 표현을 쓰지 않습니다(정해진 내용만). FAQ 는 지위 태그를 그대로 씁니다.
- 고객에게 보이는 문구(`customer/**`)를 바꾸면 고객 앱 AI 답·FAQ 목록이 바로 바뀝니다 — 확인 뒤 push 하세요.
