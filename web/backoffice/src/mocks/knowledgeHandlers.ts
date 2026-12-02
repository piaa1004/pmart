// 상담 도우미 목(rag-query 0.11.0 /rag-consult-guides — ADR-0093)이 쓰는 운영자 문서 사본. 옛 ai-assistant 문서 관리(ADR-0092) 목은
// 2026-12-02 문서 관리 화면과 함께 지웠다(사용자 "문서 관리는 지워" — ai-assistant 꺼짐). 문서·판 모양은 상담 도우미 근거 조각을 만들 때만 쓴다.
//
import { http, HttpResponse } from 'msw';

import { API_BASE } from '../api/client';
import { hash, operator, problem, unauthorized } from './support';

type IndexState = 'INDEXED' | 'PENDING' | 'FAILED' | 'NOT_INDEXED';
interface Version {
  version: number;
  op: 'IMPORT' | 'UPSERT' | 'RETIRE';
  title: string;
  content: string;
  contentSha256: string;
  approvalId: string | null;
  draftId: string | null;
  createdBy: string;
  createdAt: string;
}
interface Doc {
  documentId: string;
  retired: boolean;
  indexState: IndexState;
  versions: Version[]; // 오래된 판 먼저
}
interface Draft {
  draftId: string;
  documentId: string;
  op: 'UPSERT' | 'RETIRE';
  baseVersion: number;
  content: string | null;
  authorId: string;
  state: 'OPEN' | 'APPLIED' | 'REJECTED' | 'DISCARDED';
  approvalId: string | null;
  resultReason: string | null;
  createdAt: string;
  updatedAt: string;
}
interface Application {
  approvalId: string;
  draftId: string | null;
  documentId: string | null;
  result: 'APPLIED' | 'REJECTED';
  reason: string | null;
  version: number | null;
  approverId: string | null;
  at: string;
}

const P = 'docs/rag/rag-docs/';
const titleOf = (content: string) => /^#\s+(.+)$/m.exec(content)?.[1]?.trim() ?? '';

const IDENTITY = `# 고객센터 상담 사례

## 제15조 (상담 본인 확인과 주문 확인)
1. 상담원은 취소·환불·주소 변경을 돕기 전에 아래 표의 순서로 본인을 확인한다.
2. 고객이 말한 전화번호·주소는 접수에 적지 않는다(확인 방법만 남긴다).

| 문의 종류 | 회원이 조회될 때 | 회원이 조회되지 않을 때 |
|---|---|---|
| 주문 | 주문 번호 + 받는 분 이름 대조 | 주문 번호 + 결제 수단 끝 4자리 대조 |
| 배송 | 주문 번호 + 받는 분 이름 대조 | 주문 번호 + 배송지 동 이름 대조 |
| 결제 | 앱 로그인 채팅 또는 결제 수단 끝 4자리 | 결제 승인 번호 대조 |
| 환불 | 주문 번호 + 환불 계좌 은행 이름 | 주문 번호 + 결제 수단 끝 4자리 대조 |
| 계정 | 앱 로그인 채팅만 | 계정 안내는 하지 않는다 |
| 상품·기타 | 확인 없이 안내 | 확인 없이 안내 |

10. 본인 확인 결과는 접수의 확인 방법(identityCheck)으로만 남긴다.
`;

const SEED: ReadonlyArray<readonly [string, string, IndexState]> = [
  [`${P}backoffice/05-customer-center-cases.md`, IDENTITY, 'INDEXED'],
  [
    `${P}order_claim/03-cancel.md`,
    `# 주문 취소

## 제3조 (고객 취소)
1. 고객은 피킹이 시작되기 전까지 앱에서 바로 취소할 수 있다.
2. 피킹이 시작된 뒤에는 상담원이 센터에 확인한 뒤 취소한다.

## 제4조 (상담원 취소 요청)
- 상담원은 본인 확인을 마친 뒤 클레임 메뉴에서 취소를 요청한다.
- 배송이 출발한 주문은 취소 대신 반품으로 안내한다.
`,
    'INDEXED',
  ],
  [
    `${P}delivery/02-delay.md`,
    `# 배송 지연

## 제2조 (지연 안내)
1. 예정 시각보다 15분 넘게 늦으면 고객에게 알림이 간다.
2. 상담원은 라이더 위치를 안내하지 않고 예정 시각만 안내한다.
`,
    'NOT_INDEXED',
  ],
  [
    `${P}customer_app/01-faq.md`,
    `# 고객 앱 자주 묻는 질문

## 배달팁은 얼마인가요
- 주문서에 보이는 금액이 정본이다.
`,
    'INDEXED',
  ],
];

const store = {
  docs: new Map<string, Doc>(),
  drafts: new Map<string, Draft>(),
  applications: [] as Application[],
  reindex: { requestedAt: null as string | null, finishedAt: null as string | null, lastResult: null as string | null, lastSnapshotId: null as string | null },
  source: 'db' as 'db' | 'files',
};

export function resetMockKnowledge(): void {
  store.docs.clear();
  store.drafts.clear();
  store.applications = [];
  const at = '2026-11-27T01:00:00Z';
  for (const [documentId, content, indexState] of SEED)
    store.docs.set(documentId, {
      documentId,
      retired: false,
      indexState,
      versions: [{ version: 1, op: 'IMPORT', title: titleOf(content), content, contentSha256: hash(content), approvalId: null, draftId: null, createdBy: 'IMPORT', createdAt: at }],
    });
  store.reindex = { requestedAt: at, finishedAt: '2026-11-27T01:01:00Z', lastResult: 'OK', lastSnapshotId: 'IDX-20261127-0101' };
  store.source = 'db';
}
resetMockKnowledge();

const latest = (d: Doc) => d.versions[d.versions.length - 1]!;

const isConsultRole = (roles: readonly string[]) => roles.includes('CS_AGENT') || roles.includes('OPERATOR_ADMIN');

/** 상담 도우미 정책 근거 — 문의 종류별 검색어로 찾은 조각(목: 정해진 조각) */
const POLICY_FOR: Readonly<Record<string, readonly string[]>> = {
  ORDER: [`${P}order_claim/03-cancel.md`],
  DELIVERY: [`${P}delivery/02-delay.md`],
  REFUND: [`${P}order_claim/03-cancel.md`],
  PAYMENT: [],
  PRODUCT: [],
  ACCOUNT: [],
  OTHER: [],
};

/** rag-query 0.11.0 ConsultEvidence(2026-12-01 — 옛 ai-assistant Citation 대신) */
function evidence(documentId: string, sectionTitle: string, excerpt: string, n: number) {
  const doc = store.docs.get(documentId);
  const v = doc ? latest(doc) : null;
  return {
    chunkId: `${documentId}#${n}`,
    documentId,
    sectionPath: `${v?.title ?? ''} > ${sectionTitle}`,
    heading: sectionTitle,
    documentType: 'POLICY',
    excerpt,
  };
}

/** "## 제목" 절 나누기 */
function sections(content: string): { title: string; body: string }[] {
  const out: { title: string; body: string }[] = [];
  for (const part of content.split(/^## /m).slice(1)) {
    const [head, ...rest] = part.split('\n');
    out.push({ title: (head ?? '').trim(), body: rest.join('\n').trim() });
  }
  return out;
}

export const knowledgeHandlers = [
  // ---- 상담 도우미(rag-query 0.11.0 — 2026-12-01 옛 /assistant/consult-guides 에서 옮김) ----
  http.get(`${API_BASE}/rag-consult-guides`, ({ request }) => {
    const who = operator(request);
    if (!who) return unauthorized();
    if (!isConsultRole(who.roles)) return problem(403, 'FORBIDDEN');
    const q = new URL(request.url).searchParams;
    const category = q.get('category') ?? '';
    if (!(category in POLICY_FOR)) return problem(400, 'VALIDATION_FAILED', [{ field: 'category' }]);
    const memberFound = q.get('memberFound') === null ? null : q.get('memberFound') === 'true';
    const orderStatus = q.get('orderStatus');
    const idDoc = store.docs.get(`${P}backoffice/05-customer-center-cases.md`);
    const idSection = idDoc && !idDoc.retired ? sections(latest(idDoc).content).find((s) => s.title.startsWith('제15조')) : undefined;
    const policies = (POLICY_FOR[category] ?? []).flatMap((id) => {
      const doc = store.docs.get(id);
      if (!doc || doc.retired) return [];
      return sections(latest(doc).content)
        // 배송이 출발한 주문이면 반품 안내 절을 앞에(목: 주문 상태로 순서만)
        .sort((a, b) => (orderStatus === 'IN_DELIVERY' ? Number(b.body.includes('출발')) - Number(a.body.includes('출발')) : 0))
        .map((s, n) => evidence(id, s.title, s.body, n + 1));
    });
    return HttpResponse.json({
      category,
      memberFound,
      orderStatus,
      identity: idSection ? evidence(idDoc!.documentId, idSection.title, idSection.body, 15) : null,
      policies: policies.slice(0, 6),
    });
  }),
];
