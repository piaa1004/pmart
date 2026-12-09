// 상품 등록 진행 중(product 0.8.0 GET /product-drafts, 2026-12-10) — 개별 초안이 최근 바뀐 순으로, 상태 탭, 줄을 누르면 초안 화면
import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { as, renderAt } from '../../test/render';

describe('상품 등록 진행 중', () => {
  it('개별로 만든 초안이 목록에 보이고, 누르면 그 초안을 연다', async () => {
    const user = userEvent.setup();
    const view = renderAt('/products/drafts/new', as.md);
    await user.type(await screen.findByRole('textbox', { name: /관리용 명칭/ }), '시험 초안 사과');
    await user.click(screen.getByRole('button', { name: /초안 저장/ }));
    expect(await screen.findByText(/초안 .*저장/)).toBeInTheDocument();
    await user.click(within(screen.getByTestId('nav-group-catalog')).getByRole('link', { name: '등록 진행 중' }));
    const rows = await screen.findAllByTestId('product-draft-row');
    const mine = rows.find((r) => r.textContent?.includes('시험 초안 사과'));
    expect(mine).toBeDefined();
    expect(mine).toHaveTextContent('새 상품');
    expect(mine).toHaveTextContent('작성 중');
    const list = view.sent.find((r) => new URL(r.url).pathname.endsWith('/product-drafts') && r.method === 'GET');
    expect(list).toBeDefined();
    await user.click(screen.getByRole('tab', { name: '승인 대기' }));
    expect(new URL(view.sent.filter((r) => new URL(r.url).pathname.endsWith('/product-drafts') && r.method === 'GET').at(-1)!.url).searchParams.getAll('state')).toEqual(['SUBMITTED']);
  });
});
