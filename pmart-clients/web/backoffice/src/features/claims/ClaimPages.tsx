// 클레임 조회(고객센터) — claim-service 0.1.0 `GET /claims`, `GET /claims/{id}`, `GET /claims/{id}/refunds`.
// 클레임 결정(`POST …/decisions`)은 claim 0.17.0 부터 EXCHANGE 의 UNDER_REVIEW(냉장·냉동 교환 승인 대기)만 — ExchangeClaim.tsx(ADR-0087 결정 3, 0.18.0 줄별 부분 승인).
// PG 환불 성공 전에는 "완료"로 보이지 않는다(서버 상태 그대로).
import type { components as BffC } from '../../api/generated/backoffice-bff';
import { useInfiniteQuery, useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { Link, useNavigate, useParams, useSearchParams } from 'react-router';

import { request } from '@pmart/web-core';
import { QueryState, toUiState, uiStateFromError } from '@pmart/web-ui';
import type { components } from '../../api/generated/claim';
import { useCenterScope } from '../../shared/centerScope';
import { useApi } from '../../app/ApiContext';
import { CodeLabel, DataTable, DetailHeader, NextAction, Notice, PropertyFilter, ResultBar, Section, StatCard, StatStrip, StatusBadge, type Tone, ListHeader, listCount, refreshOf, SectionTabs } from '../../shared/admin';
import { EmptyBox, KindChip, ListFoot, SideFields, When } from '../lookup/parts';
import { DisplayNumber, SystemNumbers } from '../../shared/displayNumber';
import { SavedViews } from '../../shared/SavedViews';
import { useRecordRecent } from '../../shared/recentViews';
import { messages as m } from '../../shared/messages';
import { isOrderNumber, orderIdOfNumber, useDeliveryNumber, useOrderNumbers } from '../../shared/numberLookups';
import { label, text, when, won } from '../../shared/ops';
import { PreviewDrawer, PreviewFacts, usePreview } from '../../shared/Preview';
import { availableActions, RecoveryActions, ReturnProgress } from './ReturnClaim';
import { ExchangeDecision, ExchangeProgress, isAwaitingExchangeApproval } from './ExchangeClaim';

type ClaimType = components['schemas']['ClaimType'];
type ClaimState = components['schemas']['ClaimState'];
type ClaimSummary = BffC['schemas']['ClaimListItem'];
/** 주문번호 원천(bff unavailableSources 이름) */
const ORDER_SOURCE = 'order-service';

const TYPES = Object.keys(m.claims.typeName) as ClaimType[];
const STATES = Object.keys(m.claims.stateName) as ClaimState[];
const isType = (v: string | null): v is ClaimType => v !== null && (TYPES as readonly string[]).includes(v);
const isState = (v: string | null): v is ClaimState => v !== null && (STATES as readonly string[]).includes(v);
/**
 * 클레임 화면 표기(ADR-0070 덧붙임 2026-11-19): 주문번호 + 종류 + 순번(claim 0.10.0 CL-4 claimSeq — "74939255 반품 1"). 주문번호를 아직 모르면 종류 · 시각.
 * 순번은 서버 값이 있을 때만(bff 0.23.0 부터 목록 줄에도 claimSeq). 시스템 ID(CLM-…)는 상세의 시스템 번호 칸에서만.
 */
export const claimLabel = (orderNumber: string | null | undefined, type: string | null | undefined, openedAt: string | null | undefined, seq?: number | null) =>
  orderNumber
    ? `${orderNumber} ${label(m.claims.typeName, type ?? null)}${seq ? ` ${seq}` : ''}`
    : `${label(m.claims.typeName, type ?? null)} · ${openedAt ? when(openedAt) : m.none}`;

/** 상태 꼬리표 색(표시만). 교환 승인 대기(EXCHANGE·UNDER_REVIEW)는 상담원 할 일이라 주의 색 */
export const claimTone = (s: string | null | undefined, type?: string | null): Tone =>
  isAwaitingExchangeApproval(type, s) ? 'warning' : s === 'CLOSED' ? 'success' : s === 'REJECTED' || s === 'CANCELLED' || s === 'WITHDRAWN' ? 'ghost' : s === 'RECOVERY_FAILED' ? 'error' : s === 'FEE_PENDING' || s === 'STOP_PENDING' ? 'warning' : 'info';

/** 상태 글자 — 교환 승인 대기는 "심사 중" 대신 "교환 승인 대기"(claim 0.17.0), 그 밖은 서버 상태 이름 */
function ClaimStateLabel({ type, state }: { readonly type: string | null | undefined; readonly state: string | null | undefined }) {
  if (!state) return <>{m.none}</>;
  if (isAwaitingExchangeApproval(type, state)) return <>{m.claims.exchange.awaitingState}</>;
  // 고객 사유 교환의 교환비 결제 대기 — 반품의 "회수비 결제 대기" 대신
  if (type === 'EXCHANGE' && state === 'FEE_PENDING') return <>{m.claims.exchange.feePendingState}</>;
  return <CodeLabel code={state} names={m.claims.stateName} />;
}

function useClaimList(filter: { orderId?: string | undefined; customerId?: string | undefined; type?: ClaimType | undefined; state?: ClaimState | undefined }) {
  const api = useApi();
  const centerId = useCenterScope(); // 머리줄 센터 고르기(2026-11-23, bff 0.24.0 BF-4)
  return useInfiniteQuery({
    queryKey: ['claims', 'list', filter, centerId],
    queryFn: ({ pageParam }) =>
      request(
        'GET',
        // bff 0.18.0 `views/claims`(2026-11-19 백엔드 회신 — 웹 요청 display-numbers-in-responses): claim 줄 값 그대로 + 주문번호를 한 번에. 원천 권한(401·403·400)은 그대로 온다
        api.bff.GET('/views/claims', {
          params: {
            query: {
              ...(filter.orderId ? { orderId: filter.orderId } : {}),
              // bff 0.23.0 고객 조건(claim CL-7) — 고객 상세 "전체 클레임 보기"에서
              ...(filter.customerId ? { customerId: filter.customerId } : {}),
              ...(filter.type ? { type: filter.type } : {}),
              ...(filter.state ? { state: filter.state } : {}),
              ...(centerId ? { centerId } : {}),
              ...(pageParam ? { cursor: pageParam } : {}),
            },
          },
        }),
      ),
    initialPageParam: undefined as string | undefined,
    getNextPageParam: (last) => last.page?.nextCursor ?? undefined,
  });
}

const cl = m.claims.listView;
/** 진행 단계(2026-11-19 쿠팡 윙 반품관리 "반품접수·반품진행·반품완료" 참고) — 서버 상태를 묶어 보일 뿐(판정은 서버 상태 그대로) */
export type Stage = 'opened' | 'progress' | 'contact' | 'done';
const STAGE_OF: Readonly<Record<string, Stage>> = {
  OPENED: 'opened',
  UNDER_REVIEW: 'progress',
  STOP_PENDING: 'progress',
  DECIDED: 'progress',
  IN_PROGRESS: 'progress',
  FEE_PENDING: 'progress',
  RECOVERY_FAILED: 'contact',
  CLOSED: 'done',
  WITHDRAWN: 'done',
  REJECTED: 'done',
  CANCELLED: 'done',
};
const stageOf = (st: string | null | undefined): Stage | undefined => (st ? STAGE_OF[st] : undefined);
const STAGES: readonly Stage[] = ['opened', 'progress', 'contact', 'done'];
const isStage = (v: string | null): v is Stage => v !== null && (STAGES as readonly string[]).includes(v);

/** 환불 칸 — 서버 요약 그대로(진행 중을 완료로 보이지 않는다) */
function RefundCell({ r }: { readonly r: ClaimSummary['refund'] }) {
  if (!r || r.state === 'NONE' || r.requestedAmount === undefined) return <span className="text-base-content/35">—</span>;
  const tone = r.state === 'COMPLETED' ? 'text-success' : r.state === 'FAILED' ? 'text-error' : 'text-warning';
  return (
    // 한 줄(2026-12-10 라이더 목록처럼) — 금액 · 환불 상태
    <span className="inline-flex items-center gap-2 whitespace-nowrap">
      <span className="font-semibold tabular-nums">{won(r.requestedAmount)}</span>
      <span className={`text-xs ${tone}`}>{r.state ? (cl.refundState[r.state as keyof typeof cl.refundState] ?? r.state) : m.none}</span>
    </span>
  );
}

function ClaimTable({ query, withCount = false, preview = false, stage }: { readonly query: ReturnType<typeof useClaimList>; readonly withCount?: boolean; readonly preview?: boolean; readonly stage?: Stage | undefined }) {
  const navigate = useNavigate();
  // 오른쪽 미리보기(2026-11-19 관제 형식) — 클레임 목록 화면에서만(주문 상세 안의 표는 전처럼 상세로)
  const pv = usePreview((id) => `/claims/${encodeURIComponent(id)}`);
  const loaded: ClaimSummary[] = query.data?.pages.flatMap((p) => p.items ?? []) ?? [];
  // 단계 카드로 거르기(2026-11-19) — 불러온 목록 안에서(서버는 상태 하나로만 거른다)
  const items = stage ? loaded.filter((c) => stageOf(c.state) === stage) : loaded;
  // 화면 주문번호 — bff 응답의 orderNumber(줄마다 따로 부르지 않는다). 주문 원천을 못 읽었으면 그 칸만 null + unavailableSources → "번호 확인 불가"
  const orderSourceFailed = (query.data?.pages ?? []).some((p) => (p.unavailableSources ?? []).includes(ORDER_SOURCE));
  const orders = {
    get: (id: string | null | undefined) => (id ? items.find((c) => c.orderId === id)?.orderNumber : undefined),
    failed: (id: string | null | undefined) => orderSourceFailed && !items.find((c) => c.orderId === id)?.orderNumber,
  };
  if (query.isPending) return <QueryState state={{ kind: 'loading' }}>{() => null}</QueryState>;
  if (query.isError && items.length === 0) {
    return (
      <QueryState state={uiStateFromError(query.error)} onRetry={() => void query.refetch()}>
        {() => null}
      </QueryState>
    );
  }
  if (items.length === 0)
    return (
      <EmptyBox icon="return" listPart={withCount && !preview}>
        {m.claims.empty}
      </EmptyBox>
    );
  // 목록(2026-11-18 Shopify·Medusa 목록처럼): 첫 칸 종류 색 꼬리표 + 클레임 번호, 상태 점 꼬리표, 주문 번호 작게, "N일 전" → 아래 건수·더 보기
  return (
    <>
      {withCount && !preview && <ResultBar count={items.length} more={query.hasNextPage} />}
      <DataTable settingsKey="claims">
        <thead>
          <tr>
            <th>{m.claims.detailTitle}</th>
            {preview && <th>{cl.col.reason}</th>}
            {preview && <th>{cl.col.refund}</th>}
            <th>{m.claims.state}</th>
            <th>{m.claims.openedAt}</th>
          </tr>
        </thead>
        <tbody>
          {items.map((c, i) => (
            <tr
              key={c.claimId ?? `claim-${i}`}
              data-testid="claim-row"
              {...(preview ? pv.row(c.claimId) : { className: c.claimId ? 'cursor-pointer' : undefined, onClick: () => c.claimId && void navigate(`/claims/${encodeURIComponent(c.claimId)}`) })}
            >
              <td className="whitespace-nowrap">
                <span className="inline-flex items-center gap-2">
                  {/* 종류 꼬리표·주문 칸 없앰(2026-12-10): 클레임 이름 "74939002 취소 1" 이 이미 주문번호·종류를 담아 같은 글이 두 번 보였다 */}
                  {c.claimId ? (
                    // 이름(표기)은 바로 상세(2026-11-24 사용자 "이름으로 바로 들어가지게"), 줄 나머지는 미리보기
                    <Link className="font-mono font-semibold text-base-content hover:text-primary hover:underline" data-testid="claim-label" to={`/claims/${encodeURIComponent(c.claimId)}`} onClick={(e) => e.stopPropagation()}>
                      {claimLabel(orders.get(c.orderId), c.type, c.openedAt, c.claimSeq)}
                    </Link>
                  ) : (
                    m.none
                  )}
                </span>
                {preview && c.channel && <span className="ml-2 text-xs text-base-content/45">{cl.channel[c.channel as keyof typeof cl.channel] ?? c.channel}</span>}
              </td>
              {preview && <td className="text-sm">{c.reason ? (m.claims.reasonName[c.reason] ?? c.reason) : m.none}</td>}
              {preview && (
                <td className="text-sm" data-testid="claim-refund">
                  <RefundCell r={c.refund} />
                </td>
              )}
              <td>
                <StatusBadge tone={claimTone(c.state, c.type)}>
                  <ClaimStateLabel type={c.type} state={c.state} />
                </StatusBadge>
              </td>
              <td>
                <When iso={c.openedAt} />
              </td>
            </tr>
          ))}
        </tbody>
      </DataTable>
      {preview &&
        pv.id &&
        (() => {
          const c = items.find((x) => x.claimId === pv.id);
          return (
            <PreviewDrawer id={pv.id} ids={items.flatMap((x) => (x.claimId ? [x.claimId] : []))} onMove={pv.open} onClose={pv.close} title={(() => { const x = items.find((y) => y.claimId === pv.id); return x ? claimLabel(orders.get(x.orderId), x.type, x.openedAt, x.claimSeq) : m.claims.detailTitle; })()} detailTo={`/claims/${encodeURIComponent(pv.id)}`}>
              {c ? (
                <div className="space-y-4" data-testid="claim-preview">
                  <ClaimTypeChip type={c.type} />
                  <PreviewFacts
                    rows={[
                      [m.claims.state, <StatusBadge key="s" tone={claimTone(c.state, c.type)}><ClaimStateLabel type={c.type} state={c.state} /></StatusBadge>],
                      [
                        m.claims.orderId,
                        c.orderId ? (
                          <Link key="o" className="link text-sm" to={`/orders/${encodeURIComponent(c.orderId)}`}>
                            <DisplayNumber number={orders.get(c.orderId)} systemId={c.orderId} failed={orders.failed(c.orderId)} />
                          </Link>
                        ) : (
                          m.none
                        ),
                      ],
                      // 사유·환불까지(2026-11-20 — 미리보기가 상태·주문·시각뿐이었다)
                      [cl.col.reason, c.reason ? (m.claims.reasonName[c.reason] ?? c.reason) : m.none],
                      [cl.col.refund, <RefundCell key="r" r={c.refund} />],
                      [m.claims.openedAt, when(c.openedAt)],
                    ]}
                  />
                </div>
              ) : null}
            </PreviewDrawer>
          );
        })()}
      {(query.hasNextPage || query.isFetchNextPageError) && (
        <ListFoot>
          <span className="text-base-content/55">{m.approvals.shown(items.length, !!query.hasNextPage)}</span>
          {query.isFetchNextPageError && <span className="text-error">{m.claims.moreFailed}</span>}
          {query.hasNextPage && (
            <button type="button" className="btn btn-sm" disabled={query.isFetchingNextPage} onClick={() => void query.fetchNextPage()}>
              {m.claims.more}
            </button>
          )}
        </ListFoot>
      )}
    </>
  );
}

/** 주문 상세 아래 — 이 주문의 클레임(`GET /claims?orderId=`). */
export function ClaimsOfOrder({ orderId }: { readonly orderId: string }) {
  return <ClaimTable query={useClaimList({ orderId })} />;
}

export function ClaimListPage() {
  const api = useApi();
  const [search, setSearch] = useSearchParams();
  const [notFound, setNotFound] = useState<string | null>(null);
  const orderId = search.get('orderId') ?? '';
  const customerId = search.get('customerId') ?? '';
  const type = search.get('type');
  const state = search.get('state');
  const query = useClaimList({
    orderId: orderId || undefined,
    customerId: customerId || undefined,
    type: isType(type) ? type : undefined,
    state: isState(state) ? state : undefined,
  });

  // 2026-11-20 AWS 개편: 속성 필터가 고친 조건(지금 조건 + 바뀐 것)을 받아 바로 건다 — 주문번호 8자리는 주문 ID 로 찾아서
  const submit = async (draft: { readonly orderId: string; readonly customerId: string; readonly type: string; readonly state: string }) => {
    setNotFound(null);
    const next = new URLSearchParams();
    const order = draft.orderId.trim();
    // 화면 주문번호(8자리)를 넣으면 주문 조회로 주문 ID 를 찾아 그 ID 로 거른다(클레임 목록은 주문 ID 로만 거른다)
    if (order && isOrderNumber(order)) {
      const id = await orderIdOfNumber(api, order.replace(/[\s-]/g, '')).catch(() => undefined);
      if (!id) {
        setNotFound(order);
        return;
      }
      next.set('orderId', id);
    } else if (order) next.set('orderId', order);
    if (draft.customerId.trim()) next.set('customerId', draft.customerId.trim());
    if (draft.type) next.set('type', draft.type);
    if (draft.state) next.set('state', draft.state);
    setSearch(next);
  };

  // 단계 카드 숫자 — claim 0.10.0 CL-6 `GET /claims/counts`(2026-11-20): 서버가 상태별로 정확히 센 수를 단계로 묶어 더한다.
  // 주문·종류 조건은 같이 건다(상태 조건은 카드가 단계라 걸지 않는다). 못 읽으면 0 이 아니라 "?"
  const orderIdParam = search.get('orderId') ?? '';
  const typeParam = search.get('type');
  const center = useCenterScope(); // 머리줄 센터 고르기(2026-11-23, claim 0.13.0 CL-8 mfcId)
  const counts = useQuery({
    queryKey: ['claims', 'counts', orderIdParam, customerId, typeParam, center],
    queryFn: () =>
      request(
        'GET',
        api.claims.GET('/claims/counts', {
          params: { query: { ...(orderIdParam ? { orderId: orderIdParam } : {}), ...(customerId ? { customerId } : {}), ...(isType(typeParam) ? { type: typeParam } : {}), ...(center ? { mfcId: center } : {}) } },
        }),
      ),
  });
  const stageParam = search.get('stage');
  const stage = isStage(stageParam) ? stageParam : undefined;
  const sumOf = (pick: (key: string) => boolean) => (counts.data?.counts ?? []).filter((c) => pick(c.key)).reduce((n, c) => n + Number(c.count), 0);
  const countText = (pick: (key: string) => boolean) => (counts.isPending ? '…' : counts.isError ? '?' : sumOf(pick).toLocaleString('ko-KR'));
  const count = (st: Stage) => countText((key) => STAGE_OF[key] === st);
  const stageTo = (st: Stage | '') => {
    const next = new URLSearchParams(search);
    if (st) next.set('stage', st);
    else next.delete('stage');
    return `/claims${next.toString() ? `?${next.toString()}` : ''}`;
  };

  // 2026-11-19 쿠팡 윙 반품관리 참고: 안내 상자 → 단계 숫자 카드 → 검색 조건(드롭다운) → 목록(사유·환불 칸)
  return (
    <section className="space-y-4">
      <ListHeader
        title={m.claims.title}
        count={listCount(query)}
        refresh={refreshOf(query)}
        actions={
          <>
            {/* 교환 승인 대기(claim 0.17.0 — 냉장·냉동 교환은 상담원 승인 뒤 진행): 있는 종류·상태 조건으로 모아 보기 */}
            <Link className="btn btn-sm" to="/claims?type=EXCHANGE&state=UNDER_REVIEW" data-testid="claim-exchange-pending">
              {m.claims.exchange.pendingLink}
            </Link>
            <Link className="btn btn-sm" to="/return-intake">
              {cl.newReturn}
            </Link>
            {/* 교환 접수(claim 0.17.0~0.19.0 — 직원 EXCHANGE) */}
            <Link className="btn btn-sm" to="/exchange-intake" data-testid="claim-new-exchange">
              {cl.newExchange}
            </Link>
          </>
        }
      />
      <div className="space-y-1.5">
        <StatStrip label={cl.stagesLabel} testId="claim-stages">
          <StatCard layout="row" label={cl.all} value={countText(() => true)} to={stageTo('')} active={!stage} testId="claim-stage-all" />
          {STAGES.map((st) => {
            const v = count(st);
            const has = /^[1-9]/.test(v);
            return (
              <StatCard
                key={st}
                layout="row"
                label={cl.stage[st]}
                value={v}
                tone={has ? (st === 'contact' ? 'error' : st === 'opened' ? 'warning' : st === 'progress' ? 'info' : undefined) : undefined}
                to={stageTo(st)}
                active={stage === st}
                testId={`claim-stage-${st}`}
              />
            );
          })}
        </StatStrip>
      </div>
      {/* 조건을 건 뒤에는 한 줄 칩으로 접힌다(2026-11-19 쿠팡 윙 반품관리 참고) */}
      <div className="rounded-box border border-base-300 bg-base-100 px-5 py-3" data-list-part="top">
        <PropertyFilter
          props={[
            { key: 'orderId', label: m.claims.orderId, text: { hint: m.claims.orderFilterHint, maxLength: 64, show: (v) => (isOrderNumber(v) ? v : m.searchChip.oneOrder) } },
            { key: 'customerId', label: m.claims.customer, text: { hint: m.claims.customerFilterHint, maxLength: 64, show: () => m.searchChip.oneCustomer } },
            { key: 'type', label: m.claims.type, options: TYPES.map((t) => ({ value: t, label: m.claims.typeName[t] ?? t })) },
            { key: 'state', label: m.claims.state, options: STATES.map((st) => ({ value: st, label: st === 'UNDER_REVIEW' ? m.claims.exchange.underReviewOption : (m.claims.stateName[st] ?? st) })) },
          ]}
          value={{ orderId, customerId, type: type ?? '', state: state ?? '' }}
          onChange={(patch) => void submit({ orderId: patch.orderId === undefined ? orderId : (patch.orderId ?? ''), customerId: patch.customerId === undefined ? customerId : (patch.customerId ?? ''), type: patch.type === undefined ? (type ?? '') : (patch.type ?? ''), state: patch.state === undefined ? (state ?? '') : (patch.state ?? '') })}
          testId="claim-filter"
          lead={<SavedViews listKey="claims" />}
        />
        {notFound && (
          <p role="alert" className="mt-2 text-xs text-warning">
            {m.claims.orderNumberNotFound(notFound)}
          </p>
        )}
      </div>
      <ClaimTable query={query} withCount preview stage={stage} />
    </section>
  );
}

function Refunds({ claimId }: { readonly claimId: string }) {
  const api = useApi();
  const query = useQuery({
    queryKey: ['claims', 'refunds', claimId],
    queryFn: () => request('GET', api.claims.GET('/claims/{claimId}/refunds', { params: { path: { claimId } } })),
  });
  return (
    <QueryState state={toUiState(query)} onRetry={() => void query.refetch()}>
      {(r) =>
        (r.items ?? []).length === 0 ? (
          <p className="text-sm text-base-content/60">{m.claims.noRefunds}</p>
        ) : (
          <DataTable>
            <thead>
              <tr>
                <th>{m.claims.state}</th>
                <th>{m.claims.amount}</th>
                <th>{m.claims.requestedAt}</th>
                <th>{m.claims.completedAt}</th>
              </tr>
            </thead>
            <tbody>
              {(r.items ?? []).map((f, i) => (
                <tr key={f.refundIntentId ?? `refund-${i}`} data-testid="refund-row">
                  <td>
                    {f.state ? <CodeLabel code={f.state} names={m.claims.refundState} /> : m.none}
                    {/* claim 0.3.0 — 상품 환불(ITEMS)과 반품 회수비 돌려주기(RETURN_FEE)를 나눠 보인다 */}
                    {f.kind === 'RETURN_FEE' && <span className="badge badge-ghost badge-sm ml-1">{m.claims.refundKindFee}</span>}
                  </td>
                  <td>{won(f.amount)}</td>
                  <td>{when(f.requestedAt)}</td>
                  <td>{when(f.completedAt)}</td>
                </tr>
              ))}
            </tbody>
          </DataTable>
        )
      }
    </QueryState>
  );
}

/** 회수 배송 — 배송 번호(D…)로 링크(시스템 ID 를 글자로 보이지 않는다, 2026-11-23 점검) */
function PickupDelivery({ deliveryId }: { readonly deliveryId: string }) {
  const n = useDeliveryNumber(deliveryId);
  return (
    <Link className="text-primary hover:underline" to={`/deliveries/${encodeURIComponent(deliveryId)}`}>
      <DisplayNumber number={n.number} systemId={deliveryId} failed={n.failed} />
    </Link>
  );
}

export function ClaimDetailPage() {
  const { claimId = '' } = useParams();
  const api = useApi();
  const query = useQuery({
    queryKey: ['claims', 'detail', claimId],
    queryFn: () => request('GET', api.claims.GET('/claims/{claimId}', { params: { path: { claimId } } })),
  });
  const detailOrders = useOrderNumbers([query.data?.orderId]);

  // 상세(2026-11-18 Shopify 상세처럼): 상세 머리 → 두 칸
  // 왼쪽(넓게) = 품목·반품 진행·환불·회수 조치, 오른쪽 = 클레임 정보·회수/재배송/비용
  // 최근 본 항목(2026-11-18) — 서버 응답을 받은 뒤에만 남긴다
  // 최근 본 항목 이름은 화면 번호·요약(2026-11-19 — 시스템 ID 를 이름으로 남기던 것 고침, ADR-0070 덧붙임)
  useRecordRecent('claim', claimId, query.data ? claimLabel(detailOrders.get(query.data.orderId), query.data.type, query.data.openedAt, query.data.claimSeq) : null);
  return (
    <section className="space-y-4">
      <QueryState state={toUiState(query)} onRetry={() => void query.refetch()}>
        {(c) => {
          // 다음 할 일 — 회수 조치 칸(RecoveryActions)이 열리는 서버 상태와 같은 판정(availableActions)만 쓴다
          const can = availableActions(c);
          const next = isAwaitingExchangeApproval(c.type, c.state)
            ? { tone: 'warning' as const, title: m.claims.exchange.nextTitle, body: m.claims.exchange.nextBody, href: '#exchange-decision', go: m.claims.exchange.nextGo }
            : can.size === 0
              ? null
              : c.state === 'FEE_PENDING'
                ? { tone: 'info' as const, title: m.claims.nextStep.feeTitle, body: m.claims.nextStep.feeBody, href: '#recovery-actions', go: m.claims.nextStep.go }
                : c.state === 'RECOVERY_FAILED'
                  ? { tone: 'warning' as const, title: m.claims.nextStep.recoveryTitle, body: m.claims.nextStep.recoveryBody, href: '#recovery-actions', go: m.claims.nextStep.go }
                  : { tone: 'warning' as const, title: m.claims.nextStep.shortTitle, body: m.claims.nextStep.shortBody, href: '#recovery-actions', go: m.claims.nextStep.go };
          return (
          <>
            <DetailHeader
              back={{ to: '/claims', label: m.claims.back }}
              // 시스템 번호·이전/다음은 뒤로 가기 줄 오른쪽에(2026-11-23 사용자 "복잡하게 해놨네" — 따로 두 줄 차지하던 것)
              nav={<><SystemNumbers ids={[{ label: m.claims.detailTitle, id: claimId }, { label: m.displayNumber.system.orderId, id: c.orderId }]} /></>}
              // 제목(2026-11-18 사용자 "직관적이지 않다"): 종류 · 사유를 앞에, 클레임 번호는 옆에 작게
              title={
                <>
                  {c.type ? m.claims.titleOf(label(m.claims.typeName, c.type), label(m.claims.reasonName, c.reason)) : m.claims.detailTitle}
                  <span className="ml-2 font-mono text-sm font-normal text-base-content/50" data-testid="claim-label">{claimLabel(detailOrders.get(c.orderId), c.type, c.openedAt, c.claimSeq)}</span>
                </>
              }
              // 종류는 제목·번호에 이미 있어 꼬리표를 또 달지 않는다(2026-11-21 점검 — "반품"이 세 번 보였다)
              badges={
                <>
                  <StatusBadge tone={claimTone(c.state, c.type)} testId="claim-state">
                    <ClaimStateLabel type={c.type} state={c.state} />
                  </StatusBadge>
                </>
              }
              summary={`${m.claims.orderId} ${detailOrders.get(c.orderId) ?? (c.orderId ? m.claims.orderNumberUnknown : m.none)} · ${when(c.openedAt)}`}
            />
            {next && (
              <NextAction tone={next.tone} title={next.title} body={next.body}>
                <a className="btn btn-sm" href={next.href}>
                  {next.go}
                </a>
              </NextAction>
            )}
            {/* 상세 탭(2026-11-20 AWS) — 누르면 그 구역으로, 지금 보는 구역 밑줄 */}
            <SectionTabs
              items={[
                { id: 'claim-lines', label: m.claims.lines },
                { id: 'claim-refunds', label: m.claims.refunds },
                { id: 'claim-basic', label: m.claims.sectionBasic },
                { id: 'claim-logistics', label: m.claims.sectionLogistics },
              ]}
            />
            <div className="grid items-start gap-4 lg:grid-cols-3 [&>*]:min-w-0">
              <div className="min-w-0 space-y-4 lg:col-span-2">
                {/* 맨 위 운영 조치 — 반품 회수 조치(조건이 안 맞으면 칸이 없다) */}
                <div id="recovery-actions" className="scroll-mt-12 empty:hidden">
                  <RecoveryActions claim={c} />
                </div>
                {/* 교환 승인·거절(claim 0.17.0) — 교환 승인 대기일 때만(보낸 뒤에는 결과가 남는다) */}
                {c.type === 'EXCHANGE' && (
                  <div id="exchange-decision" className="scroll-mt-12 empty:hidden">
                    <ExchangeDecision claim={c} />
                  </div>
                )}

                <Section id="claim-lines" title={m.claims.lines} aside={<span className="text-base-content/55">{m.orders.lineCount((c.lines ?? []).length)}</span>}>
                  <DataTable>
                    <thead>
                      <tr>
                        <th>{m.claims.product}</th>
                        <th className="text-right">{m.claims.requested}</th>
                        <th className="text-right">{m.claims.approved}</th>
                        <th>{m.claims.decision}</th>
                        <th className="text-right">{m.claims.refundAmount}</th>
                        <th>{m.claims.deadline}</th>
                      </tr>
                    </thead>
                    <tbody>
                      {(c.lines ?? []).map((l, i) => (
                        <tr key={l.claimLineId ?? `line-${i}`} data-testid="claim-line">
                          {/* 상품 이름·옵션(claim 0.14.0 BR-92 — 접수 때 주문 줄 사본, 2026-11-24 사용자 "클레임 화면에 상품 이름 넣어"), 아래 SKU.
                              이름이 없으면(이 판 전 접수·옛 주문) 예전처럼 SKU 만 — 서버가 SKU 로 채우지 않는다 */}
                          <td>
                            {l.productName ? (
                              <>
                                <p className="font-medium" data-testid="claim-line-name">
                                  {l.productName}
                                  {l.optionLabel && <span className="ml-1 font-normal text-base-content/60">{l.optionLabel}</span>}
                                </p>
                                <p className="font-mono text-xs text-base-content/50">{`SKU ${text(l.sku)}`}</p>
                              </>
                            ) : (
                              <span className="font-mono text-xs">{text(l.sku)}</span>
                            )}
                          </td>
                          <td className="text-right tabular-nums">{text(l.requestedQty)}</td>
                          <td className="text-right tabular-nums">{text(l.approvedQty)}</td>
                          <td>
                            <StatusBadge tone={l.decision === 'APPROVED' ? 'success' : l.decision === 'REJECTED' ? 'error' : 'ghost'}>{l.decision ? <CodeLabel code={l.decision} names={m.claims.decisionName} /> : m.none}</StatusBadge>
                            {/* 줄별 거절 사유(claim 0.18.0 교환 부분 승인 — 서버가 준 값 그대로) */}
                            {l.decision === 'REJECTED' && l.rejectReason && (
                              <p className="mt-1 max-w-56 whitespace-pre-wrap text-xs text-base-content/60" data-testid="claim-line-reject-reason">
                                {l.rejectReason}
                              </p>
                            )}
                          </td>
                          <td className="text-right font-semibold tabular-nums">{won(l.refundAmount)}</td>
                          <td className="whitespace-nowrap text-xs">{when(l.windowDeadline)}</td>
                        </tr>
                      ))}
                    </tbody>
                  </DataTable>
                </Section>

                {c.type === 'RETURN' && (
                  <Section title={m.claims.sectionReturn}>
                    <ReturnProgress claim={c} />
                  </Section>
                )}

                {c.type === 'EXCHANGE' && (
                  <Section id="claim-exchange" title={m.claims.exchange.section} testId="claim-exchange">
                    <ExchangeProgress claim={c} />
                  </Section>
                )}

                <Section id="claim-refunds" title={m.claims.refunds}>
                  <Notice>{m.claims.refundsNote}</Notice>
                  <div className="mt-3">
                    <Refunds claimId={claimId} />
                  </div>
                </Section>
              </div>

              <aside className="min-w-0 space-y-4">
                <Section id="claim-basic" title={m.claims.sectionBasic}>
                  <SideFields
                    testId="claim-summary"
                    rows={[
                      [m.claims.orderId, c.orderId ? <Link key="o" className="text-primary hover:underline" to={`/orders/${encodeURIComponent(c.orderId)}`}><DisplayNumber number={detailOrders.get(c.orderId)} systemId={c.orderId} failed={detailOrders.failed(c.orderId)} /></Link> : m.none],
                      [m.claims.reason, c.reason ? <CodeLabel key="r" code={c.reason} names={m.claims.reasonName} /> : m.none],
                      [m.claims.reasonDetail, text(c.reasonDetail)],
                      [m.claims.openedAt, <When key="o" iso={c.openedAt} />],
                      [m.claims.decidedAt, when(c.decidedAt)],
                      [m.claims.closedAt, when(c.closedAt)],
                    ]}
                  />
                  <p className="mt-4 border-t border-base-300 pt-3 text-xs text-base-content/55">{m.claims.noDecision}</p>
                </Section>
                <Section id="claim-logistics" title={m.claims.sectionLogistics}>
                  <SideFields
                    rows={[
                      [
                        m.claims.pickup,
                        c.pickup ? (
                          <span key="p">
                            {c.pickup.state ? <CodeLabel code={c.pickup.state} names={m.claims.pickupStateName} /> : m.none}
                            {c.pickup.deliveryId ? <> · <PickupDelivery deliveryId={c.pickup.deliveryId} /></> : null}
                          </span>
                        ) : (
                          m.none
                        ),
                      ],
                      [m.claims.reshipment, c.reshipment?.state ? <CodeLabel key="s" code={c.reshipment.state} names={m.claims.reshipmentStateName} /> : m.none],
                      [m.claims.fees, c.fees ? [won(c.fees.exchangeRoundTripFee), won(c.fees.returnPickupFee)].join(' / ') : m.none],
                    ]}
                  />
                </Section>
              </aside>
            </div>
          </>
          );
        }}
      </QueryState>
    </section>
  );
}

const TYPE_TONE: Readonly<Record<string, Tone>> = { CANCEL: 'error', RETURN: 'warning', EXCHANGE: 'info' };

/** 클레임 종류 꼬리표(색 + 그림) */
function ClaimTypeChip({ type }: { readonly type: string | null | undefined }) {
  if (!type) return null;
  return (
    <KindChip tone={TYPE_TONE[type] ?? 'ghost'} icon={type === 'CANCEL' ? 'alert' : 'return'}>
      <CodeLabel code={type} names={m.claims.typeName} />
    </KindChip>
  );
}
