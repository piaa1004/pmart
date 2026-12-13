// 출하·운송 — 운행(오늘 출고일·지연·다음 출차), 직원 대신 입력(입차·상차·출차·도착·인계 대조), 배차(계획완료 기대 버전·적재 초과 막음), 잔여 물량·노선.
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { mockOperatorToken } from '@pmart/web-core';
import { mockShipDate } from '../../mocks/transportHandlers';
import { renderAt } from '../../test/render';

const d = mockShipDate().replaceAll('-', '');
const row = async (testId: string, text: string) => (await screen.findAllByTestId(testId)).find((r) => r.textContent.includes(text))!;
/** DC 관리자이면서 운행 TO-…-001 의 두 번째 정차 MFC(MFC-BNG-01)도 맡은 계정 */
const withStopMfc = mockOperatorToken({ sub: 'OP-cdc-bng', roles: ['CDC_SUPERVISOR', 'MFC_SUPERVISOR'], centers: ['CDC01', 'MFC-BNG-01'], exp: 4_000_000_000 });

describe('출하·운송 — 운행', () => {
  it('오늘 출고일 운행, 지연 카드로 거르기, 펼치면 정차 예상 도착·인계 대조', async () => {
    const view = renderAt('/c/CDC01/transport');
    expect(await screen.findAllByTestId('trip-row')).toHaveLength(4);
    expect(new URL(view.gets('/trips')[0]!.url).searchParams.get('shipDate')).toBe(mockShipDate());
    await userEvent.click(screen.getByTestId('trip-delayed'));
    expect(screen.getAllByTestId('trip-row')).toHaveLength(1);
    await userEvent.click(screen.getByTestId('trip-row'));
    const stops = within(await screen.findByTestId('trip-stops')).getAllByTestId('stop-row');
    expect(stops).toHaveLength(2);
    expect(within(stops[0]!).getByTestId('handover-cell')).toHaveTextContent('일치');
    expect(within(stops[1]!).getByText('지연')).toBeInTheDocument();
    expect(screen.getByTestId('trip-incidents')).toHaveTextContent('고속도로 정체');
    // 화면 번호(DN-3, transport-execution 0.6.0) — 운행이 준 번호를 그대로, TRF 상세로 다시 묻지 않는다
    expect(stops[0]).toHaveTextContent('T482913');
    expect(screen.getByText('S240518')).toBeInTheDocument();
    expect(view.gets('/transfers/TRF-20261126-0001')).toHaveLength(0);
  });

  it('입차 — 멱등키를 붙여 보내고 서버 상태로 바뀜', async () => {
    const view = renderAt('/c/CDC01/transport');
    await userEvent.click(await row('trip-row', `TO-${d}-003`));
    await userEvent.click(await screen.findByTestId('trip-checkin'));
    await waitFor(async () => expect(within(await row('trip-row', `TO-${d}-003`)).getByText('입차')).toBeInTheDocument());
    const post = view.sent.find((r) => r.method === 'POST' && r.url.endsWith('/check-ins'))!;
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
    expect(post.headers.get('X-Source-System')).toBe('cdc-backoffice-web');
  });

  it('상차 스캔 → 출차 → 운행 중', async () => {
    renderAt('/c/CDC01/transport');
    await userEvent.click(await row('trip-row', `TO-${d}-002`));
    expect(screen.queryByTestId('trip-depart')).not.toBeInTheDocument();
    await userEvent.click(await screen.findByTestId('trip-loading-open'));
    expect(screen.getByTestId('loading-go')).toBeDisabled();
    await userEvent.type(screen.getByTestId('loading-lpns-TRF-20261126-0003'), 'LPN-D01, LPN-D02');
    await userEvent.click(screen.getByTestId('loading-go'));
    await userEvent.click(await screen.findByTestId('trip-depart'));
    await waitFor(async () => expect(within(await row('trip-row', `TO-${d}-002`)).getByText('운행 중')).toBeInTheDocument());
  });

  it('정차 도착 → 인계 — 한 박스 빠지면 서버가 차이로', async () => {
    // 인계는 그 정차 MFC(MFC-BNG-01) 권한이 있는 계정만(transport-execution TripService.handover)
    renderAt('/c/CDC01/transport', withStopMfc);
    await userEvent.click(await row('trip-row', `TO-${d}-001`));
    await userEvent.click(await screen.findByTestId('stop-arrive'));
    await userEvent.click(await screen.findByTestId('stop-handover-open'));
    await userEvent.type(screen.getByTestId('handover-lpns-TRF-20261126-0002'), 'LPN-B01 LPN-B02 LPN-B03 LPN-B04 LPN-B05');
    await userEvent.click(screen.getByTestId('handover-go'));
    await waitFor(() => expect(screen.getAllByTestId('handover-cell')[1]).toHaveTextContent('차이'));
    expect(screen.getAllByTestId('handover-cell')[1]).toHaveTextContent('LPN-B06');
    expect(await screen.findByTestId('stop-depart')).toBeInTheDocument();
  });

  it('정차 MFC 권한이 없는 계정은 인계 단추 대신 PDA 안내 — 인계를 보내지 않는다', async () => {
    const view = renderAt('/c/CDC01/transport');
    await userEvent.click(await row('trip-row', `TO-${d}-001`));
    await userEvent.click(await screen.findByTestId('stop-arrive'));
    expect(await screen.findByTestId('stop-handover-pda')).toHaveTextContent('인계는 MFC PDA 에서 해요.');
    expect(screen.queryByTestId('stop-handover-open')).not.toBeInTheDocument();
    expect(view.sent.some((r) => r.method === 'POST' && r.url.endsWith('/handovers'))).toBe(false);
  });
});

describe('출하·운송 — 배차', () => {
  it('적재 초과는 계획완료 못 함, 계획완료는 기대 버전을 붙이고 운행이 생김', async () => {
    const view = renderAt('/c/CDC01/transport?v=orders');
    await userEvent.click(await row('order-row', `TO-${d}-006`));
    expect(await screen.findByTestId('order-confirm')).toBeDisabled();
    await userEvent.click(await row('order-row', `TO-${d}-005`));
    await userEvent.click(await screen.findByTestId('order-confirm'));
    await waitFor(async () => expect(within(await row('order-row', `TO-${d}-005`)).queryByText('계획중')).not.toBeInTheDocument());
    const post = view.sent.find((r) => r.method === 'POST' && r.url.endsWith('/confirmations'))!;
    expect(post.headers.get('X-Expected-Version')).toBe('1');
    await userEvent.click(screen.getByRole('tab', { name: '운행' }));
    expect(await screen.findAllByTestId('trip-row')).toHaveLength(5);
  });

  it('이관요청서 받기 — 배차 생성으로 TRF 를 가져와 상태별 수', async () => {
    renderAt('/c/CDC01/transport?v=requests');
    await userEvent.click(await screen.findByTestId('requests-receive'));
    expect(await screen.findByTestId('requests-received')).toHaveTextContent('배차 대기 3');
  });

  it('배차 생성 — 만들지 못한 노선·온도대를 보여 줌', async () => {
    renderAt('/c/CDC01/transport?v=orders');
    await userEvent.click(await screen.findByTestId('orders-generate'));
    expect(await screen.findByTestId('orders-generated')).toHaveTextContent('정규차 없음');
  });

  it('이관요청서 — 받은 것 전부(상태별), 보류·반려 카드로 거르고, 펼치면 검증 사유·보완 주체·상품별 수량', async () => {
    renderAt('/c/CDC01/transport?v=requests');
    expect(await screen.findAllByTestId('request-row')).toHaveLength(9);
    await userEvent.click(screen.getByTestId('request-blocked'));
    const held = screen.getAllByTestId('request-row');
    expect(held).toHaveLength(3);
    await userEvent.click(held.find((r) => r.textContent.includes('노선 없는 MFC'))!);
    expect(await screen.findByTestId('request-check')).toHaveTextContent('V2');
    expect(screen.getByTestId('request-check')).toHaveTextContent('보완: 기준정보(노선 등록)');
    await userEvent.click(screen.getByTestId('request-filter').querySelector('button')!);
    await userEvent.click((await screen.findAllByTestId('request-row')).find((r) => r.textContent.includes('T482913'))!);
    expect(await screen.findByTestId('request-lines')).toHaveTextContent('40');
    await userEvent.click(screen.getByRole('tab', { name: '노선' }));
    const cards = await screen.findAllByTestId('route-card');
    expect(cards).toHaveLength(3);
    expect(cards[0]).toHaveTextContent('부산진구 MFC');
    expect(cards[0]).toHaveTextContent('최대 R/T 12');
  });
});

describe('출하·운송 — 도크', () => {
  it('층별 도크 × 시간 — 잡힌 예약과 해제된 예약, 운행 펼침에 도크', async () => {
    renderAt('/c/CDC01/transport?v=docks');
    expect(await screen.findAllByTestId('dock-lane')).toHaveLength(12);
    const bars = screen.getAllByTestId('dock-bar');
    expect(bars.filter((b) => b.dataset.state === 'RESERVED')).toHaveLength(2);
    expect(bars.filter((b) => b.dataset.state === 'RELEASED')).toHaveLength(2);
    expect(screen.getByTestId('dock-summary')).toHaveTextContent('도크 12칸 · 지금 잡힌 예약 2건');
    await userEvent.click(screen.getByRole('tab', { name: '운행' }));
    await userEvent.click(await row('trip-row', `TO-${d}-003`));
    expect(await screen.findByTestId('trip-dock')).toHaveTextContent('CDC01-H-5-90-03-0-1');
  });

  it('계획완료하면 서버가 도크를 잡아 지시서에 보임', async () => {
    renderAt('/c/CDC01/transport?v=orders');
    await userEvent.click(await row('order-row', `TO-${d}-005`));
    await userEvent.click(await screen.findByTestId('order-confirm'));
    expect(await screen.findByText(/도크 CDC01-A-6-90-01-0-1/)).toBeInTheDocument();
  });
});
