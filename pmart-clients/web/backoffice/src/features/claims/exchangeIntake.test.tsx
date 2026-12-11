// 고객센터 교환 접수(claim 0.17.0~0.20.0, ADR-0087) — 직원 EXCHANGE: 사진(evidence-photos)·교환비·기한 지남(받은 날부터 7일)
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import { API_BASE } from '../../api/client';
import { problem } from '../../mocks/support';
import { as, renderAt } from '../../test/render';
import { server } from '../../test/server';

/** 1x1 PNG(목 서버는 파일 앞부분으로 형식을 본다) */
const PNG = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='), (c) => c.charCodeAt(0));
const photo = (name: string) => new File([PNG], name, { type: 'image/png' });

type Sent = { readonly method: string; readonly url: string; readonly headers: Headers; json: () => Promise<unknown> };
const isPath = (r: Sent, suffix: string) => r.method === 'POST' && new URL(r.url).pathname.endsWith(suffix);
const claimPosts = (sent: readonly Sent[]) => sent.filter((r) => isPath(r, '/claims'));
const photoPosts = (sent: readonly Sent[]) => sent.filter((r) => isPath(r, '/claims/evidence-photos'));

async function fillExchange(user: ReturnType<typeof userEvent.setup>, reason: string) {
  const line = (await screen.findAllByTestId('exchange-intake-line'))[0]!;
  const qty = within(line).getByRole('spinbutton');
  await user.clear(qty);
  await user.type(qty, '1');
  await user.selectOptions(screen.getByLabelText('사유(필수)'), reason);
  await user.click(screen.getByLabelText('주문 내용 대조'));
}

async function addFaultEvidence(user: ReturnType<typeof userEvent.setup>, files: readonly File[]) {
  await user.type(screen.getByLabelText('사유 내용(필수)'), '상자를 열어 보니 사과에 곰팡이가 있어요');
  await user.upload(screen.getByLabelText(/증빙 사진\(필수/), [...files]);
}

const submit = () => screen.getByRole('button', { name: '교환 접수' });

describe('교환 접수(직원)', () => {
  let n = 0;
  beforeEach(() => {
    // 접수 뒤 클레임 상세가 증빙 사진을 blob URL 로 그린다 — jsdom 에는 createObjectURL 이 없다
    vi.stubGlobal('URL', Object.assign(URL, { createObjectURL: vi.fn(() => `blob:mock/${(n += 1)}`), revokeObjectURL: vi.fn() }));
  });
  afterEach(() => vi.unstubAllGlobals());

  it('클레임 목록에 "반품 접수" 옆 "교환 접수" 링크', async () => {
    renderAt('/claims', as.cs);
    expect(await screen.findByTestId('claim-new-exchange')).toHaveAttribute('href', '/exchange-intake');
  });

  it('상품 불량: 사진 2장을 장마다 따로(접수 키에서 만든 키) 올린 뒤 POST /claims(EXCHANGE·CS·evidenceRefs) → 클레임 상세로', async () => {
    const user = userEvent.setup();
    const view = renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '상품 불량');
    expect(screen.getByTestId('exchange-fee-hint')).toHaveTextContent('교환비가 없어요');
    expect(submit()).toBeDisabled(); // 사유 내용·사진 전
    await addFaultEvidence(user, [photo('a.png'), photo('b.png')]);
    expect(screen.getAllByTestId('exchange-photo')).toHaveLength(2);
    expect(screen.getByTestId('exchange-summary-fee')).toHaveTextContent('없음');
    await user.click(submit());

    // 반영(201 Claim) → 상세
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('처리 중'));
    expect(within(screen.getByTestId('claim-exchange')).getByRole('region', { name: '증빙 사진 2장' })).toBeInTheDocument();

    const photos = photoPosts(view.sent);
    expect(photos).toHaveLength(2);
    const claim = claimPosts(view.sent)[0]!;
    const key = claim.headers.get('Idempotency-Key')!;
    expect(key).toBeTruthy();
    expect(claim.headers.get('X-Source-System')).toBe('backoffice-web');
    expect(photos.map((p) => p.headers.get('Idempotency-Key'))).toEqual([`${key}-photo-1`, `${key}-photo-2`]);
    expect(await claim.json()).toEqual({
      orderId: 'ORD-MOCK-1001',
      type: 'EXCHANGE',
      channel: 'CS',
      lines: [{ orderLineId: 'ORD-MOCK-1001-L1', qty: 1 }],
      reason: 'DEFECT',
      reasonDetail: '상자를 열어 보니 사과에 곰팡이가 있어요',
      identityCheck: { method: 'ORDER_DETAILS_MATCH' },
      evidenceRefs: [expect.stringMatching(/^CEP-UP-/), expect.stringMatching(/^CEP-UP-/)],
    });
  });

  it('결과를 모르면(5xx) 성공·실패로 보이지 않고, "같은 요청으로 결과 확인"은 같은 접수 키·같은 사진 키로', async () => {
    server.use(http.post(`${API_BASE}/claims`, () => new HttpResponse(null, { status: 500 }), { once: true }));
    const user = userEvent.setup();
    const view = renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '배송 중 파손');
    await addFaultEvidence(user, [photo('a.png')]);
    await user.click(submit());
    await user.click(await screen.findByRole('button', { name: '같은 요청으로 결과 확인' }));
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('처리 중'));
    const claims = claimPosts(view.sent);
    expect(claims).toHaveLength(2);
    expect(claims[1]!.headers.get('Idempotency-Key')).toBe(claims[0]!.headers.get('Idempotency-Key'));
    const photos = photoPosts(view.sent);
    expect(photos).toHaveLength(2);
    expect(photos[1]!.headers.get('Idempotency-Key')).toBe(photos[0]!.headers.get('Idempotency-Key'));
  });

  it('단순 변심: 사진 칸 없음, 교환비 안내 → 사진 없이 접수 → 상세 "교환비 결제 대기"', async () => {
    const user = userEvent.setup();
    const view = renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '단순 변심');
    expect(screen.getByTestId('exchange-fee-hint')).toHaveTextContent('교환비 9,000원');
    expect(screen.getByTestId('exchange-summary-fee')).toHaveTextContent('고객이 앱에서 결제');
    expect(screen.queryByTestId('exchange-photos')).not.toBeInTheDocument();
    await user.type(screen.getByLabelText('회수 요청사항(선택, 50자)'), '문 앞에 둘게요');
    await user.click(submit());
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('교환비 결제 대기'));
    expect(photoPosts(view.sent)).toHaveLength(0);
    expect(await claimPosts(view.sent)[0]!.json()).toEqual({
      orderId: 'ORD-MOCK-1001',
      type: 'EXCHANGE',
      channel: 'CS',
      lines: [{ orderLineId: 'ORD-MOCK-1001-L1', qty: 1 }],
      reason: 'CHANGE_OF_MIND',
      identityCheck: { method: 'ORDER_DETAILS_MATCH' },
      pickupNote: '문 앞에 둘게요',
    });
  });

  it('422 CLAIM_WINDOW_EXPIRED: 품목별 안내 + 받은 날부터 7일 안내 — 성공으로 보이지 않고, 기한 넘기는 칸은 없다(0.20.0)', async () => {
    server.use(
      http.post(
        `${API_BASE}/claims`,
        () => problem(422, 'CLAIM_WINDOW_EXPIRED', [{ field: 'lines[ORD-MOCK-1001-L1]', reason: 'GENERAL_7D — 받은 시각 2026-12-01T05:00:00Z, 기한 2026-12-08T14:59:59Z' }]),
        { once: true },
      ),
    );
    const user = userEvent.setup();
    const view = renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '상품 불량');
    expect(screen.queryByRole('checkbox', { name: /늦게 알았어요/ })).not.toBeInTheDocument();
    await addFaultEvidence(user, [photo('a.png')]);
    await user.click(submit());

    const box = await screen.findByTestId('exchange-window-expired');
    expect(within(box).getByTestId('exchange-window-expired-line')).toHaveTextContent('사과 1.5kg — GENERAL_7D');
    expect(box).toHaveTextContent('받은 날부터 7일');
    expect(screen.queryByTestId('claim-state')).not.toBeInTheDocument(); // 성공으로 보이지 않음
    expect(await claimPosts(view.sent)[0]!.json()).not.toHaveProperty('lateDiscovery');
  });

  it('1+1 줄은 묶음 단위가 아니면 보낼 수 없다', async () => {
    const user = userEvent.setup();
    renderAt('/exchange-intake?orderId=ORD-MOCK-1007', as.cs);
    const milk = (await screen.findAllByTestId('exchange-intake-line'))[1]!;
    expect(within(milk).getByTestId('exchange-intake-bundle')).toHaveTextContent('2개 묶음');
    const qty = within(milk).getByRole('spinbutton');
    await user.clear(qty);
    await user.type(qty, '1');
    expect(screen.getByTestId('exchange-intake-bundle-error')).toHaveTextContent('2개 단위');
  });

  it('주문 상세에 "이 주문 교환 접수" 링크', async () => {
    renderAt('/orders/ORD-MOCK-1001', as.cs);
    expect(await screen.findByRole('link', { name: '이 주문 교환 접수' })).toHaveAttribute('href', '/exchange-intake?orderId=ORD-MOCK-1001');
  });
});

describe('교환 상세', () => {
  it('상품 불량(상온·교환비 없음) 접수 → 상세에 회수 요청', async () => {
    const user = userEvent.setup();
    renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '상품 불량');
    await addFaultEvidence(user, [photo('a.png')]);
    await user.click(submit());
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('처리 중'));
    expect(screen.getByTestId('exchange-pickup-state')).toHaveTextContent('회수 요청');
  });
});
