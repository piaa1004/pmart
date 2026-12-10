// 접수 건 목록 — 접수 번호 따로 칸·번호로 찾기(2026-12-10 사용자 "제목이랑 번호가 같이 있어? 열을 따로 / 번호로 검색하는 기능도 없어 보이고")
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { as, renderAt } from '../../test/render';

describe('접수 건 목록 — 번호 칸·번호로 찾기', () => {
  it('요약 칸에는 번호가 없고 접수 번호 칸에 따로', async () => {
    renderAt('/cases', as.admin);
    const row = (await screen.findAllByTestId('case-row'))[0]!;
    const number = within(row).getByTestId('case-number');
    expect(number.tagName).toBe('TD');
    expect(number).toHaveTextContent(/^C-\d{4}-\d{4}$/);
    expect(within(row).getByTestId('case-summary').closest('td')).not.toHaveTextContent(/C-\d{4}-\d{4}/);
  });

  it('번호를 넣고 조회하면 그 접수 건 상세로, 없는 번호면 알리고 그대로', async () => {
    const user = userEvent.setup();
    renderAt('/cases', as.admin);
    await screen.findAllByTestId('case-row');
    const box = screen.getByRole('textbox', { name: /접수 번호.*찾기/ });
    await user.type(box, 'C-1119-0777');
    await user.click(within(screen.getByTestId('case-number-find')).getByRole('button', { name: '조회' }));
    expect(await screen.findByText('이 번호의 접수 건이 없어요')).toBeInTheDocument();
    await user.clear(box);
    await user.type(box, 'c-1119-0003');
    await user.click(within(screen.getByTestId('case-number-find')).getByRole('button', { name: '조회' }));
    // 상세로 옮김 — 목록 줄이 사라지고 머리에 그 번호
    await waitFor(() => expect(screen.queryAllByTestId('case-row')).toHaveLength(0));
    await waitFor(() => expect(screen.getByTestId('case-number')).toHaveTextContent('C-1119-0003'));
  });
});
