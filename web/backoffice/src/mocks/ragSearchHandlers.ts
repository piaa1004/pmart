// rag-query 0.4.0 목 `POST /rag-searches`. 답·근거는 지어낸 예시다(실제 정책 아님).
// 질문에 "없는" 이 있으면 NO_ANSWER, "근거만" 이 있으면 ES(답 없음), 그 밖은 HYBRID(답 + 근거).
// 0.9.0 대화 기록(2026-12-01): 답마다 answerId·sessionId, 내 채팅 목록·하나·지우기. 질문 원문은 서버처럼 저장하지 않는다.
import { http, HttpResponse } from 'msw';

import { API_BASE } from '../api/client';
import { idempotent, operator, problem, unauthorized } from './support';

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

// rag-query 0.5.0 주문 답(백엔드 요청 2026-11-30-request-rag-search-order-answers).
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

// hybrid-query 0.17.1 클레임 진행 — 8자리 주문번호 + 취소·반품·교환·환불 진행 질문("환불 진행 상황")이면 exit ORDER·claims(orders 없음).
// 88888888 → 조회 불가, 00000000 → 0건(READY·빈 목록), 그 밖 → 취소 1건 완료·환불 완료(지어낸 값).
const CLAIM_WORD = /(취소|반품|교환|환불)/;
const PROGRESS_WORD = /(진행|어떻게|언제|상황)/;
function claimAnswer(orderNo: string) {
  const base = { exit: 'ORDER', evidence: [], decision: {}, embeddingCalls: 0, millis: { total: 5 } };
  if (orderNo === '88888888') {
    return { ...base, answer: '취소·반품·교환 진행을 지금 가져오지 못했어요.', claims: { status: 'UNAVAILABLE', items: [], asOf: null } };
  }
  if (orderNo === '00000000') {
    return { ...base, answer: '접수된 취소·반품·교환이 없어요.', claims: { status: 'READY', items: [], asOf: '2026-12-01T07:00:00Z' } };
  }
  return {
    ...base,
    answer: `주문번호 ${orderNo}: 취소 1건 — 완료, 환불 완료.`,
    claims: {
      status: 'READY',
      asOf: '2026-12-01T07:00:00Z',
      items: [
        {
          claimId: `mock-claim-${orderNo}`,
          claimSeq: 1,
          orderNumber: orderNo,
          type: 'CANCEL',
          typeLabel: '취소',
          state: 'COMPLETED',
          stateLabel: '완료',
          openedAt: '2026-12-01T05:10:00Z',
          returnDeadlineAt: null,
          refundState: 'REFUNDED',
          refundLabel: '환불 완료',
          productSummary: '목 라면 외 1건',
        },
      ],
    },
  };
}

function documentAnswer(question: string) {
  const exit = question.includes('없는') ? 'NO_ANSWER' : question.includes('근거만') ? 'ES' : 'HYBRID';
  return {
    exit,
    answer: exit === 'HYBRID' ? '목 답변입니다. 근거 문서를 확인해 주세요.' : null,
    evidence: exit === 'NO_ANSWER' ? [] : [hit(1, '반품 접수 기한', 'POLICY'), hit(2, '반품 자주 묻는 질문', 'FAQ')],
    decision: {},
    embeddingCalls: exit === 'ES' ? 0 : 1,
    millis: { total: 10 },
  };
}

type Answer = ReturnType<typeof documentAnswer> | ReturnType<typeof orderAnswer> | ReturnType<typeof claimAnswer>;

interface MockRecord {
  answerId: string;
  sessionId: string;
  exit: string;
  answer: string | null;
  citations: { documentId: string; sectionPath: string; heading: string | null; documentType: string | null; content: string | null }[];
  orderIds: string[];
  ordersAsOf: string | null;
  askedAt: string;
}
interface MockChat {
  owner: string;
  createdAt: string;
  lastAskedAt: string;
  records: MockRecord[];
}

const chats = new Map<string, MockChat>();
let seq = 0;

/** 시험마다 대화 기록을 비운다(test/setup.ts). */
export function resetMockRagChats() {
  chats.clear();
  seq = 0;
}

function toRecord(a: Answer, answerId: string, sessionId: string, askedAt: string): MockRecord {
  const orders = 'orders' in a ? a.orders : null;
  return {
    answerId,
    sessionId,
    exit: a.exit,
    answer: a.answer,
    citations: a.evidence.map((h) => ({ documentId: h.documentId, sectionPath: h.sectionPath, heading: h.heading, documentType: h.documentType, content: h.content })),
    orderIds: orders?.items.map((i) => i.orderId) ?? [],
    ordersAsOf: orders?.asOf ?? null,
    askedAt,
  };
}

function title(c: MockChat): string | null {
  const first = c.records[0];
  if (!first) return null;
  if (first.exit === 'ORDER') return '주문 문의';
  return first.answer?.slice(0, 60) ?? first.citations[0]?.heading ?? null;
}

const mine = (sessionId: string, owner: string) => {
  const c = chats.get(sessionId);
  return c && c.owner === owner ? c : null;
};

export const ragSearchHandlers = [
  http.post(`${API_BASE}/rag-searches`, async ({ request }) => {
    const who = operator(request);
    if (!who) return unauthorized();
    const body = (await request.clone().json()) as { question?: string; sessionId?: string | null; previousQuestions?: string[] | null };
    const question = body.question ?? '';
    if (!question.trim() || question.length > 500) return problem(400, 'VALIDATION_FAILED', [{ field: 'question' }]);
    if ((body.previousQuestions?.length ?? 0) > 3) return problem(400, 'VALIDATION_FAILED', [{ field: 'previousQuestions' }]);
    if (body.sessionId && !mine(body.sessionId, who.subject)) return problem(404, 'NOT_FOUND');
    return idempotent(request, () => {
      const orderNo = /\b\d{8}\b/.exec(question)?.[0];
      const claimQuestion = orderNo !== undefined && CLAIM_WORD.test(question) && PROGRESS_WORD.test(question);
      const answer: Answer = orderNo ? (claimQuestion ? claimAnswer(orderNo) : orderAnswer(orderNo)) : documentAnswer(question);
      const now = new Date().toISOString();
      seq += 1;
      const sessionId = body.sessionId ?? `mock-chat-${seq}`;
      const chat = chats.get(sessionId) ?? { owner: who.subject, createdAt: now, lastAskedAt: now, records: [] };
      const answerId = `mock-ans-${seq}`;
      chat.records.push(toRecord(answer, answerId, sessionId, now));
      chat.lastAskedAt = now;
      chats.set(sessionId, chat);
      return { status: 200, body: { ...answer, answerId, sessionId } };
    });
  }),
  http.get(`${API_BASE}/rag-chat-sessions`, ({ request }) => {
    const who = operator(request);
    if (!who) return unauthorized();
    const items = [...chats.entries()]
      .filter(([, c]) => c.owner === who.subject)
      .sort(([, a], [, b]) => b.lastAskedAt.localeCompare(a.lastAskedAt))
      .slice(0, 50)
      .map(([sessionId, c]) => ({ sessionId, title: title(c), questionCount: c.records.length, createdAt: c.createdAt, lastAskedAt: c.lastAskedAt }));
    return HttpResponse.json({ items });
  }),
  http.get(`${API_BASE}/rag-chat-sessions/:sessionId`, ({ request, params }) => {
    const who = operator(request);
    if (!who) return unauthorized();
    const c = mine(String(params.sessionId), who.subject);
    if (!c) return problem(404, 'NOT_FOUND');
    return HttpResponse.json({ sessionId: String(params.sessionId), createdAt: c.createdAt, lastAskedAt: c.lastAskedAt, messages: c.records });
  }),
  http.delete(`${API_BASE}/rag-chat-sessions/:sessionId`, ({ request, params }) => {
    const who = operator(request);
    if (!who) return unauthorized();
    const id = String(params.sessionId);
    if (!mine(id, who.subject)) return problem(404, 'NOT_FOUND');
    chats.delete(id);
    return new HttpResponse(null, { status: 204 });
  }),
];
