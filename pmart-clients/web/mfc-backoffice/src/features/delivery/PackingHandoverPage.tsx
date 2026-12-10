// 포장 인계 현황 — 센터 관리자(MFC_SUPERVISOR), 보기만
// (백엔드 요청 clients/all/2026-11-17-request-packing-handover, bff 0.11.0 `GET /views/packing-handover`,
//  배송 원문 §10.1 포장 인계 현황 · §3.1 출고대기·인계 구역 화면 · §3.4 포장마다 인계 시각·라이더 · §3.7 일부 인계).
// - 센터 관리자는 자기 센터로 고정(다른 센터 403). 상태를 비우면 끝나지 않은 출고(PREPARING·READY·PARTIALLY_HANDED_OVER), 오래된 것부터.
//   page.nextCursor 로 다음 쪽. 모니터에 띄워 두는 화면이라 30초마다 다시 읽는다.
// - 단계(stage)는 서버가 정한다. null(규칙에 없는 조합)이면 추정하지 않고 원천 출고 상태를 그대로 보인다.
// - 배송 원천이 실패하면 delivery.state null → "모름(조회 실패)", 배송이 없으면(delivery null) "배송 없음" — 둘을 섞지 않는다.
// - 개인정보·QR 없음. 주문번호(orderNumber)가 없는 옛 주문은 주문 ID.
import { matchesNumber, NumberFind, NumberNotLoaded } from '../../shared/NumberFind';
import { useQuery } from '@tanstack/react-query';
import { useSearchParams } from 'react-router';

import { request } from '@pmart/web-core';
import { formatSeoul, QueryState, toUiState } from '@pmart/web-ui';
import type { paths } from '../../api/generated/backoffice-bff';
import { useApi } from '../../app/ApiContext';
import { DisplayNumber, RiderLabel, systemTitle } from '../../shared/displayNumber';
import { SearchBar } from '../../shared/listParts';
import { SavedViews } from '../../shared/SavedViews';
import { messages } from '../../shared/messages';

const m = messages.packingHandover;
const none = messages.none;
const sys = messages.displayNumber.system;
const name = (map: Readonly<Record<string, string>>, v: string | null | undefined) => (v ? (map[v] ?? v) : none);
const when = (iso: string | null | undefined) => (iso ? formatSeoul(iso) : none);

const SHIPMENT_STATES = ['PREPARING', 'READY', 'PARTIALLY_HANDED_OVER', 'HANDED_OVER', 'CANCELLED', 'CLOSED_PARTIAL'] as const;
const PAGE_SIZE = 50;
const REFRESH_MS = 15_000; // 2026-12-10: 15초로 맞춤

type View = paths['/views/packing-handover']['get']['responses'][200]['content']['application/json'];
type Item = NonNullable<View['items']>[number];

const STAGE_BADGE: Readonly<Record<string, string>> = {
  REQUESTED: 'badge-ghost',
  PICKING: 'badge-info',
  PACKING: 'badge-warning',
  READY_FOR_HANDOVER: 'badge-success',
  PARTIALLY_HANDED_OVER: 'badge-accent',
  HANDED_OVER: 'badge-neutral',
};

/** `/c/:mfcId/packing-handover` */
export function PackingHandoverMenu({ mfcId }: { readonly mfcId: string }) {
  const api = useApi();
  const [params, setParams] = useSearchParams();
  const raw = params.get('state') ?? '';
  const state = (SHIPMENT_STATES as readonly string[]).includes(raw) ? raw : '';
  const cursor = params.get('cursor') ?? '';
  // 번호 찾기(2026-12-10) — 불러온 줄 안에서. 주소 n
  const num = params.get('n') ?? '';
  const set = (next: { state?: string; cursor?: string; n?: string }) => {
    const s = next.state ?? state;
    const n = next.n ?? num;
    setParams({ ...(s ? { state: s } : {}), ...(next.cursor ? { cursor: next.cursor } : {}), ...(n ? { n } : {}) });
  };
  const query = useQuery({
    queryKey: ['packing-handover', mfcId, state, cursor],
    refetchInterval: REFRESH_MS,
    queryFn: () =>
      request(
        'GET',
        api.bff.GET('/views/packing-handover', { params: { query: { mfcId, size: PAGE_SIZE, ...(state ? { state: [state] } : {}), ...(cursor ? { cursor } : {}) } } }),
      ),
  });
  return (
    <section className="space-y-4">
      <h1>{m.title}</h1>
      {/* 찾기 한 줄(라이더 목록처럼): [번호][조회] → 필터 */}
      <div className="flex flex-wrap items-center gap-3">
        <NumberFind value={num} onChange={(v) => set({ n: v, cursor })} testId="packing-number-find" />
        <SearchBar
          summary={[[m.state, state ? name(m.shipmentState, state) : m.activeStates, state ? () => set({ state: '' }) : undefined]]}
          startOpen={!state}
          extra={
            <>
              <span className="text-xs text-base-content/60">{m.autoRefreshNote}</span>
              <button type="button" className="btn btn-xs" onClick={() => void query.refetch()} disabled={query.isFetching}>
                {m.refresh}
              </button>
            </>
          }
        >
          <label className="flex flex-col gap-1">
            {m.state}
            <select className="select select-sm w-44" value={state} onChange={(e) => set({ state: e.target.value })}>
              <option value="">{m.activeStates}</option>
              {SHIPMENT_STATES.map((s) => (
                <option key={s} value={s}>
                  {name(m.shipmentState, s)}
                </option>
              ))}
            </select>
          </label>
        </SearchBar>
      </div>
      <SavedViews listKey={`packing-handover.${mfcId}`} />
      <QueryState state={toUiState(query)} onRetry={() => void query.refetch()}>
        {(view) => {
          const items = (view.items ?? []).filter((it) => matchesNumber(num, it.orderNumber, it.deliveryNumber));
          const nextCursor = view.page?.nextCursor ?? null;
          return (
            <div className="space-y-3">
              {(view.unavailableSources?.length ?? 0) > 0 && (
                <p role="alert" className="alert alert-warning text-sm">{`${messages.unavailableSources}: ${(view.unavailableSources ?? []).join(', ')}`}</p>
              )}
              {items.length === 0 && num ? (
                <NumberNotLoaded q={num} />
              ) : items.length === 0 ? (
                <p data-state="empty" className="p-4 opacity-70">
                  {m.empty}
                </p>
              ) : (
                <div className="overflow-x-auto">
                  <table className="table table-sm rounded-box bg-base-100">
                    <thead>
                      <tr>
                        <th>{m.col.order}</th>
                        <th>{m.col.stage}</th>
                        <th>{m.col.tasks}</th>
                        <th>{m.col.packages}</th>
                        <th>{m.col.readyAt}</th>
                        <th>{m.col.dispatch}</th>
                        <th>{m.col.delivery}</th>
                      </tr>
                    </thead>
                    <tbody>
                      {items.map((it, i) => (
                        <Row key={it.shipmentId ?? `shp-${i}`} it={it} />
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
              {(cursor || nextCursor) && (
                <div className="flex gap-2">
                  {cursor && (
                    <button type="button" className="btn btn-sm" onClick={() => set({})}>
                      {m.first}
                    </button>
                  )}
                  {nextCursor && (
                    <button type="button" className="btn btn-sm" onClick={() => set({ cursor: nextCursor })}>
                      {m.next}
                    </button>
                  )}
                </div>
              )}
            </div>
          );
        }}
      </QueryState>
    </section>
  );
}

function Row({ it }: { readonly it: Item }) {
  const task = (t: Item['pick']) => (t ? `${name(m.taskState, t.state)}${t.blockReason ? ` (${t.blockReason})` : ''}` : m.noTask);
  return (
    <tr data-testid="packing-row">
      {/* 칸마다 한 줄(2026-12-10 라이더 목록처럼) — 시스템 번호·포장별 내역은 첫 칸 ▸ 접기 안에 */}
      <td className="whitespace-nowrap">
        <span
          className="font-semibold"
          data-testid="system-numbers"
          title={systemTitle([
            { label: sys.orderId, id: it.orderId },
            { label: sys.shipmentId, id: it.shipmentId },
            { label: sys.deliveryId, id: it.deliveryId },
            ...(it.packages ?? []).map((p, i) => ({ label: `${sys.packageId} ${i + 1}`, id: p.packageId })),
          ])}
        >
          <DisplayNumber number={it.orderNumber} systemId={it.orderId} />
        </span>
        {it.workOrderKind === 'RESHIPMENT' && <span className="badge badge-warning badge-soft badge-sm ml-2">{m.reshipment}</span>}
      </td>
      <td data-testid="stage">
        {it.stage ? (
          <span className={`badge ${STAGE_BADGE[it.stage] ?? 'badge-ghost'}`}>{name(m.stageName, it.stage)}</span>
        ) : (
          <span className="text-xs opacity-70">{m.stageNone(name(m.shipmentState, it.shipment?.state))}</span>
        )}
      </td>
      <td className="whitespace-nowrap text-xs">{`${m.pick} ${task(it.pick)} · ${m.pack} ${task(it.pack)}`}</td>
      <td className="whitespace-nowrap text-xs" data-testid="packages">
        <span>{m.packageSummary(it.sealedPackages ?? null, it.packageCount ?? null, it.handedOverQty?.qty ?? null, it.remainingPackages ?? null)}</span>
        {(it.packages ?? []).length > 0 && (
          <details className="inline-block align-top">
          <summary className="ml-2 inline cursor-pointer text-primary">{m.packagesToggle((it.packages ?? []).length)}</summary>
          <ul className="mt-1 space-y-0.5 whitespace-normal">
            {/* 목록에는 화면 표기만(ADR-0070 덧붙임) — 라벨 인계 번호(bff 0.21.0 DL-2 `handoverCode`, 새 포장 4자리), 원천이 아직 안 주면 출고 안 순서 "포장 1"(시스템 ID 는 시스템 번호 칸) */}
            {(it.packages ?? []).map((p, i) => (
              <li key={p.packageId}>
                {`${sys.packageId} ${p.handoverCode ?? i + 1} · ${name(m.packageState, p.state)}`}
                {p.fenceState && m.fenceState[p.fenceState] ? ` · ${m.fenceState[p.fenceState]}` : ''}
                {p.handedOverAt && (
                  <>
                    {` · ${when(p.handedOverAt)} `}
                    {p.rider || p.riderId ? <RiderLabel rider={p.rider} riderId={p.riderId} /> : none}
                    {` ${m.handedTo}`}
                  </>
                )}
              </li>
            ))}
          </ul>
          </details>
        )}
      </td>
      <td className="text-xs">{when(it.readyAt)}</td>
      <td className="text-xs">{when(it.dispatchRequestedAt)}</td>
      <td className="whitespace-nowrap text-xs" data-testid="delivery">
        {it.delivery == null ? (
          <span className="opacity-70">{m.noDelivery}</span>
        ) : it.delivery.state ? (
          <>
            {/* 배송 번호(D+주문번호)는 첫 칸 주문번호와 같은 번호라 글자로 다시 쓰지 않는다(2026-12-10) — 상태에 마우스를 올리면 */}
            <span title={it.deliveryNumber ?? undefined} data-testid="delivery-state">{name(messages.centerDelivery.executionState, it.delivery.state)}</span>
            {(it.rider || it.riderId) && (
              <span className="ml-2 text-base-content/60">
                <RiderLabel rider={it.rider} riderId={it.riderId} />
              </span>
            )}
          </>
        ) : (
          <span className="text-warning">{m.deliveryUnknown}</span>
        )}
      </td>
    </tr>
  );
}
