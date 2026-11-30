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

// rag-query 0.5.0 주문 답(계약 main 반영 전 — 백엔드 요청 2026-11-30-request-rag-search-order-answers).
// 질문에 8자리 주문번호가 있으면 주문 답: 00000000 → 찾은 주문 없음, 99999999 → 조회 불가, 그 밖 → 주문 하나(지어낸 값).
function orderAnswer(orderNo: string) {
  const base = { exit: 'ORDER', evidence: [], decision: {}, embeddingCalls: 0, millis: { total: 5 } };
  if (orderNo === '00000000') {
    return { ...base, answer: `찾은 주문이 없어요. 주문번호 ${orderNo} 를 확인해 주세요.`, orders: { status: 'NO_MATCH', items: [], asOf: null } };
  }
  if (orderNo === '99999999') {
    return { ...base, answer: '주문 정보를 지금 가져오지 못했어요.', orders: { status: 'UNAVAILABLE', items: [], asOf: null } };
  }
  return {
    ...base,
    answer: `주문번호 ${orderNo}(목 라면 외 1건): 배송 중. 도착 예정 11월 30일 13:00~14:00.`,
    orders: {
      status: 'READY',
      asOf: '2026-11-30T03:55:00Z',
      items: [
        {
          orderId: `mock-order-${orderNo}`,
          orderNumber: orderNo,
          status: 'IN_DELIVERY',
          statusLabel: '배송 중',
          productSummary: '목 라면 외 1건',
          arrivalStart: '2026-11-30T04:00:00Z',
          arrivalEnd: '2026-11-30T05:00:00Z',
          totalAmount: 15800,
          confirmedAt: '2026-11-30T03:10:00Z',
        },
      ],
    },
  };
}

export const ragSearchHandlers = [
  http.post(`${API_BASE}/rag-searches`, async ({ request }) => {
    if (!operator(request)) return unauthorized();
    const { question = '' } = (await request.json()) as { question?: string };
    if (!question.trim() || question.length > 500) return problem(400, 'VALIDATION_FAILED', [{ field: 'question' }]);
    const orderNo = /\b\d{8}\b/.exec(question)?.[0];
    if (orderNo) return HttpResponse.json(orderAnswer(orderNo));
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
