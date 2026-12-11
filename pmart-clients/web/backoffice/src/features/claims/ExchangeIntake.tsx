// 고객센터 교환 접수 — claim-service 0.17.0~0.19.0(ADR-0087). 직원(CS_AGENT·OPERATOR_ADMIN)이 고객 대신 EXCHANGE 를 접수한다.
// - 접수: `POST /claims` {orderId, type EXCHANGE, channel CS, lines(orderLineId·qty), reason, reasonDetail?, evidenceRefs?, identityCheck, pickupNote?, redeliveryNote?, lateDiscovery?} → 201 Claim.
//   본인 확인은 반품과 같다(방법만, OTHER 면 메모). exchangeSku 는 보내지 않는다(같은 SKU·같은 수량만). caseRef 는 계약상 RETURN·CANCEL 용이라 보내지 않는다.
// - 사유: 고객 사유(CHANGE_OF_MIND·ADDRESS_ERROR) = 교환비(FEE_PENDING — 고객이 앱에서 결제). 그 밖(DEFECT·WRONG_ITEM·NOT_AS_ADVERTISED·DAMAGED_IN_DELIVERY·OTHER)
//   = 교환비 없음, reasonDetail(1자 이상) + 사진 1~3장 필수. MISSING_ITEM 은 교환 사유가 아니라 고르지 못하게 뺀다(서버 400).
// - 사진: 접수 단추를 누를 때 `POST /claims/evidence-photos`(multipart, 한 장씩) 로 올린 뒤 photoId 를 evidenceRefs 에 넣는다.
//   장마다 멱등 키를 따로 쓰되 접수 행위의 키에서 만든다(`<접수 키>-photo-<n>`) — "같은 요청으로 결과 확인"(resend)은 같은 사진 키를 다시 써서 같은 photoId 를 받는다.
//   새로 누르면(새 행위) 새 키 — 붙지 않은 옛 사진은 서버가 24시간 뒤 지운다.
// - (0.19.0) 늦게 안 하자 `lateDiscovery {discoveredAt(한국 날짜), note}` — 회사 잘못 기한 사유(DEFECT·WRONG_ITEM·NOT_AS_ADVERTISED·DAMAGED_IN_DELIVERY)일 때만 칸을 보이고 보낸다.
//   받은 뒤 3개월이 지났어도 안 날 + 30일 안이면 서버가 받는다(줄 windowRule DEFECT_AWARE_30D). 안 날은 오늘까지(max) — 수령일 이후인지는 서버가 본다(400).
// - 기한: 직원은 교환 자격 조회(고객 전용 — 품목 receivedAt·기한)를 못 읽고, 직원 주문 상세에는 품목 수령 시각이 없다 → 화면은 규칙만 안내, 판정은 서버.
//   422 CLAIM_WINDOW_EXPIRED 면 details(field `lines[<orderLineId>]`)를 품목 이름으로 바꿔 보이고, 회사 잘못 사유면 "안 날 적기"를 권한다.
// - 결과: 201 Claim(반영) → 클레임 상세로 간다. 혹시 CommandResponse 로 오면 ACCEPTED 는 성공으로 보이지 않고, 결과 불명은 같은 키로 다시 보낸다(CommandFeedback).
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useRef, useState } from 'react';
import { Link, useNavigate } from 'react-router';

import { ProblemFailure, request } from '@pmart/web-core';
import { failureCode, QueryState, toUiState, useCommand } from '@pmart/web-ui';
import { commandParams, IdempotencyKey } from '../../api/command';
import type { components } from '../../api/generated/claim';
import type { components as OrderC } from '../../api/generated/order';
import { useApi } from '../../app/ApiContext';
import { DataTable } from '../../shared/admin';
import { CommandFeedback } from '../../shared/Feedback';
import { messages } from '../../shared/messages';
import { label, seoulToday, text } from '../../shared/ops';
import { multipart } from '../products/ProductImportPage';
import { bundleSizeOf } from './ExchangeClaim';
import { CARD, OrderIntakeShell, StepTitle } from './ReturnClaim';

const m = messages.exchangeIntake;
type Claim = components['schemas']['Claim'];
type CreateClaim = components['schemas']['CreateClaimRequest'];
type Reason = components['schemas']['ClaimReason'];
type Method = components['schemas']['IdentityCheck']['method'];
type OrderLine = OrderC['schemas']['OrderLine'];

/** 직원 교환 사유(계약 0.17.0) — MISSING_ITEM 은 교환 사유가 아니다(400) */
export const EXCHANGE_REASONS: readonly Reason[] = ['CHANGE_OF_MIND', 'ADDRESS_ERROR', 'DEFECT', 'WRONG_ITEM', 'NOT_AS_ADVERTISED', 'DAMAGED_IN_DELIVERY', 'OTHER'];
/** 고객 사유 — 교환비(FEE_PENDING), 사진·사유 내용 필요 없음 */
const FEE_REASONS: readonly Reason[] = ['CHANGE_OF_MIND', 'ADDRESS_ERROR'];
/** 회사 잘못 기한(3개월) 사유 — 이때만 "안 날부터 30일"(0.19.0 lateDiscovery)을 쓸 수 있다. OTHER 는 7일 기한이라 빠진다 */
const LATE_REASONS: readonly Reason[] = ['DEFECT', 'WRONG_ITEM', 'NOT_AS_ADVERTISED', 'DAMAGED_IN_DELIVERY'];
const METHODS: readonly Method[] = ['ORDER_DETAILS_MATCH', 'APP_SIGNED_IN_CHAT', 'OTHER'];

export const needsEvidence = (r: Reason | '') => r !== '' && !FEE_REASONS.includes(r);
export const lateDiscoveryAllowed = (r: Reason | '') => r !== '' && LATE_REASONS.includes(r);

const PHOTO_TYPES = ['image/jpeg', 'image/png', 'image/webp'];
const PHOTO_MAX_BYTES = 10 * 1024 * 1024;
const MAX_PHOTOS = 3;

/** 접수 거절 코드 → 안내(오류 분기는 Problem code 로만). CLAIM_WINDOW_EXPIRED 는 품목별로 따로 그린다 */
const REJECT_TEXT: Readonly<Record<string, string>> = {
  QUANTITY_EXCEEDS_AVAILABLE: m.qtyExceeded,
  NOT_HANDED_OVER: m.notHandedOver,
  NOT_DELIVERED_YET: m.notDelivered,
  RETURN_BUNDLE_REQUIRED: m.bundleRequired,
  DUPLICATE_CLAIM: m.duplicate,
  EVIDENCE_REQUIRED: m.evidenceRequired,
  PHOTO_NOT_FOUND: m.photoNotFound,
  PHOTO_INVALID: m.photoInvalid,
};

const lineName = (l: OrderLine) => `${text(l.productName ?? l.sku)}${l.optionLabel ? ` · ${l.optionLabel}` : ''}`;

/** 접수 결과 — 계약은 201 Claim. 혹시 CommandResponse(status 4값)로 오면 그 값대로(ACCEPTED 는 성공 아님) */
type Outcome = { readonly kind: 'claim'; readonly claim: Claim } | { readonly kind: 'accepted' } | { readonly kind: 'rejected'; readonly code: string };
export function outcomeOf(result: unknown): Outcome {
  const status = typeof result === 'object' && result !== null && 'status' in result ? (result as { status?: unknown }).status : undefined;
  if (status === 'ACCEPTED' || status === 'UNKNOWN_RESULT') return { kind: 'accepted' };
  if (status === 'REJECTED') {
    const next = (result as { nextAction?: unknown }).nextAction;
    return { kind: 'rejected', code: typeof next === 'string' ? next : 'REJECTED' };
  }
  return { kind: 'claim', claim: result as Claim };
}

/** 422 CLAIM_WINDOW_EXPIRED details → 품목별 [orderLineId, 서버 설명] (field `lines[<orderLineId>]`) */
export function expiredLinesOf(failure: unknown): ReadonlyArray<{ readonly orderLineId: string; readonly why: string }> {
  if (!(failure instanceof ProblemFailure)) return [];
  return failure.problem.details.flatMap((d) => {
    const match = /^lines\[(.+)\]$/.exec(d.field ?? '');
    return match?.[1] ? [{ orderLineId: match[1], why: d.reason ?? '' }] : [];
  });
}

interface Vars {
  readonly body: CreateClaim;
  readonly photos: readonly File[];
}

function ExchangeForm({ orderId }: { readonly orderId: string }) {
  const api = useApi();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const order = useQuery({
    queryKey: ['orders', 'lookup', orderId],
    queryFn: () => request('GET', api.orders.GET('/orders/lookups/{orderId}', { params: { path: { orderId } } })),
  });
  const [qty, setQty] = useState<Record<string, number>>({});
  const [reason, setReason] = useState<Reason | ''>('');
  const [reasonDetail, setReasonDetail] = useState('');
  const [photos, setPhotos] = useState<readonly File[]>([]);
  const [photoError, setPhotoError] = useState<string | null>(null);
  const [lateOn, setLateOn] = useState(false);
  const [lateDate, setLateDate] = useState('');
  const [lateNote, setLateNote] = useState('');
  const [pickupNote, setPickupNote] = useState('');
  const [redeliveryNote, setRedeliveryNote] = useState('');
  const [method, setMethod] = useState<Method | ''>('');
  const [methodNote, setMethodNote] = useState('');
  const lateRef = useRef<HTMLInputElement>(null);
  const lateDateHintId = useId();
  const today = seoulToday();

  const create = useCommand(async ({ body, photos: files }: Vars, key) => {
    try {
      // 사진은 한 장씩 — 키는 접수 행위 키에서(같은 요청 다시 보내기 = 같은 photoId)
      const evidenceRefs: string[] = [];
      for (const [i, file] of files.entries()) {
        const photo = await request(
          'POST',
          api.claims.POST('/claims/evidence-photos', { ...commandParams(new IdempotencyKey(`${key.value}-photo-${i + 1}`)), body: { file: '' }, ...multipart({ file }) }),
        );
        evidenceRefs.push(photo.photoId);
      }
      return await request('POST', api.claims.POST('/claims', { ...commandParams(key), body: { ...body, ...(evidenceRefs.length > 0 ? { evidenceRefs } : {}) } }));
    } finally {
      void queryClient.invalidateQueries({ queryKey: ['claims'] });
    }
  });

  // 반영(201 Claim) → 클레임 상세로
  const outcome = create.phase.kind === 'done' ? outcomeOf(create.phase.result) : null;
  const createdId = outcome?.kind === 'claim' ? outcome.claim.claimId : undefined;
  useEffect(() => {
    if (createdId) void navigate(`/claims/${encodeURIComponent(createdId)}`);
  }, [createdId, navigate]);

  const locked = create.busy || create.phase.kind === 'done';
  const orderLines = order.data?.lines ?? [];
  const chosen = orderLines.flatMap((l) => {
    const id = l.orderLineId ?? '';
    const n = qty[id] ?? 0;
    return n > 0 ? [{ line: l, orderLineId: id, qty: n, bundle: bundleSizeOf(l) }] : [];
  });
  const bundleErrors = chosen.filter((c) => c.qty % c.bundle !== 0).map((c) => m.bundleError(lineName(c.line), c.bundle));
  const evidence = needsEvidence(reason);
  const lateAllowed = lateDiscoveryAllowed(reason);
  const lateUsed = lateAllowed && lateOn;
  const lateDateOk = /^\d{4}-\d{2}-\d{2}$/.test(lateDate) && lateDate <= today;
  const lateOk = !lateUsed || (lateDateOk && lateNote.trim().length > 0);
  const detailOk = !evidence || reasonDetail.trim().length > 0;
  const photosOk = !evidence || (photos.length >= 1 && photos.length <= MAX_PHOTOS);
  const noteOk = method !== 'OTHER' || methodNote.trim().length > 0;
  const valid = chosen.length > 0 && bundleErrors.length === 0 && reason !== '' && detailOk && photosOk && lateOk && method !== '' && noteOk;
  const failure = create.phase.kind === 'rejected' ? create.phase.failure : undefined;
  const code = failure ? failureCode(failure) : undefined;
  const expired = code === 'CLAIM_WINDOW_EXPIRED' ? expiredLinesOf(failure) : [];

  const addPhotos = (list: FileList | null) => {
    const picked = Array.from(list ?? []);
    if (picked.length === 0) return;
    const bad = picked.find((f) => !PHOTO_TYPES.includes(f.type));
    const big = picked.find((f) => f.size > PHOTO_MAX_BYTES);
    const error = bad ? m.photoBadType(bad.name) : big ? m.photoTooBig(big.name) : photos.length + picked.length > MAX_PHOTOS ? m.photoTooMany : null;
    setPhotoError(error);
    if (error === null) setPhotos((p) => [...p, ...picked]);
  };

  const submit = () => {
    if (!valid || !reason || !method) return;
    void create.run({
      photos: evidence ? photos : [],
      body: {
        orderId,
        type: 'EXCHANGE',
        channel: 'CS',
        lines: chosen.map((c) => ({ orderLineId: c.orderLineId, qty: c.qty })),
        reason,
        ...(reasonDetail.trim() ? { reasonDetail: reasonDetail.trim() } : {}),
        identityCheck: { method, ...(methodNote.trim() ? { note: methodNote.trim() } : {}) },
        ...(pickupNote.trim() ? { pickupNote: pickupNote.trim() } : {}),
        ...(redeliveryNote.trim() ? { redeliveryNote: redeliveryNote.trim() } : {}),
        ...(lateUsed ? { lateDiscovery: { discoveredAt: lateDate, note: lateNote.trim() } } : {}),
      },
    });
  };

  const missing = [
    chosen.length === 0 && m.lines,
    reason === '' && m.reason,
    !detailOk && m.reasonDetail,
    !photosOk && m.photosShort,
    !lateOk && m.lateShort,
    method === '' && messages.csIntake.method,
    !noteOk && messages.returns.methodNoteRequired,
  ].filter(Boolean);

  return (
    <QueryState state={toUiState(order)} onRetry={() => void order.refetch()}>
      {(o) => (
        <form
          className="grid items-start gap-4 lg:grid-cols-3 [&>*]:min-w-0"
          aria-label={m.formLabel}
          onSubmit={(e) => {
            e.preventDefault();
            submit();
          }}
        >
          {/* 반품 접수와 같은 두 칸: 왼쪽 = ① 품목 ② 사유·증빙 ③ 라이더 요청사항, 오른쪽 = ④ 본인 확인 + 요약·접수 */}
          <div className="min-w-0 space-y-4 lg:col-span-2">
            <fieldset className={CARD} disabled={locked}>
              <legend className="sr-only">{m.lines}</legend>
              <StepTitle n={1} title={m.lines} />
              <p className="text-xs text-base-content/60">{m.linesHint}</p>
              <DataTable>
                <thead>
                  <tr>
                    <th>{messages.returns.product}</th>
                    <th>{m.delivered}</th>
                    <th>{m.returned}</th>
                    <th>{m.qty}</th>
                  </tr>
                </thead>
                <tbody>
                  {o.lines.map((l) => {
                    // 전달 완료 − 반품 완료(진행 중 반품·교환은 서버가 뺀다 — 422 QUANTITY_EXCEEDS_AVAILABLE)
                    const bundle = bundleSizeOf(l);
                    const raw = Math.max(0, (l.deliveredQty ?? 0) - (l.returnedQty ?? 0));
                    const max = raw - (raw % bundle);
                    const id = l.orderLineId ?? '';
                    return (
                      <tr key={id} data-testid="exchange-intake-line">
                        <td>
                          {lineName(l)}
                          {bundle > 1 && <span className="ml-2 badge badge-ghost badge-sm" data-testid="exchange-intake-bundle">{m.bundle(bundle)}</span>}
                        </td>
                        <td>{text(l.deliveredQty)}</td>
                        <td>{text(l.returnedQty)}</td>
                        <td>
                          <input
                            type="number"
                            className="input input-xs w-20"
                            aria-label={m.qtyOf(text(l.productName ?? l.sku))}
                            min={0}
                            max={max}
                            step={bundle}
                            disabled={max === 0}
                            value={qty[id] ?? 0}
                            onChange={(e) => setQty((q) => ({ ...q, [id]: Math.min(max, Math.max(0, Number(e.target.value) || 0)) }))}
                          />
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </DataTable>
              {bundleErrors.map((e) => (
                <p key={e} className="text-xs text-error" data-testid="exchange-intake-bundle-error">
                  {e}
                </p>
              ))}
            </fieldset>

            <fieldset className={CARD} disabled={locked}>
              <legend className="sr-only">{m.why}</legend>
              <StepTitle n={2} title={m.why} />
              <label className="flex flex-col gap-1 text-sm">
                {m.reason}
                <select className="select select-sm w-64" value={reason} onChange={(e) => setReason(e.target.value as Reason | '')}>
                  <option value="">{m.pick}</option>
                  {EXCHANGE_REASONS.map((r) => (
                    <option key={r} value={r}>
                      {messages.claims.reasonName[r]}
                    </option>
                  ))}
                </select>
              </label>
              {reason !== '' && (
                <p className={`text-xs ${evidence ? 'text-info' : 'text-warning'}`} data-testid="exchange-fee-hint">
                  {evidence ? m.feeWaived : m.feeCustomer}
                </p>
              )}
              <label className="flex flex-col gap-1 text-sm">
                {evidence ? m.reasonDetail : m.reasonDetailOptional}
                <textarea className="textarea textarea-sm w-full" rows={2} maxLength={1000} value={reasonDetail} onChange={(e) => setReasonDetail(e.target.value)} />
              </label>

              {evidence && (
                <div className="space-y-2" data-testid="exchange-photos">
                  <label className="flex flex-col gap-1 text-sm">
                    <span>
                      {m.photos} <span className="text-xs text-base-content/55">{m.photoCount(photos.length)}</span>
                    </span>
                    <input
                      type="file"
                      className="file-input file-input-sm w-full max-w-sm"
                      accept={PHOTO_TYPES.join(',')}
                      multiple
                      disabled={photos.length >= MAX_PHOTOS}
                      onChange={(e) => {
                        addPhotos(e.target.files);
                        e.target.value = '';
                      }}
                    />
                  </label>
                  <p className="text-xs text-base-content/60">{m.photosHint}</p>
                  {photoError && (
                    <p className="text-xs text-error" data-testid="exchange-photo-error">
                      {photoError}
                    </p>
                  )}
                  {photos.length > 0 && (
                    <ul className="flex flex-wrap gap-2">
                      {photos.map((f, i) => (
                        <li key={`${f.name}-${i}`} className="badge badge-outline gap-1" data-testid="exchange-photo">
                          {f.name}
                          <button type="button" className="btn btn-ghost btn-xs px-1" aria-label={m.photoRemove(f.name)} onClick={() => setPhotos((p) => p.filter((_, j) => j !== i))}>
                            ×
                          </button>
                        </li>
                      ))}
                    </ul>
                  )}
                </div>
              )}

              {/* (0.19.0) 안 날부터 30일 — 회사 잘못 기한 사유일 때만 */}
              {lateAllowed && (
                <div className="space-y-2 rounded-box border border-base-300 bg-base-200/40 p-3" data-testid="exchange-late">
                  <label className="flex items-start gap-2 text-sm font-medium">
                    <input ref={lateRef} type="checkbox" className="checkbox checkbox-sm" checked={lateOn} onChange={(e) => setLateOn(e.target.checked)} />
                    <span>
                      {m.late.toggle}
                      <span className="block text-xs font-normal text-base-content/60">{m.late.hint}</span>
                    </span>
                  </label>
                  {lateOn && (
                    <div className="grid gap-2 sm:grid-cols-[auto_1fr]">
                      {/* 도움말은 label 밖(aria-describedby) — 이름표 이름이 "안 날(필수)" 그대로 */}
                      <div className="flex flex-col gap-1 text-sm">
                        <label className="flex flex-col gap-1">
                          {m.late.date}
                          <input
                            type="date"
                            className="input input-sm w-44"
                            max={today}
                            value={lateDate}
                            aria-describedby={lateDateHintId}
                            onChange={(e) => setLateDate(e.target.value)}
                          />
                        </label>
                        <span id={lateDateHintId} className="text-xs text-base-content/55">
                          {m.late.dateHint}
                        </span>
                      </div>
                      <label className="flex flex-col gap-1 text-sm">
                        {m.late.note}
                        <textarea className="textarea textarea-sm w-full" rows={2} maxLength={500} placeholder={m.late.notePlaceholder} value={lateNote} onChange={(e) => setLateNote(e.target.value)} />
                      </label>
                      {lateDate !== '' && lateDate > today && (
                        <p className="text-xs text-error sm:col-span-2" data-testid="exchange-late-future">
                          {m.late.dateFuture}
                        </p>
                      )}
                    </div>
                  )}
                </div>
              )}
              <p className="text-xs text-base-content/55">{m.windowHint}</p>
            </fieldset>

            <fieldset className={CARD} disabled={locked}>
              <legend className="sr-only">{m.notes}</legend>
              <StepTitle n={3} title={m.notes} />
              <div className="grid gap-3 sm:grid-cols-2">
                <label className="flex flex-col gap-1 text-sm">
                  {m.pickupNote}
                  <input className="input input-sm w-full" maxLength={50} value={pickupNote} onChange={(e) => setPickupNote(e.target.value)} />
                </label>
                <label className="flex flex-col gap-1 text-sm">
                  {m.redeliveryNote}
                  <input className="input input-sm w-full" maxLength={50} value={redeliveryNote} onChange={(e) => setRedeliveryNote(e.target.value)} />
                </label>
              </div>
            </fieldset>
          </div>

          <div className="min-w-0 space-y-4 lg:sticky lg:top-4">
            <fieldset className={CARD} disabled={locked}>
              <legend className="sr-only">{messages.csIntake.method}</legend>
              <StepTitle n={4} title={messages.csIntake.method} />
              <p className="text-xs text-base-content/60">{messages.csIntake.identityHint}</p>
              <div className="flex flex-wrap gap-3">
                {METHODS.map((v) => (
                  <label key={v} className="flex items-center gap-1 text-sm">
                    <input type="radio" className="radio radio-xs" name="exchange-identity" value={v} checked={method === v} onChange={() => setMethod(v)} />
                    {messages.csIntake.methodName[v]}
                  </label>
                ))}
              </div>
              <label className="flex flex-col gap-1 text-sm">
                {method === 'OTHER' ? messages.returns.methodNoteRequired : messages.returns.methodNote}
                <input className="input input-sm w-full" maxLength={200} value={methodNote} onChange={(e) => setMethodNote(e.target.value)} />
              </label>
            </fieldset>

            <aside className={CARD} aria-label={messages.products.summary.title} data-testid="exchange-summary">
              <h2 className="text-lg font-bold">{messages.products.summary.title}</h2>
              <dl className="space-y-2 text-sm">
                <div>
                  <dt>{m.lines}</dt>
                  <dd>{messages.returns.summaryLines(chosen.length, chosen.reduce((n, c) => n + c.qty, 0))}</dd>
                </div>
                <div>
                  <dt>{messages.claims.reason}</dt>
                  <dd>{reason ? messages.claims.reasonName[reason] : messages.products.summary.notYet}</dd>
                </div>
                <div>
                  <dt>{m.fee}</dt>
                  <dd data-testid="exchange-summary-fee">{reason === '' ? messages.products.summary.notYet : evidence ? m.feeNo : m.feeYes}</dd>
                </div>
                {evidence && (
                  <div>
                    <dt>{m.photosShort}</dt>
                    <dd>{m.summaryPhotos(photos.length)}</dd>
                  </div>
                )}
                {lateUsed && lateDate && (
                  <div>
                    <dt>{m.late.toggle}</dt>
                    <dd data-testid="exchange-summary-late">{m.summaryLate(lateDate)}</dd>
                  </div>
                )}
                <div>
                  <dt>{messages.csIntake.method}</dt>
                  <dd>{method ? messages.csIntake.methodName[method] : messages.products.summary.notYet}</dd>
                </div>
              </dl>
              {!valid && !locked && missing.length > 0 && (
                <p className="text-xs text-warning" data-testid="exchange-missing">
                  {messages.returns.summaryMissing(missing.join(', '))}
                </p>
              )}
              <button type="submit" className="btn btn-primary btn-block" disabled={locked || !valid}>
                {m.submit}
              </button>
              {code && REJECT_TEXT[code] && (
                <p className="text-sm text-warning" data-testid="exchange-rejected">
                  {REJECT_TEXT[code]}
                </p>
              )}
              {code === 'CLAIM_WINDOW_EXPIRED' && (
                <div className="space-y-2 rounded-box border border-warning/50 bg-warning/10 p-3 text-sm" role="alert" data-testid="exchange-window-expired">
                  <p className="font-semibold">{m.windowExpired}</p>
                  {expired.length > 0 && (
                    <ul className="list-disc space-y-0.5 pl-5 text-xs">
                      {expired.map((x) => {
                        const line = o.lines.find((l) => l.orderLineId === x.orderLineId);
                        return (
                          <li key={x.orderLineId} data-testid="exchange-window-expired-line">
                            {m.windowLine(line ? lineName(line) : x.orderLineId, x.why)}
                          </li>
                        );
                      })}
                    </ul>
                  )}
                  {lateAllowed ? (
                    lateOn ? (
                      <p>{m.windowLateExpired}</p>
                    ) : (
                      <div className="space-y-1" data-testid="exchange-window-suggest-late">
                        <p>{m.windowSuggestLate}</p>
                        <button
                          type="button"
                          className="btn btn-xs"
                          onClick={() => {
                            setLateOn(true);
                            lateRef.current?.scrollIntoView?.({ block: 'center' });
                          }}
                        >
                          {m.windowOpenLate}
                        </button>
                      </div>
                    )
                  ) : (
                    <p>{m.windowCustomer}</p>
                  )}
                </div>
              )}
              <CommandFeedback command={create} unknown={{ body: m.unknown }}>
                {(r) => <CreateResult result={r} />}
              </CommandFeedback>
            </aside>
          </div>
        </form>
      )}
    </QueryState>
  );
}

/** 결과 표시 — 반영(Claim)이면 상세로 가는 중 안내 + 단추, ACCEPTED 는 성공으로 보이지 않는다 */
function CreateResult({ result }: { readonly result: unknown }) {
  const o = outcomeOf(result);
  if (o.kind === 'accepted')
    return (
      <p role="status" className="text-sm text-info" data-testid="exchange-intake-accepted">
        {m.accepted}
      </p>
    );
  if (o.kind === 'rejected')
    return (
      <p role="alert" className="text-sm text-error" data-testid="exchange-intake-server-rejected">
        {m.serverRejected(o.code)}
      </p>
    );
  const c = o.claim;
  const state = c.type === 'EXCHANGE' && c.state === 'FEE_PENDING' ? messages.claims.exchange.feePendingState : label(messages.claims.stateName, c.state);
  return (
    <div role="status" className="alert alert-success alert-soft text-sm" data-testid="exchange-created">
      <span>{m.created(state)}</span>
      {c.claimId && (
        <Link className="btn btn-xs" to={`/claims/${encodeURIComponent(c.claimId)}`}>
          {messages.returns.openClaim}
        </Link>
      )}
    </div>
  );
}

/** 고객센터 "교환 접수" — 주문 ID 로 시작(주문 상세에서 ?orderId= 로 들어온다) */
export function ExchangeIntakePage() {
  return (
    <OrderIntakeShell title={m.title} enterOrder={m.enterOrder}>
      {(orderId) => <ExchangeForm key={orderId} orderId={orderId} />}
    </OrderIntakeShell>
  );
}

/** 주문 상세 → 교환 접수(전달된 품목이 있을 때) */
export function ExchangeIntakeLink({ orderId }: { readonly orderId: string }) {
  return (
    <Link className="btn btn-sm" to={`/exchange-intake?orderId=${encodeURIComponent(orderId)}`}>
      {m.startFromOrder}
    </Link>
  );
}
