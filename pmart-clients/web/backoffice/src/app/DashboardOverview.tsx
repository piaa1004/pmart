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

const TONE: Record<Severity, { readonly dot: string; readonly text: string }> = {
  critical: { dot: 'bg-error', text: 'text-error' },
  warning: { dot: 'bg-warning', text: 'text-warning' },
  info: { dot: 'bg-info', text: 'text-base-content' },
};
const SEVERITIES: readonly Severity[] = ['critical', 'warning', 'info'];

/** 등급별 건수 합(못 읽은 줄 수·더 있음 함께) — 상단 숫자 칸은 "항목 수"가 아니라 실제 건수 */
const tally = (items: readonly ActionItem[], s: Severity) => {
  const xs = items.filter((i) => i.severity === s);
  return {
    present: xs.length > 0,
    sum: xs.reduce((n, i) => n + (i.count ?? 0), 0),
    more: xs.some((i) => i.more && (i.count ?? 0) > 0),
    failed: xs.filter((i) => i.count === null).length,
    loading: xs.some((i) => i.count === undefined),
  };
};

/** ① 지금 운영 상황 — 판단 한 칸 + 긴급·주의·확인 건수 칸(라이더 대시보드 "오늘의 할 일" 모양). 못 읽은 곳은 정상으로 보지 않는다 */
export function StatusHeadline({ items }: { readonly items: readonly ActionItem[] }) {
  const open = items.filter((i) => (i.count ?? 0) > 0);
  const critical = open.filter((i) => i.severity === 'critical');
  const warning = open.filter((i) => i.severity === 'warning');
  const failed = items.filter((i) => i.count === null).length;
  const loading = items.some((i) => i.count === undefined);
  const tone = critical.length > 0 ? 'critical' : warning.length > 0 ? 'warning' : failed > 0 ? 'unknown' : loading ? 'loading' : 'ok';
  const look = {
    critical: { dot: 'bg-error', text: 'text-error', title: m.headline.critical },
    warning: { dot: 'bg-warning', text: 'text-warning', title: m.headline.warning },
    unknown: { dot: 'bg-warning', text: 'text-warning', title: m.headline.unknown(failed) },
    loading: { dot: 'bg-base-content/30', text: '', title: m.headline.loading },
    ok: { dot: 'bg-success', text: 'text-success', title: m.headline.ok },
  }[tone];
  const base = tone === 'critical' ? m.headline.criticalSub(critical.map((i) => i.title)) : tone === 'warning' ? m.headline.warningSub : tone === 'ok' ? m.headline.okSub : tone === 'unknown' ? m.headline.unknownSub : '';
  const sub = failed > 0 && (tone === 'critical' || tone === 'warning') ? `${base} ${m.headline.alsoUnknown(failed)}` : base;
  const tiles = SEVERITIES.map((s) => ({ s, t: tally(items, s) })).filter((x) => x.t.present);
  return (
    <section className="grid overflow-hidden rounded-box border border-base-300 bg-base-100 md:grid-cols-[minmax(0,2fr)_repeat(3,minmax(0,1fr))]" aria-live="polite" data-testid="dash-headline" data-tone={tone}>
      <div className="flex items-start gap-3 px-5 py-4">
        <span className="relative mt-1.5 flex h-3 w-3 shrink-0" aria-hidden="true">
          {tone === 'critical' && <span className={`absolute inline-flex h-full w-full animate-ping rounded-full opacity-50 ${look.dot}`} />}
          <span className={`relative inline-flex h-3 w-3 rounded-full ${look.dot}`} />
        </span>
        <div className="min-w-0">
          <p className={`text-lg font-bold ${look.text}`}>{look.title}</p>
          {sub && <p className="mt-0.5 text-sm text-base-content/65">{sub}</p>}
        </div>
      </div>
      {tiles.map(({ s, t }) => (
        <div key={s} className="border-t border-base-300 px-5 py-4 md:border-l md:border-t-0" data-testid={`dash-headline-${s}`}>
          <p className="flex items-center gap-1.5 text-sm text-base-content/70">
            <span className={`h-2 w-2 rounded-full ${TONE[s].dot}`} aria-hidden="true" />
            {m.severity[s]}
          </p>
          <p className={`mt-1 text-3xl font-bold tabular-nums ${t.sum > 0 && s !== 'info' ? TONE[s].text : t.sum === 0 ? 'text-base-content/35' : ''}`}>
            {t.loading && t.sum === 0 ? '…' : `${t.sum}${t.more ? '+' : ''}`}
            <span className="ml-0.5 text-base font-medium text-base-content/55">{m.actions.unit}</span>
          </p>
          <p className={`text-xs ${t.failed > 0 ? 'text-warning' : 'text-base-content/55'}`}>{t.failed > 0 ? m.headline.tileFailed(t.failed) : m.severityNote[s]}</p>
        </div>
      ))}
    </section>
  );
}

/** ②③④ 지금 처리할 일 — 등급별로 묶고(긴급 → 주의 → 확인), 같은 등급은 많은 순. 0 건은 줄을 그리지 않는다.
 *  한 줄 = 건수(왼쪽, 눈이 먼저 닿는 곳) · 할 일 이름·영역 · 얼마나 기다렸나·대표 건 — 화면 끝까지 흩어지지 않게 좁은 칸에 */
export function ActionQueue({ items }: { readonly items: readonly ActionItem[] }) {
  const rows = items
    .filter((i) => i.count !== 0)
    .slice()
    .sort((a, b) => ORDER[a.severity] - ORDER[b.severity] || (b.count ?? -1) - (a.count ?? -1));
  const groups = SEVERITIES.map((s) => ({ s, rows: rows.filter((r) => r.severity === s) })).filter((g) => g.rows.length > 0);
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
        groups.map((g) => (
          <div key={g.s} data-testid={`dash-group-${g.s}`}>
            <h3 className="flex items-center gap-2 border-b border-base-300 bg-base-200/40 px-5 py-1.5 text-xs font-semibold text-base-content/70">
              <span className={`h-2 w-2 rounded-full ${TONE[g.s].dot}`} aria-hidden="true" />
              {m.severity[g.s]}
              <span className="font-normal text-base-content/50">{m.severityNote[g.s]}</span>
            </h3>
            <ul className="divide-y divide-base-300 border-b border-base-300 last:border-b-0">
              {g.rows.map((i) => {
                const t = TONE[i.severity];
                const wait = ago(i.oldest);
                return (
                  <li key={i.id} data-testid="dash-action" data-id={i.id} data-severity={i.severity}>
                    <Link to={i.to} className="group grid grid-cols-[3.75rem_minmax(0,1fr)_auto] items-center gap-x-3 px-5 py-3 transition-colors hover:bg-base-200/50">
                      <span className={`text-2xl font-bold tabular-nums ${t.text}`} data-testid="dash-action-count">
                        {i.count === null ? '?' : i.count === undefined ? '…' : `${i.count}${i.more ? '+' : ''}`}
                        <span className="ml-0.5 text-sm font-medium text-base-content/55">{m.actions.unit}</span>
                      </span>
                      <span className="min-w-0">
                        <span className="flex items-baseline gap-2">
                          <span className="truncate font-semibold">{i.title}</span>
                          <span className="shrink-0 text-xs text-base-content/50">{i.area}</span>
                        </span>
                        <span className="mt-0.5 block truncate text-sm text-base-content/60">
                          {i.count === null ? (
                            <span className="text-warning">{m.actions.failed}</span>
                          ) : (
                            <>
                              {wait && <span className={i.severity === 'critical' ? 'font-medium text-error' : 'text-base-content/80'}>{(i.waitLabel ?? m.actions.oldest)(wait)}</span>}
                              {wait && i.example && <span className="mx-1.5 text-base-content/30">·</span>}
                              {i.example}
                            </>
                          )}
                        </span>
                      </span>
                      <span className="whitespace-nowrap text-sm text-base-content/40 group-hover:text-primary">
                        {m.actions.go} ›
                      </span>
                    </Link>
                  </li>
                );
              })}
            </ul>
          </div>
        ))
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

/** ⑤ 오늘 주문 흐름 — 오늘 확정된 주문이 지금 어느 단계에 있는지(막대 = 오늘 주문 중 몫). 주문 찾기 첫 쪽 50건 기준, 넘으면 밝힌다 */
export function OrderFlow({ today }: { readonly today: string }) {
  const api = useApi();
  const q = useQuery(dayQuery(api, today));
  const by = q.data?.byStatus ?? {};
  const sum = (ss: readonly string[]) => ss.reduce((n, s) => n + (by[s] ?? 0), 0);
  const stopped = sum(['CANCELLED', 'EXPIRED']);
  const total = q.data?.n ?? 0;
  const cell = (n: number): ReactNode => (q.data ? n : q.isError ? '?' : '…');
  const row = (key: string, name: string, n: number, to: string, bar: string, muted = false) => (
    <li key={key} data-testid={`dash-flow-${key}`}>
      <Link to={to} className="grid grid-cols-[7.5rem_minmax(0,1fr)_2.5rem] items-center gap-3 rounded-field px-2 py-1.5 transition-colors hover:bg-base-200/60">
        <span className={`truncate text-sm ${muted ? 'text-base-content/55' : ''}`}>{name}</span>
        <span className="h-2 overflow-hidden rounded-full bg-base-200" aria-hidden="true">
          <span className={`block h-full rounded-full ${bar}`} style={{ width: `${total > 0 ? Math.round((n / total) * 100) : 0}%` }} />
        </span>
        <span className={`text-right font-bold tabular-nums ${muted ? 'text-base-content/55' : ''}`}>{cell(n)}</span>
      </Link>
    </li>
  );
  return (
    <section className="rounded-box border border-base-300 bg-base-100" aria-labelledby="dash-flow-title" data-testid="dash-flow">
      <header className="flex items-baseline justify-between gap-2 border-b border-base-300 px-5 py-3">
        <h2 id="dash-flow-title" className="text-base font-bold">
          {m.flow.title(q.data ? `${q.data.n}${q.data.more ? '+' : ''}` : '…')}
        </h2>
        <Link to="/orders" className="text-sm text-primary hover:underline">
          {m.flow.open} ›
        </Link>
      </header>
      <ol className="space-y-0.5 px-3 py-3">
        {FLOW.map((f) => row(f.key, m.flow.step[f.key as keyof typeof m.flow.step], sum(f.statuses), ordersOf(f.link, today), f.key === 'done' ? 'bg-success' : 'bg-primary'))}
        <li aria-hidden="true" className="mx-2 my-1 border-t border-dashed border-base-300" />
        {row('stopped', m.flow.stopped, stopped, ordersOf('CANCELLED', today), 'bg-base-content/30', true)}
      </ol>
      {q.data?.more && <p className="px-5 pb-3 text-xs text-base-content/55">{m.flow.capped}</p>}
    </section>
  );
}
