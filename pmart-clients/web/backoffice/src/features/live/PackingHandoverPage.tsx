// 포장 인계 현황(bff 0.11.0 `GET /backoffice/views/packing-handover` — 백엔드 요청 all/2026-11-17-request-packing-handover, 배송 원문 §10.1·§3.1·§3.4·§3.7).
// 본사 역할(OPERATOR_ADMIN·CS_AGENT·RIDER_OPS) — 센터 필수(비우면 400). 센터 관리자 화면(mfc-backoffice)은 PC 3.
// - 단계(stage)는 bff 가 정한다 — 화면에서 다시 계산하지 않는다. null 이면 "—" + 원천 값(출고·피킹·패킹 상태)을 작게.
//   PACKING 인데 패킹이 아직 시작 전(WAITING·READY·ASSIGNED·없음)이면 "패킹 대기", BLOCKED 면 막힌 이유(백엔드 알림 — 사용자 "(가)", bff 0.11.1 #140).
// - 수량은 "포장 N · 인계 M · 남음 K"(§3.7). 펼치면 포장별 상태·인계 허가·스캔·인계 시각·받은 라이더.
// - 화면 번호(bff 0.14.0, ADR-0070): 주문 orderNumber·배송 deliveryNumber·라이더(가린 이름 + 번호, 배정 라이더 rider·포장 받은 라이더 packages[].rider).
//   링크는 시스템 ID 로. 번호가 null 이면 ID 끝 8자리 회색 + "번호 없음", rider-service 실패면 라이더 "번호 확인 불가".
// - unavailableSources: mfc-fulfillment-service = 목록 전체를 못 읽음(0건 아님), delivery-execution-service = 배송 칸만 "—".
// - 새로고침은 30초(한 번 부를 때 MFC 1회 + 출고 수만큼 배송 조회 — 백엔드 권고). 개인정보·QR 없음.
import { matchesNumber, NumberFind, NumberNotLoaded } from '../../shared/NumberFind';
import { blockReasonLabel } from '../../shared/blockReason';
import { SearchSelect } from '../../shared/SearchSelect';
import { useNewIds } from '../../shared/motion';
import { useInfiniteQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { Link, useSearchParams } from 'react-router';

import { request } from '@pmart/web-core';
import { QueryState, uiStateFromError, type UiState } from '@pmart/web-ui';
import type { operations } from '../../api/generated/backoffice-bff';
import { useCenterScope, useScopeCenters, useSetCenterScope } from '../../shared/centerScope';
import { useApi } from '../../app/ApiContext';
import { messages } from '../../shared/messages';
import { label, text, when } from '../../shared/ops';
import { SourceStamps } from '../../shared/SourceStamps';
import { CodeLabel, DataTable, PageHeader, StatusBadge } from '../../shared/admin';
import { executionTone } from '../deliveries/DeliveryPages';
import { EmptyBox, KindChip, UnderlineTabs } from '../lookup/parts';
import { DisplayNumber, RiderLabel, riderSourceFailed } from '../../shared/displayNumber';

const m = messages.packing;
type View = operations['getPackingHandoverView']['responses'][200]['content']['application/json'];
type Item = NonNullable<View['items']>[number];

const MFC = 'mfc-fulfillment-service';
const DELIVERY = 'delivery-execution-service';
const REFRESH_MS = 30_000;
const STATES = ['PREPARING', 'READY', 'PARTIALLY_HANDED_OVER', 'HANDED_OVER', 'CANCELLED', 'CLOSED_PARTIAL'] as const;
const PACK_NOT_STARTED = ['WAITING', 'READY', 'ASSIGNED'];

/** 막힌 출고 — 숫자 카드·다음 할 일·단계 칸이 같은 판정(서버 원천 값 BLOCKED)을 쓴다 */
const isBlocked = (it: Item) => (it.stage === 'PACKING' && it.pack?.state === 'BLOCKED') || it.pick?.state === 'BLOCKED';

/** 원천 상태 하나 — 한국어 이름, 코드는 마우스를 올리면. 없으면 "-" */
const Code = ({ code, names }: { readonly code: string | null | undefined; readonly names: Readonly<Record<string, string>> }) => (code ? <CodeLabel code={code} names={names} /> : <>{messages.none}</>);

/** 단계 칸 — bff 단계 그대로, "패킹 대기"·막힘·null 만 원천 값으로 거든다 */
function StageCell({ it }: { readonly it: Item }) {
  const packState = it.pack?.state ?? null;
  if (!it.stage)
    return (
      <span data-testid="packing-stage">
        {messages.none}
        {/* 규칙에 없는 조합 — 출고·피킹·패킹 원천 상태를 이름으로(2026-11-18 "직관적이지 않다") */}
        <span className="block text-xs text-base-content/60">
          {`${m.shipmentLabel} `}
          <Code code={it.shipment?.state} names={m.stateName} />
          {` · ${m.pick} `}
          <Code code={it.pick?.state} names={m.taskStateName} />
          {` · ${m.pack} `}
          <Code code={packState} names={m.taskStateName} />
        </span>
      </span>
    );
  const waiting = it.stage === 'PACKING' && (packState === null || PACK_NOT_STARTED.includes(packState));
  const blocked = isBlocked(it);
  const reason = it.pack?.blockReason ?? it.pick?.blockReason ?? null;
  return (
    <span className="flex items-center gap-2 whitespace-nowrap" data-testid="packing-stage">
      <StatusBadge tone={it.stage === 'HANDED_OVER' ? 'success' : it.stage === 'READY_FOR_HANDOVER' ? 'info' : 'neutral'}>{waiting ? m.packWaiting : label(m.stageName, it.stage)}</StatusBadge>
      {blocked && <span className="text-xs font-bold text-error">{m.blocked(reason ? blockReasonLabel(reason) : text(reason))}</span>}
    </span>
  );
}

function Packages({ it, riderFailed }: { readonly it: Item; readonly riderFailed: boolean }) {
  const [open, setOpen] = useState(false);
  const list = it.packages ?? [];
  if (list.length === 0) return null;
  return (
    <span className="ml-1 inline-block align-middle">
      <button type="button" className="btn btn-ghost btn-xs" aria-expanded={open} onClick={() => setOpen((v) => !v)}>
        {open ? m.hidePackages : m.showPackages(list.length)}
      </button>
      {open && (
        <ul className="space-y-0.5 text-xs" data-testid="packing-packages">
          {list.map((p, n) => (
            <li key={p.packageId ?? n}>
              {/* 포장 라벨 6자리(bff 0.21.0 handoverCode — "305118 인계"), 원천이 아직 안 주면 "포장 n" — 시스템 ID(packageId)는 보이지 않는다(ADR-0070) */}
              <span className="font-mono font-semibold" data-testid="package-label">{p.handoverCode ? m.packageLabel(p.handoverCode) : m.packageNth(n + 1)}</span>
              {' · '}
              <Code code={p.state} names={m.packageStateName} />
              {` · ${m.fence} `}
              <Code code={p.fenceState} names={m.fenceStateName} />
              {` · ${m.scanned} ${when(p.handoverAuthorizedAt)} · ${m.handedOver} ${when(p.handedOverAt)} · ${m.rider} `}
              {p.rider?.riderId || p.riderId ? <RiderLabel rider={p.rider} riderId={p.riderId} failed={riderFailed} /> : messages.none}
            </li>
          ))}
        </ul>
      )}
    </span>
  );
}

export function PackingHandoverPage() {
  const api = useApi();
  const [params, setParams] = useSearchParams();
  // 센터(2026-11-23): 주소의 mfcId 가 먼저, 없으면 머리줄에서 고른 센터. 이 화면 센터 칸은 머리줄 센터 고르기와 같은 것
  const scope = useCenterScope();
  const setScope = useSetCenterScope();
  const urlMfc = params.get('mfcId') ?? '';
  // 머리줄 센터 고르기와 같은 목록 — 운영 중(ACTIVE) MFC 만(2026-11-24 사용자 "고를 수 있는 센터 수가 다른 이유" — 전에는 준비 중 센터까지)
  const centers = useScopeCenters();
  // 아무것도 고르지 않았으면 첫 센터(2026-12-10 — 처음 화면이 "센터를 고르세요"로 비어 있었다)
  const mfcId = urlMfc || scope || (centers.data?.[0]?.centerId ?? '');
  const state = STATES.find((s) => s === params.get('state')) ?? '';
  // 번호 찾기(2026-12-10) — 불러온 줄 안에서. 주소 n
  const num = params.get('n') ?? '';
  const set = (next: { mfcId?: string; state?: string; n?: string }) => {
    const merged = { mfcId: urlMfc, state, n: num, ...next };
    setParams({ ...(merged.mfcId ? { mfcId: merged.mfcId } : {}), ...(merged.state ? { state: merged.state } : {}), ...(merged.n ? { n: merged.n } : {}) });
  };
  const query = useInfiniteQuery({
    queryKey: ['bff', 'packing-handover', mfcId, state],
    enabled: mfcId !== '', // 본사 역할은 센터 필수(비우면 400)
    refetchInterval: REFRESH_MS,
    queryFn: ({ pageParam }) =>
      request(
        'GET',
        api.bff.GET('/views/packing-handover', {
          params: { query: { mfcId, ...(state ? { state: [state] } : {}), ...(pageParam ? { cursor: pageParam } : {}) } },
        }),
      ),
    initialPageParam: undefined as string | undefined,
    getNextPageParam: (last) => last.page?.nextCursor ?? undefined,
  });
  const first = query.data?.pages[0];
  const failed = new Set(first?.unavailableSources ?? []);
  const loaded = query.data?.pages.flatMap((p) => p.items ?? []) ?? [];
  const items = loaded.filter((it) => matchesNumber(num, it.orderNumber, it.deliveryNumber));
  // 새로 들어온 포장 줄 — 5초 동안 강조(2026-11-19). 거르기·더 보기(쪽 수)가 바뀌면 다시 센다
  const fresh = useNewIds(query.data ? items.flatMap((it) => (it.shipmentId ? [it.shipmentId] : [])) : undefined, `${params.toString()}|${query.data?.pages.length ?? 0}`);
  const deliveryFailed = failed.has(DELIVERY);
  const riderFailed = riderSourceFailed(first?.unavailableSources);
  const pageState: UiState<View> = first
    ? failed.has(MFC) || loaded.length > 0
      ? { kind: 'ready', data: first }
      : { kind: 'empty' }
    : query.isPending
      ? { kind: 'loading' }
      : uiStateFromError(query.error);

  // 화면(2026-11-18): 머리(새로 고침) → 센터 고르기 → 숫자 카드(읽은 줄의 서버 단계를 센 값) → 한 카드(출고 상태 탭 → 표 → 더 보기)
  const mfcOk = !!first && !failed.has(MFC);
  return (
    <section className="space-y-4">
      <PageHeader
        title={m.title}
        actions={
          <>
            <span className={`h-2 w-2 rounded-full ${query.isFetching ? 'animate-pulse bg-info' : 'bg-success'}`} title={m.refreshNote} aria-label={m.refreshNote} role="img" />
            <button type="button" className="btn btn-sm" disabled={!mfcId || query.isFetching} onClick={() => void query.refetch()}>
              {m.refresh}
            </button>
          </>
        }
      />
      <div className="flex flex-wrap items-center gap-3 text-sm" role="group" aria-label={m.filters}>
        <div className="flex items-center gap-2">
          <span className="text-xs font-medium text-base-content/55">{m.center}</span>
          {/* 쳐서 찾는 고르기(2026-11-19) */}
          <SearchSelect label={m.center} className="w-full sm:w-64" value={mfcId} placeholder={m.pickCenter} options={(centers.data ?? []).flatMap((c) => (c.centerId ? [{ value: c.centerId, label: c.name ?? c.centerId, hint: c.centerId, keywords: c.centerId }] : []))} loading={centers.isPending} onChange={(v) => { setScope(v); set({ mfcId: '' }); }} />
        </div>
        {centers.isError && <p className="text-xs text-warning">{m.centersFailed}</p>}
        <NumberFind value={num} onChange={(v) => set({ n: v })} testId="packing-number-find" />
      </div>

      {!mfcId ? (
        <EmptyBox icon="store" testId="packing-pick-center">
          {m.pickCenterFirst}
        </EmptyBox>
      ) : (
        <>
          {mfcOk && <PackingKpis items={loaded} />}
          {/* 다음 할 일 상자는 뺐다(2026-12-10 — 위 "막힌 출고" 칸이 같은 것, 누르면 첫 막힌 줄로) */}
          <div className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm">
            <UnderlineTabs
              label={m.state}
              value={state}
              options={[{ value: '', label: m.openOnly }, ...STATES.map((s) => ({ value: s, label: m.stateName[s] ?? s }))]}
              onChange={(v) => set({ state: v })}
            />
            <div className="p-3">
              <QueryState
                // 다음 쪽 실패는 받은 줄을 가리지 않는다. MFC 원천을 못 읽었으면 0건이 아니라 실패.
                state={pageState}
                onRetry={() => void query.refetch()}
                emptyText={m.empty}
              >
                {(view) => (
                  <div className="space-y-3">
                    <SourceStamps sources={view.sources} unavailableSources={view.unavailableSources} />
                    {failed.has(MFC) ? (
                      <p role="alert" className="alert alert-warning alert-soft text-sm" data-testid="packing-mfc-failed">
                        {m.mfcFailed}
                      </p>
                    ) : items.length === 0 && num ? (
                      <NumberNotLoaded q={num} />
                    ) : (
                      <DataTable>
                        <thead>
                          <tr>
                            <th>{m.col.order}</th>
                            <th>{m.col.stage}</th>
                            <th>{m.col.work}</th>
                            <th>{m.col.qty}</th>
                            <th>{m.col.times}</th>
                            <th>{m.col.delivery}</th>
                          </tr>
                        </thead>
                        <tbody>
                          {items.map((it) => (
                            <tr key={it.shipmentId} data-testid="packing-row" id={it === items.find(isBlocked) ? 'packing-first-blocked' : undefined} className={`scroll-mt-12 ${it.shipmentId && fresh.has(it.shipmentId) ? 'row-new' : ''}`} data-new={it.shipmentId && fresh.has(it.shipmentId) ? 'true' : undefined}>
                              {/* 첫 칸: 주문번호 굵게 + 출고 ID 작게 */}
                              <td className="whitespace-nowrap">
                                {it.orderId ? (
                                  <Link className="font-mono font-semibold text-base-content hover:text-primary hover:underline" to={`/orders/${encodeURIComponent(it.orderId)}`}>
                                    <DisplayNumber number={it.orderNumber} systemId={it.orderId} />
                                  </Link>
                                ) : (
                                  <DisplayNumber number={it.orderNumber} />
                                )}
                                {it.workOrderKind === 'RESHIPMENT' && (
                                  <span className="ml-1.5">
                                    <KindChip tone="warning" icon="return">
                                      {m.reshipment}
                                    </KindChip>
                                  </span>
                                )}
                              </td>
                              <td>
                                <StageCell it={it} />
                              </td>
                              {/* 피킹·패킹 한 줄(2026-12-10) — 시작 시각은 올리면 */}
                              <td className="whitespace-nowrap text-sm" title={[it.pick?.startedAt ? `${m.pick} ${when(it.pick.startedAt)}` : '', it.pack?.startedAt ? `${m.pack} ${when(it.pack.startedAt)}` : ''].filter(Boolean).join(' · ') || undefined}>
                                <span className="text-base-content/55">{m.pick}</span> <span className="font-medium">{it.pick?.state ? <CodeLabel code={it.pick.state} names={m.taskStateName} /> : messages.none}</span>
                                <span className="mx-1.5 text-base-content/30">·</span>
                                <span className="text-base-content/55">{m.pack}</span> <span className="font-medium">{it.pack?.state ? <CodeLabel code={it.pack.state} names={m.taskStateName} /> : messages.none}</span>
                              </td>
                              <td className="whitespace-nowrap" data-testid="packing-qty">
                                {/* 값이 하나도 없으면 "-" 하나(2026-12-10 — "포장 - · 인계 - · 남음 -") */}
                                <span className="font-medium">{it.packageCount == null && it.handedOverQty?.qty == null && it.remainingPackages == null ? messages.none : m.qty(text(it.packageCount), text(it.handedOverQty?.qty), text(it.remainingPackages))}</span>
                                <Packages it={it} riderFailed={riderFailed} />
                              </td>
                              {/* 시각 한 줄 — 출고대기 시각(없으면 배차 요청), 나머지는 올리면 */}
                              <td className="whitespace-nowrap text-sm" title={`${m.readyAt} ${when(it.readyAt)} · ${m.dispatchRequestedAt} ${when(it.dispatchRequestedAt)}`}>
                                <span className="text-base-content/55">{it.readyAt ? m.readyAt : m.dispatchRequestedAt}</span> {when(it.readyAt ?? it.dispatchRequestedAt)}
                              </td>
                              <td className="text-sm" data-testid="packing-delivery">
                                {deliveryFailed || it.delivery?.source?.confidence === 'UNKNOWN' ? (
                                  <span className="text-warning">{messages.none}</span>
                                ) : it.deliveryId ? (
                                  <span className="flex items-center gap-2 whitespace-nowrap text-sm">
                                    {/* 배송 번호(D+주문번호)는 첫 칸 주문번호와 같은 번호라 글자로 다시 쓰지 않는다(2026-12-10) — 상태가 배송 상세 링크, 번호는 title */}
                                    <Link className="hover:underline" to={`/deliveries/${encodeURIComponent(it.deliveryId)}`} title={it.deliveryNumber ?? undefined} data-testid="packing-delivery-link">
                                      <StatusBadge tone={executionTone(it.delivery?.state)}>{it.delivery?.state ? <CodeLabel code={it.delivery.state} names={messages.deliveries.executionState} /> : messages.none}</StatusBadge>
                                    </Link>
                                    <span className="text-base-content/60">
                                      {`${m.rider} `}
                                      {it.rider?.riderId || it.riderId ? <RiderLabel rider={it.rider} riderId={it.riderId} failed={riderFailed} /> : messages.none}
                                    </span>
                                  </span>
                                ) : (
                                  <span className="opacity-70">{m.noDelivery}</span>
                                )}
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </DataTable>
                    )}
                    {query.isFetchNextPageError && <p className="text-sm text-error">{m.moreFailed}</p>}
                    {query.hasNextPage && !failed.has(MFC) && (
                      <div className="flex justify-center">
                        <button type="button" className="btn btn-sm" disabled={query.isFetchingNextPage} onClick={() => void query.fetchNextPage()}>
                          {messages.more}
                        </button>
                      </div>
                    )}
                  </div>
                )}
              </QueryState>
            </div>
          </div>
        </>
      )}
    </section>
  );
}

/** 서버 단계 순서(그림용) — 단계 값은 bff 가 정한 것을 그대로 쓴다 */
const STAGE_ORDER = ['REQUESTED', 'PICKING', 'PACKING', 'READY_FOR_HANDOVER', 'HANDED_OVER'] as const;

/** 숫자 줄 — 라이더 배송 관리 모양(2026-12-10): [보이는 출고] | 출고요청 › 피킹 › 패킹 › 출고대기 › 인계 | 막힌 출고(누르면 첫 막힌 줄로).
 *  읽어 온 줄의 서버 단계를 센 값(전체 건수 아님). 센터 출고를 못 읽었으면 그리지 않는다 */
function PackingKpis({ items }: { readonly items: readonly Item[] }) {
  const count = (f: (it: Item) => boolean) => items.filter(f).length;
  const blocked = count(isBlocked);
  const at = (st: string) => count((it) => (st === 'READY_FOR_HANDOVER' ? it.stage === st || it.stage === 'PARTIALLY_HANDED_OVER' : it.stage === st));
  return (
    <div className="grid gap-3 xl:grid-cols-[9rem_minmax(0,1fr)_10rem]" data-testid="packing-kpis">
      <div className="flex flex-col justify-between rounded-box border-2 border-primary bg-base-100 px-4 py-2.5" title={m.kpi.shownHint}>
        <span className="text-sm font-semibold">{m.kpi.shown}</span>
        <span className="text-3xl font-bold tabular-nums text-primary">{items.length}</span>
      </div>
      <ol className="flex items-stretch gap-1 rounded-box border border-base-300 bg-base-200/60 p-1.5" aria-label={m.col.stage}>
        {STAGE_ORDER.map((st, i) => (
          <li key={st} className="flex min-w-0 flex-1 items-stretch">
            <span className="flex min-w-0 flex-1 flex-col justify-between rounded-[calc(var(--radius-box)-4px)] bg-base-100 px-3 py-2">
              <span className="truncate text-sm font-semibold">{label(m.stageName, st)}</span>
              <span className={`mt-1 text-2xl font-bold tabular-nums ${at(st) === 0 ? 'text-base-content/35' : st === 'HANDED_OVER' ? 'text-success' : ''}`}>{at(st)}</span>
            </span>
            {i < STAGE_ORDER.length - 1 && (
              <span className="flex items-center px-0.5 text-base-content/30" aria-hidden="true">
                ›
              </span>
            )}
          </li>
        ))}
      </ol>
      <a href={blocked > 0 ? '#packing-first-blocked' : undefined} className="flex flex-col justify-between rounded-box border border-base-300 bg-base-100 px-4 py-2.5" data-testid="packing-blocked">
        <span className="flex items-center gap-1.5 text-sm text-base-content/70">
          {blocked > 0 && <span className="h-1.5 w-1.5 rounded-full bg-error" aria-hidden="true" />}
          {m.kpi.blocked}
        </span>
        <span className={`text-2xl font-bold tabular-nums ${blocked > 0 ? 'text-error' : 'text-base-content/35'}`}>{blocked}</span>
      </a>
    </div>
  );
}
