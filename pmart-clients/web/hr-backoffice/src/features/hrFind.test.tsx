// 인사 백오피스 찾기(2026-12-10 사용자 "인사 백오피스 목록에도 번호 찾기 넣어") — 부서 코드·이름, 권한 관리 사번, 직원 목록 사번 칸
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { renderAt } from '../test/render';

describe('인사 목록 찾기', () => {
  it('부서: 코드·이름으로 거르고, 없으면 알림', async () => {
    const user = userEvent.setup();
    renderAt('/departments');
    expect(await screen.findAllByTestId('department-row')).toHaveLength(3);
    const box = screen.getByRole('searchbox', { name: '부서 코드·이름으로 찾기' });
    await user.type(box, 'hr');
    await user.click(within(screen.getByTestId('department-find')).getByRole('button', { name: '조회' }));
    await waitFor(() => expect(screen.getAllByTestId('department-row')).toHaveLength(1));
    expect(screen.getByTestId('department-row')).toHaveTextContent('HR');
    await user.clear(box);
    await user.type(box, '없는부서');
    await user.click(within(screen.getByTestId('department-find')).getByRole('button', { name: '조회' }));
    expect(await screen.findByTestId('department-no-match')).toHaveTextContent('없는부서');
  });

  it('권한 관리: 찾기 칸이 필터 팝업 밖 한 줄에 — 사번으로 찾는다', async () => {
    const user = userEvent.setup();
    renderAt('/permissions');
    const box = screen.getByRole('searchbox', { name: '검색어' });
    expect(box).toBeVisible();
    expect(screen.queryByTestId('search-toggle')).toBeNull(); // 팝업(필터) 단추 없음
    await user.type(box, 'P2026-00002');
    await user.click(screen.getByRole('button', { name: '찾기' }));
    const rows = await screen.findAllByTestId('permission-candidate');
    expect(rows.every((r) => r.textContent?.includes('P2026-00002'))).toBe(true);
  });

  it('직원 목록: 사번은 이름과 따로 칸', async () => {
    renderAt('/employees');
    const row = (await screen.findAllByTestId('employee-row'))[0]!;
    const no = within(row).getByTestId('employee-no');
    expect(no.tagName).toBe('TD');
    expect(no.textContent).toMatch(/^P\d{4}-\d{5}$/);
    expect(row.querySelector('td')!.textContent).not.toMatch(/P\d{4}-\d{5}/);
  });
});
