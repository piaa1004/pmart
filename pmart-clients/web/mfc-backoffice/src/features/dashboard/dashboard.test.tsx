// 센터 대시보드 — 기존 지표 API 만(fulfillment picking-lines·by-sku, dispatch on-time, tasks, workers, bff live-delivery). 목(MSW) 기준.
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { describe, expect, it } from 'vitest';

import { API_BASE } from '../../api/client';
import { mockOperatorToken } from '@pmart/web-core';
import { db } from '../../mocks/db';
import { renderAt } from '../../test/render';
import { server } from '../../test/server';
import { lastDays, rate, rateText, shortDate } from './dashboardRules';

const unavailable = () => HttpResponse.json({ status: 503, code: 'DEPENDENCY_UNAVAILABLE', type: 'about:blank' }, { status: 503, headers: { 'content-type': 'application/problem+json' } });

describe('센터 대시보드', () => {
  it('오늘 숫자 넷 — 피킹 줄·결품률(서버 분자/분모)·정시 배송률·끝나지 않은 작업', async () => {
    const view = renderAt('/c/MFC-BJG-01/dashboard');
    expect(await screen.findByTestId('kpi-picked-value', {}, { timeout: 5000 })).toHaveTextContent('40줄');
    expect(screen.getByTestId('kpi-short-rate-value')).toHaveTextContent('10.0%');
    expect(await screen.findByTestId('kpi-on-time-value')).toHaveTextContent('88.9%');
    expect(await screen.findByTestId('kpi-open-tasks-value')).toHaveTextContent(/^\d+건$/);
    // 숫자 옆 상태명(대기 · 진행 · 막힘)
    expect(screen.getByTestId('kpi-open-tasks')).toHaveTextContent(/대기\d+·진행\d+·막힘\d+/);
    const q = new URL(view.gets('/metrics/picking-lines')[0]!.url).searchParams;
    expect(q.get('mfcId')).toBe('MFC-BJG-01');
    expect(q.get('to')).toBe(new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(new Date()));
    expect(lastDays(q.get('to')!, 14)[0]).toBe(q.get('from'));
  });

  it('14일 출하 준수(목 시뮬레이션) — 날짜마다 한 칸, 출하 없는 날은 옅은 칸·"출하 없음"(0% 아님), 기간 평균 점선, 아래는 늦은 출하 많은 때 · 정시율 추이 탭은 없음', async () => {
    renderAt('/c/MFC-BJG-01/dashboard');
    await screen.findByTestId('chart-orders');
    // 정시 배송률은 위 카드(배송 결과)에만 — 추이 탭은 센터 몫인 출하 준수
    expect(screen.queryByRole('button', { name: '정시율' })).not.toBeInTheDocument();
    expect(screen.getByTestId('kpi-on-time')).toHaveTextContent('배송 결과(배차·라이더 포함)');
    await userEvent.click(screen.getByRole('button', { name: '출하 준수' }));
    const chart = await screen.findByTestId('chart-ship');
    expect(within(chart).getAllByTestId('chart-ship-col')).toHaveLength(14);
    // 목 시뮬레이션은 일요일 출하가 없다(오늘은 늘 있음) → 14일 중 오늘이 아닌 일요일 수
    const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(new Date());
    const sundays = lastDays(today, 14).filter((d) => d !== today && new Date(`${d}T00:00:00Z`).getUTCDay() === 0).length;
    expect(within(chart).queryAllByTestId('chart-ship-gap')).toHaveLength(sundays);
    expect(within(chart).getAllByRole('button', { name: /출하 없음/ })).toHaveLength(sundays);
    expect(within(chart).queryByText('0.0%')).not.toBeInTheDocument();
    expect(within(chart).getByTestId('chart-ship-avg')).toBeInTheDocument();
    expect(within(chart).getByText(/^기간 평균 \d+\.\d%$/)).toBeInTheDocument();
    expect(screen.queryByTestId('top-short')).not.toBeInTheDocument();
    expect(screen.getByTestId('late-ship')).toHaveTextContent(/늦음 \d+건 \/ 약속 \d+건/);
    await userEvent.click(screen.getByRole('button', { name: '피킹 줄' }));
    await userEvent.hover(within(await screen.findByTestId('chart-picked')).getAllByTestId('chart-picked-col').at(-1)!);
    expect(screen.getByTestId('chart-picked-tip')).toHaveTextContent('피킹 40줄 · 결품 4줄');
  });

  it('결품 많은 상품 상위 5 — sort=shortLines·limit=5', async () => {
    const view = renderAt('/c/MFC-BJG-01/dashboard');
    await userEvent.click(await screen.findByRole('button', { name: '결품' }));
    const rows = await screen.findAllByTestId('top-short-row');
    expect(rows).toHaveLength(5);
    expect(rows[0]).toHaveTextContent('서울우유 1L');
    const q = new URL(view.gets('/by-sku')[0]!.url).searchParams;
    expect([q.get('sort'), q.get('limit')]).toEqual(['shortLines', '5']);
  });

  it('원천 하나가 실패해도 나머지는 보이고, 실패한 칸은 0 이 아니라 "조회 실패"', async () => {
    server.use(http.get(`${API_BASE}/metrics/on-time-deliveries`, unavailable));
    renderAt('/c/MFC-BJG-01/dashboard');
    expect(await screen.findByTestId('kpi-picked-value')).toHaveTextContent('40줄');
    await waitFor(() => expect(screen.getByTestId('kpi-on-time')).toHaveTextContent('조회 실패'));
    expect(screen.queryByTestId('kpi-on-time-value')).not.toBeInTheDocument();
  });

  it('우선 확인 칩 — 서버 값으로 센 급한 일, 누르면 그 화면으로', async () => {
    renderAt('/c/MFC-BJG-01/dashboard');
    const bar = await screen.findByTestId('priority-bar');
    // 서버 요약(fulfillment 0.35.0 — 배차 요청 예상 준비 시각이 지난 READY 전 출고): 목 SHP-1·SHP-3
    await waitFor(() => expect(within(bar).getByRole('link', { name: /출하 약속 초과/ })).toHaveTextContent('2건'));
    await waitFor(() => expect(within(bar).getByRole('link', { name: /배차 지연/ })).toHaveTextContent('2건'));
    expect(within(bar).getByRole('link', { name: /배차 지연/ })).toHaveAttribute('href', '/c/MFC-BJG-01/deliveries?view=issues');
    expect(within(bar).getByRole('link', { name: /막힌 작업/ })).toHaveAttribute('href', '/c/MFC-BJG-01/tasks?state=BLOCKED');
  });

  it('알림 피드 — 긴급(약속 초과·지난 배차 지연)이 먼저, 5줄까지 + 나머지 건수', async () => {
    renderAt('/c/MFC-BJG-01/dashboard');
    await waitFor(() => expect(screen.getAllByTestId('alert-feed-row').length).toBe(5));
    const rows = screen.getAllByTestId('alert-feed-row');
    expect(rows[0]).toHaveTextContent('긴급');
    expect(rows.at(-1)).toHaveTextContent('주의');
    expect(within(rows[0]!).getByRole('link', { name: '조치 보기' })).toBeInTheDocument();
    expect(screen.getByText(/건 더 — 홈 예외 처리함/)).toBeInTheDocument();
  });

  it('결품은 비율 선이 아니라 사유별 쌓은 막대(서버 shortLinesByReason) + 범례, 기간 결품률은 한 숫자', async () => {
    renderAt('/c/MFC-BJG-01/dashboard');
    await screen.findByTestId('chart-orders');
    await userEvent.click(screen.getByRole('button', { name: '결품' }));
    const chart = await screen.findByTestId('chart-short');
    expect(within(chart).getByTestId('chart-short-legend')).toHaveTextContent('재고 없음파손변질막힘');
    expect(screen.getByText(/기간 결품률 \d+\.\d%/)).toBeInTheDocument();
    // 오늘 칸 말풍선에 사유별 줄
    await userEvent.hover(within(chart).getAllByTestId('chart-short-col').at(-1)!);
    expect(screen.getByTestId('chart-short-tip')).toHaveTextContent(/결품 \d+줄 \(재고 없음 \d+/);
    expect(await screen.findByTestId('top-short')).toBeInTheDocument();
  });

  it('센터 도면 — 그 센터 도면에 작업자마다 마지막 스캔 칸(worker-positions) 점, 휴게는 휴게 역할', async () => {
    const view = renderAt('/c/MFC-BJG-01/dashboard');
    const map = await screen.findByTestId('floor-map');
    expect(map).toHaveAttribute('data-center', 'MFC-BJG-01');
    await waitFor(() => expect(within(map).getAllByTestId('floor-worker')).toHaveLength(3));
    expect(within(map).getAllByTestId('floor-worker').filter((d) => d.getAttribute('data-role') === 'break')).toHaveLength(1);
    expect(within(map).getByText('작업자 위치 = 마지막 스캔 칸')).toBeInTheDocument();
    // 닫힘 칸 수·칸 점은 도면에 없다(실서버 닫힘은 도면 변경으로 닫힌 칸 — 사용자 2026-11-24)
    expect(within(map).queryByText(/닫힘 \d+칸/)).not.toBeInTheDocument();
    expect(within(map).queryAllByTestId('floor-cell-mark')).toHaveLength(0);
    expect(view.gets('/mfcs/MFC-BJG-01/worker-positions').length).toBeGreaterThan(0);
  });

  it('작업자 위치 조회 실패는 0명이 아니라 "조회 실패"(범례 –)', async () => {
    server.use(http.get(`${API_BASE}/mfcs/:mfcId/worker-positions`, unavailable));
    renderAt('/c/MFC-BJG-01/dashboard');
    const map = await screen.findByTestId('floor-map');
    expect(await within(map).findByTestId('floor-positions-failed', {}, { timeout: 5000 })).toHaveTextContent('작업자 위치 조회 실패');
    expect(within(map).getByTestId('floor-legend-pick')).toHaveTextContent('피킹 –');
    expect(within(map).queryAllByTestId('floor-worker')).toHaveLength(0);
  });

  it('도면이 없는 센터는 다른 센터 도면으로 대신하지 않는다', async () => {
    db.grants.set('OP-sup-1', { roles: ['MFC_SUPERVISOR'], centers: ['MFC-BJG-01', 'MFC-NEW-99'] });
    renderAt('/c/MFC-NEW-99/dashboard', mockOperatorToken({ sub: 'OP-sup-1', roles: ['MFC_SUPERVISOR'], centers: ['MFC-BJG-01', 'MFC-NEW-99'], exp: 4_000_000_000 }));
    expect(await screen.findByTestId('floor-none', {}, { timeout: 5000 })).toHaveTextContent('MFC-NEW-99 센터 도면이 아직 없어요');
  });

  it('주문·매출(order 0.20.0 O-11) — 센터·칸 단위로 묻고, 요일·시간 탭 열지도, 상품 비중 탭 원 그래프, 카테고리·상품 거르기(URL), 조각을 누르면 그 상품 추이', async () => {
    const view = renderAt('/c/MFC-BJG-01/dashboard');
    const chart = await screen.findByTestId('chart-orders');
    expect(within(chart).getAllByTestId('chart-orders-col')).toHaveLength(14);
    const series = () => view.gets('/orders/metrics/series').map((r) => new URL(r.url).searchParams);
    await waitFor(() => expect(series().some((q) => q.get('bucket') === 'WEEKDAY_HOUR')).toBe(true));
    const day = series().find((q) => q.get('bucket') === 'DAY')!;
    expect(day.get('mfcId')).toBe('MFC-BJG-01');
    expect(day.get('sku')).toBeNull();
    // 요일·시간·많이 팔린 상품은 차트 아래가 아니라 탭에(2026-11-24)
    expect(screen.queryByTestId('order-heat')).not.toBeInTheDocument();
    expect(screen.queryByTestId('order-share')).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: '요일·시간' }));
    const heat = await screen.findByTestId('order-heat');
    expect(screen.queryByTestId('chart-orders')).not.toBeInTheDocument();
    expect(within(heat).getAllByTestId('order-heat-cell')).toHaveLength(7 * 24);
    // 시간 축 그래프가 아니면 칸 단위·넓게 보기 칩은 없다(꺼진 칩도 그리지 않음)
    expect(within(screen.getByTestId('range-bar')).queryByRole('group', { name: '칸 단위' })).not.toBeInTheDocument();
    expect(screen.queryByTestId('range-back')).not.toBeInTheDocument();
    expect(within(heat).getByTestId('order-heat-tip')).toHaveTextContent(/가장 많은 때 [월화수목금토일] \d+시/);
    // 카테고리 → 서버가 거른다(series·top-products 에 categoryId), 상품 목록도 그 카테고리만
    await userEvent.selectOptions(await screen.findByLabelText('카테고리'), 'DAIRY');
    await waitFor(() => expect(series().some((q) => q.get('categoryId') === 'DAIRY')).toBe(true));
    expect(view.gets('/orders/metrics/top-products').some((r) => new URL(r.url).searchParams.get('categoryId') === 'DAIRY')).toBe(true);
    await waitFor(() => expect(within(screen.getByLabelText('상품')).getAllByRole('option').map((o) => o.textContent).sort()).toEqual(['국산콩 두부 300g', '서울우유 1L', '전체 상품', '플레인 요거트 4입'].sort()));
    // 상품 비중 — 원 그래프, 상품 이름은 센터 재고(stocks)에서, 비중 % 합이 100 가까이
    await userEvent.click(screen.getByRole('button', { name: '상품 비중' }));
    const share = await screen.findByTestId('order-share');
    await waitFor(() => expect(within(share).getAllByTestId('top-sold-row')[0]).not.toHaveTextContent(/^SKU-/));
    expect(within(share).getAllByTestId('order-share-slice').length).toBeGreaterThan(0);
    // 가운데 글씨 — 평소 "상품", 범례 줄에 마우스를 올리면 그 상품 이름
    expect(within(share).getByTestId('order-share-center')).toHaveTextContent('상품');
    const first = within(share).getAllByTestId('top-sold-row')[0]!;
    await userEvent.hover(first);
    expect(within(share).getByTestId('order-share-center')).toHaveTextContent(first.querySelector('.truncate')!.textContent);
    await userEvent.unhover(first);
    const pcts = within(share).getAllByRole('button').map((b) => Number(/([\d.]+)%/.exec(b.textContent ?? '')?.[1] ?? 0));
    expect(Math.abs(pcts.reduce((a, b) => a + b, 0) - 100)).toBeLessThan(0.6);
    // 조각(범례 줄)을 누르면 그 상품(sku)만 — 주문 탭의 판매 수량 추이
    await userEvent.click(within(share).getAllByTestId('top-sold-row')[0]!);
    await waitFor(() => expect(series().some((q) => q.get('sku') !== null && q.get('categoryId') === null)).toBe(true));
    await userEvent.hover(within(await screen.findByTestId('chart-orders')).getAllByTestId('chart-orders-col').at(-2)!);
    expect(screen.getByTestId('chart-orders-tip')).toHaveTextContent(/판매 [\d,]+개/);
    await userEvent.click(screen.getByRole('button', { name: '상품 비중' }));
    await waitFor(() => expect(screen.getAllByTestId('top-sold-row').some((r) => r.getAttribute('aria-pressed') === 'true')).toBe(true));
    await userEvent.click(screen.getByRole('button', { name: '주문' }));
    // 매출로 바꾸면 원 — 거른 동안은 그 상품 줄 금액(승인 금액은 서버가 null)
    await userEvent.click(screen.getByRole('button', { name: '매출' }));
    expect(screen.getByText('고른 상품 줄 금액만(할인 뺀 값)')).toBeInTheDocument();
    // 세로 눈금 — 이미 줄인 "50만원"을 다시 줄이지 않는다("50만만원" 아님)
    expect(within(await screen.findByTestId('chart-sales')).queryByText(/만만/)).not.toBeInTheDocument();
    await userEvent.hover(within(await screen.findByTestId('chart-sales')).getAllByTestId('chart-sales-col').at(-2)!);
    expect(screen.getByTestId('chart-sales-tip')).toHaveTextContent(/매출 [1-9][\d,]*원/);
  });

  it('주문 추이 — 0건 칸은 서버가 주지 않아 0 으로 채우고, 추이 조회 실패는 0 이 아니라 "조회 실패"', async () => {
    const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(new Date());
    server.use(
      http.get(`${API_BASE}/orders/metrics/series`, ({ request }) => {
        const q = new URL(request.url).searchParams;
        if (q.get('bucket') !== 'DAY') return HttpResponse.json({ from: q.get('from'), to: q.get('to'), mfcId: q.get('mfcId'), bucket: q.get('bucket'), items: [] });
        return HttpResponse.json({
          from: q.get('from'),
          to: q.get('to'),
          mfcId: q.get('mfcId'),
          bucket: 'DAY',
          items: [{ start: `${today}T00:00:00+09:00`, orderCount: 7, approvedAmount: 182000, qty: 19, lineAmount: 182000 }],
        });
      }),
    );
    renderAt('/c/MFC-BJG-01/dashboard');
    const cols = within(await screen.findByTestId('chart-orders')).getAllByTestId('chart-orders-col');
    expect(cols).toHaveLength(14);
    await userEvent.hover(cols.at(-1)!);
    expect(screen.getByTestId('chart-orders-tip')).toHaveTextContent('주문 7건');
    await userEvent.hover(cols.at(-2)!);
    expect(screen.getByTestId('chart-orders-tip')).toHaveTextContent('주문 0건');

    // 기간을 바꿔 새로 읽을 때 실패
    server.use(http.get(`${API_BASE}/orders/metrics/series`, unavailable));
    await userEvent.click(within(screen.getByTestId('range-bar')).getByRole('button', { name: '30일' }));
    const panel = screen.getByRole('region', { name: /^추이/ });
    await waitFor(() => expect(within(panel).getByRole('alert')).toHaveTextContent('조회 실패'));
    expect(screen.queryByTestId('chart-orders')).not.toBeInTheDocument();
  });

  it('메뉴에 있고 누르면 대시보드', async () => {
    renderAt('/c/MFC-BJG-01/ops');
    await userEvent.click(await screen.findByRole('link', { name: '센터 대시보드' }));
    expect(await screen.findByRole('heading', { level: 1, name: '센터 대시보드' })).toBeInTheDocument();
  });
});

describe('대시보드 계산', () => {
  it('분모 0 은 null("—"), 날짜·비율 글자', () => {
    expect(rate(3, 0)).toBeNull();
    expect(rateText(null)).toBe('—');
    expect(rateText(rate(1, 3))).toBe('33.3%');
    expect(shortDate('2026-11-01')).toBe('11/1');
    expect(lastDays('2026-03-01', 3)).toEqual(['2026-02-27', '2026-02-28', '2026-03-01']);
  });
});

describe('센터 대시보드 — 숫자 칸을 누르면 그 목록(2026-12-10)', () => {
  it('끝나지 않은 작업 칸은 작업 현황, 정시 배송 칸은 배송 현황으로 간다', async () => {
    renderAt('/c/MFC-BJG-01/dashboard');
    expect(await screen.findByTestId('kpi-open-tasks')).toHaveAttribute('href', '/c/MFC-BJG-01/tasks');
    expect(screen.getByTestId('kpi-on-time')).toHaveAttribute('href', '/c/MFC-BJG-01/deliveries');
    expect(screen.getByTestId('kpi-short-rate')).toHaveAttribute('href', '/c/MFC-BJG-01/ops?type=picking');
  });
});
