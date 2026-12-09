// 왼쪽 메뉴 묶음은 따로 열고 닫는다(2026-11-21 사용자 "내가 클릭해서 연 건 계속 열려있게" — 2026-11-18 의 한 묶음만 펼침을 되돌림)
import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { as, renderAt } from '../test/render';

const group = (id: string) => screen.getByTestId<HTMLDetailsElement>(`nav-group-${id}`);
const clickName = (user: ReturnType<typeof userEvent.setup>, id: string) => user.click(group(id).querySelector('[data-group-label]')!);

describe('왼쪽 메뉴 — 묶음마다 따로 펼침', () => {
  it('처음엔 지금 화면의 묶음만 열려 있고, 다른 묶음을 눌러 열어도 앞서 연 묶음은 그대로 열려 있다', async () => {
    const user = userEvent.setup();
    renderAt('/products', as.admin);
    await screen.findByTestId('nav-group-catalog');
    expect(group('catalog').open).toBe(true);
    expect(group('approval').open).toBe(false);

    await clickName(user, 'approval');
    expect(group('approval').open).toBe(true);
    expect(group('catalog').open).toBe(true);

    await clickName(user, 'cs');
    expect(group('cs').open).toBe(true);
    expect(group('approval').open).toBe(true);
    expect(group('catalog').open).toBe(true);
  });

  it('열린 묶음을 다시 누르면 그것만 닫히고, 다른 묶음 화면으로 옮겨도 연 묶음은 닫히지 않는다', async () => {
    const user = userEvent.setup();
    renderAt('/products', as.admin);
    await screen.findByTestId('nav-group-catalog');
    await clickName(user, 'approval');
    await clickName(user, 'catalog');
    expect(group('catalog').open).toBe(false);
    expect(group('approval').open).toBe(true);

    await clickName(user, 'catalog');
    await user.click(within(group('approval')).getByRole('link', { name: '승인함' }));
    expect(await screen.findByRole('heading', { name: '승인함' })).toBeInTheDocument();
    expect(group('approval').open).toBe(true);
    expect(group('catalog').open).toBe(true);
  });
});

describe('왼쪽 메뉴 — 저절로 열린 묶음은 쌓이지 않는다(2026-12-10)', () => {
  it('화면을 옮겨 저절로 열린 묶음은 다른 묶음 화면으로 가면 닫히고, 눌러 연 묶음은 남는다', async () => {
    const user = userEvent.setup();
    renderAt('/products', as.admin);
    await screen.findByTestId('nav-group-catalog');
    await clickName(user, 'cs'); // 눌러 엶
    await user.click(within(group('cs')).getByRole('link', { name: '클레임 조회' }));
    expect(await screen.findByRole('heading', { name: /클레임/ })).toBeInTheDocument();
    expect(group('catalog').open).toBe(false); // 상품 화면에서 저절로 열렸던 것
    expect(group('cs').open).toBe(true);
    await user.click(within(group('approval')).getByRole('link', { name: '승인함', hidden: true }));
    expect(await screen.findByRole('heading', { name: '승인함' })).toBeInTheDocument();
    expect(group('approval').open).toBe(true);
    expect(group('cs').open).toBe(true); // 눌러 연 것은 남는다
  });
});
