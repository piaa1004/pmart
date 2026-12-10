// 라이더 백오피스 번호 찾기(2026-12-10 사용자 "라이더 백오피스 목록에도 번호 찾기 넣어") — 가입 승인·계정 제한·수행료 조정
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { as, renderAt } from '../test/render';

const go = async (testId: string, value: string) => {
  const user = userEvent.setup();
  const form = await screen.findByTestId(testId);
  const box = within(form).getByRole('searchbox');
  await user.clear(box);
  await user.type(box, value);
  await user.click(within(form).getByRole('button', { name: /조회|찾기/ }));
};

describe('라이더 백오피스 번호 찾기', () => {
  it('가입 승인: 라이더 번호 찾기 칸이 있고(거르기 팝업은 없음), 넣으면 서버 riderNumber 로 부른다', async () => {
    const view = renderAt('/signups', as.riderOps);
    await screen.findAllByRole('row');
    expect(screen.queryByTestId('search-toggle')).toBeNull();
    const user = userEvent.setup();
    await user.type(screen.getByRole('searchbox', { name: '라이더 번호' }), 'R4785');
    await user.click(within(screen.getByRole('searchbox', { name: '라이더 번호' }).closest('form')!).getByRole('button', { name: /조회|찾기/ }));
    await waitFor(() => expect(view.sent.some((r) => new URL(r.url).pathname.endsWith('/riders') && new URL(r.url).searchParams.get('riderNumber') === 'R4785')).toBe(true));
  });

  it('계정 제한: 없는 라이더 번호면 "찾지 못했어요"', async () => {
    renderAt('/restriction-reviews', as.riderOps);
    await go('review-find', 'R9999');
    expect(await screen.findByTestId('review-find-miss')).toHaveTextContent('R9999');
  });

  it('수행료 조정: 배송 번호로 그 카드만, 없으면 알림', async () => {
    renderAt('/adjustments', as.riderOps);
    const rows = await screen.findAllByTestId('adjustment-row');
    const want = await waitFor(() => {
      const m = /D\d{8}(-\d+)?/.exec(rows[0]!.textContent ?? '');
      expect(m).not.toBeNull();
      return m![0];
    });
    await go('adjust-find', want);
    await waitFor(() => expect(screen.getAllByTestId('adjustment-row').every((r) => r.textContent?.includes(want))).toBe(true));
    await go('adjust-find', 'D00000000');
    expect(await screen.findByText(/D00000000 이\(가\) 없어요/)).toBeInTheDocument();
  });
});
