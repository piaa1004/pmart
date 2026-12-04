// 상담 도우미 칸(rag-query 0.11.0 GET /rag-consult-guides, ADR-0093 — 2026-12-01 옛 ai-assistant /assistant/consult-guides 에서 옮김,
// 요청서 clients/backoffice/2026-12-01-request-rag-consult-guide. 근거 = ConsultEvidence: 절 경로 sectionPath·문서 경로 documentId).
// 상담원이 문의 종류를 고르는 순간 ① 본인 확인(운영자 RAG backoffice/05 제15조) ② 그 문의의 정책 근거를 먼저 보인다. 아무것도 실행하지 않는다.
// - 보내는 것: 문의 종류·회원 조회 결과(화면 값)·주문 상태 이름뿐. 고객 ID·주문 번호·전화번호·주소는 보내지 않는다.
// - 403 = 칸을 숨긴다. 503·그 밖 실패 = "지금 안내를 불러오지 못했어요"만 — 접수는 막지 않는다.
// - 본인 확인 표: 서버는 절 전체를 준다 — 지금 문의 종류의 줄과 회원 조회 결과에 맞는 열을 화면이 강조한다.
// - 아래 자유 질문 = 새 RAG POST /rag-searches(업무 도우미와 같은 요청·답 카드, 2026-12-02 — 옛 /assistant/policy-questions 는 꺼짐).
import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';

import { ProblemFailure, request } from '@pmart/web-core';
// 질문은 조회라 "반영됐어요" 알림이 뜨는 shared/Feedback 대신 공용 표시를 쓴다(업무 도우미·문서 질문과 같음)
import { CommandFeedback, useCommand } from '@pmart/web-ui';
import type { components } from '../../api/generated/hybrid-query';
import { commandParams, SOURCE_SYSTEM } from '../../api/command';
import { useApi } from '../../app/ApiContext';
import { useSession } from '../../app/SessionContext';
import { Markdown } from '../../shared/Markdown';
import { messages } from '../../shared/messages';
import { Icon, ICON } from '../inquiries/HelpdeskParts';
import { RagAnswer } from '../ragSearch/RagSearchPage';

const m = messages.consultGuide;
type Guide = components['schemas']['ConsultGuide'];
type Citation = components['schemas']['ConsultEvidence'];
export type ConsultCategory = 'ORDER' | 'DELIVERY' | 'PAYMENT' | 'REFUND' | 'PRODUCT' | 'ACCOUNT' | 'OTHER';

/** 상담 도우미를 부를 수 있는 역할(서버 설정 consult-guide.roles 기본값 — 그 밖 403 이면 숨김) */
export const canUseConsultGuide = (roles: readonly string[]) => roles.includes('CS_AGENT') || roles.includes('OPERATOR_ADMIN');

/** 절 이름 "문서 제목 > … > 제15조 (…)" → 마지막 마디·첫 마디 */
export const sectionTail = (s: string | null | undefined) => (s ? (s.split('>').at(-1)?.trim() ?? s) : '');
const sectionHead = (s: string | null | undefined) => (s && s.includes('>') ? (s.split('>')[0]?.trim() ?? '') : '');

/** 표 줄 첫 칸이 지금 문의 종류인지(칸 글자를 "·"·"/"로 나눠 낱말 비교) */
export function rowIsCategory(cell: string | undefined, category: ConsultCategory): boolean {
  const parts = (cell ?? '').replace(/\*\*/g, '').split(/[·/,]/).map((x) => x.trim()).filter(Boolean);
  return parts.some((p) => m.rowWords[category].some((w) => p === w || p.startsWith(w)));
}

/** 머리 글자가 회원 조회 결과 열인지 — "조회되지 않을 때" / "조회될 때" */
export function columnIsMember(head: string, memberFound: boolean): boolean {
  const notFound = /않/.test(head) || /없/.test(head);
  return /조회/.test(head) && (memberFound ? !notFound : notFound);
}

export function ConsultGuidePanel({ category, memberFound, orderStatus }: { readonly category: ConsultCategory | ''; readonly memberFound?: boolean | undefined; readonly orderStatus?: string | null }) {
  const api = useApi();
  const { session } = useSession();
  const allowed = canUseConsultGuide(session?.roles ?? []);
  const q = useQuery({
    queryKey: ['assistant-consult', category, memberFound ?? '-', orderStatus ?? '-'],
    enabled: allowed && category !== '',
    staleTime: 60_000,
    queryFn: () =>
      request(
        'GET',
        api.hybridQuery.GET('/rag-consult-guides', {
          params: {
            header: { 'X-Source-System': SOURCE_SYSTEM },
            query: {
              category: category as ConsultCategory,
              ...(memberFound !== undefined ? { memberFound } : {}),
              ...(orderStatus ? { orderStatus } : {}),
            },
          },
        }),
      ),
  });
  if (!allowed) return null;
  if (q.isError && q.error instanceof ProblemFailure && q.error.problem.status === 403) return null;

  return (
    <section className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm" aria-label={m.title} data-testid="consult-guide">
      <h2 className="flex items-center gap-2 border-b border-base-300 px-4 py-3 text-sm font-semibold">
        <Icon d={ICON.task} className="h-4 w-4 text-base-content/50" />
        {m.title}
      </h2>
      <div className="space-y-3 px-4 py-3.5 text-sm">
        {category === '' ? (
          <p className="text-xs text-base-content/60" data-testid="consult-guide-idle">{m.pickCategory}</p>
        ) : q.isPending ? (
          <p role="status" className="flex items-center gap-2 text-xs text-base-content/60">
            <span className="loading loading-spinner loading-xs" />
            {m.loading}
          </p>
        ) : q.isError ? (
          <div className="flex items-center justify-between gap-2 text-xs text-base-content/70" data-testid="consult-guide-failed">
            <span>{m.failed}</span>
            <button type="button" className="btn btn-ghost btn-xs" onClick={() => void q.refetch()}>
              {messages.retry}
            </button>
          </div>
        ) : (
          <GuideBody guide={q.data} category={category} />
        )}
        <p className="text-xs text-base-content/50">{m.noRun}</p>
        <ConsultQuestion />
      </div>
    </section>
  );
}

function GuideBody({ guide, category }: { readonly guide: Guide; readonly category: ConsultCategory }) {
  const memberFound = guide.memberFound;
  return (
    <>
      <div className="space-y-2 rounded-box border border-primary/30 bg-primary/5 px-3 py-2.5" data-testid="consult-identity">
        <p className="flex flex-wrap items-baseline gap-x-2 font-semibold">
          {m.identityTitle}
          {guide.identity && <span className="text-xs font-normal text-base-content/55">{sectionTail(guide.identity.sectionPath)}</span>}
        </p>
        {memberFound !== null && memberFound !== undefined && (
          <p className="text-xs text-base-content/65" data-testid="consult-member">{memberFound ? m.memberFound : m.memberNotFound}</p>
        )}
        {guide.identity ? (
          <Markdown
            source={guide.identity.excerpt ?? ''}
            className="text-xs"
            mark={{
              row: (cells) => rowIsCategory(cells[0], category),
              ...(memberFound === null || memberFound === undefined ? {} : { column: (head: string) => columnIsMember(head, memberFound) }),
            }}
          />
        ) : (
          <p className="text-xs text-base-content/60">{m.identityMissing}</p>
        )}
      </div>
      <div className="space-y-1.5" data-testid="consult-policies">
        <p className="font-semibold">
          {m.policiesTitle} <span className="font-normal text-base-content/55">({guide.policies.length})</span>
        </p>
        {guide.orderStatus && <p className="text-xs text-base-content/60">{m.forOrderStatus(messages.orders.statusName[guide.orderStatus] ?? guide.orderStatus)}</p>}
        {guide.policies.length === 0 ? (
          <p className="text-xs text-base-content/60">{m.policiesEmpty}</p>
        ) : (
          <ul className="space-y-1.5">
            {guide.policies.map((c) => (
              <PolicyItem key={c.chunkId} c={c} />
            ))}
          </ul>
        )}
      </div>
    </>
  );
}

function PolicyItem({ c }: { readonly c: Citation }) {
  return (
    <li>
      <details className="rounded-box border border-base-300" data-testid="consult-policy">
        <summary className="cursor-pointer px-3 py-2">
          <span className="font-medium">{sectionTail(c.sectionPath) || c.documentId}</span>
          {sectionHead(c.sectionPath) && <span className="ml-2 text-xs text-base-content/55">{sectionHead(c.sectionPath)}</span>}
        </summary>
        <div className="border-t border-base-300 px-3 py-2">
          <Markdown source={c.excerpt ?? ''} className="text-xs" />
          <p className="mt-2 break-all font-mono text-[11px] text-base-content/45">{c.documentId}</p>
        </div>
      </details>
    </li>
  );
}

const MAX_PREVIOUS = 3; // 계약 RagSearchRequest.previousQuestions maxItems

/**
 * 칸 아래 자유 질문 — 새 RAG `POST /rag-searches`(hybrid-query, 직원 토큰 = 운영자 범위). 업무 도우미와 같은 요청·같은 답 카드(RagAnswer —
 * 답·근거 접기, 주문번호를 넣으면 주문·취소·반품 진행 카드). 같은 칸에서 이어 물으면 서버 sessionId + 앞 질문(최대 3).
 * 옛 ai-assistant `/assistant/policy-questions` 는 꺼졌다(PC1 백엔드 2026-12-02, 사용자 "위대로 진행해줘").
 * 답 생성은 1분 넘게 걸릴 수 있어 기다림 표시. 결과 불명(타임아웃·503)은 실패로 단정하지 않고 같은 키로 다시 확인한다.
 */
function ConsultQuestion() {
  const api = useApi();
  const [text, setText] = useState('');
  const [sessionId, setSessionId] = useState<string | null>(null);
  const [asked, setAsked] = useState<readonly string[]>([]);
  const [sent, setSent] = useState('');
  const ask = useCommand(async ({ q, sid, previous }: { q: string; sid: string | null; previous: readonly string[] }, key) => {
    const body = { question: q, ...(sid ? { sessionId: sid } : {}), ...(previous.length > 0 ? { previousQuestions: [...previous] } : {}) };
    const result = await request('POST', api.hybridQuery.POST('/rag-searches', { ...commandParams(key), body }));
    if (result.sessionId) setSessionId(result.sessionId);
    setAsked((a) => [...a, q]);
    return result;
  });
  const submit = () => {
    const question = text.trim();
    if (!question || ask.busy) return;
    ask.reset();
    setSent(question);
    void ask.run({ q: question, sid: sessionId, previous: asked.slice(-MAX_PREVIOUS) });
  };
  // 이 칸은 접수 양식(<form>) 안에 있다 — 안에 또 <form> 을 두면 "묻기"가 브라우저 양식 보내기가 되어 페이지가 새로 고쳐지고
  // 로그인이 풀렸다(2026-12-02 실제 브라우저 확인). 양식 없이 단추로만 보낸다.
  return (
    <div className="space-y-2 border-t border-base-200 pt-3" role="group" aria-label={m.askTitle}>
      <label className="block text-xs font-medium text-base-content/60">
        {m.askTitle}
        <textarea className="textarea textarea-sm mt-1 w-full text-sm text-base-content" rows={2} maxLength={500} placeholder={m.askPlaceholder} value={text} disabled={ask.busy} onChange={(e) => setText(e.target.value)} />
      </label>
      <div className="flex items-center justify-between gap-2">
        {sessionId ? <span className="text-xs text-base-content/50">{m.continuing}</span> : <span />}
        <button type="button" className="btn btn-sm" disabled={!text.trim() || ask.busy} onClick={submit}>
          {m.ask}
        </button>
      </div>
      {ask.phase.kind === 'running' ? (
        <p role="status" className="flex items-center gap-2 text-xs text-base-content/70" data-testid="consult-asking">
          <span className="loading loading-dots loading-xs" />
          {m.asking}
        </p>
      ) : (
        <CommandFeedback command={ask} unknown={{ body: m.unknownBody }}>
          {(result) => (
            <div className="space-y-2 text-sm" data-testid="consult-answer">
              <p className="whitespace-pre-wrap text-xs font-semibold text-base-content/70">{`Q. ${sent}`}</p>
              <RagAnswer result={result} />
            </div>
          )}
        </CommandFeedback>
      )}
    </div>
  );
}
