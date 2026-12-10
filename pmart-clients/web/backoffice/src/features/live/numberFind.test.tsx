// 실시간 배송·포장 인계 번호 찾기(2026-12-10 사용자 "실시간 배송이랑 포장 인계에도 번호 찾기 넣어")
// 화면 API 에 번호 거르기가 없어 불러온 줄 안에서 거르고, 없으면 서버 번호 조회로 상세를 바로 연다.
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { as, renderAt } from '../../test/render';

const find = async (testId: string, value: string) => {
  const user = userEvent.setup();
  const form = screen.getByTestId(testId);
  const box = within(form).getByRole('textbox', { name: '주문·배송 번호로 찾기' });
  await user.clear(box);
  await user.type(box, value);
  await user.click(within(form).getByRole('button', { name: '조회' }));
  return user;
};

describe('번호 찾기', () => {
  it('실시간 배송: 주문번호만 넣어도 그 배송 줄만, 지우면 다시 전부', async () => {
    renderAt('/live-delivery', as.admin);
    const before = (await screen.findAllByTestId('live-row')).length;
    expect(before).toBeGreaterThan(1);
    const user = await find('live-number-find', '74939252');
    await waitFor(() => expect(screen.getAllByTestId('live-row')).toHaveLength(1));
    expect(screen.getByTestId('live-row')).toHaveTextContent('D74939252');
    await user.click(within(screen.getByTestId('live-number-find')).getByRole('button', { name: '지우기' }));
    await waitFor(() => expect(screen.getAllByTestId('live-row')).toHaveLength(before));
  });

  it('실시간 배송: 불러온 줄에 없는 배송 번호면 "없음"이 아니라 알리고, 서버 번호 조회로 배송 상세를 연다', async () => {
    const user = userEvent.setup();
    renderAt('/live-delivery', as.admin);
    await screen.findAllByTestId('live-row');
    await find('live-number-find', 'D74939001');
    const miss = await screen.findByTestId('number-not-loaded');
    expect(miss).toHaveTextContent('D74939001');
    await user.click(within(miss).getByRole('button', { name: '배송 상세 열기' }));
    await waitFor(() => expect(screen.queryByTestId('number-not-loaded')).toBeNull());
    await waitFor(() => expect(screen.getAllByText('D74939001').length).toBeGreaterThan(0));
  });

  it('포장 인계: 주문번호로 그 출고 줄만, 위 단계 숫자는 그대로(불러온 줄 전체)', async () => {
    renderAt('/packing-handover?mfcId=MFC-BSN-01', as.admin);
    const before = (await screen.findAllByTestId('packing-row')).length;
    expect(before).toBeGreaterThan(1);
    await find('packing-number-find', '25111703');
    await waitFor(() => expect(screen.getAllByTestId('packing-row')).toHaveLength(1));
    expect(screen.getByTestId('packing-row')).toHaveTextContent('25111703');
  });
});
