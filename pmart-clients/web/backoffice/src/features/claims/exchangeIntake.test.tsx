// 고객센터 교환 접수(claim 0.17.0~0.19.0, ADR-0087) — 직원 EXCHANGE: 사진(evidence-photos)·교환비·안 날부터 30일(lateDiscovery)·기한 지남
import { fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import { API_BASE } from '../../api/client';
import { problem } from '../../mocks/support';
import { seoulToday } from '../../shared/ops';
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

  it('단순 변심: 사진·안 날 칸 없음, 교환비 안내 → 사진 없이 접수 → 상세 "교환비 결제 대기"', async () => {
    const user = userEvent.setup();
    const view = renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '단순 변심');
    expect(screen.getByTestId('exchange-fee-hint')).toHaveTextContent('교환비 9,000원');
    expect(screen.getByTestId('exchange-summary-fee')).toHaveTextContent('고객이 앱에서 결제');
    expect(screen.queryByTestId('exchange-photos')).not.toBeInTheDocument();
    expect(screen.queryByTestId('exchange-late')).not.toBeInTheDocument();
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

  it('"하자를 늦게 알았어요"는 회사 잘못 기한 사유에만 — 고객 사유·기타로 바꾸면 숨고 보내지 않는다', async () => {
    const user = userEvent.setup();
    const view = renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '다른 상품');
    await user.click(within(screen.getByTestId('exchange-late')).getByRole('checkbox', { name: /하자를 늦게 알았어요/ }));
    fireEvent.change(screen.getByLabelText('안 날(필수)'), { target: { value: seoulToday() } });
    await user.type(screen.getByLabelText('늦게 안 근거(필수, 500자)'), '고객이 상자를 늦게 열었다고 함');
    for (const r of ['단순 변심', '주소 오류', '기타']) {
      await user.selectOptions(screen.getByLabelText('사유(필수)'), r);
      expect(screen.queryByTestId('exchange-late')).not.toBeInTheDocument();
    }
    await user.selectOptions(screen.getByLabelText('사유(필수)'), '단순 변심');
    await user.click(submit());
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('교환비 결제 대기'));
    expect(await claimPosts(view.sent)[0]!.json()).not.toHaveProperty('lateDiscovery');
  });

  it('422 CLAIM_WINDOW_EXPIRED: 품목별 안내 + "안 날 적기" → 안 날·근거를 적어 다시 접수(lateDiscovery {discoveredAt, note})', async () => {
    server.use(
      http.post(
        `${API_BASE}/claims`,
        () => problem(422, 'CLAIM_WINDOW_EXPIRED', [{ field: 'lines[ORD-MOCK-1001-L1]', reason: 'DEFECT_3M — 받은 시각 2026-08-01T05:00:00Z, 기한 2026-11-01T14:59:59Z' }]),
        { once: true },
      ),
    );
    const user = userEvent.setup();
    const view = renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '상품 불량');
    await addFaultEvidence(user, [photo('a.png')]);
    await user.click(submit());

    const box = await screen.findByTestId('exchange-window-expired');
    expect(within(box).getByTestId('exchange-window-expired-line')).toHaveTextContent('사과 1.5kg — DEFECT_3M');
    expect(screen.queryByTestId('claim-state')).not.toBeInTheDocument(); // 성공으로 보이지 않음
    await user.click(within(box).getByRole('button', { name: '안 날 적기' }));
    expect(screen.getByRole('checkbox', { name: /하자를 늦게 알았어요/ })).toBeChecked();
    expect(submit()).toBeDisabled(); // 안 날·근거 전
    const date = screen.getByLabelText('안 날(필수)');
    expect(date).toHaveAttribute('max', seoulToday());
    fireEvent.change(date, { target: { value: seoulToday() } });
    await user.type(screen.getByLabelText('늦게 안 근거(필수, 500자)'), '12월에 처음 상자를 열어 곰팡이 확인(상담 기록)');
    expect(screen.getByTestId('exchange-summary-late')).toHaveTextContent(`안 날 ${seoulToday()}`);
    await user.click(submit());
    await waitFor(() => expect(screen.getByTestId('claim-state')).toHaveTextContent('처리 중'));

    const claims = claimPosts(view.sent);
    expect(claims).toHaveLength(2);
    expect(claims[1]!.headers.get('Idempotency-Key')).not.toBe(claims[0]!.headers.get('Idempotency-Key')); // 새로 누름 = 새 키
    expect(await claims[1]!.json()).toMatchObject({
      type: 'EXCHANGE',
      reason: 'DEFECT',
      lateDiscovery: { discoveredAt: seoulToday(), note: '12월에 처음 상자를 열어 곰팡이 확인(상담 기록)' },
    });
  });

  it('고객 사유가 기한 지남이면 안 날 칸 대신 사유 안내', async () => {
    server.use(http.post(`${API_BASE}/claims`, () => problem(422, 'CLAIM_WINDOW_EXPIRED', [{ field: 'lines[ORD-MOCK-1001-L1]', reason: 'GENERAL_7D — 받은 시각 …' }]), { once: true }));
    const user = userEvent.setup();
    renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '단순 변심');
    await user.click(submit());
    const box = await screen.findByTestId('exchange-window-expired');
    expect(box).toHaveTextContent('받은 뒤 7일');
    expect(within(box).queryByRole('button', { name: '안 날 적기' })).not.toBeInTheDocument();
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

describe('교환 상세 — 안 날부터 30일로 받은 교환', () => {
  it('reshipment.lateDiscovery(안 날·근거·접수 직원)를 보인다', async () => {
    server.use(
      http.get(`${API_BASE}/claims/CLM-MOCK-LATE`, () =>
        HttpResponse.json({
          claimId: 'CLM-MOCK-LATE',
          claimSeq: 1,
          orderId: 'ORD-MOCK-1001',
          type: 'EXCHANGE',
          state: 'IN_PROGRESS',
          channel: 'CS',
          reason: 'DEFECT',
          reasonDetail: '곰팡이',
          openedAt: new Date().toISOString(),
          version: 1,
          reshipment: { state: 'APPROVED', approvalRequired: false, lateDiscovery: { discoveredAt: '2026-12-03', note: '12월 3일에 처음 열어 봄(상담 기록)', recordedBy: 'op-cs-1' } },
          lines: [{ claimLineId: 'CL-LATE-1', orderLineId: 'ORD-MOCK-1001-L1', sku: 'E-00000001', productName: '사과 1.5kg', requestedQty: 1, decision: 'PENDING', windowRule: 'DEFECT_AWARE_30D', windowDeadline: '2027-01-02T14:59:59.999Z' }],
        }),
      ),
    );
    renderAt('/claims/CLM-MOCK-LATE', as.cs);
    const late = await screen.findByTestId('exchange-late-discovery');
    expect(within(late).getByTestId('exchange-late-date')).toHaveTextContent('2026-12-03');
    expect(within(late).getByTestId('exchange-late-note')).toHaveTextContent('12월 3일에 처음 열어 봄');
    expect(await within(late).findByText(/최상담/)).toBeInTheDocument();
    expect(within(late).getByTestId('exchange-late-hint')).toHaveTextContent('3개월이 지났지만');
  });

  it('3개월 안에 받은 교환에 적은 안 날은 기록으로만 — 30일 규칙 문구가 아니다', async () => {
    const user = userEvent.setup();
    renderAt('/exchange-intake?orderId=ORD-MOCK-1001', as.cs);
    await fillExchange(user, '상품 불량');
    await addFaultEvidence(user, [photo('a.png')]);
    await user.click(within(screen.getByTestId('exchange-late')).getByRole('checkbox', { name: /하자를 늦게 알았어요/ }));
    fireEvent.change(screen.getByLabelText('안 날(필수)'), { target: { value: seoulToday() } });
    await user.type(screen.getByLabelText('늦게 안 근거(필수, 500자)'), '상담 기록');
    await user.click(submit());
    const late = await screen.findByTestId('exchange-late-discovery');
    expect(within(late).getByTestId('exchange-late-hint')).toHaveTextContent('기록으로만');
    expect(screen.getByTestId('exchange-pickup-state')).toHaveTextContent('회수 요청'); // 상온·교환비 없음 = 접수와 함께 회수 요청
  });

  it('lateDiscovery 가 없으면(null) 칸이 없다', async () => {
    renderAt('/claims/CLM-MOCK-EX', as.cs);
    await screen.findByTestId('claim-exchange');
    expect(screen.queryByTestId('exchange-late-discovery')).not.toBeInTheDocument();
  });
});
