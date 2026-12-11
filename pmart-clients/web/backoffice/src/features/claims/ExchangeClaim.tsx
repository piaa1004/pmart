// 교환(EXCHANGE) — claim-service 0.18.0, 백엔드 ADR-0087(고객 앱 교환 접수 — 재발송 흐름).
// - 진행 칸: `Claim.reshipment`(approvalRequired·state·pickupNote·redeliveryNote·cancelledLines) 를 서버 값 그대로 보인다.
//   재고 없음 취소(결정 5)는 cancelledLines 로만 알고, 그 금액은 환불 칸(refunds)에서 본다 — 화면이 금액을 계산하지 않는다.
//   (0.18.0) 기존 상품 회수는 재배달과 따로인 회수 배송(`Claim.pickup` — 반품과 같은 칸)이라 회수 상태·시도도 같이 보인다.
//   교환은 재발송 결과와 회수 수령이 모두 끝나야 종료 — 종료 판정은 서버 상태 그대로.
// - 증빙 사진: `Claim.evidenceRefs`(photoId) → `GET /claims/evidence-photos/{photoId}`. 토큰이 필요해 <img src> 로 바로 못 쓰고 blob URL 로 그린다
//   (문의 사진 InquiryPhotos 와 같은 방식). 못 보는 사진 404·403·503 은 "불러오지 못함"(빈칸·성공으로 보이지 않게). 사진 내용·URL 은 로그에 남기지 않는다.
// - (0.19.0) 직원이 "안 날부터 30일"로 받은 교환은 `reshipment.lateDiscovery`(안 날·근거·접수 직원)를 보인다 — 직원 응답에만 note·recordedBy.
// - 승인/거절(결정 3, 0.18.0 부분 승인): `POST /claims/{id}/decisions` — EXCHANGE 의 UNDER_REVIEW 만, CS_AGENT·OPERATOR_ADMIN 만(그 밖 서버 403).
//   클레임 줄마다 한 번씩 APPROVED(approvedQty 1~신청 수량, 묶음 배수) 또는 REJECTED(rejectReason 필수). 하나라도 승인이면 IN_PROGRESS, 전부 거절이면 REJECTED(서버 판정).
//   응답은 CommandResponse(202) — status 4값을 그대로 다룬다.
//   APPLIED 면 상세·목록·환불을 다시 읽는다(상태는 서버 값으로만 바뀐다). 결과 짝 조회(`GET …/decisions/{requestId}`)는 계약상 미구현이라 부르지 않고,
//   결과를 모르면(UNKNOWN_RESULT·타임아웃) 같은 키로 다시 보내기 + 상세 새로 고침으로 확인한다(실패로 확정하지 않음).
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';

import { request } from '@pmart/web-core';
import { failureCode, useCommand } from '@pmart/web-ui';
import { commandParams } from '../../api/command';
import type { components } from '../../api/generated/claim';
import type { components as OrderC } from '../../api/generated/order';
import { useApi } from '../../app/ApiContext';
import { useSession } from '../../app/SessionContext';
import { CodeLabel, Notice, StatusBadge } from '../../shared/admin';
import { CommandFeedback } from '../../shared/Feedback';
import { messages } from '../../shared/messages';
import { label, text } from '../../shared/ops';
import { SideFields, StaffName } from '../lookup/parts';

const m = messages.claims.exchange;
type Claim = components['schemas']['Claim'];
type CommandResponse = components['schemas']['CommandResponse'];
type Decision = 'APPROVED' | 'REJECTED';

/** 교환 승인 대기 — 상담원 결정을 기다리는 교환(목록·상세 상태 글자를 "심사 중" 대신 이걸로) */
export const isAwaitingExchangeApproval = (type: string | null | undefined, state: string | null | undefined) => type === 'EXCHANGE' && state === 'UNDER_REVIEW';

/** 결정할 수 있는 역할(계약 — CS_AGENT·OPERATOR_ADMIN). 판정은 서버(403) — 화면은 단추를 보일지만 정한다 */
function useCanDecide() {
  const { session } = useSession();
  const roles = session?.roles ?? [];
  return roles.includes('CS_AGENT') || roles.includes('OPERATOR_ADMIN');
}

// ---- 증빙 사진 ----

function useEvidencePhoto(photoId: string) {
  const api = useApi();
  return useQuery({
    queryKey: ['claims', 'evidence-photo', photoId],
    // 같은 photoId 의 본문은 바뀌지 않는다 — blob URL 을 다시 쓴다
    staleTime: Infinity,
    gcTime: Infinity,
    retry: false,
    queryFn: async () => {
      const blob = await request('GET', api.claims.GET('/claims/evidence-photos/{photoId}', { params: { path: { photoId } }, parseAs: 'blob' }));
      return URL.createObjectURL(blob);
    },
  });
}

function Thumb({ photoId, index, onOpen }: { readonly photoId: string; readonly index: number; readonly onOpen: () => void }) {
  const q = useEvidencePhoto(photoId);
  if (q.isPending) return <span className="loading loading-spinner loading-sm" />;
  if (q.isError)
    return (
      <span className="flex flex-col items-start gap-1 text-xs text-error" data-testid="evidence-photo-error">
        {m.photoUnavailable}
        <button type="button" className="btn btn-ghost btn-xs" onClick={() => void q.refetch()}>
          {messages.retry}
        </button>
      </span>
    );
  return (
    <button type="button" className="overflow-hidden rounded-lg border border-base-300 transition hover:ring-2 hover:ring-primary/40" aria-label={m.photoOpen(index + 1)} onClick={onOpen}>
      <img src={q.data} alt={m.photoAlt(index + 1)} className="h-20 w-20 object-cover" />
    </button>
  );
}

function Large({ photoId, index, onClose }: { readonly photoId: string; readonly index: number; readonly onClose: () => void }) {
  const q = useEvidencePhoto(photoId);
  return (
    <figure className="space-y-2 rounded-box border border-base-300 bg-base-100 p-3" data-testid="evidence-photo-large">
      {q.data && <img src={q.data} alt={m.photoAlt(index + 1)} className="max-h-[70vh] max-w-full object-contain" />}
      <figcaption className="flex items-center gap-2 text-xs opacity-70">
        {m.photoAlt(index + 1)}
        <button type="button" className="btn btn-ghost btn-xs" onClick={onClose}>
          {m.photoClose}
        </button>
      </figcaption>
    </figure>
  );
}

export function EvidencePhotos({ photoIds }: { readonly photoIds: readonly string[] | undefined }) {
  const [open, setOpen] = useState<number | null>(null);
  const ids = photoIds ?? [];
  if (ids.length === 0) return <p className="text-sm text-base-content/55">{m.noPhotos}</p>;
  const big = open === null ? undefined : ids[open];
  return (
    <section className="space-y-2" aria-label={m.photos(ids.length)}>
      <h3 className="text-xs font-semibold text-base-content/60">{m.photos(ids.length)}</h3>
      <ul className="flex flex-wrap gap-2">
        {ids.map((id, i) => (
          <li key={id} data-testid="evidence-photo">
            <Thumb photoId={id} index={i} onOpen={() => setOpen(i)} />
          </li>
        ))}
      </ul>
      {big && open !== null && <Large photoId={big} index={open} onClose={() => setOpen(null)} />}
    </section>
  );
}

// ---- 교환 진행 ----

/** 교환 진행 — 승인 필요 여부·재발송 상태·라이더 요청사항·재고 없음 취소 품목·증빙 사진(서버 값 그대로) */
export function ExchangeProgress({ claim }: { readonly claim: Claim }) {
  const r = claim.reshipment;
  const pickup = claim.pickup;
  const cancelled = r?.cancelledLines ?? [];
  // 취소 품목 이름 — 이 클레임 줄의 접수 때 사본(claim 0.14.0)에서. 없으면 SKU
  const nameOf = (orderLineId: string, sku: string | undefined) => {
    const line = (claim.lines ?? []).find((l) => l.orderLineId === orderLineId);
    return line?.productName ? `${line.productName}${line.optionLabel ? ` ${line.optionLabel}` : ''}` : text(sku ?? line?.sku);
  };
  return (
    <div className="space-y-4" data-testid="exchange-progress">
      <SideFields
        rows={[
          [
            m.approval,
            r?.approvalRequired === undefined ? (
              messages.none
            ) : (
              <StatusBadge key="a" tone={r.approvalRequired ? 'warning' : 'ghost'} testId="exchange-approval-required">
                {r.approvalRequired ? m.approvalRequired : m.approvalNotRequired}
              </StatusBadge>
            ),
          ],
          [m.reshipmentState, r?.state ? <CodeLabel key="s" code={r.state} names={messages.claims.reshipmentStateName} /> : messages.none],
          // (0.18.0) 기존 상품 회수 배송 — 반품과 같은 Claim.pickup 칸. 승인 전에는 아직 없다(요청 전)
          [
            m.pickupState,
            <span key="ps" data-testid="exchange-pickup-state">
              {pickup?.state ? <CodeLabel code={pickup.state} names={messages.claims.pickupStateName} /> : m.pickupNotYet}
            </span>,
          ],
          pickup?.attempts !== undefined && [
            messages.returns.pickupAttempts,
            <span key="pa" data-testid="exchange-pickup-attempts">
              {messages.returns.attempts(text(pickup.attempts), text(pickup.failedAttempts))}
              {pickup.retryAllowed === false && <span className="text-warning">{` · ${messages.returns.noMoreRetry}`}</span>}
            </span>,
          ],
          [m.pickupNote, <span key="p" data-testid="exchange-pickup-note">{text(r?.pickupNote)}</span>],
          [m.redeliveryNote, <span key="d" data-testid="exchange-redelivery-note">{text(r?.redeliveryNote)}</span>],
        ]}
      />
      {r?.lateDiscovery && (
        <div className="space-y-1 rounded-box border border-info/40 bg-info/5 px-3 py-2" data-testid="exchange-late-discovery">
          <h3 className="text-sm font-semibold">{m.lateDiscovery}</h3>
          <p className="text-xs text-base-content/60" data-testid="exchange-late-hint">
            {(claim.lines ?? []).some((l) => l.windowRule === 'DEFECT_AWARE_30D') ? m.lateHint : m.lateRecordOnly}
          </p>
          <SideFields
            rows={[
              [m.lateDiscoveredAt, <span key="ld" data-testid="exchange-late-date">{text(r.lateDiscovery.discoveredAt)}</span>],
              [m.lateNote, <span key="ln" className="whitespace-pre-wrap" data-testid="exchange-late-note">{text(r.lateDiscovery.note)}</span>],
              [m.lateRecordedBy, <span key="lr" data-testid="exchange-late-recorded-by"><StaffName id={r.lateDiscovery.recordedBy} /></span>],
            ]}
          />
        </div>
      )}
      <p className="text-xs text-base-content/60">{m.closeRule}</p>
      {cancelled.length > 0 && (
        <div className="space-y-1" data-testid="exchange-cancelled-lines">
          <h3 className="text-sm font-semibold">{m.cancelledLines}</h3>
          <ul className="list-disc space-y-0.5 pl-5 text-sm">
            {cancelled.map((l, i) => (
              <li key={`${l.orderLineId}-${i}`}>
                {nameOf(l.orderLineId, l.sku)} · {m.qty(l.qty)}
              </li>
            ))}
          </ul>
          <p className="text-xs text-base-content/60">{m.cancelledNote}</p>
        </div>
      )}
      <div className="border-t border-base-300 pt-3">
        <EvidencePhotos photoIds={claim.evidenceRefs} />
      </div>
    </div>
  );
}

// ---- 승인/거절(줄별 — claim 0.18.0 부분 승인) ----

const REJECT_TEXT: Readonly<Record<string, string>> = {
  INVALID_STATE: m.conflict,
  VERSION_CONFLICT: m.conflict,
  CONFLICT: m.conflict,
  UNSUPPORTED_ACTION: m.unsupported,
  VALIDATION_FAILED: m.invalid,
};

type ClaimLine = components['schemas']['ClaimLine'];
type OrderLine = OrderC['schemas']['OrderLine'];
/** 줄 하나의 결정 초안 — 승인 수량은 입력 글자 그대로(검사는 lineCheck) */
type Draft = { readonly decision: Decision; readonly qty: string; readonly reason: string };
type Row = { readonly id: string; readonly line: ClaimLine; readonly requested: number; readonly bundle: number; readonly draft: Draft };

const gcd = (a: number, b: number): number => (b === 0 ? a : gcd(b, a % b));

/**
 * 수량 행사(1+1·2+1) 줄의 묶음 단위 — 계약(claim POST /claims): 원수량 ÷ gcd(유상, 무료). 무료가 없거나 모르면 1.
 * 직원은 교환 자격 조회(고객 전용)의 bundleSize 를 못 읽어 order 직원 상세 줄(paidQuantity·freeQuantity, order 0.26.0)로 같은 값을 낸다.
 * 화면 검사는 돕기만 — 최종 판정은 서버(묶음 배수가 아니면 400)
 */
export function bundleSizeOf(line: OrderLine | undefined): number {
  const paid = line?.paidQuantity ?? 0;
  const free = line?.freeQuantity ?? 0;
  if (paid <= 0 || free <= 0) return 1;
  const total = line?.originalQty ?? paid + free;
  const unit = total / gcd(paid, free);
  return Number.isInteger(unit) && unit > 1 ? unit : 1;
}

/** 줄 검사 — 승인: 1 이상·신청 수량 이하·묶음 배수, 거절: 사유 필수(계약 0.18.0). 맞으면 null */
function lineCheck(r: Row): string | null {
  if (r.draft.decision === 'REJECTED') return r.draft.reason.trim() ? null : m.reasonRequired;
  const n = /^\d+$/.test(r.draft.qty.trim()) ? Number(r.draft.qty.trim()) : NaN;
  if (!Number.isInteger(n) || n < 1 || n > r.requested || n % r.bundle !== 0) return m.qtyRange(r.requested, r.bundle);
  return null;
}

const lineName = (l: ClaimLine) => (l.productName ? `${l.productName}${l.optionLabel ? ` ${l.optionLabel}` : ''}` : text(l.sku));

/** 교환 승인·거절 — EXCHANGE 의 UNDER_REVIEW 이고 역할이 있을 때만(보낸 뒤에는 결과를 보이려 칸을 남긴다). 줄마다 승인(수량)·거절(사유) */
export function ExchangeDecision({ claim }: { readonly claim: Claim }) {
  const api = useApi();
  const queryClient = useQueryClient();
  const canDecide = useCanDecide();
  const [drafts, setDrafts] = useState<Readonly<Record<string, Draft>>>({});
  const [confirming, setConfirming] = useState(false);
  const claimId = claim.claimId ?? '';
  const awaiting = isAwaitingExchangeApproval(claim.type, claim.state);
  // 묶음 단위(1+1·2+1)를 알려고 주문 직원 상세를 읽는다(반품 접수 화면과 같은 캐시). 못 읽으면 단위 1 — 서버가 최종 판정
  const order = useQuery({
    queryKey: ['orders', 'lookup', claim.orderId ?? ''],
    enabled: awaiting && canDecide && Boolean(claim.orderId),
    retry: false,
    queryFn: () => request('GET', api.orders.GET('/orders/lookups/{orderId}', { params: { path: { orderId: claim.orderId ?? '' } } })),
  });
  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: ['claims', 'detail', claimId] });
    void queryClient.invalidateQueries({ queryKey: ['claims', 'list'] });
    void queryClient.invalidateQueries({ queryKey: ['claims', 'counts'] });
    // 전부 거절 때 낸 교환비 돌려주기는 환불(kind RETURN_FEE)로 생긴다
    void queryClient.invalidateQueries({ queryKey: ['claims', 'refunds', claimId] });
  };
  const decide = useCommand(async (body: components['schemas']['ClaimDecisionRequest'], key): Promise<CommandResponse> => {
    try {
      return await request(
        'POST',
        api.claims.POST('/claims/{claimId}/decisions', { ...commandParams(key, { path: { claimId }, ...(claim.version !== undefined ? { version: claim.version } : {}) }), body }),
      );
    } finally {
      // 반영·접수·거절·결과 모름 어느 쪽이든 상태는 서버 값으로 다시 읽는다(APPLIED 면 바뀐 상태가 보인다)
      refresh();
    }
  });

  if (!awaiting && decide.phase.kind === 'idle') return null;
  if (awaiting && !canDecide && decide.phase.kind === 'idle') return <Notice>{m.noRole}</Notice>;

  const orderLines = order.data?.lines ?? [];
  const rows: Row[] = (claim.lines ?? []).flatMap((line) => {
    if (!line.claimLineId) return [];
    const requested = line.requestedQty ?? 0;
    const bundle = bundleSizeOf(orderLines.find((o) => o.orderLineId === line.orderLineId));
    const draft = drafts[line.claimLineId] ?? { decision: 'APPROVED' as const, qty: String(requested), reason: '' };
    return [{ id: line.claimLineId, line, requested, bundle, draft }];
  });
  const done = decide.phase.kind === 'done';
  const locked = decide.busy || done || decide.phase.kind === 'unknown';
  const errors = new Map(rows.map((r) => [r.id, lineCheck(r)] as const));
  const valid = rows.length > 0 && [...errors.values()].every((e) => e === null);
  const approvedRows = rows.filter((r) => r.draft.decision === 'APPROVED');
  const rejectedRows = rows.filter((r) => r.draft.decision === 'REJECTED');
  const approvedQty = approvedRows.reduce((sum, r) => sum + (Number(r.draft.qty.trim()) || 0), 0);
  const allRejected = approvedRows.length === 0;
  const code = decide.phase.kind === 'rejected' ? failureCode(decide.phase.failure) : undefined;

  const patch = (r: Row, next: Partial<Draft>) => setDrafts((d) => ({ ...d, [r.id]: { ...r.draft, ...next } }));
  // 빠른 단추 — 모두 승인은 신청 수량으로 되돌리고, 모두 거절은 적어 둔 사유를 남긴다
  const setAll = (decision: Decision) =>
    setDrafts(Object.fromEntries(rows.map((r) => [r.id, { ...r.draft, decision, ...(decision === 'APPROVED' ? { qty: String(r.requested) } : {}) }])));
  const run = () => {
    setConfirming(false);
    if (!valid) return;
    if (decide.phase.kind === 'rejected') decide.reset();
    void decide.run({
      // 클레임 줄마다 한 번씩(빠지거나 겹치면 서버 400). pickupRequired 는 계약 기본값(교환은 늘 회수 — 서버는 무시)
      lines: rows.map((r) =>
        r.draft.decision === 'APPROVED'
          ? { claimLineId: r.id, decision: 'APPROVED' as const, approvedQty: Number(r.draft.qty.trim()), pickupRequired: true }
          : { claimLineId: r.id, decision: 'REJECTED' as const, pickupRequired: true, rejectReason: r.draft.reason.trim() },
      ),
    });
  };
  const summary = m.summary(approvedRows.length, approvedQty, rejectedRows.length);
  // 확인 상자 안내 — 전부 거절이면 종료 안내, 승인이 있으면 재발송·회수 안내(+ 부분이면 거절 줄 안내)
  const bullets: readonly string[] = allRejected ? m.confirmReject : rejectedRows.length > 0 ? [...m.confirmApprove, m.confirmPartial] : m.confirmApprove;

  return (
    <div className="space-y-3 overflow-hidden rounded-box border border-warning/50 bg-base-100 px-5 py-4 shadow-sm" data-testid="exchange-decision">
      <h2 className="-mx-5 -mt-4 mb-1 border-b border-warning/30 bg-warning/10 px-5 py-3 font-bold">{m.decideTitle}</h2>
      {!done && <p className="text-sm">{m.decideNote}</p>}
      {rows.length === 0 && <Notice tone="warning">{m.noLines}</Notice>}
      {rows.length > 0 && (
        <div className="flex flex-wrap gap-2">
          <button type="button" className="btn btn-xs" disabled={locked} onClick={() => setAll('APPROVED')}>
            {m.approveAll}
          </button>
          <button type="button" className="btn btn-xs" disabled={locked} onClick={() => setAll('REJECTED')}>
            {m.rejectAll}
          </button>
        </div>
      )}
      <ul className="divide-y divide-base-300 rounded-box border border-base-300">
        {rows.map((r) => {
          const error = errors.get(r.id) ?? null;
          const approve = r.draft.decision === 'APPROVED';
          return (
            <li key={r.id} className="space-y-2 px-3 py-2" data-testid="exchange-decision-line" aria-label={lineName(r.line)}>
              <div className="flex flex-wrap items-baseline justify-between gap-2">
                <p className="text-sm font-medium">
                  {lineName(r.line)}
                  {r.line.productName && <span className="ml-2 font-mono text-xs font-normal text-base-content/50">{`SKU ${text(r.line.sku)}`}</span>}
                </p>
                <p className="text-xs text-base-content/60">
                  {m.requestedQty(r.requested)}
                  {r.bundle > 1 && <span data-testid="exchange-decision-bundle">{` · ${m.bundle(r.bundle)}`}</span>}
                </p>
              </div>
              <fieldset className="flex flex-wrap items-center gap-3 text-sm" disabled={locked}>
                <legend className="sr-only">{m.lineDecision(lineName(r.line))}</legend>
                <label className="flex items-center gap-1">
                  <input type="radio" className="radio radio-sm radio-primary" name={`exchange-decision-${r.id}`} checked={approve} onChange={() => patch(r, { decision: 'APPROVED' })} />
                  {m.lineApprove}
                </label>
                <label className="flex items-center gap-1">
                  <input type="radio" className="radio radio-sm radio-error" name={`exchange-decision-${r.id}`} checked={!approve} onChange={() => patch(r, { decision: 'REJECTED' })} />
                  {m.lineReject}
                </label>
                {approve ? (
                  <label className="flex items-center gap-1">
                    {m.approvedQty}
                    <input
                      type="number"
                      className={`input input-sm w-24 ${error ? 'input-error' : ''}`}
                      min={r.bundle}
                      max={r.requested}
                      step={r.bundle}
                      inputMode="numeric"
                      value={r.draft.qty}
                      aria-invalid={error ? true : undefined}
                      onChange={(e) => patch(r, { qty: e.target.value })}
                    />
                  </label>
                ) : (
                  <label className="flex min-w-60 flex-1 items-center gap-1">
                    {m.lineRejectReason}
                    <input
                      type="text"
                      className={`input input-sm flex-1 ${error ? 'input-error' : ''}`}
                      maxLength={500}
                      value={r.draft.reason}
                      aria-invalid={error ? true : undefined}
                      onChange={(e) => patch(r, { reason: e.target.value })}
                    />
                  </label>
                )}
              </fieldset>
              {error && !locked && (
                <p className="text-xs text-error" data-testid="exchange-decision-line-error">
                  {error}
                </p>
              )}
            </li>
          );
        })}
      </ul>
      {rows.length > 0 && (
        <div className="flex flex-wrap items-center gap-3">
          <button type="button" className="btn btn-sm btn-primary" disabled={locked || !valid} onClick={() => setConfirming(true)}>
            {m.submit}
          </button>
          <span className="text-sm text-base-content/70" data-testid="exchange-decision-summary">
            {summary}
          </span>
        </div>
      )}
      {code !== undefined && REJECT_TEXT[code] && (
        <p className="text-sm text-warning" data-testid="exchange-decision-rejected">
          {REJECT_TEXT[code]}
        </p>
      )}
      <CommandFeedback command={decide} unknown={{ body: m.unknown }}>
        {(r) => <DecisionResult result={r} claimState={claim.state} />}
      </CommandFeedback>

      {/* 확인 상자 — 승인은 실제 재발송·회수, 전부 거절은 클레임 종료(되돌릴 수 없음) */}
      {confirming && (
        <div className="modal modal-open" role="dialog" aria-modal="true" aria-labelledby="exchange-decision-title" data-testid="exchange-decision-confirm">
          <div className="modal-box space-y-3">
            <h3 id="exchange-decision-title" className="text-lg font-bold">
              {m.confirmTitle}
            </h3>
            <p className="font-semibold" data-testid="exchange-decision-confirm-summary">
              {summary}
            </p>
            <ul className="space-y-1 rounded-box bg-base-200 px-3 py-2 text-sm">
              {rows.map((r) => (
                <li key={r.id}>
                  {lineName(r.line)} — {r.draft.decision === 'APPROVED' ? m.confirmLineApproved(Number(r.draft.qty.trim())) : m.confirmLineRejected(r.draft.reason.trim())}
                </li>
              ))}
            </ul>
            <ul className="list-disc space-y-1 pl-5 text-sm text-base-content/75">
              {bullets.map((p) => (
                <li key={p}>{p}</li>
              ))}
            </ul>
            <div className="modal-action">
              <button type="button" className="btn btn-sm btn-ghost" onClick={() => setConfirming(false)}>
                {m.keep}
              </button>
              <button type="button" className={`btn btn-sm ${allRejected ? 'btn-error' : 'btn-primary'}`} disabled={decide.busy || !valid} onClick={run}>
                {allRejected ? m.doReject : m.doSend}
              </button>
            </div>
          </div>
          <button type="button" className="modal-backdrop" aria-hidden="true" tabIndex={-1} onClick={() => setConfirming(false)} />
        </div>
      )}
    </div>
  );
}

/** CommandResponse status 4값 — ACCEPTED 를 성공으로 보이지 않는다. 반영 뒤 상태는 다시 읽은 클레임 값 */
function DecisionResult({ result, claimState }: { readonly result: CommandResponse; readonly claimState: string | null | undefined }) {
  switch (result.status) {
    case 'APPLIED':
      return (
        <p role="status" className="text-sm text-success" data-testid="exchange-decision-done">
          {m.applied(label(messages.claims.stateName, claimState ?? null))}
        </p>
      );
    case 'ACCEPTED':
      return (
        <p role="status" className="text-sm text-info" data-testid="exchange-decision-accepted">
          {m.accepted}
        </p>
      );
    case 'REJECTED':
      return (
        <p role="alert" className="text-sm text-error" data-testid="exchange-decision-server-rejected">
          {m.rejected(result.nextAction ?? result.status)}
        </p>
      );
    default:
      return (
        <p role="status" className="text-sm text-warning" data-testid="exchange-decision-unknown">
          {m.unknown}
        </p>
      );
  }
}
