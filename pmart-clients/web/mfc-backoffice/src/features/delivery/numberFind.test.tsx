// 배송 현황·포장 인계 번호 찾기(2026-12-10) — 불러온 줄 안에서, 없으면 "불러온 줄에 없음"
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { renderAt } from '../../test/render';

const find = async (testId: string, value: string) => {
  const user = userEvent.setup();
  const form = screen.getByTestId(testId);
  const box = within(form).getByRole('textbox', { name: '주문·배송 번호로 찾기' });
  await user.clear(box);
  await user.type(box, value);
  await user.click(within(form).getByRole('button', { name: '조회' }));
};

describe('번호 찾기(우리 센터)', () => {
  it('포장 인계: 주문번호로 그 줄만, 없는 번호는 "불러온 줄에 없어요"', async () => {
    renderAt('/c/MFC-BJG-01/packing-handover');
    expect(await screen.findAllByTestId('packing-row')).toHaveLength(4);
    await find('packing-number-find', '10000002');
    await waitFor(() => expect(screen.getAllByTestId('packing-row')).toHaveLength(1));
    expect(screen.getByTestId('packing-row')).toHaveTextContent('10000002');
    await find('packing-number-find', '99999999');
    expect(await screen.findByTestId('number-not-loaded')).toHaveTextContent('99999999');
    expect(screen.queryByTestId('packing-row')).toBeNull();
  });

  it('배송 현황: 배송 번호로 그 줄만', async () => {
    renderAt('/c/MFC-BJG-01/deliveries');
    expect(await screen.findAllByTestId('center-live-row')).toHaveLength(2);
    await find('delivery-number-find', 'D20000002');
    await waitFor(() => expect(screen.getAllByTestId('center-live-row')).toHaveLength(1));
    expect(screen.getByTestId('center-live-row')).toHaveTextContent('D20000002');
  });
});
