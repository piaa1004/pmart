// 교환 승인(claim 0.18.0, 백엔드 ADR-0087 결정 3 + 부분 승인) — 냉장·냉동 교환은 상담원이 사진·사유를 보고 품목마다 승인(수량)/거절(사유)
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import { as, renderAt } from '../../test/render';
import { server } from '../../test/server';

describe('교환 클레임 상세', () => {
  let n = 0;
  beforeEach(() => {
    // jsdom 에는 createObjectURL 이 없다
    vi.stubGlobal('URL', Object.assign(URL, { createObjectURL: vi.fn(() => `blob:mock/${(n += 1)}`), revokeObjectURL: vi.fn() }));
  });
  afterEach(() => vi.unstubAllGlobals());

  it('교환 진행: 승인 필요·라이더 요청사항·증빙 사진(토큰 붙여 받음, 못 보는 사진은 "불러오지 못함"), 상태는 "교환 승인 대기"', async () => {
    const view = renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('claim-exchange');
    expect(screen.getByTestId('claim-state')).toHaveTextContent('교환 승인 대기');
    expect(screen.getByTestId('next-action')).toHaveTextContent('교환 승인을 기다리고 있어요');
    expect(within(box).getByTestId('exchange-approval-required')).toHaveTextContent('상담원 승인 필요');
    expect(within(box).getByTestId('exchange-pickup-note')).toHaveTextContent('문 앞에 내놓을게요');
    expect(within(box).getByTestId('exchange-redelivery-note')).toHaveTextContent('벨은 누르지 말아 주세요');
    const photos = within(box).getByRole('region', { name: '증빙 사진 2장' });
    expect(await within(photos).findByAltText('증빙 사진 1')).toHaveAttribute('src', expect.stringMatching(/^blob:mock\//));
    await waitFor(() => expect(within(photos).getByTestId('evidence-photo-error')).toHaveTextContent('사진을 불러오지 못했어요'));
    const fetched = view.sent.filter((r) => new URL(r.url).pathname.includes('/claims/evidence-photos/'));
    expect(fetched[0]!.headers.get('Authorization')).toMatch(/^Bearer /);
  });

  /** 결정 칸의 줄 — 0 = 사과(신청 1), 1 = 우유 1+1(신청 4, 묶음 2) */
  const decisionLines = () => screen.getAllByTestId('exchange-decision-line');
  const submitOf = (box: HTMLElement) => within(box).getByRole('button', { name: '결정 보내기' });

  it('교환 승인(기본 = 줄마다 신청 수량): 확인 상자 요약 → POST decisions(줄마다 APPROVED·approvedQty, 멱등키·X-Expected-Version) → "처리 중", 회수 요청', async () => {
    const user = userEvent.setup();
    const view = renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    expect(within(screen.getByTestId('claim-exchange')).getByTestId('exchange-pickup-state')).toHaveTextContent('아직 요청 전');
    expect(decisionLines()).toHaveLength(2);
    expect(within(decisionLines()[1]!).getByRole('spinbutton', { name: '승인 수량' })).toHaveValue(4);
    await user.click(submitOf(box));
    const dialog = screen.getByRole('dialog', { name: '이 결정을 보낼까요?' });
    expect(within(dialog).getByTestId('exchange-decision-confirm-summary')).toHaveTextContent('2줄 승인 · 5개');
    expect(view.mutations('/decisions')).toHaveLength(0); // 확인 전에는 보내지 않는다
    await user.click(within(dialog).getByRole('button', { name: '보내기' }));
    expect(await screen.findByTestId('exchange-decision-done')).toHaveTextContent('반영됐어요');
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('처리 중'));
    expect(screen.getByTestId('exchange-decision-done')).toHaveTextContent('처리 중');
    const post = view.mutations('/decisions')[0]!;
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
    expect(post.headers.get('X-Source-System')).toBe('backoffice-web');
    expect(post.headers.get('X-Expected-Version')).toBe('2');
    expect(await post.json()).toEqual({
      lines: [
        { claimLineId: 'CL-EX-1', decision: 'APPROVED', approvedQty: 1, pickupRequired: true },
        { claimLineId: 'CL-EX-2', decision: 'APPROVED', approvedQty: 4, pickupRequired: true },
      ],
    });
    // 0.18.0 기존 상품 회수 배송(서버 값)
    await waitFor(() => expect(within(screen.getByTestId('claim-exchange')).getByTestId('exchange-pickup-state')).toHaveTextContent('회수 요청'));
    // 보낸 뒤에는 다시 누를 수 없다
    expect(submitOf(box)).toBeDisabled();
  });

  it('부분 승인: 우유 2개만 승인·사과 거절(사유) → 본문 줄별, 상세 품목에 승인 수량·거절 사유', async () => {
    const user = userEvent.setup();
    const view = renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    const [apple, milk] = decisionLines() as [HTMLElement, HTMLElement];
    expect(await within(milk).findByTestId('exchange-decision-bundle')).toHaveTextContent('2개 묶음 단위');
    await user.click(within(apple).getByRole('radio', { name: '거절' }));
    await user.type(within(apple).getByRole('textbox', { name: '거절 사유' }), '사과는 사진상 문제 없음');
    const qty = within(milk).getByRole('spinbutton', { name: '승인 수량' });
    await user.clear(qty);
    await user.type(qty, '2');
    expect(within(box).getByTestId('exchange-decision-summary')).toHaveTextContent('1줄 승인 · 2개, 1줄 거절');
    await user.click(submitOf(box));
    const dialog = screen.getByRole('dialog', { name: '이 결정을 보낼까요?' });
    expect(dialog).toHaveTextContent('1줄 승인 · 2개, 1줄 거절');
    expect(dialog).toHaveTextContent('사과는 사진상 문제 없음');
    expect(dialog).toHaveTextContent('거절한 품목은 교환하지 않아요');
    await user.click(within(dialog).getByRole('button', { name: '보내기' }));
    expect(await screen.findByTestId('exchange-decision-done')).toBeInTheDocument();
    expect(await view.mutations('/decisions')[0]!.json()).toEqual({
      lines: [
        { claimLineId: 'CL-EX-1', decision: 'REJECTED', pickupRequired: true, rejectReason: '사과는 사진상 문제 없음' },
        { claimLineId: 'CL-EX-2', decision: 'APPROVED', approvedQty: 2, pickupRequired: true },
      ],
    });
    // 하나라도 승인이면 진행(서버 판정)
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('처리 중'));
    expect(await screen.findByTestId('claim-line-reject-reason')).toHaveTextContent('사과는 사진상 문제 없음');
    const rows = screen.getAllByTestId('claim-line');
    expect(rows[1]).toHaveTextContent('우유 900ml');
    expect(rows[1]).toHaveTextContent('승인');
  });

  it('검사: 승인 수량이 범위·묶음 단위를 벗어나거나 거절 줄에 사유가 없으면 보낼 수 없다', async () => {
    const user = userEvent.setup();
    const view = renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    const [apple, milk] = decisionLines() as [HTMLElement, HTMLElement];
    await within(milk).findByTestId('exchange-decision-bundle');
    const qty = within(milk).getByRole('spinbutton', { name: '승인 수량' });
    for (const bad of ['3', '6', '0']) {
      await user.clear(qty);
      await user.type(qty, bad);
      expect(submitOf(box)).toBeDisabled();
      expect(within(milk).getByTestId('exchange-decision-line-error')).toHaveTextContent('2개 단위로 2~4개');
    }
    await user.clear(qty);
    await user.type(qty, '2');
    expect(within(milk).queryByTestId('exchange-decision-line-error')).not.toBeInTheDocument();
    expect(submitOf(box)).toBeEnabled();
    // 거절 줄은 사유 필수
    await user.click(within(apple).getByRole('radio', { name: '거절' }));
    expect(submitOf(box)).toBeDisabled();
    expect(within(apple).getByTestId('exchange-decision-line-error')).toHaveTextContent('거절 사유를 적어 주세요');
    await user.type(within(apple).getByRole('textbox', { name: '거절 사유' }), '   ');
    expect(submitOf(box)).toBeDisabled();
    await user.type(within(apple).getByRole('textbox', { name: '거절 사유' }), '문제 없음');
    expect(submitOf(box)).toBeEnabled();
    expect(view.mutations('/decisions')).toHaveLength(0);
  });

  it('모두 거절: 줄마다 사유 → 확인 "2줄 거절"·거절하기 → 줄 전부 REJECTED → "거절"', async () => {
    const user = userEvent.setup();
    const view = renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    await user.click(within(box).getByRole('button', { name: '모두 거절' }));
    expect(submitOf(box)).toBeDisabled(); // 사유가 아직 없다
    const [apple, milk] = decisionLines() as [HTMLElement, HTMLElement];
    await user.type(within(apple).getByRole('textbox', { name: '거절 사유' }), '사진상 파손 흔적 없음');
    await user.type(within(milk).getByRole('textbox', { name: '거절 사유' }), '개봉 흔적');
    await user.click(submitOf(box));
    const dialog = screen.getByRole('dialog', { name: '이 결정을 보낼까요?' });
    expect(within(dialog).getByTestId('exchange-decision-confirm-summary')).toHaveTextContent('2줄 거절');
    expect(dialog).toHaveTextContent('클레임이 거절로 끝나요');
    await user.click(within(dialog).getByRole('button', { name: '거절하기' }));
    expect(await screen.findByTestId('exchange-decision-done')).toBeInTheDocument();
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('거절'));
    expect(await view.mutations('/decisions')[0]!.json()).toEqual({
      lines: [
        { claimLineId: 'CL-EX-1', decision: 'REJECTED', pickupRequired: true, rejectReason: '사진상 파손 흔적 없음' },
        { claimLineId: 'CL-EX-2', decision: 'REJECTED', pickupRequired: true, rejectReason: '개봉 흔적' },
      ],
    });
  });

  it('모두 승인은 거절로 바꾼 줄을 신청 수량 승인으로 되돌린다', async () => {
    const user = userEvent.setup();
    renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    await user.click(within(box).getByRole('button', { name: '모두 거절' }));
    await user.click(within(box).getByRole('button', { name: '모두 승인' }));
    expect(within(box).getByTestId('exchange-decision-summary')).toHaveTextContent('2줄 승인 · 5개');
    expect(submitOf(box)).toBeEnabled();
  });

  it('그만두기를 누르면 보내지 않는다', async () => {
    const user = userEvent.setup();
    const view = renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    await user.click(submitOf(box));
    await user.click(within(screen.getByRole('dialog')).getByRole('button', { name: '그만두기' }));
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument();
    expect(view.mutations('/decisions')).toHaveLength(0);
  });

  it('ACCEPTED 는 성공으로 보이지 않는다(접수만 — 상태 새로 고침 안내)', async () => {
    server.use(http.post('*/api/v1/claims/:claimId/decisions', ({ request }) => HttpResponse.json({ requestId: request.headers.get('Idempotency-Key') ?? '', status: 'ACCEPTED' }, { status: 202 })));
    const user = userEvent.setup();
    renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    await user.click(submitOf(box));
    await user.click(within(screen.getByRole('dialog')).getByRole('button', { name: '보내기' }));
    expect(await screen.findByTestId('exchange-decision-accepted')).toHaveTextContent('아직 반영 전');
    expect(screen.queryByTestId('exchange-decision-done')).not.toBeInTheDocument();
    expect(screen.getByTestId('claim-state')).toHaveTextContent('교환 승인 대기');
  });

  it('다른 사람이 먼저 처리(409 INVALID_STATE)면 안내 — 성공으로 보이지 않음', async () => {
    server.use(
      http.post('*/api/v1/claims/:claimId/decisions', () =>
        HttpResponse.json({ type: 'about:blank', status: 409, code: 'INVALID_STATE', retryable: false }, { status: 409, headers: { 'content-type': 'application/problem+json' } }),
      ),
    );
    const user = userEvent.setup();
    renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    await user.click(submitOf(box));
    await user.click(within(screen.getByRole('dialog')).getByRole('button', { name: '보내기' }));
    expect(await within(box).findByTestId('exchange-decision-rejected')).toHaveTextContent('다른 사람이 먼저 처리');
    expect(screen.queryByTestId('exchange-decision-done')).not.toBeInTheDocument();
  });

  it('서버가 줄 검사로 400(VALIDATION_FAILED)을 주면 줄별 수량·사유를 확인하라고 안내', async () => {
    server.use(
      http.post('*/api/v1/claims/:claimId/decisions', () =>
        HttpResponse.json({ type: 'about:blank', status: 400, code: 'VALIDATION_FAILED', retryable: false }, { status: 400, headers: { 'content-type': 'application/problem+json' } }),
      ),
    );
    const user = userEvent.setup();
    renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    await user.click(submitOf(box));
    await user.click(within(screen.getByRole('dialog')).getByRole('button', { name: '보내기' }));
    expect(await within(box).findByTestId('exchange-decision-rejected')).toHaveTextContent('승인 수량');
  });

  it('교환이 아닌 클레임에는 교환 칸·승인 단추가 없다', async () => {
    renderAt('/claims/CLM-MOCK-RF', as.cs);
    await screen.findByTestId('claim-summary');
    expect(screen.queryByTestId('claim-exchange')).not.toBeInTheDocument();
    expect(screen.queryByTestId('exchange-decision')).not.toBeInTheDocument();
  });
});

describe('클레임 목록 — 교환 승인 대기', () => {
  it('"교환 승인 대기" 바로 가기 → 종류 EXCHANGE·상태 UNDER_REVIEW 로 거르고, 줄 상태는 "교환 승인 대기"', async () => {
    const user = userEvent.setup();
    const view = renderAt('/claims', as.cs);
    await user.click(await screen.findByTestId('claim-exchange-pending'));
    await waitFor(() => expect(screen.getAllByTestId('claim-row')).toHaveLength(1));
    expect(screen.getByTestId('claim-row')).toHaveTextContent('74939007 교환 1');
    expect(screen.getByTestId('claim-row')).toHaveTextContent('교환 승인 대기');
    const list = view.sent.map((r) => new URL(r.url)).filter((u) => u.pathname.endsWith('/views/claims'));
    expect(list.at(-1)!.searchParams.get('type')).toBe('EXCHANGE');
    expect(list.at(-1)!.searchParams.get('state')).toBe('UNDER_REVIEW');
  });
});
