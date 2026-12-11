// 교환 승인(claim 0.17.0, 백엔드 ADR-0087 결정 3) — 냉장·냉동 교환은 상담원이 사진·사유를 보고 승인/거절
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

  it('교환 승인: 확인 상자 → POST decisions(줄 전부 APPROVED, 멱등키·X-Expected-Version) → APPLIED 뒤 상태를 다시 읽어 "처리 중"', async () => {
    const user = userEvent.setup();
    const view = renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    await user.click(within(box).getByRole('button', { name: '교환 승인' }));
    const dialog = screen.getByRole('dialog', { name: '이 교환을 승인할까요?' });
    expect(view.mutations('/decisions')).toHaveLength(0); // 확인 전에는 보내지 않는다
    await user.click(within(dialog).getByRole('button', { name: '승인하기' }));
    expect(await screen.findByTestId('exchange-decision-done')).toHaveTextContent('반영됐어요');
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('처리 중'));
    expect(screen.getByTestId('exchange-decision-done')).toHaveTextContent('처리 중');
    const post = view.mutations('/decisions')[0]!;
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
    expect(post.headers.get('X-Source-System')).toBe('backoffice-web');
    expect(post.headers.get('X-Expected-Version')).toBe('2');
    expect(await post.json()).toEqual({ lines: [{ claimLineId: 'CL-EX-1', decision: 'APPROVED', pickupRequired: true }] });
    // 보낸 뒤에는 다시 누를 수 없다
    expect(within(box).getByRole('button', { name: '교환 승인' })).toBeDisabled();
  });

  it('교환 거절: 사유가 있어야 누를 수 있고, 확인 뒤 줄 전부 REJECTED + rejectReason → "거절"', async () => {
    const user = userEvent.setup();
    const view = renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    const reject = within(box).getByRole('button', { name: '교환 거절' });
    expect(reject).toBeDisabled();
    await user.type(within(box).getByLabelText('거절 사유(거절할 때 필수, 500자)'), '사진상 파손 흔적 없음');
    await user.click(reject);
    const dialog = screen.getByRole('dialog', { name: '이 교환을 거절할까요?' });
    expect(dialog).toHaveTextContent('사진상 파손 흔적 없음');
    await user.click(within(dialog).getByRole('button', { name: '거절하기' }));
    expect(await screen.findByTestId('exchange-decision-done')).toBeInTheDocument();
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('거절'));
    expect(await view.mutations('/decisions')[0]!.json()).toEqual({ lines: [{ claimLineId: 'CL-EX-1', decision: 'REJECTED', pickupRequired: true, rejectReason: '사진상 파손 흔적 없음' }] });
  });

  it('그만두기를 누르면 보내지 않는다', async () => {
    const user = userEvent.setup();
    const view = renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    await user.click(within(box).getByRole('button', { name: '교환 승인' }));
    await user.click(within(screen.getByRole('dialog')).getByRole('button', { name: '그만두기' }));
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument();
    expect(view.mutations('/decisions')).toHaveLength(0);
  });

  it('ACCEPTED 는 성공으로 보이지 않는다(접수만 — 상태 새로 고침 안내)', async () => {
    server.use(http.post('*/api/v1/claims/:claimId/decisions', ({ request }) => HttpResponse.json({ requestId: request.headers.get('Idempotency-Key') ?? '', status: 'ACCEPTED' }, { status: 202 })));
    const user = userEvent.setup();
    renderAt('/claims/CLM-MOCK-EX', as.cs);
    const box = await screen.findByTestId('exchange-decision');
    await user.click(within(box).getByRole('button', { name: '교환 승인' }));
    await user.click(within(screen.getByRole('dialog')).getByRole('button', { name: '승인하기' }));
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
    await user.click(within(box).getByRole('button', { name: '교환 승인' }));
    await user.click(within(screen.getByRole('dialog')).getByRole('button', { name: '승인하기' }));
    expect(await within(box).findByTestId('exchange-decision-rejected')).toHaveTextContent('다른 사람이 먼저 처리');
    expect(screen.queryByTestId('exchange-decision-done')).not.toBeInTheDocument();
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
