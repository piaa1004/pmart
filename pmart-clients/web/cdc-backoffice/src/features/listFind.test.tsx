// DC 목록 번호 찾기(2026-12-10 사용자 "DC 백오피스 목록에도 번호 찾기 넣어")
// 출발 검증은 서버 number 거르기, 운송·피킹·상품 취급·보충은 불러온 줄 안에서, 작업은 번호로 바로 상세.
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { renderAt } from '../test/render';

const find = async (testId: string, value: string) => {
  const user = userEvent.setup();
  const form = await screen.findByTestId(testId);
  const box = within(form).getByRole('textbox');
  await user.clear(box);
  await user.type(box, value);
  await user.click(within(form).getByRole('button', { name: '조회' }));
};

/** 첫 줄 첫 칸의 글(▸ 빼고)로 찾으면 그 줄만 남고, 없는 번호면 "불러온 줄에 없어요" */
async function narrows(path: string, rowId: string, findId: string, token: (row: HTMLElement) => string) {
  renderAt(path);
  const rows = await screen.findAllByTestId(rowId);
  const want = token(rows[0]!);
  expect(want).not.toBe('');
  await find(findId, want);
  await waitFor(() => expect(screen.getAllByTestId(rowId).every((r) => r.textContent?.includes(want))).toBe(true));
  await find(findId, 'ZZ-NOPE-999');
  await waitFor(() => expect(screen.queryAllByTestId(rowId)).toHaveLength(0));
  expect(screen.getByText(/ZZ-NOPE-999 이\(가\) 없어요/)).toBeInTheDocument();
}

const firstCell = (row: HTMLElement) => (row.querySelector('td')?.textContent ?? '').replace(/[▸▾]/g, '').trim();

describe('DC 목록 번호 찾기', () => {
  it('출발 검증: 출발 번호를 서버 number 로 찾는다(앞 S 없이도)', async () => {
    const view = renderAt('/c/CDC01/shipping');
    expect(await screen.findAllByTestId('departure-row')).toHaveLength(3);
    await find('departure-find', '240518');
    await waitFor(() => expect(screen.getAllByTestId('departure-row')).toHaveLength(1));
    expect(screen.getByTestId('departure-row')).toHaveTextContent('S240518');
    expect(view.sent.some((r) => new URL(r.url).pathname.endsWith('/departures') && new URL(r.url).searchParams.get('number') === '240518')).toBe(true);
    await find('departure-find', 'S000000');
    expect(await screen.findByText('이 번호로 찾은 것이 없어요')).toBeInTheDocument();
  });

  it('운송: 운행 번호로 그 운행만', async () => {
    await narrows('/c/CDC01/transport', 'trip-row', 'trip-find', firstCell);
  });

  it('피킹: 작업 번호로 그 작업만(첫 칸 = 작업 번호)', async () => {
    renderAt('/c/CDC01/picking');
    const rows = await screen.findAllByTestId('picking-row');
    const want = firstCell(rows[0]!);
    expect(want).toMatch(/^K\d+$/);
    await find('picking-find', want);
    await waitFor(() => expect(screen.getAllByTestId('picking-row')).toHaveLength(1));
  });

  it('보충: SKU·칸 코드로 두 표를 같이 거른다', async () => {
    await narrows('/c/CDC01/replenishment', 'repl-check-row', 'repl-find', firstCell);
  });

  it('작업: 작업 번호로 바로 상세, 없는 번호는 알림', async () => {
    renderAt('/c/CDC01/tasks');
    await find('task-number-find', 'K99999');
    expect(await screen.findByText('이 번호로 찾은 것이 없어요')).toBeInTheDocument();
    await find('task-number-find', 'K20481');
    await waitFor(() => expect(screen.queryByTestId('task-number-find')).toBeNull());
    await waitFor(() => expect(document.body).toHaveTextContent('K20481')); // 상세 머리의 화면 번호
  });
});
