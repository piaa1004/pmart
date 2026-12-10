// 대시보드 2판(2026-11-18): 한눈에 숫자 카드(어제 대비·추세선)·오늘 주문 상태 도넛·최근 활동 — 서버 값만, 못 읽으면 숨기지 않고 알린다
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { afterEach, describe, expect, it, vi } from 'vitest';

import { API_BASE, BFF_BASE } from '../api/client';
import { actionCount, actionRow } from '../test/dashboard';
import { as, renderAt } from '../test/render';
import { server } from '../test/server';
import { resetMockOps } from '../mocks/opsHandlers';

afterEach(() => vi.useRealTimers());

const forbidden = () => HttpResponse.json({ type: 'about:blank', title: 'x', status: 403, code: 'FORBIDDEN', traceId: 't' }, { status: 403, headers: { 'content-type': 'application/problem+json' } });

describe('대시보드 2판', () => {
  it('관리자: 지표 카드 둘(진행 중 배송·처리 기한 지킴 + 원 그래프) — 오늘 주문 건수는 흐름 막대·7일 그래프에(같은 숫자 세 번 없앰, 2026-12-10 세 번째 판), 결제 불명은 급한 일 띠', async () => {
    renderAt('/', as.admin);
    const glance = await screen.findByTestId('dash-glance');
    for (const id of ['dash-stat-live', 'dash-stat-sla']) expect(within(glance).getByTestId(id)).toBeInTheDocument();
    expect(within(glance).queryByTestId('dash-kpi-orders')).not.toBeInTheDocument();
    expect(within(glance).queryByTestId('dash-stat-risk')).not.toBeInTheDocument();
    expect(await within(screen.getByTestId('dash-stat-sla')).findByTestId('dash-ring')).toBeInTheDocument();
    expect(await actionCount('payment')).toBe('1');
    const pay = await actionRow('payment');
    expect(pay.dataset['severity']).toBe('critical');
    expect(within(screen.getByTestId('dash-headline')).getByText('결제 결과 불명')).toBeInTheDocument(); // 급한 일은 위 띠에
  });

  it('탭(사용자 2026-11-18 "스크롤을 내려야 할 만큼 많다"): 첫 화면 = 급한 일 띠 → 할 일 카드, 고른 탭은 주소에', async () => {
    const user = userEvent.setup();
    renderAt('/', as.admin);
    const headline = await screen.findByTestId('dash-headline');
    const actions = await screen.findByTestId('dash-actions');
    expect(headline.compareDocumentPosition(actions) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy(); // 급한 일 띠가 맨 위, 할 일 카드가 그 아래
    expect(screen.getByRole('tab', { name: '지금 상황' })).toHaveAttribute('aria-selected', 'true');

    await user.click(screen.getByRole('tab', { name: '매출·통계' }));
    expect(await screen.findByTestId('dash-orders-week')).toBeInTheDocument();
    expect(screen.getByTestId('dash-headline')).toBeInTheDocument(); // 상태 한 줄은 탭과 상관없이 늘 위
    // 새로 들어온 일은 오른쪽 고정 칸이 아니라 운영 상세 탭 맨 위(2026-12-11 사용자 "오른쪽 고정 — 화면 낭비")
    expect(screen.queryByTestId('dash-side')).toBeNull();
    await user.click(screen.getByRole('tab', { name: '운영 상세' }));
    const side = await screen.findByTestId('dash-side');
    expect(side.compareDocumentPosition(await screen.findByTestId('dash-live')) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  it('볼 것이 없는 탭은 숨긴다 — 승인자에게 매출·통계 탭 없음, 없는 탭 주소는 지금 상황', async () => {
    renderAt('/?tab=sales', as.approver);
    expect(await screen.findByRole('tab', { name: '지금 상황' })).toHaveAttribute('aria-selected', 'true');
    expect(screen.queryByRole('tab', { name: '매출·통계' })).not.toBeInTheDocument();
  });

  it('오늘 주문 흐름(2026-11-20) — 확정·상품 준비·배송 중·완료 칸 + 흐름 밖(결제 확인·취소·만료), 합은 오늘 주문 수, 칸을 누르면 그 상태·오늘 주문 조회', async () => {
    // 목 주문은 "지금부터 N시간 전" — 자정 직후엔 오늘 주문이 없어 깨졌다(2026-11-19 00:02). 서울 정오로 시계를 고정하고 목을 다시 만든다(Date 만, 기다림 타이머는 진짜)
    vi.useFakeTimers({ toFake: ['Date'], now: new Date('2026-11-18T03:00:00Z') });
    resetMockOps();
    renderAt('/?tab=sales', as.admin);
    const flow = await screen.findByTestId('dash-status-flow');
    const stages = within(flow).getAllByTestId('dash-flow-stage');
    expect(stages.map((s) => s.firstElementChild?.textContent)).toEqual(['주문 확정', '상품 준비', '배송 중', '완료']);
    const inFlow = stages.reduce((a, s) => a + Number(s.children[1]?.textContent), 0);
    const side = within(screen.getByTestId('dash-status-legend'))
      .queryAllByRole('listitem')
      .reduce((a, li) => a + (Number(li.lastElementChild?.textContent) || 0), 0);
    const total = inFlow + side;
    expect(total).toBeGreaterThan(0);
    expect(within(screen.getByTestId('dash-status-donut')).getByText(String(total))).toBeInTheDocument();
    expect(stages[0]).toHaveAttribute('href', '/orders?status=CONFIRMED&from=2026-11-18&to=2026-11-18');
  });

  it('최근 활동(운영 상세 탭) — 승인·접수 건·문의를 시각순으로, 누르면 그 상세', async () => {
    renderAt('/?tab=ops', as.admin);
    // 세 원천이 따로 도착한다. 최근 8건 — 종류마다 최근 2건은 남기고(2026-11-21 점검) 나머지는 시각순
    await waitFor(() => {
      const metas = screen.getAllByTestId('dash-activity-item').map((i) => i.textContent ?? '');
      expect(metas).toHaveLength(8);
      expect(metas.some((t) => t.includes('접수 건'))).toBe(true);
      expect(metas.some((t) => t.includes('고객 문의'))).toBe(true);
      expect(metas.findIndex((t) => t.includes('고객 문의'))).toBeGreaterThan(metas.findLastIndex((t) => t.includes('접수 건'))); // 시각순(최근 먼저)
    });
    expect(screen.getAllByTestId('dash-activity-item')[0]!.querySelector('a')).toHaveAttribute('href', expect.stringMatching(/^\/cases\//));
  });

  it('최근 활동에서 한 원천을 못 읽으면 남은 것은 보이고 빠졌다고 알린다', async () => {
    server.use(http.get(`${API_BASE}/approvals`, () => forbidden()));
    renderAt('/?tab=ops', as.admin);
    expect(await screen.findByTestId('dash-activity-failed')).toHaveTextContent('승인');
    expect((await screen.findAllByTestId('dash-activity-item')).length).toBeGreaterThan(0);
  });

  it('승인자: 지표·도넛 없이(보이는 메뉴만), 최근 활동(운영 상세)은 승인만', async () => {
    const user = userEvent.setup();
    renderAt('/', as.approver);
    await screen.findByTestId('dash-actions');
    expect(screen.queryByTestId('dash-glance')).not.toBeInTheDocument();
    await user.click(screen.getByRole('tab', { name: '운영 상세' }));
    const items = await screen.findAllByTestId('dash-activity-item');
    expect(items.every((i) => (i.textContent ?? '').includes('승인 요청'))).toBe(true);
    expect(screen.queryByTestId('dash-status-donut')).not.toBeInTheDocument();
  });
});

describe('대시보드 지표(백엔드 회신 2026-11-18)', () => {
  it('결품률·정시 배송률은 서버가 501 이면 "준비 중", 품절은 자리만(매출·상품별 판매는 D2·D3 배포로 진짜 칸)', async () => {
    // 정시 배송률은 bff 0.21.0 부터 목이 숫자를 준다 — 배포 전 LAN 처럼 501 로 바꿔 본다
    server.use(http.get(`${BFF_BASE}/views/metrics`, () => HttpResponse.json({ type: 'about:blank', title: 'x', status: 501, code: 'NOT_IMPLEMENTED' }, { status: 501, headers: { 'content-type': 'application/problem+json' } })));
    renderAt('/?tab=sales', as.admin);
    for (const id of ['SHORTAGE_RATE', 'ON_TIME_DELIVERY']) expect(await within(await screen.findByTestId(`dash-metric-${id}`)).findByText('준비 중')).toBeInTheDocument();
    // 품절 SKU 는 mfc-inventory 0.28.0 실제 조회(2026-11-20) — 지표 501 과 상관없이 숫자(목: 9 + 3)
    expect(await within(screen.getByTestId('dash-metric-soldOut')).findByText('12개')).toBeInTheDocument();
    expect(screen.queryByTestId('dash-metric-sales')).not.toBeInTheDocument();
    expect(screen.queryByTestId('dash-metric-top')).not.toBeInTheDocument();
  });

  it('곧 품절(mfc-inventory 0.47.0): 품절과 같은 조회 — 합한 수·하루 판매량 기준 한 줄·기준 모름은 따로, 센터별', async () => {
    renderAt('/?tab=sales', as.admin);
    const cell = await screen.findByTestId('dash-metric-lowStock');
    expect(await within(cell).findByText('11개')).toBeInTheDocument(); // 목: 7 + 4
    expect(within(cell).getByTestId('dash-lowstock-basis')).toHaveTextContent('하루 판매량 이하로 남음 · 지난 28일 평균');
    expect(within(cell).getByTestId('dash-lowstock-unknown')).toHaveTextContent('기준 모름 2개');
    expect(within(cell).getByTestId('dash-lowstock-centers')).toBeInTheDocument();
  });

  it('곧 품절: 기준을 못 받은 센터가 있으면 그렇다고, 0.47.0 전 서버(칸 없음)면 0 이 아니라 "?"', async () => {
    const asOf = new Date().toISOString();
    server.use(http.get(`${API_BASE}/stock-summaries`, () => HttpResponse.json({ asOf, items: [{ mfcId: 'MFC-BSN-01', handledSkuCount: 10, soldOutSkuCount: 1, lowStockSkuCount: 0, lowStockUnknownSkuCount: 9, lowStockBasis: null }] })));
    const first = renderAt('/?tab=sales', as.admin);
    const cell = await screen.findByTestId('dash-metric-lowStock');
    await waitFor(() => expect(within(cell).getByTestId('dash-lowstock-basis')).toHaveTextContent('기준을 아직 못 받음'));
    expect(within(cell).getByTestId('dash-lowstock-unknown')).toHaveTextContent('기준 모름 9개');
    // 센 것이 없으니 "0개"(곧 품절 없음)가 아니라 "—"(2026-11-25 LAN)
    expect(within(cell).getByTestId('dash-lowstock-count')).toHaveTextContent('—');
    expect(within(cell).queryByText('0개')).not.toBeInTheDocument();
    first.unmount();

    server.use(http.get(`${API_BASE}/stock-summaries`, () => HttpResponse.json({ asOf, items: [{ mfcId: 'MFC-BSN-01', handledSkuCount: 10, soldOutSkuCount: 1 }] })));
    renderAt('/?tab=sales', as.admin);
    const old = await screen.findByTestId('dash-metric-lowStock');
    expect(await within(old).findByText('?')).toBeInTheDocument();
    expect(within(old).queryByText('0개')).not.toBeInTheDocument();
  });

  it('정시 배송률(bff 0.21.0): 분자·분모 합으로 비율, 약속 전·판단 밖은 분모 밖이라 옆에 따로', async () => {
    renderAt('/?tab=sales', as.admin);
    const cell = await screen.findByTestId('dash-metric-ON_TIME_DELIVERY');
    // 목: 18/20 + 22/24 + 19/19 = 59/63, 약속 전 3, 판단 밖 3
    await waitFor(() => expect(cell).toHaveTextContent('59/63건'));
    expect(within(cell).getByTestId('dash-ontime-outside')).toHaveTextContent('약속 전 3 · 판단 밖 3 (분모 밖)');
  });

  it('결품률(bff 0.20.0): 피킹 줄 중 결품 줄 비율 + 사유별 줄 수, 품절 SKU 는 센터별(목 2곳)', async () => {
    renderAt('/?tab=sales', as.admin);
    const cell = await screen.findByTestId('dash-metric-SHORTAGE_RATE');
    // 목: 4/140 + 7/162 + 2/118 + 5/131 = 18/551
    await waitFor(() => expect(cell).toHaveTextContent('18/551건'));
    expect(within(cell).getByTestId('dash-shortage-reasons')).toHaveTextContent('결품 14 · 파손 3 · 막힘 1');
    await waitFor(async () => expect(await screen.findByTestId('dash-soldout-centers')).toHaveTextContent('부산진구 MFC')); // 센터는 이름(2026-11-24)
  });

  it('지표가 구현되면(200) 숫자와 "N건 중 M건"', async () => {
    server.use(
      http.get(`${BFF_BASE}/views/metrics`, ({ request }) =>
        new URL(request.url).searchParams.get('metric') === 'SHORTAGE_RATE'
          ? HttpResponse.json({ metric: 'SHORTAGE_RATE', timeZone: 'Asia/Seoul', sources: [], unavailableSources: [], points: [], totals: [{ bucket: '2026-11-18', numerator: 3, denominator: 4, ratio: 0.75, unjudged: 0 }], currentOverdue: null })
          : HttpResponse.json({ type: 'about:blank', title: 'x', status: 501, code: 'NOT_IMPLEMENTED' }, { status: 501, headers: { 'content-type': 'application/problem+json' } }),
      ),
    );
    renderAt('/?tab=sales', as.admin);
    const cell = await screen.findByTestId('dash-metric-SHORTAGE_RATE');
    expect(await within(cell).findByText('75%')).toBeInTheDocument();
  });

  it('처리 기한 지킴 — 종류별로 나눠 보이고, 503 이면 "원천에 닿지 않았어요"', async () => {
    renderAt('/?tab=ops', as.admin);
    expect(await screen.findByTestId('dash-sla-kinds')).toBeInTheDocument();
  });

  it('처리 기한 지킴 503 은 0건이 아니라 원천에 닿지 않음', async () => {
    server.use(http.get(`${BFF_BASE}/views/metrics`, () => HttpResponse.json({ type: 'about:blank', title: 'x', status: 503, code: 'DEPENDENCY_UNAVAILABLE' }, { status: 503, headers: { 'content-type': 'application/problem+json' } })));
    renderAt('/?tab=ops', as.admin);
    expect(await screen.findByTestId('dash-sla-failed', {}, { timeout: 8000 })).toHaveTextContent('접수 건 정보를 가져오지 못했어요');
  }, 15000);
});

describe('처리 기한 지킴 — 지난 7일 대비(2026-11-18 "숫자만 보고 좋은지 나쁜지")', () => {
  const sla = (n: number, d: number) => HttpResponse.json({ metric: 'CASE_SLA', totals: [{ numerator: n, denominator: d }], series: [] });
  it('이번 7일 80% · 앞 7일 50% → "지난 7일보다 30%p ▲"', async () => {
    const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(new Date());
    server.use(http.get(`${BFF_BASE}/views/metrics`, ({ request }) => (new URL(request.url).searchParams.get('to') === today ? sla(8, 10) : sla(5, 10))));
    renderAt('/', as.admin);
    expect(await within(await screen.findByTestId('dash-stat-sla')).findByTestId('dash-sla-vs-prev')).toHaveTextContent('30%p ▲');
  });

  it('앞 7일을 못 읽으면 비교를 보이지 않는다(0 과 비교하지 않는다)', async () => {
    const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(new Date());
    server.use(http.get(`${BFF_BASE}/views/metrics`, ({ request }) => (new URL(request.url).searchParams.get('to') === today ? sla(8, 10) : forbidden())));
    renderAt('/', as.admin);
    const card = await screen.findByTestId('dash-stat-sla');
    await within(card).findByText('80%');
    expect(within(card).queryByTestId('dash-sla-vs-prev')).not.toBeInTheDocument();
  });
});
