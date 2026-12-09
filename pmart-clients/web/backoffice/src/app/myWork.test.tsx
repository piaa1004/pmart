// 작업 따라 해 보기(2026-11-18)에서 찾은 것: 첫 화면 "내 할 일", 할 일 → 그 일만 걸러 둔 목록, 줄 전체 누르기, 답한 뒤 다음 문의.
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { actionCount, actionRow } from '../test/dashboard';
import { as, renderAt } from '../test/render';

describe('지금 처리할 일(첫 화면)', () => {
  it('상담원: 접수 건 줄은 없고, 답변 기다리는 고객 문의를 누르면 "접수" 탭이 골라진 목록', async () => {
    const user = userEvent.setup();
    renderAt('/', as.cs);
    await actionCount('inquiries'); // 건수를 읽은 뒤 — 하루 넘은 문의가 있으면 줄이 "주의" 묶음으로 옮겨 다시 그려진다(2026-12-10 등급별 묶음)
    const inq = await actionRow('inquiries');
    expect(screen.queryByTestId('dash-actions')?.querySelector('[data-id="overdue"]')).toBeNull(); // 상담원은 접수 건을 맡지 않는다
    expect(inq).toHaveTextContent('고객센터');
    await user.click(within(inq).getByRole('link'));
    expect(await screen.findByRole('radio', { name: '접수', checked: true })).toBeInTheDocument();
  });

  it('지원센터: 급한 순(긴급 → 주의), 기한 넘김 건수는 서버 조회 그대로', async () => {
    renderAt('/', as.riderOps);
    await actionRow('unassigned');
    await waitFor(() => {
      const sev = screen.getAllByTestId('dash-action').map((r) => r.dataset['severity']);
      expect(sev).toEqual([...sev].sort((a, b) => ['critical', 'warning', 'info'].indexOf(a!) - ['critical', 'warning', 'info'].indexOf(b!)));
    });
    expect(await actionCount('overdue')).toBe('1');
  });
});

describe('목록 줄 전체 누르기', () => {
  it('승인함: 줄(굵은 요약)을 누르면 바로 승인 상세(미리보기 없음 — 2026-11-20 "터치 2번")', async () => {
    const user = userEvent.setup();
    renderAt('/approvals?view=all', as.admin);
    const row = (await screen.findAllByTestId('approval-row')).find((r) => r.textContent?.includes('기본가 변경 1건'))!;
    await user.click(within(row).getByText('기본가 변경 1건'));
    expect(await screen.findByTestId('next-action')).toBeInTheDocument(); // 승인 상세의 다음 할 일
  });
});

describe('가격 화면 — 무엇의 가격인지', () => {
  it('SKU 로 열면 서랍 바꾸기 줄에 상품 이름, 아래 단추는 그 상품의 가격 탭(2026-11-20 가격 흐름)', async () => {
    renderAt('/prices?sku=E-00000001', as.md);
    const row = await screen.findByTestId('price-form-row');
    await waitFor(() => expect(row).toHaveTextContent('사과 1.5kg'));
    expect(await screen.findByRole('link', { name: '상품 가격 탭' })).toHaveAttribute('href', '/products/P-00000001?tab=price');
  });
});

describe('접수 건 상세 — 기록은 탭 하나로', () => {
  it('메모·행위 요청·고객 연락 기록·이력 탭, 처음은 메모, 누르면 그 탭', async () => {
    const user = userEvent.setup();
    renderAt('/cases/CASE-MOCK-1', as.admin);
    const tabs = await screen.findByTestId('case-record-tabs');
    expect(within(tabs).getAllByRole('tab').map((t) => t.textContent)).toEqual(['메모', '행위 요청', '고객 연락 기록', '이력']);
    expect(within(tabs).getByRole('tab', { name: '메모' })).toHaveAttribute('aria-selected', 'true');
    await user.click(within(tabs).getByRole('tab', { name: '이력' }));
    expect(within(tabs).getByRole('tab', { name: '이력' })).toHaveAttribute('aria-selected', 'true');
  });
});
