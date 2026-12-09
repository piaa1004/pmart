// 배송 확인(고객센터) · 배송·배차 확인(라이더 운영).
// 찾기 = execution 0.4.0 `GET /deliveries`(주문·라이더·상태 — BOD-5, BR-56 끝). 배송 수행 = delivery-execution `GET /deliveries/{id}`, 배차 = delivery-dispatch 0.3.1 `GET /deliveries/{id}/dispatch` — 원천이 달라 따로 읽고 따로 보인다.
// 전달 실패 확정·반려 `POST /deliveries/{id}/failure-decisions`(FAILURE_REPORTED 일 때만, X-Expected-Version = 수행 version).
// 픽업 전 배차 취소 `POST /deliveries/{id}/assignment-cancellations`(202 접수 → 짝 조회 `GET …/{requestId}` 로 결과 확인, X-Expected-Version = 배차 version).
// 2026-11-19 사용자 "라이더 백오피스만"(백엔드 delivery PR #255, execution 0.32.2): 라이더·배송 일의 처리 주인은 라이더 백오피스(지원센터) 하나 —
//   이 앱에서는 전달 실패 확정·반려와 배차 취소를 관리자(OPERATOR_ADMIN)에게만 보이고, 그 밖 직원은 보기만 + 이 배송의 접수 건(지원센터 처리 상태)으로 잇는다(RiderOpsHandoff).
//   이관(case transfers)은 상담원이 부를 수 없어(그 사건을 다루는 사람만) 상담원에게 넘기기 단추를 두지 않는다 — 관리자 팀으로 간 건을 돌려보내는 일은 관리자가 접수 건 상세에서.
// 권한은 서버 판정(PC 5 PR #17 — BOD-1·2 반영): 배차 조회는 CS_AGENT·RIDER_OPS 도, 결정은 RIDER_OPS 도, 취소는 RIDER_OPS·관리자(CS_AGENT 는 취소하지 않음 — ADR-0060).
import { QueueNav, RememberQueue, useQueueBack } from '../../shared/workQueue';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState, type FormEvent, type ReactNode } from 'react';
import { Link, useNavigate, useParams, useSearchParams } from 'react-router';

import { CommandRejectedFailure, pollUntil, request, UnknownResultFailure, type CommandResponse } from '@pmart/web-core';
import { QueryState, toUiState, useCommand } from '@pmart/web-ui';
import { commandParams } from '../../api/command';
import type { components as Dispatch } from '../../api/generated/delivery-dispatch';
import type { components as Execution } from '../../api/generated/delivery-execution';
import { useApi } from '../../app/ApiContext';
import { CommandFeedback } from '../../shared/Feedback';
import { DisplayNumber, RiderLabel, SystemNumbers } from '../../shared/displayNumber';
import { RiderCard } from '../riders/RiderCard';
import { PreviewDrawer, PreviewFacts, usePreview } from '../../shared/Preview';
import { useSession } from '../../app/SessionContext';
import { DeliveryStartActions } from '../../shared/StartActions';
import { useCenterScope } from '../../shared/centerScope';
import { deliveryIdOfNumber, isDeliveryNumber, isOrderNumber, isRiderNumber, riderIdOfNumber, useRiderLabels } from '../../shared/numberLookups';
import { SavedViews } from '../../shared/SavedViews';
import { CopyButton } from '../../shared/CopyButton';
import { useRecordRecent } from '../../shared/recentViews';
import { messages as m } from '../../shared/messages';
import { label, text, when } from '../../shared/ops';
import { CodeLabel, DataTable, DetailHeader, FieldList, NextAction, PropertyFilter, Section, StatusBadge, type Tone, useRowLink, ListHeader, refreshOf } from '../../shared/admin';
import { Icon, KindChip, ListFoot, Timeline, When } from '../lookup/parts';
import { CenterName } from '../../shared/centerScope';

type DeliveryExecution = Execution['schemas']['DeliveryExecution'];
type DispatchView = Dispatch['schemas']['Delivery'];
type CancelReason = 'RIDER_UNABLE' | 'STORE_REQUEST' | 'NO_SHOW' | 'OPERATOR';

const CANCEL_REASONS = Object.keys(m.deliveries.cancelReasonName) as CancelReason[];
const MAX_DECISION_NOTE = 500;
const MAX_REASON_DETAIL = 300;

/** CommandResponse 를 확정·불명으로 나눈다. APPLIED·ACCEPTED 는 돌려주고(화면이 다르게 그린다), REJECTED 는 거절, UNKNOWN_RESULT 는 불명. */
function settled(res: CommandResponse): CommandResponse {
  if (res.status === 'REJECTED') throw new CommandRejectedFailure(res.nextAction, res.requestId);
  if (res.status === 'UNKNOWN_RESULT') throw new UnknownResultFailure(undefined, res.requestId);
  return res;
}

/** 한 번 보인 폼은 상태가 바뀌어도(결정 반영 뒤) 남겨 결과 문구를 보인다. */
function StickyWhen({ show, children }: { readonly show: boolean; readonly children: ReactNode }) {
  const [shown, setShown] = useState(show);
  if (show && !shown) setShown(true);
  return show || shown ? <>{children}</> : null;
}

type StaffDeliverySummary = Execution['schemas']['StaffDeliverySummary'];
type ExecutionState = Execution['schemas']['ExecutionState'];
const EXECUTION_STATES = Object.keys(m.deliveries.executionState) as ExecutionState[];

/** 수행 상태 꼬리표 색(표시만 — 판정은 서버 상태 값) */
export const executionTone = (s: string | null | undefined): Tone =>
  s === 'COMPLETED' || s === 'RETURNED_TO_STORE'
    ? 'success'
    : s === 'FAILED'
      ? 'error'
      : s === 'FAILURE_REPORTED' || s === 'SUSPENDED' || s === 'UNASSIGNED'
        ? 'warning'
        : s === 'CANCELLED'
          ? 'ghost'
          : 'info';
/** 배차 상태 꼬리표 색 */
const dispatchTone = (s: string | null | undefined): Tone =>
  s === 'PICKED_UP' || s === 'CLOSED' ? 'success' : s === 'DISPATCH_FAILED' || s === 'BLOCKED' ? 'error' : s === 'CANCELLED_BEFORE_PICKUP' ? 'ghost' : s === 'DISPATCHING' || s === 'CREATED' ? 'warning' : 'info';
const TYPE_TONE: Readonly<Record<string, Tone>> = { FORWARD: 'info', RETURN: 'warning', RESHIPMENT: 'accent' };

/** 직원 배송 목록 한 표(ID·상태·시각만 — 개인정보 없음) */
/** preview 를 주면 줄을 눌렀을 때 미리보기 칸(배송 확인 화면만 — 주문·라이더 상세 안의 표는 상세로) */
export function DeliveryTable({ rows, preview }: { readonly rows: readonly StaffDeliverySummary[]; readonly preview?: ReturnType<typeof usePreview> }) {
  const rowLink = useRowLink();
  // 화면 번호(ADR-0070, 2026-11-18): 배송·주문은 응답의 deliveryNumber·orderNumber, 라이더는 rider 일괄 조회(riderIds)
  const riders = useRiderLabels(rows.map((d) => d.riderId));
  return (
    <DataTable settingsKey="deliveries">
      <thead>
        <tr>
          <th>{m.deliveries.deliveryId}</th>
          <th>{m.deliveries.state}</th>
          <th>{m.deliveries.type}</th>
          <th>{m.deliveries.order}</th>
          <th>{m.deliveries.rider}</th>
          <th>{m.deliveries.mfc}</th>
          <th>{m.deliveries.createdAt}</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((d, i) => (
          <tr key={d.deliveryId ?? `dlv-${i}`} data-testid="delivery-row" {...(d.deliveryId ? (preview ? preview.row(d.deliveryId) : rowLink(`/deliveries/${encodeURIComponent(d.deliveryId)}`)) : {})}>
            {/* 첫 칸: 배송 번호 굵게(링크) — 상세로 가는 첫 링크 */}
            <td>
              <Link className="font-semibold text-base-content hover:text-primary hover:underline" to={`/deliveries/${encodeURIComponent(d.deliveryId ?? '')}`} data-testid="delivery-number">
                <DisplayNumber number={d.deliveryNumber} systemId={d.deliveryId} />
              </Link>
            </td>
            <td>
              <StatusBadge tone={executionTone(d.state)}>{d.state ? <CodeLabel code={d.state} names={m.deliveries.executionState} /> : m.none}</StatusBadge>
            </td>
            <td>
              <KindChip tone={TYPE_TONE[d.type ?? ''] ?? 'ghost'} icon={d.type === 'FORWARD' ? 'truck' : 'return'}>
                {label(m.deliveries.typeName, d.type)}
              </KindChip>
            </td>
            <td data-testid="delivery-order">
              {d.orderId ? (
                <Link className="text-sm hover:text-primary hover:underline" to={`/orders/${encodeURIComponent(d.orderId)}`}>
                  <DisplayNumber number={d.orderNumber} systemId={d.orderId} />
                </Link>
              ) : (
                m.none
              )}
            </td>
            <td data-testid="delivery-rider">
              {d.riderId ? (
                <Link className="text-sm hover:text-primary hover:underline" to={`/riders/${encodeURIComponent(d.riderId)}`}>
                  <RiderLabel rider={riders.get(d.riderId)} riderId={d.riderId} failed={riders.failed} />
                </Link>
              ) : (
                <span className="text-sm text-base-content/50">{m.deliveries.noAssignment}</span>
              )}
            </td>
            <td className="text-sm"><CenterName id={d.mfcId} /></td>
            <td>
              <When iso={d.createdAt} />
            </td>
          </tr>
        ))}
      </tbody>
    </DataTable>
  );
}

/** 진행 단계(라이더 백오피스·시뮬레이터 배송 관제와 같은 흐름·이름) — 나머지 상태는 오른쪽 "확인할 것"·"끝남" 칸 */
const FLOW_STATES: readonly ExecutionState[] = ['UNASSIGNED', 'ASSIGNED', 'ARRIVED_AT_STORE', 'PICKED_UP', 'ARRIVED_AT_CUSTOMER'];
const ACTIVE_STATES: readonly ExecutionState[] = [...FLOW_STATES, 'FAILURE_REPORTED', 'SUSPENDED', 'RETURN_IN_PROGRESS', 'RETURN_PICKED_UP'];
const CHECK_STATES: readonly ExecutionState[] = ['FAILURE_REPORTED', 'SUSPENDED', 'RETURN_IN_PROGRESS', 'RETURN_PICKED_UP'];
const DONE_STATES: readonly ExecutionState[] = ['COMPLETED', 'FAILED', 'RETURNED_TO_STORE', 'CANCELLED'];

/**
 * 배송 상태별 수(2026-11-20, DE-7 → 2026-12-10 라이더 백오피스 모양으로 통일):
 *   [진행 중 전체] | 라이더 찾는 중 › 가게로 › 가게 대기 › 고객에게 › 고객 앞 | 확인할 것(실패 신고·중지·회수) | 끝남(완료·실패·반납·취소)
 * 칸을 누르면 그 상태로 거르고, 다시 누르면 풀린다. 못 읽으면 칸마다 "?"(0 아님). 0 은 흐리게, 실패 신고가 있으면 빨강.
 */
function DeliveryCounts({ stateCount, failed, active, onPick }: { readonly stateCount: (st: string) => string | undefined; readonly failed: boolean; readonly active: string; readonly onPick: (st: ExecutionState) => void }) {
  const num = (st: ExecutionState) => {
    const v = stateCount(st);
    return { v: v ?? (failed ? '?' : '…'), n: v === undefined ? null : Number.parseInt(v, 10) };
  };
  const total = ACTIVE_STATES.reduce<number | null>((sum, st) => {
    const { n } = num(st);
    return sum === null || n === null || Number.isNaN(n) ? null : sum + n;
  }, 0);
  const tile = (st: ExecutionState, name: string, strong = false) => {
    const { v, n } = num(st);
    const on = active === st;
    return (
      <button
        type="button"
        className={`flex min-w-[6.5rem] flex-1 flex-col justify-between rounded-[calc(var(--radius-box)-4px)] px-3 py-2 text-left transition-colors ${on ? 'bg-primary/10 ring-1 ring-primary' : 'bg-base-100 hover:bg-base-200/60'}`}
        aria-current={on ? 'true' : undefined}
        onClick={() => onPick(st)}
        data-testid={`delivery-count-${st}`}
        title={failed ? m.deliveries.countsFailed : label(m.deliveries.executionState, st)}
      >
        <span className={`truncate text-sm ${strong ? 'font-semibold' : 'text-base-content/70'}`}>{name}</span>
        <span className={`mt-1 text-2xl font-bold tabular-nums ${n === null || n === 0 ? 'text-base-content/35' : st === 'FAILURE_REPORTED' ? 'text-error' : st === 'UNASSIGNED' ? 'text-warning' : ''}`}>{v}</span>
      </button>
    );
  };
  const box = (title: string, children: ReactNode, testId?: string) => (
    <section aria-label={title} className="min-w-0" data-testid={testId}>
      <div className="flex h-full flex-wrap items-stretch gap-1 rounded-box border border-base-300 bg-base-200/60 p-1.5">{children}</div>
    </section>
  );
  return (
    <section aria-label={m.deliveries.countsLabel} className="space-y-2" data-testid="delivery-counts">
      <div className="grid gap-3 xl:grid-cols-[10rem_minmax(0,1fr)]">
        <div className="flex flex-col justify-between rounded-box border-2 border-primary bg-base-100 px-4 py-2.5" data-testid="delivery-count-all">
          <span className="text-sm font-semibold">{m.deliveries.flow.all}</span>
          <span className="text-3xl font-bold tabular-nums text-primary">{total ?? (failed ? '?' : '…')}</span>
        </div>
        {box(
          m.deliveries.flow.title,
          FLOW_STATES.map((st, i) => (
            <span key={st} className="flex min-w-0 flex-1 items-stretch">
              {tile(st, m.deliveries.flow.name[st as keyof typeof m.deliveries.flow.name], true)}
              {i < FLOW_STATES.length - 1 && (
                <span className="flex items-center px-0.5 text-base-content/30" aria-hidden="true">
                  ›
                </span>
              )}
            </span>
          )),
          'delivery-flow',
        )}
      </div>
      <div className="grid gap-3 lg:grid-cols-2">
        {box(m.deliveries.flow.check, CHECK_STATES.map((st) => <span key={st} className="flex flex-1">{tile(st, label(m.deliveries.executionState, st))}</span>))}
        {box(m.deliveries.countsDone, DONE_STATES.map((st) => <span key={st} className="flex flex-1">{tile(st, label(m.deliveries.executionState, st))}</span>))}
      </div>
      {failed && (
        <p className="text-xs text-warning" data-testid="delivery-counts-failed">
          {m.deliveries.countsFailed}
        </p>
      )}
    </section>
  );
}

/** 이 주문·이 라이더의 배송(execution 0.4.0 `GET /deliveries?orderId=|riderId=`) — 주문 상세·라이더 상세가 쓴다 */
export function DeliveriesOf({ riderId, orderId }: { readonly riderId?: string; readonly orderId?: string }) {
  const api = useApi();
  const query = useQuery({
    queryKey: ['deliveries', 'of', riderId ?? '', orderId ?? ''],
    queryFn: () => request('GET', api.execution.GET('/deliveries', { params: { query: { size: 50, ...(riderId ? { riderId } : {}), ...(orderId ? { orderId } : {}) } } })),
  });
  return (
    <QueryState state={toUiState(query, (r) => (r.items ?? []).length === 0)} onRetry={() => void query.refetch()} emptyText={m.deliveries.empty}>
      {(r) => <DeliveryTable rows={r.items ?? []} />}
    </QueryState>
  );
}

/**
 * 배송 확인 입구: 배송 번호로 바로 열기 + 직원 배송 찾기(execution 0.4.0 `GET /deliveries` — 주문 ID·라이더 ID·상태, 정렬, cursor "더 보기").
 * "전달 실패 확정 대기" = state=FAILURE_REPORTED&sort=OLDEST. 조건은 URL 쿼리.
 */
export function DeliveryOpenPage() {
  const api = useApi();
  // 미리보기 칸(2026-11-18)
  const pv = usePreview((id) => `/deliveries/${encodeURIComponent(id)}`);
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const [id, setId] = useState('');
  // 화면 번호(ADR-0070, 2026-11-18): 주문번호(8자리)·라이더 번호(6자리)로도 찾는다. 다른 화면 링크의 시스템 ID(?orderId=·?riderId=)도 그대로 받는다.
  const applied: { orderId: string; riderId: string; orderNumber: string; riderNumber: string; state: ExecutionState | ''; oldest: boolean } = {
    orderId: params.get('orderId') ?? '',
    riderId: params.get('riderId') ?? '',
    orderNumber: params.get('orderNumber') ?? '',
    riderNumber: params.get('riderNumber') ?? '',
    state: EXECUTION_STATES.find((s) => s === params.get('state')) ?? '',
    oldest: params.get('sort') === 'OLDEST',
  };
  // 머리줄 센터 고르기(2026-11-23) — execution deliveries·counts 의 mfcId
  const mfcId = useCenterScope();
  // 2026-11-20 AWS 개편: 속성 필터가 고친 조건(지금 조건 + 바뀐 것)으로 바로 go — 번호는 go 가 그대로 판정
  const now = { order: applied.orderNumber || applied.orderId, rider: applied.riderNumber || applied.riderId, state: applied.state, oldest: applied.oldest };
  /** 찾기 조건 — 라이더 번호는 rider 조회로 라이더 ID 로 바꾼다(없는 번호면 null = 결과 없음) */
  const baseQuery = async () => {
    const riderId = applied.riderId || (applied.riderNumber ? await riderIdOfNumber(api, applied.riderNumber) : '');
    if (riderId === null) return null;
    return {
      size: 50,
      sort: applied.oldest ? ('OLDEST' as const) : ('NEWEST' as const),
      ...(applied.orderId ? { orderId: applied.orderId } : {}),
      ...(applied.orderNumber ? { orderNumber: applied.orderNumber } : {}),
      ...(riderId ? { riderId } : {}),
      ...(applied.state ? { state: applied.state } : {}),
      ...(mfcId ? { mfcId } : {}),
    };
  };
  // 상태별 정확한 수(execution 0.33.0 `GET /deliveries/counts`, DE-7 — 2026-11-20): 목록과 같은 조건(상태 제외), 모든 상태 0 까지.
  // 예전엔 관리자만 work-counts(진행 중만)로 거르기 칸 옆에 적었다 → 이제 모든 직원, 숫자 띠와 거르기 칸이 같은 수.
  const counts = useQuery({
    queryKey: ['deliveries', 'counts', applied.orderId, applied.orderNumber, applied.riderId, applied.riderNumber, mfcId],
    queryFn: async () => {
      const riderId = applied.riderId || (applied.riderNumber ? await riderIdOfNumber(api, applied.riderNumber) : '');
      if (riderId === null) return null; // 없는 라이더 번호 — 셀 것이 없다(띠를 숨긴다)
      return request('GET', api.execution.GET('/deliveries/counts', { params: { query: { ...(applied.orderId ? { orderId: applied.orderId } : {}), ...(applied.orderNumber ? { orderNumber: applied.orderNumber } : {}), ...(riderId ? { riderId } : {}), ...(mfcId ? { mfcId } : {}) } } }));
    },
  });
  const countByState = new Map((counts.data?.counts ?? []).map((c) => [c.key, c]));
  const stateCount = (st: string) => {
    const c = countByState.get(st);
    return c ? `${c.count}${c.capped ? '+' : ''}` : undefined;
  };
  const [extra, setExtra] = useState<{ key: string; rows: StaffDeliverySummary[]; cursor: string | null }>({ key: '', rows: [], cursor: null });
  const key = JSON.stringify({ applied, mfcId });
  const query = useQuery({
    queryKey: ['deliveries', 'search', applied, mfcId],
    queryFn: async () => {
      const q = await baseQuery();
      // 없는 라이더 번호 — 서버에 물을 것이 없다(그 번호의 배송 없음)
      if (!q) return { items: [], page: { nextCursor: null, size: 0 } };
      return request('GET', api.execution.GET('/deliveries', { params: { query: q } }));
    },
  });
  const more = extra.key === key ? extra : { key, rows: [], cursor: null };
  const nextCursor = more.cursor ?? query.data?.page?.nextCursor ?? null;
  const loadMore = async () => {
    if (!nextCursor) return;
    const q = await baseQuery();
    if (!q) return;
    const r = await request('GET', api.execution.GET('/deliveries', { params: { query: { ...q, cursor: nextCursor } } }));
    setExtra({ key, rows: [...more.rows, ...(r.items ?? [])], cursor: r.page?.nextCursor ?? null });
  };
  const go = (f: { order: string; rider: string; state: ExecutionState | ''; oldest: boolean }) => {
    const order = f.order.trim();
    const rider = f.rider.trim();
    setParams({
      q: '1',
      ...(order ? (isOrderNumber(order) ? { orderNumber: order.replace(/[\s-]/g, '') } : { orderId: order }) : {}),
      ...(rider ? (isRiderNumber(rider) ? { riderNumber: rider } : { riderId: rider }) : {}),
      ...(f.state ? { state: f.state } : {}),
      ...(f.oldest ? { sort: 'OLDEST' } : {}),
    });
  };
  // 바로 열기 — 배송 번호(74939255-1)도 받는다(2026-11-19). 못 찾으면 칸 아래에 알리고 옮기지 않는다
  const [openMiss, setOpenMiss] = useState<'notFound' | 'failed' | null>(null);
  const open = async (e: FormEvent) => {
    e.preventDefault();
    const v = id.trim();
    if (!v) return;
    setOpenMiss(null);
    let target: string | null = v;
    if (isDeliveryNumber(v)) {
      try {
        target = await deliveryIdOfNumber(api, v);
      } catch {
        setOpenMiss('failed');
        return;
      }
    }
    if (!target) {
      setOpenMiss('notFound');
      return;
    }
    void navigate(`/deliveries/${encodeURIComponent(target)}`);
  };
  return (
    <section className="space-y-5">
      {/* 화면(2026-11-18 Shopify 목록처럼): 머리 오른쪽 "바로 열기" → 한 카드(빠른 보기 → 검색 조건 → 결과 줄·표 → 더 보기) */}
      <ListHeader
        title={m.deliveries.title}
        // 더 보기로 이어 붙인 줄까지(서버가 준 줄만)
        count={query.data ? `${(query.data.items ?? []).length + more.rows.length}${nextCursor ? '+' : ''}` : undefined}
        refresh={refreshOf(query)}
        actions={
          <form className="join" onSubmit={(e) => void open(e)} aria-label={m.deliveries.open}>
            <label className="input input-sm join-item w-44 sm:w-60">
              <Icon name="search" className="h-4 w-4 text-base-content/40" />
              <input aria-label={m.deliveries.deliveryId} placeholder={`${m.deliveries.quickOpen} — ${m.refField.deliveryHint}`} className="font-mono" value={id} onChange={(e) => setId(e.target.value)} />
            </label>
            <button type="submit" className="btn btn-primary btn-sm join-item" disabled={!id.trim()}>
              {m.deliveries.open}
            </button>
            {openMiss && (
              <span role="status" className="ml-2 self-center text-xs text-warning" data-testid="delivery-open-miss">
                {openMiss === 'notFound' ? m.refField.notFound(m.refField.kind.delivery, id.trim()) : m.refField.failed}
              </span>
            )}
          </form>
        }
      />
      {counts.data !== null && (
        <DeliveryCounts
          stateCount={stateCount}
          failed={counts.isError}
          active={applied.state}
          onPick={(st) => go({ ...now, state: applied.state === st ? '' : st })}
        />
      )}
      <div className="rounded-box border border-base-300 bg-base-100 px-5 py-3" data-list-part="top">
        <PropertyFilter
          props={[
            { key: 'order', label: m.deliveries.orderIdFilter, text: { maxLength: 64, show: (v) => (isOrderNumber(v) ? v : m.searchChip.oneOrder) } },
            { key: 'rider', label: m.deliveries.riderIdFilter, text: { maxLength: 64, show: (v) => (isRiderNumber(v) ? v : m.searchChip.oneRider) } },
            { key: 'state', label: m.deliveries.stateFilter, options: EXECUTION_STATES.map((st) => ({ value: st, label: `${label(m.deliveries.executionState, st)}${stateCount(st) ? ` (${stateCount(st)})` : ''}`, chip: label(m.deliveries.executionState, st) })) },
          ]}
          value={{ order: now.order, rider: now.rider, state: now.state }}
          onChange={(patch) =>
            go({
              order: patch.order === undefined ? now.order : (patch.order ?? ''),
              rider: patch.rider === undefined ? now.rider : (patch.rider ?? ''),
              state: patch.state === undefined ? now.state : ((patch.state ?? '') as ExecutionState | ''),
              oldest: now.oldest,
            })
          }
          testId="delivery-filter"
          lead={<SavedViews listKey="deliveries" />}
          aside={
            <label className="flex items-center gap-1.5 text-sm">
              <input type="checkbox" className="checkbox checkbox-xs" checked={now.oldest} onChange={(e) => go({ ...now, oldest: e.target.checked })} />
              {m.deliveries.sortOldest}
            </label>
          }
        />
      </div>
      {/* 들어오면 바로 최근 배송 목록(2026-12-10 라이더 백오피스처럼 — 예전엔 찾기 전 빈 안내) */}
      <QueryState state={toUiState(query, (r) => (r.items ?? []).length === 0)} onRetry={() => void query.refetch()} emptyText={m.deliveries.empty}>
          {(r) => {
            const rows = [...(r.items ?? []), ...more.rows];
            return (
              <>
                {/* 건수는 제목 옆 (개수)(2026-11-20 AWS 상자 하나) */}
                {/* 상세에서 이전·다음으로 넘기도록 지금 목록 순서를 기억(2026-11-19) */}
                <RememberQueue kind="delivery" ids={rows.flatMap((d) => (d.deliveryId ? [d.deliveryId] : []))} from={`/deliveries?${params.toString()}`} />
                <DeliveryTable rows={rows} preview={pv} />
                {pv.id && (
                  <PreviewDrawer
                    id={pv.id}
                    ids={rows.map((d) => d.deliveryId ?? '').filter(Boolean)}
                    onMove={pv.open}
                    onClose={pv.close}
                    title={<DisplayNumber number={rows.find((d) => d.deliveryId === pv.id)?.deliveryNumber} systemId={pv.id} />}
                    detailTo={`/deliveries/${encodeURIComponent(pv.id)}`}
                  >
                    <DeliveryPreview deliveryId={pv.id} />
                    {/* 여기서 바로 시작(2026-11-19) — 번호를 옮겨 적지 않는다 */}
                    <div className="mt-4 border-t border-base-300 pt-3">
                      <DeliveryStartActions deliveryId={pv.id} size="xs" />
                    </div>
                  </PreviewDrawer>
                )}
                {nextCursor && (
                  <ListFoot>
                    <span className="text-base-content/55">{m.approvals.shown(rows.length, true)}</span>
                    <button type="button" className="btn btn-sm" onClick={() => void loadMore()}>
                      {m.deliveries.more}
                    </button>
                  </ListFoot>
                )}
              </>
            );
          }}
        </QueryState>
    </section>
  );
}

function FailureDecisionForm({ delivery }: { readonly delivery: DeliveryExecution }) {
  const api = useApi();
  const queryClient = useQueryClient();
  const deliveryId = delivery.deliveryId ?? '';
  const [decision, setDecision] = useState<'CONFIRM' | 'REJECT' | ''>('');
  const [custody, setCustody] = useState<'' | 'RIDER' | 'STORE'>('');
  const [note, setNote] = useState('');

  const decide = useCommand(async (body: { decision: 'CONFIRM' | 'REJECT'; custody?: 'RIDER' | 'STORE'; note?: string }, key) => {
    try {
      return settled(
        await request(
          'POST',
          api.execution.POST('/deliveries/{deliveryId}/failure-decisions', {
            ...commandParams(key, { path: { deliveryId }, version: delivery.version }),
            body,
          }),
        ),
      );
    } finally {
      void queryClient.invalidateQueries({ queryKey: ['deliveries', deliveryId] });
    }
  });
  const locked = decide.busy || decide.phase.kind === 'done';

  return (
    <form
      id="failure-decision"
      className="scroll-mt-12 space-y-3 rounded-box border border-warning/40 bg-warning/5 p-4"
      aria-label={m.deliveries.decideTitle}
      onSubmit={(e) => {
        e.preventDefault();
        if (!decision || locked) return;
        void decide.run({
          decision,
          ...(decision === 'CONFIRM' && custody ? { custody } : {}),
          ...(note.trim() ? { note: note.trim() } : {}),
        });
      }}
    >
      <h2 className="font-bold">{m.deliveries.decideTitle}</h2>
      <p className="text-xs opacity-60">{m.deliveries.decideIntro}</p>
      <fieldset className="flex gap-4 text-sm" disabled={locked}>
        <legend className="sr-only">{m.deliveries.decision}</legend>
        {(['CONFIRM', 'REJECT'] as const).map((d) => (
          <label key={d} className="flex items-center gap-1">
            <input type="radio" className="radio radio-sm" name="failure-decision" checked={decision === d} onChange={() => setDecision(d)} />
            {m.deliveries.decisionName[d]}
          </label>
        ))}
      </fieldset>
      {decision === 'CONFIRM' && (
        <label className="flex flex-col items-start text-sm">
          {m.deliveries.custody}
          <select className="select select-sm mt-1" value={custody} disabled={locked} onChange={(e) => setCustody(e.target.value as '' | 'RIDER' | 'STORE')}>
            {(['', 'RIDER', 'STORE'] as const).map((c) => (
              <option key={c} value={c}>
                {m.deliveries.custodyName[c]}
              </option>
            ))}
          </select>
        </label>
      )}
      <label className="block text-sm">
        {m.deliveries.note}
        <textarea className="textarea mt-1 w-full" rows={2} maxLength={MAX_DECISION_NOTE} value={note} disabled={locked} onChange={(e) => setNote(e.target.value)} />
      </label>
      <button type="submit" className="btn btn-primary btn-sm" disabled={!decision || locked}>
        {m.deliveries.decide}
      </button>
      <CommandFeedback command={decide} unknown={{ body: m.deliveries.decideUnknown }}>
        {(r) => (
          <p role="status" className={r.status === 'APPLIED' ? 'text-sm text-success' : 'text-sm text-info'} data-testid="decision-result">
            {r.status === 'APPLIED' ? m.deliveries.decidedApplied : m.deliveries.decidedAccepted}
          </p>
        )}
      </CommandFeedback>
    </form>
  );
}

function CancellationForm({ dispatch }: { readonly dispatch: DispatchView }) {
  const api = useApi();
  const queryClient = useQueryClient();
  const deliveryId = dispatch.deliveryId ?? '';
  const [reason, setReason] = useState<CancelReason | ''>('');
  const [detail, setDetail] = useState('');
  const [reassign, setReassign] = useState(true);
  const [approvalRef, setApprovalRef] = useState('');

  const cancel = useCommand(
    async (
      body: { requestedBy: 'OPERATOR'; reason: CancelReason; reasonDetail?: string; reassign: boolean; approvalRef?: string },
      key,
    ) => {
      try {
        const res = settled(
          await request(
            'POST',
            api.dispatch.POST('/deliveries/{deliveryId}/assignment-cancellations', {
              ...commandParams(key, { path: { deliveryId }, version: dispatch.version }),
              body,
            }),
          ),
        );
        if (res.status === 'APPLIED') return 'CANCELLED_BEFORE_PICKUP' as const;
        // 202 접수 — 짝 조회로 결과를 확인한다(requestId = Idempotency-Key).
        const requestId = res.requestId || key.value;
        const outcome = await pollUntil(
          () =>
            request(
              'GET',
              api.dispatch.GET('/deliveries/{deliveryId}/assignment-cancellations/{requestId}', { params: { path: { deliveryId, requestId } } }),
            ),
          (r) => r.state === 'CANCELLED_BEFORE_PICKUP' || r.state === 'REJECTED_PICKED_UP',
        );
        if (outcome.kind === 'timeout') throw new UnknownResultFailure(outcome.lastFailure, requestId);
        return outcome.value.state ?? 'UNKNOWN';
      } finally {
        void queryClient.invalidateQueries({ queryKey: ['deliveries', deliveryId] });
      }
    },
  );
  const locked = cancel.busy || cancel.phase.kind === 'done';
  const needsApproval = reason === 'OPERATOR';
  const ready = reason !== '' && (!needsApproval || approvalRef.trim() !== '');

  return (
    <form
      className="space-y-3 rounded-box border border-warning/40 bg-warning/5 p-4"
      aria-label={m.deliveries.cancelTitle}
      onSubmit={(e) => {
        e.preventDefault();
        if (!ready || locked) return;
        void cancel.run({
          requestedBy: 'OPERATOR',
          reason,
          reassign,
          ...(detail.trim() ? { reasonDetail: detail.trim() } : {}),
          ...(needsApproval ? { approvalRef: approvalRef.trim() } : {}),
        });
      }}
    >
      <h2 className="font-bold">{m.deliveries.cancelTitle}</h2>
      <p className="text-xs opacity-60">{m.deliveries.cancelIntro}</p>
      <label className="flex flex-col items-start text-sm">
        {m.deliveries.cancelReason}
        <select className="select select-sm mt-1" value={reason} disabled={locked} onChange={(e) => setReason(e.target.value as CancelReason | '')}>
          <option value="">-</option>
          {CANCEL_REASONS.map((r) => (
            <option key={r} value={r}>
              {m.deliveries.cancelReasonName[r]}
            </option>
          ))}
        </select>
      </label>
      {needsApproval && (
        <label className="block text-sm">
          {m.deliveries.approvalRef}
          <input className="input input-sm mt-1 block" value={approvalRef} disabled={locked} onChange={(e) => setApprovalRef(e.target.value)} />
          {!approvalRef.trim() && <span className="text-xs text-warning">{m.deliveries.approvalRefRequired}</span>}
        </label>
      )}
      <label className="block text-sm">
        {m.deliveries.reasonDetail}
        <input className="input input-sm mt-1 w-full" maxLength={MAX_REASON_DETAIL} value={detail} disabled={locked} onChange={(e) => setDetail(e.target.value)} />
      </label>
      <label className="flex items-center gap-2 text-sm">
        <input type="checkbox" className="checkbox checkbox-sm" checked={reassign} disabled={locked} onChange={(e) => setReassign(e.target.checked)} />
        {m.deliveries.reassign}
      </label>
      <button type="submit" className="btn btn-warning btn-sm" disabled={!ready || locked}>
        {m.deliveries.cancel}
      </button>
      <CommandFeedback command={cancel} unknown={{ body: m.deliveries.cancelUnknown }}>
        {(state) => (
          <p role="status" className={state === 'CANCELLED_BEFORE_PICKUP' ? 'text-sm text-success' : 'text-sm text-warning'} data-testid="cancel-result">
            {label(m.deliveries.cancelState, state)}
          </p>
        )}
      </CommandFeedback>
    </form>
  );
}

/** 원천 칸 머리(그림 + 이름) — 수행·배차를 따로 읽는다는 것을 칸마다 보인다. 서비스 이름은 마우스를 올리면(2026-11-18 "직관적이지 않다") */
function PanelTitle({ icon, title, source }: { readonly icon: 'truck' | 'user'; readonly title: string; readonly source: string }) {
  return (
    <span className="flex items-center gap-2" title={source}>
      <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary">
        <Icon name={icon} className="h-4 w-4" />
      </span>
      {title}
    </span>
  );
}

/** 배송 미리보기 — 배송 수행 칸과 같은 조회 키(상세로 가도 다시 읽지 않는다). 배차는 상세에서 */
function DeliveryPreview({ deliveryId }: { readonly deliveryId: string }) {
  const api = useApi();
  const q = useQuery({
    queryKey: ['deliveries', deliveryId, 'execution'],
    queryFn: () => request('GET', api.execution.GET('/deliveries/{deliveryId}', { params: { path: { deliveryId } } })),
  });
  const riders = useRiderLabels([q.data?.riderId]);
  return (
    <QueryState state={toUiState(q)} onRetry={() => void q.refetch()}>
      {(d) => (
        <div className="space-y-4" data-testid="delivery-preview">
          <div className="flex flex-wrap items-center gap-2">
            <StatusBadge tone={executionTone(d.state)}>{d.state ? <CodeLabel code={d.state} names={m.deliveries.executionState} /> : m.none}</StatusBadge>
            <KindChip tone={TYPE_TONE[d.type ?? ''] ?? 'ghost'} icon={d.type === 'FORWARD' ? 'truck' : 'return'}>
              {label(m.deliveries.typeName, d.type)}
            </KindChip>
          </div>
          <PreviewFacts
            rows={[
              [m.deliveries.order, d.orderId ? <DisplayNumber key="o" number={d.orderNumber} systemId={d.orderId} /> : m.none],
              [m.deliveries.rider, d.riderId ? <RiderLabel key="r" rider={riders.get(d.riderId)} riderId={d.riderId} failed={riders.failed} withName /> : m.deliveries.noAssignment],
              [m.deliveries.mfc, <CenterName key="c" id={d.mfcId} />],
              [m.deliveries.assignedAt, when(d.assignedAt)],
              [m.deliveries.completedAt, when(d.completedAt)],
            ]}
          />
          {(d.history?.length ?? 0) > 0 && (
            <Timeline items={(d.history ?? []).slice(-3).reverse().map((h, n) => ({ key: `${h.state}-${n}`, tone: 'info', title: label(m.deliveries.executionState, h.state), meta: when(h.occurredAt) }))} />
          )}
        </div>
      )}
    </QueryState>
  );
}

/** 기록(상태 이력·도움요청·배차 시도)은 최신 것이 위로(2026-11-23 사용자 "오늘 배차시도가 맨아래에 있으면 어떡해") — 시각 없는 줄은 맨 아래, 같은 시각은 서버 순서 */
function newestFirst<T>(rows: readonly T[], at: (r: T) => string | null | undefined): T[] {
  const t = (r: T) => {
    const v = at(r);
    const ms = v ? Date.parse(v) : NaN;
    return Number.isFinite(ms) ? ms : -Infinity;
  };
  return rows.map((r, i) => ({ r, i })).sort((a, b) => t(b.r) - t(a.r) || a.i - b.i).map((x) => x.r);
}

function ExecutionPanel({ deliveryId }: { readonly deliveryId: string }) {
  const api = useApi();
  const admin = useIsAdmin();
  const query = useQuery({
    queryKey: ['deliveries', deliveryId, 'execution'],
    queryFn: () => request('GET', api.execution.GET('/deliveries/{deliveryId}', { params: { path: { deliveryId } } })),
  });
  return (
    <Section title={<PanelTitle icon="truck" title={m.deliveries.execution} source="delivery-execution" />} testId="execution-panel">
      <QueryState state={toUiState(query)} onRetry={() => void query.refetch()}>
        {(d) => (
          <div className="space-y-5">
            {/* 지금 상태 — 크게 */}
            <div className="flex flex-wrap items-center gap-2">
              <StatusBadge tone={executionTone(d.state)} testId="execution-state">
                {d.state ? <CodeLabel code={d.state} names={m.deliveries.executionState} /> : m.none}
              </StatusBadge>
              <KindChip tone={TYPE_TONE[d.type ?? ''] ?? 'ghost'} icon={d.type === 'FORWARD' ? 'truck' : 'return'}>
                {label(m.deliveries.typeName, d.type)}
              </KindChip>
            </div>
            {/* 라이더는 머리 요약·아래 배정 라이더 칸, 배정 시각은 배차 칸에 있어 여기서는 주문·완료 시각만(2026-11-23 점검 — 라이더 세 번·배정 시각 두 번) */}
            <FieldList
              columns={2}
              rows={[
                [m.deliveries.order, d.orderId ? <Link key="o" className="text-primary hover:underline" to={`/orders/${encodeURIComponent(d.orderId)}`}><DisplayNumber number={d.orderNumber} systemId={d.orderId} /></Link> : m.none],
                [m.deliveries.completedAt, when(d.completedAt)],
              ]}
            />
            {d.failure && (
              <div className="space-y-3 rounded-box border border-error/30 bg-error/5 p-4">
                <h3 className="flex items-center gap-2 text-sm font-bold text-error">
                  <Icon name="alert" className="h-4 w-4" />
                  {m.deliveries.failure}
                </h3>
                <FieldList
                  columns={2}
                  testId="delivery-failure"
                  rows={[
                    [m.deliveries.failureReason, d.failure.reason ? <CodeLabel key="r" code={d.failure.reason} names={{ ...m.deliveries.helpCategoryName, ...m.deliveries.deliveryFailureReasonName }} /> : m.none],
                    [m.deliveries.goodsLocation, d.failure.goodsLocation ? <CodeLabel key="g" code={d.failure.goodsLocation} names={m.deliveries.goodsLocationName} /> : m.none],
                    [m.deliveries.contactAttempts, text(d.failure.contactAttempts)],
                    [m.deliveries.reportedAt, when(d.failure.reportedAt)],
                    [m.deliveries.decided, d.failure.decision ? `${label(m.deliveries.decisionName, d.failure.decision)} · ${when(d.failure.decidedAt)}` : m.none],
                    [m.deliveries.failureDetail, <p key="d" className="whitespace-pre-wrap font-normal">{text(d.failure.detail)}</p>],
                  ]}
                />
              </div>
            )}
            {admin && (
              <StickyWhen show={d.state === 'FAILURE_REPORTED'}>
                <FailureDecisionForm delivery={d} />
              </StickyWhen>
            )}
            <div className="grid gap-5 sm:grid-cols-2">
              <div className="space-y-3">
                <h3 className="text-sm font-bold">{m.deliveries.history}</h3>
                {(d.history ?? []).length === 0 ? (
                  <p className="text-sm text-base-content/60">{m.none}</p>
                ) : (
                  <Timeline
                    items={newestFirst(d.history ?? [], (h) => h.occurredAt).map((h, n) => ({
                      key: `${h.state ?? ''}-${n}`,
                      tone: executionTone(h.state),
                      title: h.state ? <CodeLabel code={h.state} names={m.deliveries.executionState} /> : m.none,
                      meta: (
                        <>
                          {`${when(h.occurredAt)} · `}
                          {h.actor ? <CodeLabel code={h.actor} names={m.deliveries.actorName} /> : m.none}
                        </>
                      ),
                    }))}
                  />
                )}
              </div>
              <div className="space-y-3">
                <h3 className="text-sm font-bold">{m.deliveries.incidents}</h3>
                {(d.incidents ?? []).length === 0 ? (
                  <p className="text-sm text-base-content/60">{m.deliveries.noIncidents}</p>
                ) : (
                  <Timeline items={newestFirst(d.incidents ?? [], (i) => i.raisedAt).map((i, n) => ({ key: i.incidentId ?? `incident-${n}`, tone: 'warning', title: i.category ? <CodeLabel code={i.category} names={m.deliveries.helpCategoryName} /> : m.none, meta: when(i.raisedAt) }))} />
                )}
              </div>
            </div>
          </div>
        )}
      </QueryState>
    </Section>
  );
}

const ATTEMPTS_SHOWN = 5;

function DispatchPanel({ deliveryId }: { readonly deliveryId: string }) {
  const api = useApi();
  const admin = useIsAdmin();
  const query = useQuery({
    queryKey: ['deliveries', deliveryId, 'dispatch'],
    queryFn: () => request('GET', api.dispatch.GET('/deliveries/{deliveryId}/dispatch', { params: { path: { deliveryId } } })),
  });
  const [allAttempts, setAllAttempts] = useState(false);
  return (
    <Section title={<PanelTitle icon="user" title={m.deliveries.dispatch} source="delivery-dispatch" />} testId="dispatch-panel">
      <QueryState state={toUiState(query)} onRetry={() => void query.refetch()}>
        {(d) => (
          <div className="space-y-5">
            <div className="flex flex-wrap items-center gap-2">
              <StatusBadge tone={dispatchTone(d.state)} testId="dispatch-state">
                {d.state ? <CodeLabel code={d.state} names={m.deliveries.dispatchState} /> : m.none}
              </StatusBadge>
            </div>
            <FieldList
              columns={2}
              rows={[
                // 라이더·센터는 머리 요약·배송 수행 칸에 있어 여기서는 빼고 배차 시각만(2026-11-23 "복잡하게" — 두 칸에 같은 값)
                [m.deliveries.assignedAt, when(d.assignment?.assignedAt)],
                [m.deliveries.pickedUpAt, when(d.assignment?.pickedUpAt)],
              ]}
            />
            {admin && (
              <StickyWhen show={d.state === 'ASSIGNED'}>
                <CancellationForm dispatch={d} />
              </StickyWhen>
            )}
            <div className="space-y-3">
              <h3 className="text-sm font-bold">{m.deliveries.attempts}</h3>
              {(d.attempts ?? []).length === 0 ? (
                <p className="text-sm text-base-content/60">{m.deliveries.noAttempts}</p>
              ) : (
                <>
                <Timeline
                  items={newestFirst(d.attempts ?? [], (a) => a.startedAt).slice(0, allAttempts ? undefined : ATTEMPTS_SHOWN).map((a, n) => ({
                    key: a.attemptId ?? `attempt-${n}`,
                    tone: a.failureReason ? 'error' : 'info',
                    title: (
                      <>
                        {a.state ? <CodeLabel code={a.state} names={m.deliveries.attemptStateName} /> : m.none}
                        {a.failureReason && (
                          <>
                            {' · '}
                            <CodeLabel code={a.failureReason} names={m.deliveries.failureReasonName} />
                          </>
                        )}
                      </>
                    ),
                    meta: when(a.startedAt),
                  }))}
                />
                {/* 최근 5개만 먼저(2026-11-23 "복잡하게" — 같은 "실패 · 시간 초과"가 수십 줄), 나머지는 눌러서 */}
                {(d.attempts ?? []).length > ATTEMPTS_SHOWN && (
                  <button type="button" className="btn btn-ghost btn-xs" onClick={() => setAllAttempts((v) => !v)} data-testid="attempts-toggle">
                    {allAttempts ? m.deliveries.attemptsLess : m.deliveries.attemptsAll((d.attempts ?? []).length)}
                  </button>
                )}
                </>
              )}
            </div>
          </div>
        )}
      </QueryState>
    </Section>
  );
}

const useIsAdmin = () => useSession().session?.roles.includes('OPERATOR_ADMIN') ?? false;

/**
 * 관리자 아닌 직원(상담원·라이더 운영 등)의 배송 상세 — 처리는 라이더 백오피스(지원센터)에서(2026-11-19 사용자 "라이더 백오피스만").
 * 이 배송의 열린 접수 건(case `GET /cases?subjectRef=<배송>`)을 보여 그 처리 상태(지원센터·관리자 팀, 맡음)로 잇는다.
 * 못 읽으면 "확인 못 함"(없음으로 바꾸지 않음). 접수 건이 없으면 안내만.
 */
function RiderOpsHandoff({ deliveryId, failureReported }: { readonly deliveryId: string; readonly failureReported: boolean }) {
  const api = useApi();
  const h = m.deliveries.riderOps;
  const cases = useQuery({
    queryKey: ['cases', 'of-delivery', deliveryId],
    enabled: deliveryId !== '',
    queryFn: () => request('GET', api.cases.GET('/cases', { params: { query: { subjectRef: deliveryId } } })),
  });
  const items = cases.data?.items ?? [];
  return (
    <div className="space-y-2 rounded-box border border-info/30 bg-info/5 p-4" role="note" data-testid="rider-ops-handoff">
      <h2 className="flex items-center gap-2 text-sm font-bold">
        <Icon name="truck" className="h-4 w-4 text-info" />
        {h.title}
      </h2>
      <p className="text-sm text-base-content/70">{failureReported ? h.bodyFailure : h.body}</p>
      {cases.isPending ? (
        <p className="text-xs text-base-content/50">…</p>
      ) : cases.isError ? (
        <p className="text-xs text-warning" data-testid="rider-ops-cases-failed">
          {h.casesFailed}
        </p>
      ) : items.length === 0 ? (
        <p className="text-xs text-base-content/60" data-testid="rider-ops-no-case">
          {h.noCase}
        </p>
      ) : (
        <ul className="space-y-1">
          {items.map((c) => (
            <li key={c.caseId}>
              <Link className="inline-flex flex-wrap items-center gap-2 text-sm hover:text-primary hover:underline" to={`/cases/${encodeURIComponent(c.caseId ?? '')}`} data-testid="rider-ops-case">
                <span className="font-mono">{c.caseNumber ?? m.displayNumber.missing}</span>
                <span>{label(m.cases.kindName, c.kind)}</span>
                <StatusBadge tone={c.assigneeGroup === 'ORDER_OPS' ? 'warning' : 'info'}>{h.team(label(m.cases.groupName, c.assigneeGroup))}</StatusBadge>
                <span className="text-xs text-base-content/55">{c.assigneeId ? h.assigned : h.unassigned}</span>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

export function DeliveryDetailPage() {
  const { deliveryId = '' } = useParams();
  const api = useApi();
  // 제목·다음 할 일용 — 배송 수행 칸(ExecutionPanel)과 같은 쿼리 키·요청이라 한 번만 읽는다(새 요청 없음)
  const execution = useQuery({
    queryKey: ['deliveries', deliveryId, 'execution'],
    queryFn: () => request('GET', api.execution.GET('/deliveries/{deliveryId}', { params: { path: { deliveryId } } })),
  });
  const d = execution.data;
  const admin = useIsAdmin();
  const headRiders = useRiderLabels([d?.riderId]);
  const rl = headRiders.get(d?.riderId);
  // 상세(2026-11-18): 상세 머리(종류·수행 상태가 먼저, 번호는 옆에 작게 + 컴플레인 기록) → 다음 할 일 → 원천 두 칸(배송 수행 | 배차) — 상태는 원천마다 따로, 합치지 않는다
  // 최근 본 항목(2026-11-18) — 서버 응답을 받은 뒤에만 남긴다
  const back = useQueueBack('delivery', deliveryId, { to: '/deliveries', label: m.deliveries.back });
  useRecordRecent('delivery', deliveryId, d ? (d.deliveryNumber ?? m.displayNumber.missing) : null); // 번호 없으면 ID 대신 "번호 없음"(2026-11-19)
  return (
    <section className="space-y-4">
      <DetailHeader
        back={back}
        // 시스템 번호·이전/다음은 뒤로 가기 줄 오른쪽에(2026-11-23 사용자 "복잡하게 해놨네" — 따로 두 줄 차지하던 것)
        nav={<><SystemNumbers ids={[{ label: m.displayNumber.system.deliveryId, id: deliveryId }, { label: m.displayNumber.system.orderId, id: d?.orderId }, { label: m.displayNumber.system.riderId, id: d?.riderId }]} /> <QueueNav kind="delivery" id={deliveryId} /></>}
        title={
          <>
            {d?.type && d.state ? m.deliveries.titleOf(label(m.deliveries.typeName, d.type), label(m.deliveries.executionState, d.state)) : m.deliveries.detailTitle}
            {/* 번호·복사는 배송을 읽은 뒤에만(2026-11-23 점검 — 없는 배송이면 "배송 번호 · 번호 없음"이 보였다) */}
            {d && (
              <>
                <span className="ml-2 text-sm font-normal text-base-content/50">
                  <DisplayNumber number={d.deliveryNumber} systemId={deliveryId} />
                </span>
                {/* 복사(2026-11-18): 화면 번호가 있으면 그 번호, 없으면 시스템 ID */}
                <CopyButton value={d.deliveryNumber ?? deliveryId} />
              </>
            )}
          </>
        }
        // 요약 한 줄(2026-11-23 "복잡하게" — "라이더 배정된 라이더가 없어요." 같은 문장 대신 짧게, 센터는 이름)
        summary={d ? <>{m.deliveries.summaryOrder(d.orderNumber ?? m.none)} · {m.deliveries.summaryRider(d.riderId ? (rl?.riderNumber ? `${rl.nameMasked ?? ''} · ${rl.riderNumber}` : (rl?.nameMasked ?? m.displayNumber.missing)) : m.deliveries.riderNone)} · <CenterName id={d.mfcId} /></> : undefined}
        // 없는 배송(읽기 실패)이면 오배송 접수·컴플레인 단추도 숨김
        actions={execution.isError ? undefined : <DeliveryStartActions deliveryId={deliveryId} />}
      />
      {/* 다음 할 일 — 서버 수행 상태가 전달 실패 등록(FAILURE_REPORTED)일 때만: 확정·반려 칸으로 */}
      {admin && d?.state === 'FAILURE_REPORTED' && (
        <NextAction tone="warning" title={m.deliveries.nextStep.failureTitle}>
          <a className="btn btn-sm btn-warning" href="#failure-decision">
            {m.deliveries.nextStep.failureGo}
          </a>
        </NextAction>
      )}
      {!admin && <RiderOpsHandoff deliveryId={deliveryId} failureReported={d?.state === 'FAILURE_REPORTED'} />}
      <div className="grid items-start gap-4 xl:grid-cols-2">
        <ExecutionPanel deliveryId={deliveryId} />
        <DispatchPanel deliveryId={deliveryId} />
      </div>
      {/* 배정 라이더 카드(2026-11-18 Refine 참고) — 배송 수행의 riderId 가 있을 때만. 미배정은 배차 칸이 말한다 */}
      {d?.riderId && <RiderCard riderId={d.riderId} />}
    </section>
  );
}
