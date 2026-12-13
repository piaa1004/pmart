// 입고 화면 — mfc-inbound-service 0.9.0 목.
import { fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { describe, expect, it } from 'vitest';

import { API_BASE } from '../../api/client';
import { db } from '../../mocks/db';
import { as, openFilter, renderAt } from '../../test/render';
import { afterProgress } from './DcInboundTab';
import { server } from '../../test/server';

const rows = () => screen.getAllByTestId('inbound-task-row');
const sentBody = async (r: Request) => (await r.clone().json()) as Record<string, unknown>;
const postsTo = (sent: Request[], suffix: string) => sent.filter((r) => r.method === 'POST' && new URL(r.url).pathname.endsWith(suffix));
const heading = () => screen.findByRole('heading', { level: 1 });

describe('입고 작업 목록', () => {
  it('화면 기본은 대기(state=READY 를 보낸다), "전체"는 state 없이', async () => {
    const view = renderAt('/c/MFC-BJG-01/inbound');
    await waitFor(() => expect(rows()).toHaveLength(3));
    expect(new URL(view.gets('/inbound-tasks')[0]!.url).searchParams.get('state')).toBe('READY');
    await openFilter();
    await userEvent.selectOptions(screen.getByRole('combobox', { name: '상태' }), 'ALL');
    await waitFor(() => expect(rows()).toHaveLength(4));
    expect(new URL(view.gets('/inbound-tasks').at(-1)!.url).searchParams.get('state')).toBeNull();
  });

  it('조회 실패는 빈 목록이 아니라 오류', async () => {
    server.use(http.get(`${API_BASE}/inbound-tasks`, () => new HttpResponse(null, { status: 500 })));
    renderAt('/c/MFC-BJG-01/inbound');
    await waitFor(() => expect(document.querySelector('[data-state="error"]')).not.toBeNull());
    expect(screen.queryByText('조건에 맞는 입고 작업이 없어요.')).not.toBeInTheDocument();
  });

  it('DC 이관 입고: TRF 목록(출발 센터·상태·수령/예정·박스), 상태 거르기는 서버 state', async () => {
    const view = renderAt('/c/MFC-BJG-01/inbound?tab=promises');
    // "전체" = 끝나지 않은 것 + 재고 반영(TIN_POSTED)까지 — 서버는 state 를 비우면 끝나지 않은 것만 주므로 따로 읽는다
    await waitFor(() => expect(screen.getAllByTestId('dc-inbound-row')).toHaveLength(3));
    expect(view.gets('/inbound-promises').some((r) => new URL(r.url).searchParams.get('state') === 'TIN_POSTED')).toBe(true);
    const row = (id: string) => screen.getAllByTestId('dc-inbound-row').find((r) => r.textContent?.includes(id))!;
    // TIN_POSTED 는 "수령 끝"(적치 끝이 아니다) — 옆에 검사·적치 진행(mfc 시뮬 C-7)
    expect(row('T286575')).toHaveTextContent('수령 끝');
    await waitFor(() => expect(within(row('T286575')).getByTestId('dc-after')).toBeInTheDocument());
    // TRF 칸은 긴 trfId 대신 화면 번호 + Wave
    expect(row('T286575')).toHaveTextContent('W6307');
    expect(screen.queryByText('TRF-SIM-DC-0')).not.toBeInTheDocument();
    expect(row('T286577')).toHaveTextContent('오는 중');
    expect(row('T286577')).toHaveTextContent('0 / 36');
    expect(row('T286576')).toHaveTextContent('받는 중');
    expect(row('T286576')).toHaveTextContent('15 / 16');
    expect(screen.getByTestId('stock-live')).toBeInTheDocument();
    // 맨 위 흐름 한 줄 — 준비 중 → 오는 중 → 도착·수령 중 → 오늘 받음(서버 상태·출발 여부 그대로)
    await waitFor(() => expect(screen.getByTestId('dc-flow-GOING')).toHaveTextContent('1건'));
    expect(screen.getByTestId('dc-flow-GOING')).toHaveTextContent('36개 싣고 오는 중');
    expect(screen.getByTestId('dc-flow-RECEIVING')).toHaveTextContent('1건');
    expect(screen.getByTestId('dc-flow-PREP')).toHaveTextContent('0건');
    await waitFor(() => expect(screen.getByTestId('dc-flow-DONE')).toHaveTextContent('8개 수령 끝'));
    await userEvent.selectOptions(screen.getByRole('combobox', { name: '상태' }), 'RECEIVING');
    await waitFor(() => expect(screen.getAllByTestId('dc-inbound-row')).toHaveLength(1));
    expect(view.gets('/inbound-promises').some((r) => new URL(r.url).searchParams.get('state') === 'RECEIVING')).toBe(true);
    // 흐름 칸을 누르면 목록이 그 상태로
    await userEvent.click(screen.getByTestId('dc-flow-GOING'));
    await waitFor(() => expect(screen.getAllByTestId('dc-inbound-row')).toHaveLength(1));
    expect(screen.getByRole('combobox', { name: '상태' })).toHaveValue('EXPECTED');
  });

  it('DC 이관 입고 상세: 단계·상품 줄(수령 격리)·지금 재고(실시간)·수령 반영·적치 작업으로', async () => {
    const view = renderAt('/c/MFC-BJG-01/inbound?tab=promises&trf=TRF-SIM-DC-1');
    // 상세는 첫 화면에 조회가 여럿(입고 예정·배정·재고) — 부하 때 1초를 넘길 수 있어 5초까지 기다린다
    expect(await screen.findByTestId('dc-inbound-steps', {}, { timeout: 5000 })).toBeInTheDocument();
    expect(screen.getByTestId('dc-inbound-title')).toHaveTextContent('T286576 · W6308');
    await waitFor(() => expect(screen.getAllByTestId('dc-inbound-line')).toHaveLength(2));
    const ramen = screen.getAllByTestId('dc-inbound-line').find((r) => r.textContent?.includes('신라면'))!;
    expect(ramen).toHaveTextContent('격리 1 · 보류 0');
    await waitFor(() => expect(within(ramen).getByTestId('dc-inbound-stock')).toHaveTextContent(/가용 \d+/));
    expect(view.gets('/stock').some((r) => new URL(r.url).searchParams.get('sku') === 'SKU-RAMEN-5')).toBe(true);
    expect(screen.getByTestId('dc-inbound-receipt')).toHaveTextContent('재고 반영');
    expect(screen.getByTestId('dc-inbound-receipt')).toHaveTextContent('예정과 차이 1줄');
    await waitFor(() => expect(screen.getAllByTestId('dc-inbound-task').length).toBeGreaterThan(0));
    expect(view.gets('/inbound-tasks').some((r) => new URL(r.url).searchParams.get('receiptId') === 'RCPT-1')).toBe(true);
    const putaway = screen.getAllByTestId('dc-inbound-task').find((r) => r.textContent?.includes('적치'))!;
    expect(within(putaway).getByRole('link', { name: '적치하기' })).toHaveAttribute('href', '/c/MFC-BJG-01/inbound/tasks/ITK-3');
    expect(screen.getAllByTestId('dc-inbound-box')).toHaveLength(2);
  });
  it('DC 이관 입고 상세: 상품 줄이 비면 박스(LPN) 내용으로, 지금 단계 한 줄·담당 작업자, 도착했으면 "출발 전" 아님', async () => {
    const at = new Date().toISOString();
    server.use(
      http.get(`${API_BASE}/inbound-promises/TRF-SIM-X`, () =>
        HttpResponse.json({
          trfId: 'TRF-SIM-X',
          trfNumber: 'T697148',
          mfcId: 'MFC-BJG-01',
          fromCdc: 'CDC01',
          version: 3,
          state: 'RECEIVING',
          tripId: 'TO-20261126-001',
          arrivedAt: at,
          departedAt: null,
          lines: [],
          packages: [
            { lpn: 'LPN-1', sku: 'SKU-RAMEN-5', lotId: 'B-1', qty: 2 },
            { lpn: 'LPN-2', sku: 'SKU-RAMEN-5', lotId: 'B-1', qty: 2 },
            { lpn: 'LPN-3', sku: 'SKU-RAMEN-5', lotId: 'B-2', qty: 2 },
          ],
          receipts: [],
          sources: [],
        }),
      ),
      http.get(`${API_BASE}/assignments`, ({ request }) =>
        HttpResponse.json({
          items:
            new URL(request.url).searchParams.get('taskId') === 'TRF-SIM-X'
              ? [{ assignmentId: 'A-1', assignmentVersion: 1, taskId: 'TRF-SIM-X', taskType: 'RECEIVE', workerId: 'mfcw-0001', state: 'ACTIVE', assignedAt: at }]
              : [],
        }),
      ),
    );
    renderAt('/c/MFC-BJG-01/inbound?tab=promises&trf=TRF-SIM-X');
    expect(await screen.findByTestId('dc-inbound-now')).toHaveTextContent('도착했어요 — PDA 에서 박스 3개 검수·수령 중(수령 등록 전)');
    await waitFor(() => expect(screen.getByTestId('dc-inbound-now')).toHaveTextContent('담당'));
    expect(screen.getByTestId('dc-inbound-title')).toHaveTextContent('T697148');
    expect(screen.getByTestId('dc-inbound-from-boxes')).toBeInTheDocument();
    // 같은 SKU·LOT 박스는 한 줄로(B-1 4개, B-2 2개)
    const ls = screen.getAllByTestId('dc-inbound-line');
    expect(ls).toHaveLength(2);
    expect(ls[0]).toHaveTextContent('B-1');
    expect(ls[0]).toHaveTextContent('4');
    expect(screen.queryByText('출발 전')).not.toBeInTheDocument();
    expect(screen.getByText('시각 기록 없음')).toBeInTheDocument();
  });
});

describe('DC 이관 입고 — 수령 뒤 검사·적치 진행(C-7)', () => {
  const t = (taskType: 'INSPECT' | 'PUTAWAY' | 'QUARANTINE_MOVE', plannedQty: number, doneQty: number) =>
    ({ taskId: `${taskType}-${plannedQty}-${doneQty}`, taskType, plannedQty, doneQty, state: doneQty >= plannedQty ? 'COMPLETED' : 'READY', mfcId: 'M', receiptId: 'R', sku: 'S', lotId: 'L', locationCode: 'X', version: 1 }) as unknown as Parameters<typeof afterProgress>[0][number];
  it('검사 0/10 — 적치 작업 전', () => {
    const x = afterProgress([t('INSPECT', 10, 0)]);
    expect(x.inspect).toEqual([0, 10]);
    expect(x.putaway).toEqual([0, 0]);
    expect(x.sellable).toBe(false);
  });
  it('검사 끝·적치 3/10, 다 끝나면 판매 가능(격리 이동은 빼고)', () => {
    expect(afterProgress([t('INSPECT', 10, 10), t('PUTAWAY', 10, 3)]).putaway).toEqual([3, 10]);
    expect(afterProgress([t('INSPECT', 10, 10), t('PUTAWAY', 9, 9), t('QUARANTINE_MOVE', 1, 0)]).sellable).toBe(true);
  });
});

describe('품질검사·적치', () => {
  it('품질검사: 결과를 여러 줄(정상 LOT·격리)로 보내고, 반영되면 만든 적치 작업을 알린다', async () => {
    const view = renderAt('/c/MFC-BJG-01/inbound/tasks/ITK-1');
    await heading();
    const form = screen.getByRole('form', { name: '품질검사 결과' });
    const row1 = within(form).getByRole('group', { name: '1번째 결과' });
    await userEvent.type(within(row1).getByRole('spinbutton'), '3');
    await userEvent.type(within(row1).getByRole('textbox', { name: '제조 LOT 표기' }), 'A123');
    fireEvent.change(within(row1).getByLabelText('소비기한'), { target: { value: '2026-12-31' } });
    await userEvent.click(within(form).getByRole('button', { name: '줄 더하기' }));
    const row2 = within(form).getByRole('group', { name: '2번째 결과' });
    await userEvent.type(within(row2).getByRole('spinbutton'), '1');
    await userEvent.selectOptions(within(row2).getByRole('combobox', { name: '판정' }), 'QUARANTINED');
    await userEvent.click(within(form).getByRole('button', { name: '검사 결과 보내기' }));
    expect(await screen.findByText(/반영됐어요\. 적치 작업이 생겼어요: ITK-/)).toBeInTheDocument();
    expect(await sentBody(postsTo(view.sent, '/inspections')[0]!)).toEqual({
      results: [
        { qty: 3, resultQuality: 'NORMAL', sourceLotRef: 'A123', expiryDate: '2026-12-31' },
        { qty: 1, resultQuality: 'QUARANTINED' },
      ],
    });
    expect(db.inboundTasks.get('ITK-1')!.doneQty).toBe(4);
  });

  it('합계가 남은 수량보다 많으면 보내지 않는다', async () => {
    renderAt('/c/MFC-BJG-01/inbound/tasks/ITK-1');
    await heading();
    const form = screen.getByRole('form', { name: '품질검사 결과' });
    await userEvent.type(within(form).getByRole('spinbutton'), '7');
    expect(within(form).getByText('합계 7 이 남은 수량 6 보다 많아요.')).toBeInTheDocument();
    expect(within(form).getByRole('button', { name: '검사 결과 보내기' })).toBeDisabled();
  });

  it('담당이 따로 있으면 서버가 NOT_ASSIGNEE 로 거절', async () => {
    renderAt('/c/MFC-BJG-01/inbound/tasks/ITK-2');
    await heading();
    // 담당 안내에 운영자 ID 를 내지 않는다(ADR-0070 — 담당은 위 칸에 이름 · 사번)
    expect(screen.getByText(/^담당만 실행할 수 있어요/)).toBeInTheDocument();
    const form = screen.getByRole('form', { name: '품질검사 결과' });
    await userEvent.type(within(form).getByRole('spinbutton'), '2');
    await userEvent.click(within(form).getByRole('button', { name: '검사 결과 보내기' }));
    expect(await screen.findByText('이 작업의 담당이 아니에요. 담당만 실행할 수 있어요.')).toBeInTheDocument();
  });

  it('적치: 재고가 거절(REJECTED)하면 사유를 보이고 잔량은 그대로', async () => {
    renderAt('/c/MFC-BJG-01/inbound/tasks/ITK-3');
    await heading();
    const form = screen.getByRole('form', { name: '적치' });
    await userEvent.type(within(form).getByRole('textbox', { name: '적치할 선반 위치' }), 'RCV-C-01');
    await userEvent.click(within(form).getByRole('button', { name: '적치 보내기' }));
    expect(await screen.findByText(/선반·피킹 구역의 칸이 아니에요/)).toBeInTheDocument();
    expect(db.inboundTasks.get('ITK-3')!.doneQty).toBe(1);
  });

  it('적치: 후보에서 고른 선반으로 남은 수량을 다 놓으면 끝남', async () => {
    const view = renderAt('/c/MFC-BJG-01/inbound/tasks/ITK-3');
    await heading();
    const form = screen.getByRole('form', { name: '적치' });
    expect(within(form).getByRole('spinbutton')).toHaveValue(3);
    await userEvent.click(within(form).getByRole('button', { name: '적치 후보 보기' }));
    await userEvent.click(await within(form).findByRole('button', { name: /C-S1-03-2-04/ }));
    await userEvent.click(within(form).getByRole('button', { name: '적치 보내기' }));
    expect(await screen.findByText('반영됐어요.')).toBeInTheDocument();
    await waitFor(() => expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('끝남'));
    expect(await sentBody(postsTo(view.sent, '/putaways')[0]!)).toEqual({ toLocationCode: 'C-S1-03-2-04', qty: 3 });
  });

  it('결과 불명(503)이면 실패로 확정하지 않고 같은 키로 다시 보낸다', async () => {
    let first = true;
    server.use(
      http.post(`${API_BASE}/inbound-tasks/:taskId/putaways`, () => {
        if (first) {
          first = false;
          return HttpResponse.json({ type: 'about:blank', status: 503, code: 'UNKNOWN_RESULT' }, { status: 503, headers: { 'content-type': 'application/problem+json' } });
        }
        return undefined;
      }),
    );
    const view = renderAt('/c/MFC-BJG-01/inbound/tasks/ITK-3');
    await heading();
    const form = screen.getByRole('form', { name: '적치' });
    await userEvent.type(within(form).getByRole('textbox', { name: '적치할 선반 위치' }), 'C-S1-03-2-04');
    await userEvent.click(within(form).getByRole('button', { name: '적치 보내기' }));
    expect(await screen.findByText('처리 결과를 확인하고 있어요')).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: '같은 요청으로 결과 확인' }));
    expect(await screen.findByText('반영됐어요.')).toBeInTheDocument();
    const keys = postsTo(view.sent, '/putaways').map((r) => r.headers.get('Idempotency-Key'));
    expect(keys).toHaveLength(2);
    expect(keys[0]).toBe(keys[1]);
  });
});

describe('초기 보유·회수품·공급 요청', () => {
  it('초기 보유: 승인 ID 로 찾고, 이 센터 것만 받는다 — 접수 뒤 상태를 다시 읽어 보인다', async () => {
    const view = renderAt('/c/MFC-BJG-01/inbound?tab=initial');
    await userEvent.type(await screen.findByRole('textbox', { name: '승인 ID' }), 'AP-INIT-1');
    await userEvent.click(within(screen.getByRole('form', { name: '승인 ID' })).getByRole('button', { name: '열기' }));
    const cards = await screen.findAllByTestId('initial-load');
    expect(cards).toHaveLength(2);
    expect(within(cards[1]!).getByText(/다른 센터의 입고 예정이에요/)).toBeInTheDocument();
    const card = cards[0]!;
    await userEvent.type(within(card).getByRole('spinbutton', { name: '받은 수량 SKU-MILK-1' }), '8');
    await userEvent.type(within(card).getByRole('textbox', { name: /수령 위치/ }), 'rcv-c-01');
    await userEvent.click(within(card).getByRole('button', { name: '수령 보내기' }));
    await waitFor(() => expect(screen.getAllByTestId('initial-load')[0]).toHaveTextContent('전기 끝(품질검사 작업 생김)'));
    expect(await sentBody(postsTo(view.sent, '/receipts')[0]!)).toEqual({
      toLocationCode: 'RCV-C-01',
      lines: [
        { sku: 'SKU-MILK-1', receivedQty: 8 },
        { sku: 'SKU-RAMEN-5', receivedQty: 0 },
      ],
    });
  });

  it('회수품 반입 → 반입 ID 로 상태(반영·검수 대기)를 연다', async () => {
    renderAt('/c/MFC-BJG-01/inbound?tab=returns');
    const form = await screen.findByRole('form', { name: '반입 등록' });
    await userEvent.type(within(form).getByRole('textbox', { name: '클레임 ID' }), 'CLM-1');
    await userEvent.type(within(form).getByRole('textbox', { name: '회수 ID(배송)' }), 'RPU-1');
    await userEvent.type(within(form).getByRole('textbox', { name: '반품 위치' }), 'RTN-A-01');
    await userEvent.type(within(form).getByRole('textbox', { name: '상품 코드' }), 'SKU-MILK-1');
    await userEvent.type(within(form).getByRole('spinbutton'), '1');
    await userEvent.click(within(form).getByRole('button', { name: '반입 등록' }));
    const view = await screen.findByTestId('return-receipt');
    expect(view).toHaveTextContent('반영됨');
    expect(view).toHaveTextContent('검수 대기');
  });

  it('공급 요청: 추천으로 채우기 — 취급 상품 전부를 서버 추천에 묻고, 추천 > 0 만 줄로(이름·근거), 0·사유는 개수만, 보내는 본문은 sku·qty', async () => {
    const view = renderAt('/c/MFC-BJG-01/inbound?tab=supply');
    const form = await screen.findByRole('form', { name: '공급 요청' });
    await userEvent.click(within(form).getByRole('button', { name: '추천으로 채우기' }));
    await waitFor(() => expect(screen.getByTestId('supply-recommend-result')).toHaveTextContent(/추천 \d+줄을 채웠어요/));
    const asked = view.gets('/supply-recommendations');
    expect(asked.length).toBeGreaterThan(0);
    expect(new URL(asked[0]!.url).searchParams.getAll('sku').length).toBeGreaterThan(0);
    const lines = within(form).getAllByTestId('supply-line');
    expect(lines[0]).toHaveTextContent(/추천 \d+ · 판매 가능/);
    // 추천을 채우면 사유가 비어 있을 때 기본 사유
    expect(within(form).getByRole('textbox', { name: '사유' })).toHaveValue('발주 추천으로 채움');
    // 0 으로 꾸미지 않는다 — 추천 안 한 사유는 개수로
    expect(screen.getByTestId('supply-recommend-result')).toHaveTextContent(/판매 실적 2026-11-26까지/);
  });

  it('공급 요청: 추천 조회가 실패하면 줄을 바꾸지 않고 실패 안내', async () => {
    server.use(http.get(`${API_BASE}/supply-recommendations`, () => new HttpResponse(null, { status: 503 })));
    renderAt('/c/MFC-BJG-01/inbound?tab=supply');
    const form = await screen.findByRole('form', { name: '공급 요청' });
    await userEvent.click(within(form).getByRole('button', { name: '추천으로 채우기' }));
    await waitFor(() => expect(screen.getByTestId('supply-recommend-result')).toHaveTextContent('추천을 불러오지 못했어요'));
    expect(within(form).getAllByTestId('supply-line')).toHaveLength(1);
    expect(within(form).getByRole('textbox', { name: '상품 코드' })).toHaveValue('');
  });

  it('공급 요청 → 요청 화면(제출됨) → 철회', async () => {
    const view = renderAt('/c/MFC-BJG-01/inbound?tab=supply');
    const form = await screen.findByRole('form', { name: '공급 요청' });
    fireEvent.change(within(form).getByLabelText('희망 사용준비 시각(한국)'), { target: { value: '2026-11-18T09:00' } });
    await userEvent.type(within(form).getByRole('textbox', { name: '사유' }), '주말 수요');
    await userEvent.type(within(form).getByRole('textbox', { name: '상품 코드' }), 'SKU-MILK-1');
    await userEvent.type(within(form).getByRole('spinbutton'), '20');
    await userEvent.click(within(form).getByRole('button', { name: '공급 요청' }));
    const card = await screen.findByTestId('supply-request');
    expect(card).toHaveTextContent('제출됨');
    expect(await sentBody(postsTo(view.sent, '/supply-requests')[0]!)).toEqual({
      mfcId: 'MFC-BJG-01',
      requestedReadyAt: '2026-11-18T09:00:00+09:00',
      urgency: 'NORMAL',
      reason: '주말 수요',
      lines: [{ sku: 'SKU-MILK-1', qty: 20 }],
    });
    await userEvent.type(within(card).getByRole('textbox', { name: '철회 사유' }), '수요 취소');
    await userEvent.click(within(card).getByRole('button', { name: '철회' }));
    await waitFor(() => expect(screen.getByTestId('supply-request')).toHaveTextContent('철회됨'));
    const withdraw = postsTo(view.sent, '/withdrawals')[0]!;
    expect(withdraw.headers.get('X-Expected-Version')).toBe('1');
  });
});

describe('공급 요청 승인·거절(inbound 0.21.0 — 센터 관리자)', () => {
  const seedSupply = () =>
    db.supplyRequests.set('SR-T1', {
      supplyRequestId: 'SR-T1',
      mfcId: 'MFC-BJG-01',
      version: 3,
      state: 'SUBMITTED',
      requestedReadyAt: '2026-11-18T00:00:00.000Z',
      urgency: 'NORMAL',
      reason: '주말 수요',
      lines: [
        { sku: 'SKU-MILK-1', qty: 20 },
        { sku: 'SKU-RAMEN-5', qty: 10 },
      ],
      submittedBy: 'OP-wkr-1',
      submittedAt: '2026-11-17T00:00:00.000Z',
      acknowledgedAt: null,
      linkedTrfId: null,
    });
  const at = '/c/MFC-BJG-01/inbound?tab=supply&supplyRequestId=SR-T1';
  const listGets = (sent: Request[]) => sent.filter((r) => r.method === 'GET' && new URL(r.url).pathname.endsWith('/supply-requests')).length;
  const problem409 = (code: string) => HttpResponse.json({ type: 'about:blank', status: 409, code, title: code }, { status: 409, headers: { 'content-type': 'application/problem+json' } });

  it('줄여서 승인하면 사유가 있어야 보내고(기대 버전·멱등키), 승인됨·줄별 승인 수량을 보이며 목록도 다시 읽는다', async () => {
    seedSupply();
    const view = renderAt(at);
    const card = await screen.findByTestId('supply-request');
    expect(card).toHaveTextContent('제출됨');
    expect(screen.getByText('승인은 센터 관리자가 해요.')).toBeInTheDocument();
    const approve = within(card).getByRole('form', { name: '승인' });
    const ramen = within(approve).getByRole('spinbutton', { name: '승인 수량 SKU-RAMEN-5' });
    expect(ramen).toHaveValue(10);
    await userEvent.clear(ramen);
    await userEvent.type(ramen, '4');
    expect(within(approve).getByText('줄여서 승인하면 사유를 적어 주세요.')).toBeInTheDocument();
    expect(within(approve).getByRole('button', { name: '승인' })).toBeDisabled();
    await userEvent.type(within(approve).getByRole('textbox', { name: '승인 메모(줄이면 필수)' }), '라면 재고 충분');
    await waitFor(() => expect(listGets(view.sent)).toBeGreaterThan(0));
    const before = listGets(view.sent);
    await userEvent.click(within(approve).getByRole('button', { name: '승인' }));
    await waitFor(() => expect(screen.getByTestId('supply-request')).toHaveTextContent('승인됨'));
    expect(screen.getByTestId('supply-request')).toHaveTextContent('SKU-RAMEN-5 × 4 (요청 10)');
    expect(screen.getByTestId('supply-decision')).toHaveTextContent('승인 메모: 라면 재고 충분');
    expect(screen.queryByRole('form', { name: '승인' })).not.toBeInTheDocument();
    expect(screen.queryByRole('form', { name: '철회' })).not.toBeInTheDocument();
    const post = postsTo(view.sent, '/approvals')[0]!;
    expect(post.headers.get('X-Expected-Version')).toBe('3');
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
    expect(await sentBody(post)).toEqual({
      lines: [
        { sku: 'SKU-MILK-1', approvedQty: 20 },
        { sku: 'SKU-RAMEN-5', approvedQty: 4 },
      ],
      note: '라면 재고 충분',
    });
    await waitFor(() => expect(listGets(view.sent)).toBeGreaterThan(before));
  });

  it('모두 0 이면 승인하지 않고 거절로 안내', async () => {
    seedSupply();
    renderAt(at);
    const approve = within(await screen.findByTestId('supply-request')).getByRole('form', { name: '승인' });
    for (const sku of ['SKU-MILK-1', 'SKU-RAMEN-5']) {
      const q = within(approve).getByRole('spinbutton', { name: `승인 수량 ${sku}` });
      await userEvent.clear(q);
      await userEvent.type(q, '0');
    }
    expect(within(approve).getByText('모두 0 이면 거절해 주세요.')).toBeInTheDocument();
    expect(within(approve).getByRole('button', { name: '승인' })).toBeDisabled();
  });

  it('거절은 사유가 있어야 — 기대 버전과 보내고 거절됨·사유를 보인다', async () => {
    seedSupply();
    const view = renderAt(at);
    const reject = within(await screen.findByTestId('supply-request')).getByRole('form', { name: '거절' });
    expect(within(reject).getByRole('button', { name: '거절' })).toBeDisabled();
    await userEvent.type(within(reject).getByRole('textbox', { name: '거절 사유' }), '이미 입고 예정 있음');
    await userEvent.click(within(reject).getByRole('button', { name: '거절' }));
    await waitFor(() => expect(screen.getByTestId('supply-request')).toHaveTextContent('거절됨'));
    expect(screen.getByTestId('supply-decision')).toHaveTextContent('거절 사유: 이미 입고 예정 있음');
    const post = postsTo(view.sent, '/rejections')[0]!;
    expect(post.headers.get('X-Expected-Version')).toBe('3');
    expect(await sentBody(post)).toEqual({ reason: '이미 입고 예정 있음' });
  });

  it('409 VERSION_CONFLICT 는 거절로 보이고 상태는 그대로', async () => {
    seedSupply();
    server.use(http.post(`${API_BASE}/supply-requests/:id/approvals`, () => problem409('VERSION_CONFLICT')));
    renderAt(at);
    const approve = within(await screen.findByTestId('supply-request')).getByRole('form', { name: '승인' });
    await userEvent.click(within(approve).getByRole('button', { name: '승인' }));
    expect(await within(approve).findByRole('alert')).toHaveTextContent('다른 사람이 먼저 바꿨어요');
    expect(screen.getByTestId('supply-request')).toHaveTextContent('제출됨');
  });

  it('결과 불명(503)이면 같은 키로 다시 확인해 승인됨', async () => {
    seedSupply();
    let first = true;
    server.use(
      http.post(`${API_BASE}/supply-requests/:id/approvals`, () => {
        if (first) {
          first = false;
          return HttpResponse.json({ type: 'about:blank', status: 503, code: 'UNKNOWN_RESULT' }, { status: 503, headers: { 'content-type': 'application/problem+json' } });
        }
        return undefined;
      }),
    );
    const view = renderAt(at);
    const approve = within(await screen.findByTestId('supply-request')).getByRole('form', { name: '승인' });
    await userEvent.click(within(approve).getByRole('button', { name: '승인' }));
    expect(await screen.findByText('처리 결과를 확인하고 있어요')).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: '같은 요청으로 결과 확인' }));
    await waitFor(() => expect(screen.getByTestId('supply-request')).toHaveTextContent('승인됨'));
    const keys = postsTo(view.sent, '/approvals').map((r) => r.headers.get('Idempotency-Key'));
    expect(keys).toHaveLength(2);
    expect(keys[0]).toBe(keys[1]);
  });

  it('센터 관리자가 아니면 승인·거절 칸이 없다', async () => {
    seedSupply();
    renderAt(at, as.adminWithCenter);
    const card = await screen.findByTestId('supply-request');
    expect(card).toHaveTextContent('제출됨');
    expect(within(card).queryByRole('form', { name: '승인' })).not.toBeInTheDocument();
    expect(within(card).queryByRole('form', { name: '거절' })).not.toBeInTheDocument();
  });
});

describe('회수품 반입 — 줄별 반품 칸·거절 사유(inbound 0.28.0)', () => {
  async function fillHead(form: HTMLElement) {
    await userEvent.type(within(form).getByRole('textbox', { name: '클레임 ID' }), 'CLM-1');
    await userEvent.type(within(form).getByRole('textbox', { name: '회수 ID(배송)' }), 'RPU-1');
    await userEvent.type(within(form).getByRole('textbox', { name: '반품 위치' }), 'RTN-A-01');
  }
  async function fillLine(form: HTMLElement, n: number, sku: string, qty: string, loc = '') {
    const row = within(form).getByRole('group', { name: `${n}번째 결과` });
    await userEvent.type(within(row).getByRole('textbox', { name: '상품 코드' }), sku);
    await userEvent.type(within(row).getByRole('spinbutton'), qty);
    if (loc) await userEvent.type(within(row).getByRole('textbox', { name: '줄 반품 칸' }), loc);
  }

  it('줄마다 반품 칸을 보내고(비우면 보내지 않음), 상세에 줄별 칸', async () => {
    const view = renderAt('/c/MFC-BJG-01/inbound?tab=returns');
    const form = await screen.findByRole('form', { name: '반입 등록' });
    await fillHead(form);
    await fillLine(form, 1, 'SKU-MILK-1', '1', 'rtn-c-01');
    await userEvent.click(within(form).getByRole('button', { name: '줄 더하기' }));
    await fillLine(form, 2, 'SKU-RAMEN-5', '2');
    await userEvent.click(within(form).getByRole('button', { name: '반입 등록' }));
    await screen.findByTestId('return-receipt');
    const body = await sentBody(postsTo(view.sent, '/return-receipts')[0]!);
    expect(body.lines).toEqual([
      { sku: 'SKU-MILK-1', qty: 1, toLocationCode: 'RTN-C-01' },
      { sku: 'SKU-RAMEN-5', qty: 2 },
    ]);
    const ls = screen.getAllByTestId('return-receipt-line');
    expect(ls[0]).toHaveTextContent('RTN-C-01');
    expect(ls[1]).toHaveTextContent('RTN-A-01');
  });

  it('같은 상품을 두 칸에 나누면 보내지 않는다', async () => {
    renderAt('/c/MFC-BJG-01/inbound?tab=returns');
    const form = await screen.findByRole('form', { name: '반입 등록' });
    await fillHead(form);
    await fillLine(form, 1, 'SKU-MILK-1', '1', 'RTN-C-01');
    await userEvent.click(within(form).getByRole('button', { name: '줄 더하기' }));
    await fillLine(form, 2, 'SKU-MILK-1', '1');
    expect(within(form).getByText('같은 상품은 한 반품 칸에 둬요: SKU-MILK-1')).toBeInTheDocument();
    expect(within(form).getByRole('button', { name: '반입 등록' })).toBeDisabled();
  });

  it('재고가 거절(202 REJECTED)하면 반입을 열어 사유를 쉬운 말로', async () => {
    server.use(
      http.post(`${API_BASE}/return-receipts`, () => HttpResponse.json({ status: 'REJECTED', requestId: 'k-1', resultId: 'RR-REJ' }, { status: 202 })),
      http.get(`${API_BASE}/return-receipts/RR-REJ`, () =>
        HttpResponse.json({
          returnReceiptId: 'RR-REJ',
          claimId: 'CLM-1',
          returnPickupId: 'RPU-1',
          mfcId: 'MFC-BJG-01',
          purpose: 'CLAIM_RETURN',
          inventoryApplyStatus: 'REJECTED',
          inspectionState: 'PENDING',
          receivedAt: '2026-12-13T00:00:00.000Z',
          toLocationCode: 'RTN-A-01',
          receivedBy: 'OP-sup-1',
          rejectReason: 'INVENTORY_REJECTED:TEMPERATURE_ZONE_MISMATCH (HTTP 422)',
          lines: [{ sku: 'SKU-MILK-1', qty: 1, locationCode: 'RTN-A-01' }],
          putawayTaskIds: [],
        }),
      ),
    );
    renderAt('/c/MFC-BJG-01/inbound?tab=returns');
    const form = await screen.findByRole('form', { name: '반입 등록' });
    await fillHead(form);
    await fillLine(form, 1, 'SKU-MILK-1', '1');
    await userEvent.click(within(form).getByRole('button', { name: '반입 등록' }));
    expect(await screen.findByTestId('return-reject-reason')).toHaveTextContent('온도대가 다른 반품 칸이에요.');
    expect(screen.getByTestId('return-receipt')).toHaveTextContent('거절');
    expect(await within(form).findByRole('alert')).toHaveTextContent('요청이 거절됐어요');
  });

  it('모르는 거절 코드는 원문, 클레임 없는 반입은 회수 종류로', async () => {
    db.returnReceipts.set('RR-9', {
      ...db.returnReceipts.get('RR-1')!,
      returnReceiptId: 'RR-9',
      claimId: null,
      purpose: 'MISDELIVERY_RECOVERY',
      inventoryApplyStatus: 'REJECTED',
      rejectReason: 'INVENTORY_REJECTED:NEW_CODE (HTTP 409)',
    });
    renderAt('/c/MFC-BJG-01/inbound?tab=returns&returnReceiptId=RR-9');
    const card = await screen.findByTestId('return-receipt');
    expect(card).toHaveTextContent('오배송 회수 — 클레임 없음');
    expect(card).not.toHaveTextContent('클레임 ID');
    expect(screen.getByTestId('return-reject-reason')).toHaveTextContent('INVENTORY_REJECTED:NEW_CODE (HTTP 409)');
  });

  it('이미 반입한 회수품(409 ARRIVAL_ALREADY_RECEIVED)은 쉬운 말로', async () => {
    server.use(
      http.post(`${API_BASE}/return-receipts`, () =>
        HttpResponse.json({ type: 'about:blank', status: 409, code: 'ARRIVAL_ALREADY_RECEIVED', title: 'x' }, { status: 409, headers: { 'content-type': 'application/problem+json' } }),
      ),
    );
    renderAt('/c/MFC-BJG-01/inbound?tab=returns');
    const form = await screen.findByRole('form', { name: '반입 등록' });
    await fillHead(form);
    await fillLine(form, 1, 'SKU-MILK-1', '1');
    await userEvent.click(within(form).getByRole('button', { name: '반입 등록' }));
    expect(await within(form).findByRole('alert')).toHaveTextContent('이미 반입한 회수품이에요.');
  });
});
