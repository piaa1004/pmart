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

/** 기다린 시간 짧게 — "2시간 전" → "2시간째", 늦은 배송은 "23일 늦음" */
const waited = (i: ActionItem): string | null => {
  const a = ago(i.oldest);
  if (!a) return null;
  return i.id === 'late' ? m.late(a.replace(/ 전$/, '')) : a.replace(/ 전$/, '째');
};
const countText = (i: ActionItem) => (i.count === null ? '?' : i.count === undefined ? '…' : `${i.count}${i.more ? '+' : ''}`);

/** ① 급한 일 띠(라이더 시뮬레이터 "확인할 일" 바 모양) — 탭 위 늘. 긴급(약속을 이미 넘긴 일)만 알약으로, 누르면 그 화면.
 *  없으면 얇은 초록 줄. 못 읽은 곳이 있으면 정상이라 하지 않는다 */
export function StatusHeadline({ items }: { readonly items: readonly ActionItem[] }) {
  const urgent = items.filter((i) => i.severity === 'critical' && (i.count === null || (i.count ?? 0) > 0));
  const critical = urgent.filter((i) => (i.count ?? 0) > 0);
  const failed = items.filter((i) => i.count === null).length;
  const loading = items.some((i) => i.count === undefined);
  const warnSum = items.filter((i) => i.severity === 'warning').reduce((n, i) => n + (i.count ?? 0), 0);
  const tone = critical.length > 0 ? 'critical' : failed > 0 ? 'unknown' : loading ? 'loading' : warnSum > 0 ? 'warning' : 'ok';
  const sum = critical.reduce((n, i) => n + (i.count ?? 0), 0);
  const look = {
    critical: { box: 'border-error', dot: 'bg-error', text: 'text-error', title: m.headline.critical(sum) },
    unknown: { box: 'border-warning', dot: 'bg-warning', text: 'text-warning', title: m.headline.unknown(failed) },
    loading: { box: 'border-base-300', dot: 'bg-base-content/30', text: 'text-base-content/60', title: m.headline.loading },
    warning: { box: 'border-base-300', dot: 'bg-success', text: 'text-base-content', title: m.headline.warning(warnSum) },
    ok: { box: 'border-base-300', dot: 'bg-success', text: 'text-base-content', title: m.headline.ok },
  }[tone];
  return (
    <section className={`flex flex-wrap items-center gap-x-4 gap-y-2 rounded-box border bg-base-100 px-4 py-2.5 ${look.box}`} aria-live="polite" aria-label={m.headline.label} data-testid="dash-headline" data-tone={tone}>
      <span className={`flex items-center gap-2 font-bold ${look.text}`}>
        <span className="relative flex h-2.5 w-2.5 shrink-0" aria-hidden="true">
          {tone === 'critical' && <span className={`absolute inline-flex h-full w-full animate-ping rounded-full opacity-60 ${look.dot}`} />}
          <span className={`relative inline-flex h-2.5 w-2.5 rounded-full ${look.dot}`} />
        </span>
        {look.title}
      </span>
      {urgent.length > 0 && (
        <ul className="flex flex-wrap gap-2">
          {urgent.map((i) => {
            const w = waited(i);
            return (
              <li key={i.id} data-testid="dash-action" data-id={i.id} data-severity={i.severity}>
                <Link to={i.to} title={i.example ?? undefined} className={`inline-flex items-center gap-1.5 rounded-full border px-3 py-1 text-sm transition-colors hover:bg-base-200 ${i.count === null ? 'border-warning/60' : 'border-error/50'}`}>
                  <span>{i.title}</span>
                  <b className={`tabular-nums ${i.count === null ? 'text-warning' : 'text-error'}`} data-testid="dash-action-count">
                    {countText(i)}
                  </b>
                  {w && i.count !== null && <span className="text-xs text-error/80">{w}</span>}
                  <span className="text-base-content/40" aria-hidden="true">
                    ›
                  </span>
                </Link>
              </li>
            );
          })}
        </ul>
      )}
    </section>
  );
}

/** ②③④ 할 일 — 큰 숫자 카드 한 줄(라이더 백오피스 "오늘의 할 일" 모양). 긴급은 위 띠에 있으니 여기엔 주의·확인만.
 *  숫자 아래는 가장 오래 기다린 시간 하나만. 누르면 그 일만 모은 화면 */
export function ActionQueue({ items }: { readonly items: readonly ActionItem[] }) {
  const cards = items
    .filter((i) => i.severity !== 'critical')
    .slice()
    .sort((a, b) => ORDER[a.severity] - ORDER[b.severity]);
  if (cards.length === 0) return null;
  return (
    <section className="overflow-hidden rounded-box border border-base-300 bg-base-100" aria-labelledby="dash-actions-title" data-testid="dash-actions">
      <h2 id="dash-actions-title" className="border-b border-base-300 px-5 py-2.5 text-sm font-bold">
        {m.actions.title}
      </h2>
      <ul className="flex flex-wrap gap-px bg-base-300">
        {cards.map((i) => {
          const w = waited(i);
          const hot = i.severity === 'warning' && (i.count ?? 0) > 0;
          return (
            <li key={i.id} className="min-w-[10rem] flex-1 bg-base-100" data-testid="dash-action" data-id={i.id} data-severity={i.severity}>
              <Link to={i.to} title={i.example ?? undefined} className="group block h-full px-5 py-4 transition-colors hover:bg-base-200/50">
                <span className="flex items-center gap-1.5 text-sm text-base-content/70">
                  {hot && <span className="h-2 w-2 rounded-full bg-warning" aria-hidden="true" />}
                  {i.title}
                </span>
                <span className={`mt-1 block text-[30px] font-semibold leading-tight tabular-nums group-hover:text-primary ${i.count === 0 ? 'text-base-content/30' : hot ? 'text-warning' : ''}`} data-testid="dash-action-count">
                  {countText(i)}
                </span>
                <span className={`block text-xs ${i.count === null ? 'text-warning' : 'text-base-content/50'}`}>{i.count === null ? m.actions.failed : (i.count ?? 0) > 0 && w ? w : '\u00a0'}</span>
              </Link>
            </li>
          );
        })}
      </ul>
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

/** ⑤ 오늘 주문 흐름 막대(라이더 시뮬레이터 "흐름 막대" 모양) — [오늘 주문 N] | 단계 › 단계 › … | 취소·만료. 큰 숫자, 누르면 그 상태 주문 */
export function OrderFlow({ today }: { readonly today: string }) {
  const api = useApi();
  const q = useQuery(dayQuery(api, today));
  const by = q.data?.byStatus ?? {};
  const sum = (ss: readonly string[]) => ss.reduce((n, s) => n + (by[s] ?? 0), 0);
  const stopped = sum(['CANCELLED', 'EXPIRED']);
  const cell = (n: number): ReactNode => (q.data ? n : q.isError ? '?' : '…');
  const num = (n: number, extra = '') => <b className={`block text-2xl font-semibold leading-tight tabular-nums ${q.data && n === 0 ? 'text-base-content/30' : extra}`}>{cell(n)}</b>;
  return (
    <section className="flex flex-wrap items-stretch gap-2" aria-label={m.flow.label} data-testid="dash-flow">
      <Link to="/orders" className="min-w-[9rem] rounded-box border-2 border-primary bg-base-100 px-4 py-2.5 transition-colors hover:bg-primary/5">
        <span className="block text-xs text-base-content/65">{m.flow.total}</span>
        <b className="block text-2xl font-semibold leading-tight tabular-nums text-primary">{q.data ? `${q.data.n}${q.data.more ? '+' : ''}` : q.isError ? '?' : '…'}</b>
      </Link>
      <ol className="flex min-w-0 flex-[1_1_32rem] items-stretch rounded-box border border-base-300 bg-base-100 p-1">
        {FLOW.map((f, idx) => (
          <li key={f.key} className="flex min-w-0 flex-1 items-center" data-testid={`dash-flow-${f.key}`}>
            <Link to={ordersOf(f.link, today)} className="min-w-0 flex-1 rounded-field px-3 py-1.5 transition-colors hover:bg-base-200/60">
              <span className="block truncate text-xs text-base-content/65">{m.flow.step[f.key as keyof typeof m.flow.step]}</span>
              {num(sum(f.statuses), f.key === 'done' ? 'text-success' : '')}
            </Link>
            {idx < FLOW.length - 1 && (
              <span className="px-0.5 text-lg text-base-content/30" aria-hidden="true">
                ›
              </span>
            )}
          </li>
        ))}
      </ol>
      <div className="flex min-w-[8rem] rounded-box border border-base-300 bg-base-100 p-1" data-testid="dash-flow-stopped">
        <Link to={ordersOf('CANCELLED', today)} className="flex-1 rounded-field px-3 py-1.5 transition-colors hover:bg-base-200/60">
          <span className="block text-xs text-base-content/65">{m.flow.stopped}</span>
          {num(stopped)}
        </Link>
      </div>
      {q.data?.more && <p className="w-full text-xs text-base-content/55">{m.flow.capped}</p>}
    </section>
  );
}
