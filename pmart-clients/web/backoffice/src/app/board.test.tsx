// 보드(칸반) 보기(2026-11-20) — 대시보드 보드 탭·접수 건·승인함. 보기 전용, 칸은 서버 조회 조건으로만.
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { describe, expect, it } from 'vitest';

import { API_BASE, BFF_BASE } from '../api/client';
import { actionCount, actionRow } from '../test/dashboard';
import { server } from '../test/server';
import { as, renderAt } from '../test/render';

describe('대시보드에는 개별 건 보드가 없다(2026-12-10 — 현황과 처리 목록을 나눔)', () => {
  it('옛 ?tab=board 주소도 지금 상황, 보드 대신 처리할 일 줄(같은 서버 조회 조건)', async () => {
    const view = renderAt('/?tab=board', as.admin);
    expect(await screen.findByRole('tab', { name: '지금 상황' })).toHaveAttribute('aria-selected', 'true');
    expect(await screen.findByTestId('dash-actions')).toBeInTheDocument();
    expect(screen.queryByTestId('dash-board')).not.toBeInTheDocument();
    await waitFor(() => {
      const urls = view.sent.map((r) => new URL(r.url));
      expect(urls.some((u) => u.pathname.endsWith('/cases') && u.searchParams.get('overdue') === 'true')).toBe(true);
      expect(urls.some((u) => u.pathname.endsWith('/approvals') && u.searchParams.get('decidableByMe') === 'true' && u.searchParams.get('reviewState') === 'REVIEW_PENDING')).toBe(true);
    });
  });

  it('승인을 못 읽으면 그 줄만 "?" — 0 이나 빈 줄로 보이지 않는다', async () => {
    server.use(
      http.get(`${API_BASE}/approvals`, () => HttpResponse.json({ type: 'about:blank', title: 'x', status: 403, code: 'FORBIDDEN', traceId: 't' }, { status: 403, headers: { 'content-type': 'application/problem+json' } })),
      http.get(`${BFF_BASE}/views/work-counts`, () => HttpResponse.json({ type: 'about:blank', title: 'x', status: 403, code: 'FORBIDDEN', traceId: 't' }, { status: 403, headers: { 'content-type': 'application/problem+json' } })),
    );
    renderAt('/', as.approver);
    expect(await actionCount('approvals')).toBe('?');
    expect(within(await actionRow('approvals')).getByText(/0건이 아니에요/)).toBeInTheDocument();
  });
});

describe('접수 건 보드로 보기', () => {
  it('표 / 보드를 바꾸면 처리 단계(서버 상태)별 칸 — 주소에 layout=board', async () => {
    const user = userEvent.setup();
    const view = renderAt('/cases', as.admin);
    await user.click(await screen.findByTestId('layout-board'));
    const board = await screen.findByTestId('case-board');
    for (const st of ['OPEN', 'RESOLUTION_REVIEW', 'CLOSED']) expect(within(board).getByTestId(`board-col-${st}`)).toBeInTheDocument();
    await waitFor(() => expect(view.sent.some((r) => { const u = new URL(r.url); return u.pathname.endsWith('/cases') && u.searchParams.get('state') === 'CLOSED'; })).toBe(true));
    expect(screen.queryByTestId('case-list-card')).not.toBeInTheDocument(); // 표 대신 보드
  });
});

describe('승인함 보드로 보기', () => {
  it('"모두"에서 심사 상태별 칸, "내가 심사할 것"에는 바꾸기 단추가 없다', async () => {
    const user = userEvent.setup();
    renderAt('/approvals', as.admin);
    await screen.findByTestId('approval-view-todo');
    expect(screen.queryByTestId('layout-board')).not.toBeInTheDocument();
    await user.click(screen.getByTestId('approval-view-all'));
    await user.click(await screen.findByTestId('layout-board'));
    const board = await screen.findByTestId('approval-board');
    expect(within(board).getByTestId('board-col-REVIEW_PENDING')).toHaveTextContent('심사 기다림');
    expect(within(board).getByTestId('board-col-REJECTED')).toBeInTheDocument();
  });
});
