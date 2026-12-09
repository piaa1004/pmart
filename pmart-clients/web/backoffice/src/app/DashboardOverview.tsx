// 대시보드 "지금 상황" 탭(2026-12-10 사용자 — "숫자가 아니라 판단을 보여 줘라"). 화면을 연 사람의 질문 순서대로:
//   ① 지금 운영 상황은 정상인가(상태 한 줄) → ② 지금 처리할 일·③ 어디서 문제가 나는가·④ 얼마나 심각하고 어디서 해결하나(처리할 일 목록:
//   심각도·업무 영역·건수·가장 오래된 것·대표 건·처리 화면) → ⑤ 오늘 주문은 어떤 흐름으로 움직이나(단계별 건수) → 지표는 비교와 함께.
// 판정은 서버 값만 쓴다: 기한 넘김(서버 overdue)·약속 시각(promisedAt)·결제 결과 불명(PAYMENT_UNKNOWN). 못 읽은 것은 "확인 못 함"(0 아님).
// 조회는 메뉴 알림·접수 건 보드·처리 대기와 같은 queryKey 를 써서 새로 부르지 않는다. 개별 티켓 목록(보드)은 대시보드에서 뺐다 — 접수 건 화면 "보드".
import { useQuery } from '@tanstack/react-query';
import type { ReactNode } from 'react';
import { Link } from 'react-router';

import { request } from '@pmart/web-core';
import { approvalWhat } from '../features/approvals/ApprovalListPage';
import { caseSummaryText } from '../shared/blockReason';
import { useCenterScope } from '../shared/centerScope';
import { hideIds } from '../shared/hideIds';
import { messages } from '../shared/messages';
import { label } from '../shared/ops';
import { useApi } from './ApiContext';
import { ago } from './DashboardBoard';
import { liveQuery } from './DashboardSections';
import { dayQuery, type WorkSum } from './DashboardWidgets';

const m = messages.dashboard.overview;
const SIZE = 50;
const DAY_MS = 24 * 60 * 60 * 1000;

export type Severity = 'critical' | 'warning' | 'info';
const ORDER: Record<Severity, number> = { critical: 0, warning: 1, info: 2 };

export interface ActionItem {
  readonly id: string;
  readonly severity: Severity;
  readonly area: string;
  readonly title: string;
  /** 읽은 건수(못 읽었으면 null, 읽는 중이면 undefined) */
  readonly count: number | null | undefined;
  readonly more: boolean;
  /** 가장 오래 기다린 것의 시작 시각 */
  readonly oldest?: string | null | undefined;
  /** 기다림 말("가장 오래된 것 …" 대신 쓸 말 — 늦은 배송은 "가장 많이 늦은 것") */
  readonly waitLabel?: (ago: string) => string;
  /** 대표 건 한 줄(서버 순서의 첫 건) */
  readonly example?: string | null | undefined;
  readonly to: string;
}

const oldestOf = (xs: ReadonlyArray<string | null | undefined>): string | null => {
  let best: string | null = null;
  for (const x of xs) if (x && (best === null || Date.parse(x) < Date.parse(best))) best = x;
  return best;
};

const state = <T,>(q: { readonly data?: T | undefined; readonly isError: boolean }, n: (d: NonNullable<T>) => number): number | null | undefined =>
  q.data != null ? n(q.data) : q.isError ? null : undefined;

/** 처리할 일 — 역할로 볼 수 있는 화면만. 심각도는 업무 결과 기준: 약속을 이미 어긴 것(기한·약속 시각·결제 불명) = 긴급 */
/** exact: 관리자면 bff work-counts 의 정확한 지금 건수(항목 id → 합, 읽는 중 undefined·실패 null) — 있으면 목록 첫 쪽 셈 대신 쓴다 */
export function useActionItems(can: (path: string) => boolean, claimsCases: boolean, exact?: (id: string) => WorkSum | null | undefined): readonly ActionItem[] {
  const api = useApi();
  const center = useCenterScope();
  const cases = can('/cases') && claimsCases;
  const caseQ = (key: string, query: Record<string, string | boolean | number>) =>
    // eslint-disable-next-line react-hooks/rules-of-hooks -- 늘 같은 순서로 두 번 부른다(대시보드 보드와 같은 queryKey)
    useQuery({ queryKey: ['board', 'cases', key, query, center], enabled: cases, queryFn: () => request('GET', api.cases.GET('/cases', { params: { query: { ...query, ...(center ? { centerId: center } : {}), size: SIZE } } })) });
  const overdue = caseQ('overdue', { overdue: true });
  const unassigned = caseQ('unassigned', { unassigned: true });
  const live = useQuery({ ...liveQuery(api), enabled: can('/live-delivery') });
  const pending = useQuery({
    queryKey: ['bff', 'pending-work', center],
    enabled: can('/pending'),
    queryFn: () => request('GET', api.bff.GET('/views/pending-work', center ? { params: { query: { centerId: center } } } : {})),
  });
  const inq = (requesterType: 'CUSTOMER' | 'RIDER', enabled: boolean) =>
    // eslint-disable-next-line react-hooks/rules-of-hooks -- 늘 같은 순서로 두 번 부른다
    useQuery({ queryKey: ['dashboard', 'inquiries-waiting', requesterType], enabled, queryFn: () => request('GET', api.cases.GET('/inquiries', { params: { query: { requesterType, status: 'RECEIVED', size: SIZE } } })) });
  const customerInq = inq('CUSTOMER', can('/inquiries'));
  const riderInq = inq('RIDER', can('/rider-inquiries'));
  const approvals = useQuery({
    queryKey: ['dashboard', 'approvals-mine'],
    enabled: can('/approvals'),
    queryFn: () => request('GET', api.approval.GET('/approvals', { params: { query: { reviewState: 'REVIEW_PENDING', decidableByMe: true, size: SIZE } } })),
  });

  const out: ActionItem[] = [];
  if (cases) {
    const caseItem = (id: string, q: typeof overdue, severity: Severity, title: string, to: string) => {
      const items = q.data?.items ?? [];
      const first = items[0];
      out.push({
        id,
        severity,
        area: m.area.support,
        title,
        count: state(q, (d) => (d.items ?? []).length),
        more: Boolean(q.data?.page?.nextCursor),
        oldest: oldestOf(items.map((c) => c.openedAt)),
        example: first ? (first.summary ? caseSummaryText(first.summary) : `${label(messages.cases.kindName, first.kind ?? null)} ${first.caseNumber ?? ''}`.trim()) : null,
        to,
      });
    };
    caseItem('overdue', overdue, 'critical', m.item.overdueCases, '/cases?tab=overdue');
    caseItem('unassigned', unassigned, 'warning', m.item.unassignedCases, '/cases?tab=unassigned');
  }
  if (can('/live-delivery')) {
    const now = live.data?.composedAt ? Date.parse(live.data.composedAt) : Number.NaN;
    const late = (live.data?.items ?? []).filter((i) => !!i.promisedAt && Date.parse(i.promisedAt) < now);
    const first = late[0];
    out.push({
      id: 'late',
      severity: 'critical',
      area: m.area.delivery,
      title: m.item.lateDeliveries,
      count: state(live, () => late.length),
      more: false,
      oldest: oldestOf(late.map((i) => i.promisedAt)),
      waitLabel: m.actions.lateBy,
      example: first ? m.lateExample(first.deliveryNumber ?? first.orderNumber ?? '', first.mfcId ?? '') : null,
      to: '/live-delivery?focus=late',
    });
  }
  if (can('/pending')) {
    const items = pending.data?.items ?? [];
    const pay = items.filter((i) => i.kind === 'STUCK_SAGA' && i.reasonCode === 'PAYMENT_UNKNOWN');
    const rest = items.filter((i) => !(i.kind === 'STUCK_SAGA' && i.reasonCode === 'PAYMENT_UNKNOWN'));
    const ex = (i: (typeof items)[number] | undefined) => (i ? `${label(messages.pending.kindName, i.kind)}${i.orderNumber ? ` · 주문 ${i.orderNumber}` : ''}` : null);
    out.push({ id: 'payment', severity: 'critical', area: m.area.payment, title: m.item.paymentUnknown, count: state(pending, () => pay.length), more: false, oldest: oldestOf(pay.map((i) => i.since)), example: ex(pay[0]), to: '/pending' });
    out.push({ id: 'pending', severity: 'warning', area: m.area.fulfillment, title: m.item.pendingWork, count: state(pending, () => rest.length), more: Boolean(pending.data?.truncated), oldest: oldestOf(rest.map((i) => i.since)), example: ex(rest[0]), to: '/pending' });
  }
  const inqItem = (id: string, q: typeof customerInq, title: string, area: string, to: string) => {
    const items = q.data?.items ?? [];
    const oldest = oldestOf(items.map((x) => x.createdAt));
    // 하루 넘게 답을 못 받은 문의가 있으면 주의, 아니면 확인 — 기준 시각은 목록을 받은 때(그리는 중 시계를 읽지 않는다)
    const severity: Severity = oldest && q.dataUpdatedAt - Date.parse(oldest) > DAY_MS ? 'warning' : 'info';
    const first = items[0];
    out.push({ id, severity, area, title, count: state(q, (d) => (d.items ?? []).length), more: Boolean(q.data?.page?.nextCursor), oldest, example: first ? first.title || label(messages.inquiries.categoryName, first.category) : null, to });
  };
  if (can('/inquiries')) inqItem('inquiries', customerInq, m.item.customerInquiries, m.area.cs, '/inquiries?status=RECEIVED');
  if (can('/rider-inquiries')) inqItem('riderInquiries', riderInq, m.item.riderInquiries, m.area.support, '/rider-inquiries?status=RECEIVED');
  if (can('/approvals')) {
    const items = approvals.data?.items ?? [];
    const first = items[0];
    out.push({
      id: 'approvals',
      severity: 'info',
      area: m.area.approval,
      title: m.item.approvals,
      count: state(approvals, (d) => (d.items ?? []).length),
      more: Boolean(approvals.data?.page?.nextCursor),
      oldest: oldestOf(items.map((a) => a.submittedAt)),
      example: first ? hideIds(first.summary) || approvalWhat(first) : null,
      to: '/approvals?reviewState=REVIEW_PENDING',
    });
  }
  if (!exact) return out;
  return out.map((i) => {
    const e = exact(i.id);
    if (e) return { ...i, count: e.value, more: !e.complete };
    if (e === null) return { ...i, count: null };
    return i;
  });
}

const TONE: Record<Severity, { readonly dot: string; readonly chip: string; readonly text: string }> = {
  critical: { dot: 'bg-error', chip: 'text-error', text: 'text-error' },
  warning: { dot: 'bg-warning', chip: 'text-warning', text: 'text-warning' },
  info: { dot: 'bg-info', chip: 'text-info', text: 'text-base-content' },
};

/** ① 지금 운영 상황 — 긴급·주의 건수와 못 읽은 것. 아무것도 없으면 정상 */
export function StatusHeadline({ items }: { readonly items: readonly ActionItem[] }) {
  const open = items.filter((i) => (i.count ?? 0) > 0);
  const critical = open.filter((i) => i.severity === 'critical');
  const warning = open.filter((i) => i.severity === 'warning');
  const failed = items.filter((i) => i.count === null).length;
  const loading = items.some((i) => i.count === undefined);
  const tone = critical.length > 0 ? 'critical' : warning.length > 0 ? 'warning' : failed > 0 ? 'unknown' : loading ? 'loading' : 'ok';
  const look = {
    critical: { bar: 'border-error', dot: 'bg-error', title: m.headline.critical(critical.length, warning.length) },
    warning: { bar: 'border-warning', dot: 'bg-warning', title: m.headline.warning(warning.length) },
    unknown: { bar: 'border-warning', dot: 'bg-warning', title: m.headline.unknown(failed) },
    loading: { bar: 'border-base-300', dot: 'bg-base-content/30', title: m.headline.loading },
    ok: { bar: 'border-success', dot: 'bg-success', title: m.headline.ok },
  }[tone];
  const base = tone === 'critical' ? m.headline.criticalSub(critical.map((i) => i.title)) : tone === 'warning' ? m.headline.warningSub : tone === 'ok' ? m.headline.okSub : tone === 'unknown' ? m.headline.unknownSub : '';
  // 긴급·주의가 있어도 못 읽은 곳이 있으면 함께 말한다(못 읽은 곳을 정상으로 보지 않는다)
  const sub = failed > 0 && (tone === 'critical' || tone === 'warning') ? `${base} ${m.headline.alsoUnknown(failed)}` : base;
  return (
    <section className={`flex items-center gap-4 rounded-box border border-l-4 border-base-300 bg-base-100 px-5 py-4 ${look.bar}`} aria-live="polite" data-testid="dash-headline" data-tone={tone}>
      <span className="relative flex h-3.5 w-3.5 shrink-0" aria-hidden="true">
        {tone === 'critical' && <span className={`absolute inline-flex h-full w-full animate-ping rounded-full opacity-50 ${look.dot}`} />}
        <span className={`relative inline-flex h-3.5 w-3.5 rounded-full ${look.dot}`} />
      </span>
      <div className="min-w-0">
        <p className="text-lg font-bold">{look.title}</p>
        {sub && <p className="text-sm text-base-content/65">{sub}</p>}
      </div>
    </section>
  );
}

/** ②③④ 지금 처리할 일 — 급한 순(긴급 → 주의 → 확인, 같은 등급은 많은 순). 0 건은 줄을 그리지 않는다 */
export function ActionQueue({ items }: { readonly items: readonly ActionItem[] }) {
  const rows = items
    .filter((i) => i.count !== 0)
    .slice()
    .sort((a, b) => ORDER[a.severity] - ORDER[b.severity] || (b.count ?? -1) - (a.count ?? -1));
  return (
    <section className="overflow-hidden rounded-box border border-base-300 bg-base-100" aria-labelledby="dash-actions-title" data-testid="dash-actions">
      <header className="flex items-baseline justify-between gap-3 border-b border-base-300 px-5 py-3">
        <h2 id="dash-actions-title" className="text-base font-bold">
          {m.actions.title}
        </h2>
        <span className="text-xs text-base-content/55">{m.actions.sortNote}</span>
      </header>
      {rows.length === 0 ? (
        <p className="px-5 py-6 text-sm text-base-content/60" data-testid="dash-actions-empty">
          {m.actions.empty}
        </p>
      ) : (
        <ul className="divide-y divide-base-300">
          {rows.map((i) => {
            const t = TONE[i.severity];
            const wait = ago(i.oldest);
            return (
              <li key={i.id} data-testid="dash-action" data-id={i.id} data-severity={i.severity}>
                <Link to={i.to} className="grid grid-cols-[5.5rem_minmax(0,1fr)_auto] items-center gap-x-4 gap-y-1 px-5 py-3.5 transition-colors hover:bg-base-200/50 md:grid-cols-[5.5rem_minmax(12rem,16rem)_minmax(0,1fr)_7rem_auto]">
                  <span className={`inline-flex w-fit items-center gap-2 text-sm font-bold ${t.chip}`}>
                    <span className={`h-2.5 w-2.5 rounded-full ${t.dot}`} aria-hidden="true" />
                    {m.severity[i.severity]}
                  </span>
                  <span className="min-w-0">
                    <span className="block truncate font-semibold">{i.title}</span>
                    <span className="text-xs text-base-content/55">{i.area}</span>
                  </span>
                  <span className="col-span-3 min-w-0 text-sm text-base-content/70 md:col-span-1">
                    {i.count === null ? (
                      <span className="text-warning">{m.actions.failed}</span>
                    ) : i.count === undefined ? (
                      '…'
                    ) : (
                      <>
                        {wait && <span className="mr-2">{(i.waitLabel ?? m.actions.oldest)(wait)}</span>}
                        {i.example && <span className="truncate text-base-content/55">{i.example}</span>}
                      </>
                    )}
                  </span>
                  <span className={`text-right text-2xl font-bold tabular-nums ${t.text}`} data-testid="dash-action-count">
                    {i.count === null ? '?' : i.count === undefined ? '…' : `${i.count}${i.more ? '+' : ''}`}
                    <span className="ml-0.5 text-sm font-medium text-base-content/55">{m.actions.unit}</span>
                  </span>
                  <span className="hidden whitespace-nowrap text-sm font-semibold text-primary md:inline">{m.actions.go} →</span>
                </Link>
              </li>
            );
          })}
        </ul>
      )}
    </section>
  );
}

/** 단계 칸 — statuses 를 합해 세고, 누르면 그 단계의 대표 상태(link)로 오늘 주문 조회 */
const FLOW: ReadonlyArray<{ readonly key: string; readonly statuses: readonly string[]; readonly link: string }> = [
  { key: 'confirm', statuses: ['RESOURCE_PENDING', 'PAYMENT_PENDING', 'PAYMENT_UNKNOWN', 'CONFIRMED'], link: 'CONFIRMED' },
  { key: 'prepare', statuses: ['PREPARING', 'PARTIALLY_HANDED_OVER'], link: 'PREPARING' },
  { key: 'deliver', statuses: ['IN_DELIVERY', 'PARTIALLY_DELIVERED'], link: 'IN_DELIVERY' },
  { key: 'done', statuses: ['COMPLETED'], link: 'COMPLETED' },
];
const ordersOf = (status: string, day: string) => `/orders?status=${status}&from=${day}&to=${day}`;

/** ⑤ 오늘 주문 흐름 — 오늘 확정된 주문이 지금 어느 단계에 있는지(주문 찾기 첫 쪽 50건 기준, 넘으면 밝힌다) */
export function OrderFlow({ today }: { readonly today: string }) {
  const api = useApi();
  const q = useQuery(dayQuery(api, today));
  const by = q.data?.byStatus ?? {};
  const sum = (ss: readonly string[]) => ss.reduce((n, s) => n + (by[s] ?? 0), 0);
  const stopped = sum(['CANCELLED', 'EXPIRED']);
  const cell = (n: number): ReactNode => (q.data ? n : q.isError ? '?' : '…');
  return (
    <section className="rounded-box border border-base-300 bg-base-100 px-5 py-4" aria-labelledby="dash-flow-title" data-testid="dash-flow">
      <header className="mb-3 flex flex-wrap items-baseline justify-between gap-2">
        <h2 id="dash-flow-title" className="text-base font-bold">
          {m.flow.title(q.data ? `${q.data.n}${q.data.more ? '+' : ''}` : '…')}
        </h2>
        <Link to="/orders" className="text-sm text-primary hover:underline">
          {m.flow.open} →
        </Link>
      </header>
      <ol className="grid grid-cols-2 gap-2 md:grid-cols-[repeat(4,minmax(0,1fr))_auto]">
        {FLOW.map((f, idx) => (
          <li key={f.key} className="relative flex items-center gap-2" data-testid={`dash-flow-${f.key}`}>
            <Link to={ordersOf(f.link, today)} className="flex-1 rounded-field border border-base-300 px-4 py-3 transition-colors hover:border-primary/50 hover:bg-primary/5">
              <p className="text-xs text-base-content/60">{m.flow.step[f.key as keyof typeof m.flow.step]}</p>
              <p className="text-2xl font-bold tabular-nums">{cell(sum(f.statuses))}</p>
            </Link>
            {idx < FLOW.length - 1 && (
              <span className="hidden text-base-content/35 md:inline" aria-hidden="true">
                →
              </span>
            )}
          </li>
        ))}
        <li className="flex items-center" data-testid="dash-flow-stopped">
          <Link to={ordersOf('CANCELLED', today)} className="rounded-field border border-dashed border-base-300 px-4 py-3 transition-colors hover:border-primary/50">
            <p className="text-xs text-base-content/60">{m.flow.stopped}</p>
            <p className="text-2xl font-bold tabular-nums text-base-content/60">{cell(stopped)}</p>
          </Link>
        </li>
      </ol>
      {q.data?.more && <p className="mt-2 text-xs text-base-content/55">{m.flow.capped}</p>}
    </section>
  );
}
