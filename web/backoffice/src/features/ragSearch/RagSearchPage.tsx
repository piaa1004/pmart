// 문서 질문(새 운영자 RAG, rag-query 0.4.0 `POST /rag-searches` — 백엔드 요청 clients/backoffice/2026-11-29-request-operator-rag-search-screen).
// 답은 틀릴 수 있어 근거 없이 보이지 않는다. 근거는 문서 위치(sectionPath)와 본문(content, 마크다운)을 보인다. 질문은 한 번씩 독립(대화 이력 없음).
import { type ReactNode, useState } from 'react';

import { request } from '@pmart/web-core';
// 조회라 "반영됐어요" 알림이 뜨는 shared/Feedback 대신 공용 표시를 쓴다
import { CommandFeedback, useCommand } from '@pmart/web-ui';
import { commandParams } from '../../api/command';
import type { components } from '../../api/generated/hybrid-query';
import { useApi } from '../../app/ApiContext';
import { PageHeader } from '../../shared/admin';
import { Markdown } from '../../shared/Markdown';
import { messages as m } from '../../shared/messages';
import { text, when, won } from '../../shared/ops';

const MAX_QUESTION = 500; // 계약 maxLength

type Result = components['schemas']['RagSearchResult'];
type Hit = components['schemas']['Hit'];
// rag-query 0.5.0 주문 답(ADR-0103 E-1, 백엔드 요청 clients/backoffice/2026-11-30-request-rag-search-order-answers)
type RagOrderItem = NonNullable<Result['orders']>['items'][number];

function OrderCard({ item }: { readonly item: RagOrderItem }) {
  const arrival = item.arrivalStart || item.arrivalEnd ? `${when(item.arrivalStart)} ~ ${when(item.arrivalEnd)}` : m.none;
  return (
    <li className="space-y-1 px-5 py-4" data-testid="rag-order">
      <div className="flex flex-wrap items-center gap-2">
        <span className="font-semibold tabular-nums">{m.ragSearch.orderNumber(item.orderNumber ?? item.orderId)}</span>
        <span className="badge badge-sm badge-outline">{item.statusLabel}</span>
      </div>
      <p>{text(item.productSummary)}</p>
      <dl className="grid grid-cols-[auto_1fr] gap-x-3 text-sm">
        <dt className="text-base-content/60">{m.ragSearch.arrival}</dt>
        <dd className="tabular-nums">{arrival}</dd>
        <dt className="text-base-content/60">{m.ragSearch.amount}</dt>
        <dd className="tabular-nums">{won(item.totalAmount)}</dd>
      </dl>
    </li>
  );
}

// hybrid-query 0.17.1 클레임 진행 — 상담원이 주문번호(8자리)를 넣어 "환불 진행 상황" 처럼 물을 때만. exit ORDER·orders 없음·claims 채움.
// 가능 여부는 단정하지 않는다(서버 문구 stateLabel·refundLabel 그대로). 직원 메모·PG ID 는 응답에 없다.
type RagClaimItem = NonNullable<Result['claims']>['items'][number];

function ClaimCard({ item }: { readonly item: RagClaimItem }) {
  return (
    <li className="space-y-1 px-5 py-4" data-testid="rag-claim">
      <div className="flex flex-wrap items-center gap-2">
        <span className="badge badge-sm badge-ghost">{item.typeLabel}</span>
        {item.orderNumber && <span className="font-semibold tabular-nums">{m.ragSearch.orderNumber(item.orderNumber)}</span>}
        <span className="badge badge-sm badge-outline">{item.stateLabel}</span>
      </div>
      <p>{text(item.productSummary)}</p>
      <dl className="grid grid-cols-[auto_1fr] gap-x-3 text-sm">
        <dt className="text-base-content/60">{m.ragSearch.claimOpenedAt}</dt>
        <dd className="tabular-nums">{when(item.openedAt)}</dd>
        {item.returnDeadlineAt && (
          <>
            <dt className="text-base-content/60">{m.ragSearch.claimReturnDeadline}</dt>
            <dd className="tabular-nums">{when(item.returnDeadlineAt)}</dd>
          </>
        )}
        <dt className="text-base-content/60">{m.ragSearch.claimRefund}</dt>
        <dd>{text(item.refundLabel)}</dd>
      </dl>
    </li>
  );
}

/** 주문 답: 서버가 정한 문장(모델 답이 아님)과 주문 카드(또는 클레임 진행 카드). 찾은 것 없음·조회 불가도 서버 문장 그대로. */
function OrderView({ result }: { readonly result: Result }) {
  const orders = result.orders;
  const claims = result.claims;
  // 클레임 진행 답은 orders 가 없다 — 그때는 claims 로 조회 불가를 판단한다
  const unavailable = claims ? claims.status === 'UNAVAILABLE' : !orders || orders.status === 'UNAVAILABLE';
  return (
    <>
      <section className="space-y-2 rounded-box border border-base-300 bg-base-100 px-5 py-4 shadow-sm" data-testid="rag-order-answer">
        <h2 className="font-semibold">{m.ragSearch.orderAnswer}</h2>
        {result.answer && <p className="whitespace-pre-wrap">{result.answer}</p>}
        {unavailable && (
          <div role="alert" className="alert alert-warning">
            {claims ? m.ragSearch.claimUnavailable : m.ragSearch.orderUnavailable}
          </div>
        )}
      </section>
      {claims?.status === 'READY' && claims.items.length > 0 && (
        <section className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm">
          <div className="flex flex-wrap items-baseline gap-2 border-b border-base-300 px-5 py-3">
            <h2 className="font-semibold">{m.ragSearch.claims(claims.items.length)}</h2>
            {claims.asOf && <span className="text-xs text-base-content/60">{m.ragSearch.asOf(when(claims.asOf))}</span>}
          </div>
          <ul className="divide-y divide-base-300/60">
            {claims.items.map((item) => (
              <ClaimCard key={item.claimId} item={item} />
            ))}
          </ul>
        </section>
      )}
      {orders?.status === 'READY' && orders.items.length > 0 && (
        <section className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm">
          <div className="flex flex-wrap items-baseline gap-2 border-b border-base-300 px-5 py-3">
            <h2 className="font-semibold">{m.ragSearch.orders(orders.items.length)}</h2>
            {orders.asOf && <span className="text-xs text-base-content/60">{m.ragSearch.asOf(when(orders.asOf))}</span>}
          </div>
          <ul className="divide-y divide-base-300/60">
            {orders.items.map((item) => (
              <OrderCard key={item.orderId} item={item} />
            ))}
          </ul>
        </section>
      )}
    </>
  );
}

function Evidence({ hit, index }: { readonly hit: Hit; readonly index: number }) {
  const type = hit.documentType ? m.ragSearch.documentType[hit.documentType] : null;
  return (
    <li className="space-y-2 px-5 py-4" data-testid="rag-evidence">
      <div className="flex flex-wrap items-center gap-2">
        <span className="badge badge-sm badge-ghost tabular-nums">{index + 1}</span>
        {type && <span className="badge badge-sm badge-outline">{type}</span>}
        <span className="font-semibold">{hit.sectionPath}</span>
      </div>
      {hit.content ? <Markdown source={hit.content} /> : <p className="text-sm text-base-content/60">{m.ragSearch.noBody}</p>}
      <p className="break-all text-xs text-base-content/50">{m.ragSearch.document(hit.documentId)}</p>
    </li>
  );
}

/** 근거 묶음 — 머리줄("근거 N건")을 누르면 접고 편다(사용자 2026-12-02). 처음엔 늘 접힘(사용자 "무조건 접어서"). 업무 도우미 지난 대화(RagRecordView)도 이것을 쓴다. */
export function EvidenceSection({ count, children }: { readonly count: number; readonly children: ReactNode }) {
  const [open, setOpen] = useState(false);
  return (
    <details
      className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm"
      data-testid="rag-evidence-section"
      open={open}
      onToggle={(e) => setOpen(e.currentTarget.open)}
    >
      <summary className={`flex cursor-pointer list-none items-center gap-2 px-5 py-3 hover:bg-base-200/50 ${open ? 'border-b border-base-300' : ''}`}>
        <span aria-hidden className={`inline-block text-xs text-base-content/60 transition-transform ${open ? 'rotate-90' : ''}`}>
          ▶
        </span>
        <h2 className="font-semibold">{m.ragSearch.evidence(count)}</h2>
        <span className="ml-auto text-xs text-base-content/60">{open ? m.ragSearch.evidenceCollapse : m.ragSearch.evidenceExpand}</span>
      </summary>
      <ul className="divide-y divide-base-300/60">{children}</ul>
    </details>
  );
}

export type RagResult = Result;

function ResultView({ question, result }: { readonly question: string; readonly result: Result }) {
  return (
    <div className="space-y-4" data-testid="rag-result">
      <p className="whitespace-pre-wrap text-sm font-semibold">{`Q. ${question}`}</p>
      <RagAnswer result={result} />
    </div>
  );
}

/** 새 RAG 답 한 건(문서 답·근거·주문 답). 업무 도우미 대화창도 이것으로 그린다(2026-11-30). */
export function RagAnswer({ result }: { readonly result: Result }) {
  // 문서 답은 근거가 하나도 없으면 답이 와도 보이지 않는다(주문 답은 근거 없이 주문 카드로)
  const notFound = result.exit === 'NO_ANSWER' || result.evidence.length === 0;
  return (
    <div className="space-y-4">
      {result.exit === 'ORDER' ? (
        <OrderView result={result} />
      ) : notFound ? (
        <div role="status" data-state="empty" className="alert">
          {m.ragSearch.notFound}
        </div>
      ) : (
        <>
          {result.answer ? (
            <section className="space-y-2 rounded-box border border-base-300 bg-base-100 px-5 py-4 shadow-sm" data-testid="rag-answer">
              <div className="flex flex-wrap items-center gap-2">
                <h2 className="font-semibold">{m.ragSearch.answer}</h2>
                <span className="badge badge-sm badge-warning">{m.ragSearch.answerCaution}</span>
              </div>
              <p className="whitespace-pre-wrap">{result.answer}</p>
            </section>
          ) : (
            <div role="status" className="alert">
              {m.ragSearch.noGeneratedAnswer}
            </div>
          )}
          <EvidenceSection count={result.evidence.length}>
            {result.evidence.map((hit, i) => (
              <Evidence key={hit.chunkId} hit={hit} index={i} />
            ))}
          </EvidenceSection>
        </>
      )}
    </div>
  );
}

export function RagSearchPage() {
  const api = useApi();
  const [question, setQuestion] = useState('');
  const [sent, setSent] = useState('');
  const ask = useCommand(({ q }: { q: string }, key) =>
    request('POST', api.hybridQuery.POST('/rag-searches', { ...commandParams(key), body: { question: q } })),
  );
  const trimmed = question.trim();
  const canSend = trimmed.length > 0 && !ask.busy; // 진행 중·결과 불명이면 새로 보내지 않는다(같은 키 재확인만)

  return (
    <section className="max-w-4xl space-y-4">
      <PageHeader
        title={
          <>
            {m.ragSearch.title}
            {import.meta.env.VITE_PMART_ENV === 'mock' && <span className="badge badge-warning ml-2 align-middle">{m.ragSearch.mockBadge}</span>}
          </>
        }
      />
      <form
        className="space-y-2 rounded-box border border-base-300 bg-base-100 p-4 shadow-sm"
        onSubmit={(e) => {
          e.preventDefault();
          if (!canSend) return;
          ask.reset();
          setSent(trimmed);
          void ask.run({ q: trimmed });
        }}
      >
        <label className="block">
          <span className="text-sm font-bold">{m.ragSearch.questionLabel}</span>
          <textarea
            className="textarea mt-1 w-full resize-y"
            rows={3}
            maxLength={MAX_QUESTION}
            placeholder={m.ragSearch.placeholder}
            value={question}
            disabled={ask.busy}
            onChange={(e) => setQuestion(e.target.value)}
          />
        </label>
        <div className="flex items-center gap-2">
          <span className="mr-auto text-xs opacity-60">{m.ragSearch.counter(question.length, MAX_QUESTION)}</span>
          <button type="submit" className="btn btn-primary btn-sm" disabled={!canSend}>
            {m.ragSearch.send}
          </button>
        </div>
      </form>
      <CommandFeedback command={ask}>{(result) => <ResultView question={sent} result={result} />}</CommandFeedback>
    </section>
  );
}
