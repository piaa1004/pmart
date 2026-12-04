// 전화·채팅 접수(case 0.12.0) — 상담원이 받은 고객 연락 기록
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { describe, expect, it } from 'vitest';

import { API_BASE } from '../../api/client';
import { server } from '../../test/server';
import { as, renderAt } from '../../test/render';

const fill = async (o: { channel?: string; customer?: string; order?: string; method?: string; relation?: string; summary?: string; note?: string }) => {
  if (o.channel) await userEvent.click(await screen.findByRole('radio', { name: o.channel }));
  if (o.customer) await userEvent.type(screen.getByLabelText('고객'), o.customer);
  if (o.order) await userEvent.type(screen.getByLabelText('주문 번호(선택)'), o.order);
  if (o.method) await userEvent.click(screen.getByRole('radio', { name: o.method }));
  if (o.note) await userEvent.type(screen.getByLabelText('어떻게 확인했는지(필수, 200자)'), o.note);
  if (o.relation) await userEvent.click(screen.getByRole('radio', { name: o.relation }));
  await userEvent.selectOptions(screen.getByLabelText('분류'), '배송');
  if (o.summary) await userEvent.type(screen.getByLabelText('내용'), o.summary);
};

describe('전화·채팅 접수', () => {
  it('전화 + 주문 내용 대조로 남기면 상담원 문의가 생기고, 문의 목록에 "상담원 접수 · 전화"', async () => {
    const view = renderAt('/cs-intakes/new', as.cs);
    await fill({ channel: '전화', customer: 'CUS-1001', order: 'ORD-MOCK-1001', method: '주문 내용 대조', relation: '본인', summary: '배송이 늦는다는 전화' });
    await userEvent.click(screen.getByRole('button', { name: '접수 남기기' }));
    const saved = await screen.findByTestId('cs-intake-saved');
    expect(saved).toHaveTextContent('상담원 문의가 새로 생겼어요');

    const sent = view.mutations('/cs-intakes');
    expect(sent).toHaveLength(1);
    expect(sent[0]!.headers.get('Idempotency-Key')).toBeTruthy();
    expect(sent[0]!.headers.get('X-Source-System')).toBeTruthy();
    expect(await sent[0]!.json()).toEqual({
      channel: 'PHONE',
      category: 'DELIVERY',
      customerRef: 'CUS-1001',
      subjectRef: 'ORD-MOCK-1001',
      summary: '배송이 늦는다는 전화',
      identityCheck: { method: 'ORDER_DETAILS_MATCH' },
      callerRelation: 'SELF',
    });

    await userEvent.click(within(saved).getByRole('link', { name: /^문의 / }));
    expect(await screen.findByText('상담원이 남긴 문의예요', { exact: false })).toBeInTheDocument();
    expect(await screen.findAllByTestId('cs-intake-row')).toHaveLength(1);
    expect(screen.getByText(/고객에게 가지 않는 기록용 답변이에요/)).toBeInTheDocument();
  });

  it('고객번호(6자리)를 넣으면 고객을 찾아 확인하고, 고객 계정 ID 로 보낸다 — 없는 번호면 보내지 못한다', async () => {
    const view = renderAt('/cs-intakes/new', as.cs);
    await fill({ channel: '전화', customer: '999999', order: 'ORD-MOCK-1001', method: '주문 내용 대조', relation: '본인', summary: '배송 문의' });
    expect(await screen.findByTestId('intake-customer-status')).toHaveAttribute('data-state', 'notFound');
    expect(screen.getByRole('button', { name: '접수 남기기' })).toBeDisabled();
    const box = screen.getByLabelText('고객');
    await userEvent.clear(box);
    await userEvent.type(box, '482913');
    await waitFor(() => expect(screen.getByTestId('intake-customer-status')).toHaveTextContent('김*객 · 482913 고객으로 남겨요'));
    await userEvent.click(screen.getByRole('button', { name: '접수 남기기' }));
    await screen.findByTestId('cs-intake-saved');
    expect(((await view.mutations('/cs-intakes')[0]!.json()) as { customerRef?: string }).customerRef).toBe('CUS-1001');
  });

  it('0 으로 시작하는 6자리는 고객번호가 아니라 조회하지 않고 "없어요"(계약 ^[1-9][0-9]{5}$)', async () => {
    const view = renderAt('/cs-intakes/new', as.cs);
    await fill({ customer: '012345' });
    expect(await screen.findByTestId('intake-customer-status')).toHaveAttribute('data-state', 'notFound');
    expect(view.sent.some((r) => new URL(r.url).pathname.endsWith('/views/customer-search'))).toBe(false);
  });

  it('본인 확인 규칙 — 전화면 앱 로그인 채팅을 못 고르고, 주문 대조는 주문 번호·기타는 메모가 있어야 보낸다', async () => {
    renderAt('/cs-intakes/new', as.cs);
    await fill({ channel: '전화', customer: 'CUS-1001', relation: '본인', summary: '문의' });
    expect(screen.getByRole('radio', { name: '앱 로그인 채팅' })).toBeDisabled();
    const send = screen.getByRole('button', { name: '접수 남기기' });

    await userEvent.click(screen.getByRole('radio', { name: '주문 내용 대조' }));
    expect(screen.getByTestId('cs-intake-missing')).toHaveTextContent('주문 내용 대조에는 주문 번호가 필요해요.');
    expect(send).toBeDisabled();

    await userEvent.click(screen.getByRole('radio', { name: '기타' }));
    expect(screen.getByTestId('cs-intake-missing')).toHaveTextContent('기타는 어떻게 확인했는지 적어야 해요.');
    expect(send).toBeDisabled();
    await userEvent.type(screen.getByLabelText('어떻게 확인했는지(필수, 200자)'), '가입 이메일 확인');
    expect(send).toBeEnabled();

    await userEvent.click(screen.getByRole('radio', { name: '채팅' }));
    expect(screen.getByRole('radio', { name: '앱 로그인 채팅' })).toBeEnabled();
  });

  it('대리를 고르면 취소·환불 경고, 남긴 문의 상세에도 대리 경고', async () => {
    renderAt('/cs-intakes/new', as.cs);
    await fill({ channel: '채팅', customer: 'CUS-1001', method: '앱 로그인 채팅', relation: '대리(가족 등)', summary: '어머니 대신 문의' });
    expect(screen.getByTestId('cs-intake-proxy-warning')).toHaveTextContent('본인 확인 전 취소·환불 금지');
    await userEvent.click(screen.getByRole('button', { name: '접수 남기기' }));
    await userEvent.click(within(await screen.findByTestId('cs-intake-saved')).getByRole('link', { name: /^문의 / }));
    expect(await screen.findByTestId('inquiry-proxy-warning')).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: '문의 목록' })); // 제목 왼쪽 ‹ 단추(2026-11-25 화면 기준)
    const row = (await screen.findAllByTestId('inquiry-row'))[0]!;
    expect(row).toHaveTextContent('상담원 접수 · 채팅');
    expect(row).toHaveTextContent('대리');
  });

  it('다른 고객의 주문이면 422 CUSTOMER_ORDER_MISMATCH 문구', async () => {
    renderAt('/cs-intakes/new', as.cs);
    await fill({ channel: '전화', customer: 'CUS-2000', order: 'ORD-MOCK-1001', method: '주문 내용 대조', relation: '본인', summary: '배송 문의' });
    await userEvent.click(screen.getByRole('button', { name: '접수 남기기' }));
    expect(await screen.findByText(/그 고객의 주문이 아니에요/)).toBeInTheDocument();
  });

  it('접수 건 상세에서 "이 건으로 고객 연락 남기기" → 연결 접수, 상세 연락 기록에 보인다', async () => {
    const view = renderAt('/cases/CASE-MOCK-1', as.cs);
    await userEvent.click(await screen.findByRole('link', { name: '이 건으로 고객 연락 남기기' }));
    // 칸에는 원문 ID 대신 접수 번호(2026-12-02 — 보내는 값은 CASE-MOCK-1 그대로)
    await waitFor(async () => expect(await screen.findByLabelText('기존 접수 건에 연결(선택)')).toHaveValue('C-1119-0001'));
    await fill({ channel: '메일', customer: 'CUS-1001', method: '기타', note: '가입 메일 주소로 회신', relation: '본인', summary: '추가 문의 메일' });
    await userEvent.click(screen.getByRole('button', { name: '접수 남기기' }));
    const saved = await screen.findByTestId('cs-intake-saved');
    expect(saved).toHaveTextContent('기존 건에 연결했어요');
    expect(within(saved).queryByRole('link', { name: /^문의 / })).not.toBeInTheDocument();
    expect(await view.mutations('/cs-intakes')[0]!.json()).toMatchObject({ linkCaseId: 'CASE-MOCK-1', identityCheck: { method: 'OTHER', note: '가입 메일 주소로 회신' } });

    await userEvent.click(within(saved).getByRole('link', { name: '접수 건 C-1119-0001' }));
    const log = await screen.findByRole('region', { name: '이 건의 연락 기록' });
    const row = await within(log).findByTestId('cs-intake-row');
    expect(row).toHaveTextContent('메일');
    expect(row).toHaveTextContent('추가 문의 메일');
  });

  it('고객 문의에서 넘어와 문의 건에 이으면: 상담원이 못 여는 사건 칸(404)은 빼고 "문의로" 링크(사용자 2026-12-02 "번호 확인 불가")', async () => {
    server.use(
      http.get(`${API_BASE}/cases/:caseId`, () =>
        HttpResponse.json({ type: 'about:blank', title: 'x', status: 404, code: 'NOT_FOUND' }, { status: 404, headers: { 'content-type': 'application/problem+json' } }),
      ),
    );
    renderAt('/cs-intakes/new?linkCaseId=CASE-MOCK-1&fromInquiry=INQ-MOCK-7&customerRef=CUS-1001', as.cs);
    await fill({ channel: '전화', method: '기타', note: '가입 이메일 확인', relation: '본인', summary: '추가 문의 전화' });
    await userEvent.click(screen.getByRole('button', { name: '접수 남기기' }));
    const saved = await screen.findByTestId('cs-intake-saved');
    expect(saved).toHaveTextContent('기존 건에 연결했어요');
    expect(within(saved).getByTestId('cs-intake-back-inquiry')).toHaveAttribute('href', '/inquiries/INQ-MOCK-7');
    await waitFor(() => expect(within(saved).queryByTestId('cs-intake-case-link')).not.toBeInTheDocument());
    expect(saved).not.toHaveTextContent('번호 확인 불가');
  });

  it('문의에서 원문 ID(CUS-…·ORD-…)로 넘어오면 칸에는 고객번호·주문번호로 보이고, 보내는 값은 원문 ID 그대로(2026-12-02)', async () => {
    server.use(
      http.get(`${API_BASE}/cases/:caseId`, () =>
        HttpResponse.json({ type: 'about:blank', title: 'x', status: 404, code: 'NOT_FOUND' }, { status: 404, headers: { 'content-type': 'application/problem+json' } }),
      ),
    );
    const view = renderAt('/cs-intakes/new?linkCaseId=CASE-MOCK-3&fromInquiry=INQ-MOCK-3&customerRef=CUS-1001&subjectRef=ORD-MOCK-1001', as.cs);
    await waitFor(() => expect(screen.getByLabelText('고객')).toHaveValue('482913'));
    // 연결 접수 건: 문의 건은 접수 번호가 없고 상담원은 사건을 못 연다 — 그 문의 번호로 보인다
    await waitFor(() => expect(screen.getByLabelText(/연결/)).toHaveValue('Q-1119-0003'));
    await waitFor(() => expect(screen.getByLabelText('주문 번호(선택)')).toHaveValue('74939001'));
    expect(screen.getByTestId('intake-customer-status')).toHaveTextContent('김*객 · 482913 고객으로 남겨요');
    // 고객 찾기는 그 고객번호를 넣어 연다(사용자 2026-12-02)
    expect(screen.getByTestId('intake-find-customer')).toHaveAttribute('href', '/customers?customerNumber=482913');
    await fill({ channel: '전화', method: '기타', note: '가입 이메일 확인', relation: '본인', summary: '추가 문의 전화' });
    await userEvent.click(screen.getByRole('button', { name: '접수 남기기' }));
    await screen.findByTestId('cs-intake-saved');
    expect(await view.mutations('/cs-intakes')[0]!.json()).toMatchObject({ customerRef: 'CUS-1001', subjectRef: 'ORD-MOCK-1001', linkCaseId: 'CASE-MOCK-3' });
  });

  it('사건 번호를 못 읽은 이유가 장애(503)면 칸은 두고 "번호 확인 불가"(못 봄과 구분)', async () => {
    server.use(
      http.get(`${API_BASE}/cases/:caseId`, () =>
        HttpResponse.json({ type: 'about:blank', title: 'x', status: 503, code: 'DEPENDENCY_UNAVAILABLE' }, { status: 503, headers: { 'content-type': 'application/problem+json' } }),
      ),
    );
    renderAt('/cs-intakes/new?linkCaseId=CASE-MOCK-1&customerRef=CUS-1001', as.cs);
    await fill({ channel: '전화', method: '기타', note: '가입 이메일 확인', relation: '본인', summary: '추가 문의 전화' });
    await userEvent.click(screen.getByRole('button', { name: '접수 남기기' }));
    const saved = await screen.findByTestId('cs-intake-saved');
    await waitFor(() => expect(within(saved).getByTestId('cs-intake-case-link')).toHaveTextContent('번호 확인 불가'), { timeout: 5000 });
    expect(within(saved).queryByTestId('cs-intake-back-inquiry')).not.toBeInTheDocument();
  });

  it('라이더 운영에게는 연락 기록을 묻지 않는다(서버 403 역할)', async () => {
    const view = renderAt('/cases/CASE-MOCK-1', as.riderOps);
    await screen.findByRole('tab', { name: '메모' }); // 기록 탭(2026-11-18)이 그려질 때까지
    expect(screen.queryByRole('tab', { name: '고객 연락 기록' })).not.toBeInTheDocument(); // 볼 수 없는 역할엔 탭도 없다
    expect(screen.queryByRole('region', { name: '이 건의 연락 기록' })).not.toBeInTheDocument();
    expect(view.sent.some((r) => new URL(r.url).pathname.endsWith('/cs-intakes'))).toBe(false);
  });

  it('연락 기록 조회 실패는 "남긴 연락이 없어요"로 보이지 않는다', async () => {
    server.use(
      http.get(`${API_BASE}/cs-intakes`, () =>
        HttpResponse.json({ type: 'about:blank', title: 'x', status: 503, code: 'DEPENDENCY_UNAVAILABLE' }, { status: 503, headers: { 'content-type': 'application/problem+json' } }),
      ),
    );
    renderAt('/cases/CASE-MOCK-1', as.cs);
    const log = await screen.findByRole('region', { name: '이 건의 연락 기록' });
    await waitFor(() => expect(within(log).getByRole('button', { name: /다시/ })).toBeInTheDocument());
    expect(within(log).queryByText('남긴 연락이 없어요.')).not.toBeInTheDocument();
  });
});
