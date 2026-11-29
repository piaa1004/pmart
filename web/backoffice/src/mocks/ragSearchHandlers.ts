// rag-query 0.4.0 목 `POST /rag-searches`. 답·근거는 지어낸 예시다(실제 정책 아님).
// 질문에 "없는" 이 있으면 NO_ANSWER, "근거만" 이 있으면 ES(답 없음), 그 밖은 HYBRID(답 + 근거).
import { http, HttpResponse } from 'msw';

import { API_BASE } from '../api/client';
import { operator, problem, unauthorized } from './support';

const hit = (n: number, heading: string, documentType: 'POLICY' | 'FAQ') => ({
  chunkId: `chunk-${n}`,
  documentId: `mock-doc-${n}`,
  sectionPath: `목 문서 ${n} > ${heading}`,
  heading,
  documentType,
  content: `목 근거 본문 ${n}

| 항목 | 내용 |
| --- | --- |
| 예시 | 지어낸 값 |`,
  raw: 10 - n,
  score: 10 - n,
});

export const ragSearchHandlers = [
  http.post(`${API_BASE}/rag-searches`, async ({ request }) => {
    if (!operator(request)) return unauthorized();
    const { question = '' } = (await request.json()) as { question?: string };
    if (!question.trim() || question.length > 500) return problem(400, 'VALIDATION_FAILED', [{ field: 'question' }]);
    const exit = question.includes('없는') ? 'NO_ANSWER' : question.includes('근거만') ? 'ES' : 'HYBRID';
    return HttpResponse.json({
      exit,
      answer: exit === 'HYBRID' ? '목 답변입니다. 근거 문서를 확인해 주세요.' : null,
      evidence: exit === 'NO_ANSWER' ? [] : [hit(1, '반품 접수 기한', 'POLICY'), hit(2, '반품 자주 묻는 질문', 'FAQ')],
      decision: {},
      embeddingCalls: exit === 'ES' ? 0 : 1,
      millis: { total: 10 },
    });
  }),
];
