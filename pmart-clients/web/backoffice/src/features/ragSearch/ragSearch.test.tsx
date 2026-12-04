// 문서 질문(rag-query 0.4.0) — 목 서버. 실서버 확인은 아니다.
import { screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { afterEach, describe, expect, it } from 'vitest';

import { API_BASE } from '../../api/client';
import { as, renderAt } from '../../test/render';
import { server } from '../../test/server';

let view: ReturnType<typeof renderAt> | undefined;
afterEach(() => view?.stop());

async function ask(question: string) {
  view = renderAt('/rag-search', as.cs);
  const user = userEvent.setup();
  await user.type(await screen.findByRole('textbox', { name: '질문' }), question);
  await user.click(screen.getByRole('button', { name: '질문하기' }));
  return view;
}

describe('문서 질문', () => {
  it('답은 참고용 표시·근거와 함께 보이고, 계약 본문·헤더로 보낸다', async () => {
    const v = await ask('반품 기한은?');
    expect(await screen.findByTestId('rag-answer')).toHaveTextContent('참고용 — 근거를 확인하세요');
    const cards = screen.getAllByTestId('rag-evidence');
    expect(cards).toHaveLength(2);
    expect(cards[0]).toHaveTextContent('목 문서 1 > 반품 접수 기한');
    expect(cards[0]).toHaveTextContent('목 근거 본문 1');
    expect(screen.getAllByRole('table')).toHaveLength(2); // 본문의 마크다운 표
    const [sent] = v.mutations('/rag-searches');
    expect(sent?.headers.get('Idempotency-Key')).toBeTruthy();
    expect(sent?.headers.get('X-Source-System')).toBe('backoffice-web');
    expect(await sent?.json()).toEqual({ question: '반품 기한은?' });
  });

  it('근거 묶음은 처음엔 늘 접혀 있고 머리줄을 누르면 펴고 다시 접는다(사용자 2026-12-02 "무조건 접어서")', async () => {
    await ask('반품 기한은?');
    const section = await screen.findByTestId('rag-evidence-section');
    expect(section).not.toHaveAttribute('open');
    expect(section).toHaveTextContent('펼치기');
    const user = userEvent.setup();
    await user.click(screen.getByText('근거 2건'));
    expect(section).toHaveAttribute('open');
    expect(section).toHaveTextContent('접기');
    await user.click(screen.getByText('근거 2건'));
    expect(section).not.toHaveAttribute('open');
  });

  it('답이 없으면 근거만 보인다', async () => {
    await ask('근거만 주세요');
    expect(await screen.findAllByTestId('rag-evidence')).toHaveLength(2);
    expect(screen.queryByTestId('rag-answer')).not.toBeInTheDocument();
  });

  it('NO_ANSWER 면 찾지 못했다고 알린다', async () => {
    await ask('없는 이야기');
    expect(await screen.findByText('관련 문서를 찾지 못했습니다')).toBeInTheDocument();
    expect(screen.queryByTestId('rag-evidence')).not.toBeInTheDocument();
  });

  it('주문 답(ORDER)은 서버 문장과 주문 카드로 보인다', async () => {
    await ask('주문 12345678 어디쯤이에요?');
    const answer = await screen.findByTestId('rag-order-answer');
    expect(answer).toHaveTextContent('주문번호 12345678(목 라면 외 1건): 배송 중');
    const [card] = screen.getAllByTestId('rag-order');
    expect(card).toHaveTextContent('주문번호 12345678');
    expect(card).toHaveTextContent('배송 중');
    expect(card).toHaveTextContent('목 라면 외 1건');
    expect(card).toHaveTextContent('15,800');
    expect(screen.queryByText('관련 문서를 찾지 못했습니다')).not.toBeInTheDocument();
    expect(screen.queryByText('참고용 — 근거를 확인하세요')).not.toBeInTheDocument();
  });

  it('찾은 주문이 없으면 서버 문장 그대로, 카드는 없다', async () => {
    await ask('00000000 주문');
    expect(await screen.findByTestId('rag-order-answer')).toHaveTextContent('찾은 주문이 없어요');
    expect(screen.queryByTestId('rag-order')).not.toBeInTheDocument();
    expect(screen.queryByText('관련 문서를 찾지 못했습니다')).not.toBeInTheDocument();
  });

  it('주문 조회 불가면 서버 문장과 다시 시도 안내', async () => {
    await ask('99999999 주문');
    expect(await screen.findByTestId('rag-order-answer')).toHaveTextContent('주문 정보를 지금 가져오지 못했어요');
    expect(screen.getByRole('alert')).toHaveTextContent('잠시 뒤 다시 질문해 주세요');
    expect(screen.queryByTestId('rag-order')).not.toBeInTheDocument();
  });

  it('클레임 진행(0.17.1): 주문번호 + "환불 진행 상황" → 서버 문장과 클레임 카드, 주문 조회 불가 경고는 없다', async () => {
    await ask('28767701 환불 진행 상황 알려줘');
    expect(await screen.findByTestId('rag-order-answer')).toHaveTextContent('주문번호 28767701: 취소 1건 — 완료, 환불 완료.');
    const card = screen.getByTestId('rag-claim');
    for (const t of ['취소', '주문번호 28767701', '완료', '목 라면 외 1건', '환불 완료']) expect(card).toHaveTextContent(t);
    expect(screen.getByText('취소·반품·교환 1건')).toBeInTheDocument();
    expect(screen.queryByText('회수 기한')).not.toBeInTheDocument(); // 기한 없는 취소
    expect(screen.queryByRole('alert')).not.toBeInTheDocument();
    expect(screen.queryByTestId('rag-order')).not.toBeInTheDocument();
  });

  it('클레임 0건은 서버 문장만(카드·경고 없음)', async () => {
    await ask('00000000 반품 어떻게 됐어');
    expect(await screen.findByTestId('rag-order-answer')).toHaveTextContent('접수된 취소·반품·교환이 없어요');
    expect(screen.queryByTestId('rag-claim')).not.toBeInTheDocument();
    expect(screen.queryByRole('alert')).not.toBeInTheDocument();
  });

  it('클레임 조회 불가는 클레임 조회 불가 안내', async () => {
    await ask('88888888 환불 언제 돼요');
    expect(await screen.findByRole('alert')).toHaveTextContent('취소·반품·교환 진행을 조회하지 못했어요');
    expect(screen.queryByTestId('rag-claim')).not.toBeInTheDocument();
  });

  it('근거가 비면 답이 와도 보이지 않는다', async () => {
    server.use(
      http.post(`${API_BASE}/rag-searches`, () =>
        HttpResponse.json({ exit: 'HYBRID', answer: '근거 없는 답', evidence: [], decision: {}, embeddingCalls: 1, millis: {} }),
      ),
    );
    await ask('아무 질문');
    expect(await screen.findByText('관련 문서를 찾지 못했습니다')).toBeInTheDocument();
    expect(screen.queryByText('근거 없는 답')).not.toBeInTheDocument();
  });
});
