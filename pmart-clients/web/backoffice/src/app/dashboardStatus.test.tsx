// 대시보드 상태 한 줄(2026-12-10 — "지금 운영 상황은 정상인가"에 먼저 답한다). 판정은 서버 값만, 못 읽은 곳은 정상으로 보지 않는다.
import userEvent from '@testing-library/user-event';
import { screen, waitFor, within } from '@testing-library/react';
import { http, HttpResponse } from 'msw';
import { describe, expect, it } from 'vitest';

import { API_BASE, BFF_BASE } from '../api/client';
import { actionCount, actionRow } from '../test/dashboard';
import { as, renderAt } from '../test/render';
import { server } from '../test/server';

describe('대시보드 상태 한 줄·처리할 일', () => {
  it('지원센터: 기한 넘긴 접수 건이 있으면 맨 위 급한 일 띠에 — 띠의 건수는 알약 건수의 합, 누르면 기한 넘김 목록', async () => {
    renderAt('/', as.riderOps);
    const headline = await screen.findByTestId('dash-headline');
    await waitFor(() => expect(headline).toHaveAttribute('data-tone', 'critical'));
    // 띠의 "급한 일 N건" = 항목 수가 아니라 알약 건수의 합(2026-12-10 — "주의 4건"이 실제 16건이던 것 바로잡음)
    await waitFor(() => {
      const chips = within(headline).getAllByTestId('dash-action');
      const sum = chips.reduce((n, r) => n + (Number.parseInt(within(r).getByTestId('dash-action-count').textContent ?? '', 10) || 0), 0);
      expect(sum).toBeGreaterThan(0);
      expect(headline).toHaveTextContent(`급한 일 ${sum}건`);
    });
    const overdue = await actionRow('overdue');
    expect(overdue.dataset['severity']).toBe('critical');
    expect(overdue.querySelector('a')).toHaveAttribute('href', '/cases?tab=overdue');
    expect(overdue).toHaveTextContent(/째$|째›/); // 기다린 시간 짧게("2시간째")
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

describe('오늘 주문 흐름 — 매출·통계 탭 한 곳(2026-12-11 탭 합침: 운영 탭의 같은 흐름 막대는 뺌)', () => {
  it('운영 탭에는 흐름 막대가 없고, 매출·통계 탭 오늘 주문 흐름 칸을 누르면 그 상태의 오늘 주문', async () => {
    renderAt('/', as.admin);
    await screen.findByTestId('dash-actions');
    expect(screen.queryByTestId('dash-flow')).not.toBeInTheDocument();
    await userEvent.setup().click(screen.getByRole('tab', { name: '매출·통계' }));
    const flow = await screen.findByTestId('dash-status-flow');
    const links = [...flow.querySelectorAll('a')].map((a) => a.getAttribute('href') ?? '');
    expect(links.some((h) => /^\/orders\?status=/.test(h))).toBe(true);
  });
});
