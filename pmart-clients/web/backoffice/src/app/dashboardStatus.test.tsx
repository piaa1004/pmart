// 대시보드 상태 한 줄(2026-12-10 — "지금 운영 상황은 정상인가"에 먼저 답한다). 판정은 서버 값만, 못 읽은 곳은 정상으로 보지 않는다.
import { screen, waitFor, within } from '@testing-library/react';
import { http, HttpResponse } from 'msw';
import { describe, expect, it } from 'vitest';

import { API_BASE, BFF_BASE } from '../api/client';
import { actionCount, actionRow } from '../test/dashboard';
import { as, renderAt } from '../test/render';
import { server } from '../test/server';

describe('대시보드 상태 한 줄·처리할 일', () => {
  it('지원센터: 기한 넘긴 접수 건이 있으면 긴급 — 그 줄은 맨 위, 누르면 기한 넘김 목록', async () => {
    renderAt('/', as.riderOps);
    const headline = await screen.findByTestId('dash-headline');
    await waitFor(() => expect(headline).toHaveAttribute('data-tone', 'critical'));
    expect(headline).toHaveTextContent('약속을 넘긴 일이 있어요');
    // 긴급 칸 = 항목 수가 아니라 긴급 줄 건수의 합(2026-12-10 두 번째 판 — "주의 4건"이 실제 16건이던 것 바로잡음)
    await waitFor(() => {
      const rows = screen.getAllByTestId('dash-action').filter((r) => r.dataset['severity'] === 'critical');
      const sum = rows.reduce((n, r) => n + (Number.parseInt(within(r).getByTestId('dash-action-count').firstChild?.textContent ?? '', 10) || 0), 0);
      expect(sum).toBeGreaterThan(0);
      expect(screen.getByTestId('dash-headline-critical')).toHaveTextContent(`긴급${sum}건`);
    });
    const overdue = await actionRow('overdue');
    expect(overdue.dataset['severity']).toBe('critical');
    expect(overdue.querySelector('a')).toHaveAttribute('href', '/cases?tab=overdue');
    expect(overdue).toHaveTextContent(/가장 오래된 것/);
    expect(screen.getAllByTestId('dash-action')[0]!.dataset['severity']).toBe('critical'); // 급한 순
  });

  it('숫자를 못 읽으면 정상이라 하지 않는다 — 그 줄은 "?", 상태 한 줄은 확인 못 한 곳을 말한다', async () => {
    const forbidden = () => HttpResponse.json({ type: 'about:blank', title: 'x', status: 403, code: 'FORBIDDEN', traceId: 't' }, { status: 403, headers: { 'content-type': 'application/problem+json' } });
    server.use(http.get(`${API_BASE}/cases`, forbidden), http.get(`${BFF_BASE}/views/live-delivery`, forbidden));
    renderAt('/', as.riderOps);
    expect(await actionCount('overdue')).toBe('?');
    const headline = await screen.findByTestId('dash-headline');
    await waitFor(() => expect(headline).toHaveTextContent('확인하지 못했어요'));
    expect(headline).not.toHaveTextContent('정상');
  });

  it('승인자: 급한 일이 없으면 정상, 처리할 일은 승인 한 줄', async () => {
    renderAt('/', as.approver);
    expect(await actionRow('approvals')).toBeInTheDocument();
    await waitFor(() => expect(screen.getByTestId('dash-headline')).toHaveAttribute('data-tone', 'ok'));
    expect(screen.getByTestId('dash-headline')).toHaveTextContent('정상');
  });
});

describe('오늘 주문 흐름(2026-12-10)', () => {
  it('결제·확정 → 상품 준비 → 배송 중 → 완료 + 취소·만료, 칸을 누르면 그 상태의 오늘 주문', async () => {
    renderAt('/', as.admin);
    const flow = await screen.findByTestId('dash-flow');
    expect(flow).toHaveTextContent('MFC 상품 준비');
    const deliver = await screen.findByTestId('dash-flow-deliver');
    expect(deliver.querySelector('a')?.getAttribute('href')).toMatch(/^\/orders\?status=IN_DELIVERY&from=\d{4}-\d{2}-\d{2}&to=\d{4}-\d{2}-\d{2}$/);
  });
});
