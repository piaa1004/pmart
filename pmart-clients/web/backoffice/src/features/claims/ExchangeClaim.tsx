// 교환(EXCHANGE) — claim-service 0.17.0, 백엔드 ADR-0087(고객 앱 교환 접수 — 재발송 흐름).
// - 진행 칸: `Claim.reshipment`(approvalRequired·state·pickupNote·redeliveryNote·cancelledLines) 를 서버 값 그대로 보인다.
//   재고 없음 취소(결정 5)는 cancelledLines 로만 알고, 그 금액은 환불 칸(refunds)에서 본다 — 화면이 금액을 계산하지 않는다.
// - 증빙 사진: `Claim.evidenceRefs`(photoId) → `GET /claims/evidence-photos/{photoId}`. 토큰이 필요해 <img src> 로 바로 못 쓰고 blob URL 로 그린다
//   (문의 사진 InquiryPhotos 와 같은 방식). 못 보는 사진 404·403·503 은 "불러오지 못함"(빈칸·성공으로 보이지 않게). 사진 내용·URL 은 로그에 남기지 않는다.
// - 승인/거절(결정 3): `POST /claims/{id}/decisions` — EXCHANGE 의 UNDER_REVIEW 만, CS_AGENT·OPERATOR_ADMIN 만(그 밖 서버 403).
//   줄 전부 APPROVED 또는 전부 REJECTED(부분 승인 없음), 거절은 rejectReason 필수. 응답은 CommandResponse(202) — status 4값을 그대로 다룬다.
//   APPLIED 면 상세·목록·환불을 다시 읽는다(상태는 서버 값으로만 바뀐다). 결과 짝 조회(`GET …/decisions/{requestId}`)는 계약상 미구현이라 부르지 않고,
//   결과를 모르면(UNKNOWN_RESULT·타임아웃) 같은 키로 다시 보내기 + 상세 새로 고침으로 확인한다(실패로 확정하지 않음).
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';

import { request } from '@pmart/web-core';
import { failureCode, useCommand } from '@pmart/web-ui';
import { commandParams } from '../../api/command';
import type { components } from '../../api/generated/claim';
import { useApi } from '../../app/ApiContext';
import { useSession } from '../../app/SessionContext';
import { CodeLabel, Notice, StatusBadge } from '../../shared/admin';
import { CommandFeedback } from '../../shared/Feedback';
import { messages } from '../../shared/messages';
import { label, text } from '../../shared/ops';
import { SideFields } from '../lookup/parts';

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
          [m.pickupNote, <span key="p" data-testid="exchange-pickup-note">{text(r?.pickupNote)}</span>],
          [m.redeliveryNote, <span key="d" data-testid="exchange-redelivery-note">{text(r?.redeliveryNote)}</span>],
        ]}
      />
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

// ---- 승인/거절 ----

const REJECT_TEXT: Readonly<Record<string, string>> = {
  INVALID_STATE: m.conflict,
  VERSION_CONFLICT: m.conflict,
  CONFLICT: m.conflict,
  UNSUPPORTED_ACTION: m.unsupported,
  VALIDATION_FAILED: m.invalid,
};

/** 교환 승인·거절 — EXCHANGE 의 UNDER_REVIEW 이고 역할이 있을 때만(보낸 뒤에는 결과를 보이려 칸을 남긴다) */
export function ExchangeDecision({ claim }: { readonly claim: Claim }) {
  const api = useApi();
  const queryClient = useQueryClient();
  const canDecide = useCanDecide();
  const [reason, setReason] = useState('');
  const [confirming, setConfirming] = useState<Decision | null>(null);
  const claimId = claim.claimId ?? '';
  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: ['claims', 'detail', claimId] });
    void queryClient.invalidateQueries({ queryKey: ['claims', 'list'] });
    void queryClient.invalidateQueries({ queryKey: ['claims', 'counts'] });
    // 거절 때 낸 교환비 돌려주기는 환불(kind RETURN_FEE)로 생긴다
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

  const awaiting = isAwaitingExchangeApproval(claim.type, claim.state);
  if (!awaiting && decide.phase.kind === 'idle') return null;
  if (awaiting && !canDecide && decide.phase.kind === 'idle') return <Notice>{m.noRole}</Notice>;

  const lineIds = (claim.lines ?? []).flatMap((l) => (l.claimLineId ? [l.claimLineId] : []));
  const done = decide.phase.kind === 'done';
  const locked = decide.busy || done || decide.phase.kind === 'unknown';
  const trimmed = reason.trim();
  const code = decide.phase.kind === 'rejected' ? failureCode(decide.phase.failure) : undefined;
  const run = (decision: Decision) => {
    setConfirming(null);
    if (decide.phase.kind === 'rejected') decide.reset();
    void decide.run({
      // 부분 승인 없음 — 줄 전부 같은 결정(서버가 섞이면 400). pickupRequired 는 계약 기본값(교환은 늘 회수 — 서버는 무시)
      lines: lineIds.map((claimLineId) => ({ claimLineId, decision, pickupRequired: true, ...(decision === 'REJECTED' ? { rejectReason: trimmed } : {}) })),
    });
  };

  return (
    <div className="space-y-3 overflow-hidden rounded-box border border-warning/50 bg-base-100 px-5 py-4 shadow-sm" data-testid="exchange-decision">
      <h2 className="-mx-5 -mt-4 mb-1 border-b border-warning/30 bg-warning/10 px-5 py-3 font-bold">{m.decideTitle}</h2>
      {!done && <p className="text-sm">{m.decideNote}</p>}
      {lineIds.length === 0 && <Notice tone="warning">{m.noLines}</Notice>}
      <label className="flex flex-col gap-1 text-sm">
        {m.rejectReason}
        <textarea className="textarea textarea-sm w-full" rows={2} maxLength={500} value={reason} disabled={locked} onChange={(e) => setReason(e.target.value)} />
      </label>
      <div className="flex flex-wrap gap-2">
        <button type="button" className="btn btn-sm btn-primary" disabled={locked || lineIds.length === 0} onClick={() => setConfirming('APPROVED')}>
          {m.approve}
        </button>
        <button type="button" className="btn btn-sm btn-outline btn-error" disabled={locked || lineIds.length === 0 || trimmed.length === 0} onClick={() => setConfirming('REJECTED')}>
          {m.reject}
        </button>
      </div>
      {code !== undefined && REJECT_TEXT[code] && (
        <p className="text-sm text-warning" data-testid="exchange-decision-rejected">
          {REJECT_TEXT[code]}
        </p>
      )}
      <CommandFeedback command={decide} unknown={{ body: m.unknown }}>
        {(r) => <DecisionResult result={r} claimState={claim.state} />}
      </CommandFeedback>

      {/* 확인 상자 — 승인은 실제 재발송, 거절은 클레임 종료(되돌릴 수 없음) */}
      {confirming && (
        <div className="modal modal-open" role="dialog" aria-modal="true" aria-labelledby="exchange-decision-title" data-testid="exchange-decision-confirm">
          <div className="modal-box space-y-3">
            <h3 id="exchange-decision-title" className="text-lg font-bold">
              {confirming === 'APPROVED' ? m.confirmApproveTitle : m.confirmRejectTitle}
            </h3>
            <ul className="list-disc space-y-1 pl-5 text-sm text-base-content/75">
              {(confirming === 'APPROVED' ? m.confirmApprove : m.confirmReject).map((p) => (
                <li key={p}>{p}</li>
              ))}
            </ul>
            {confirming === 'REJECTED' && <p className="whitespace-pre-wrap rounded-box bg-base-200 px-3 py-2 text-sm">{trimmed}</p>}
            <div className="modal-action">
              <button type="button" className="btn btn-sm btn-ghost" onClick={() => setConfirming(null)}>
                {m.keep}
              </button>
              <button type="button" className={`btn btn-sm ${confirming === 'APPROVED' ? 'btn-primary' : 'btn-error'}`} disabled={decide.busy} onClick={() => run(confirming)}>
                {confirming === 'APPROVED' ? m.doApprove : m.doReject}
              </button>
            </div>
          </div>
          <button type="button" className="modal-backdrop" aria-hidden="true" tabIndex={-1} onClick={() => setConfirming(null)} />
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
