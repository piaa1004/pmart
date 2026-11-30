// 업무 도우미 — 기존 화면 + 새 RAG(rag-query 0.5.0 `POST /rag-searches`, 2026-11-30 사용자 "기존 화면을 쓰라고"). 목 서버 기준, 실서버 확인 아님.
import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { afterEach, describe, expect, it } from 'vitest';

import { API_BASE } from '../../api/client';
import { as, renderAt } from '../../test/render';
import { server } from '../../test/server';

let view: ReturnType<typeof renderAt> | undefined;
afterEach(() => view?.stop());

async function send(question: string) {
  const user = userEvent.setup();
  const box = await screen.findByRole('textbox', { name: '질문' });
  await user.clear(box);
  await user.type(box, question);
  await user.click(screen.getByRole('button', { name: '질문 보내기' }));
  return user;
}

describe('업무 도우미(기존 화면 + 새 RAG)', () => {
  it('메뉴 "업무 도우미"는 이 화면이고 권한과 관계없이 보인다(권한은 서버 판정) — 문서 질문·문서 관리는 메뉴에 없다', async () => {
    view = renderAt('/assistant', as.center);
    expect(await screen.findByRole('link', { name: '업무 도우미' })).toHaveAttribute('href', '/assistant');
    expect(view.container.querySelector('a[href="/rag-search"]')).toBeNull();
    expect(view.container.querySelector('a[href="/assistant/documents"]')).toBeNull();
    expect(screen.getByTestId('chat-one-shot')).toHaveTextContent('앞 질문을 기억하지 않아요');
    // 오른쪽 칸: 대화 기록이 아직 없다고 알린다(빈 목록으로 보이지 않게)
    expect(screen.getByTestId('chat-history-pending')).toHaveTextContent('아직 대화 기록·채팅 목록이 없어요');
  });

  it('질문하면 대화창에 질문·답(참고용 표시)·근거가 쌓이고, 다음 질문은 아래에 이어진다 — 질문마다 새 키, 계약 본문·헤더', async () => {
    view = renderAt('/assistant', as.cs);
    await send('반품 기한은?');
    const [first] = await screen.findAllByTestId('chat-turn');
    expect(await within(first!).findByTestId('rag-answer')).toHaveTextContent('참고용 — 근거를 확인하세요');
    expect(within(first!).getByTestId('chat-question')).toHaveTextContent('Q. 반품 기한은?');
    expect(within(first!).getAllByTestId('rag-evidence')).toHaveLength(2);
    expect(screen.getByRole('textbox', { name: '질문' })).toHaveValue(''); // 답을 받으면 비운다

    await send('근거만 주세요');
    await screen.findByText('답변은 없고 근거 문서만 찾았어요');
    const turns = screen.getAllByTestId('chat-turn');
    expect(turns).toHaveLength(2);
    expect(within(turns[1]!).getByTestId('chat-question')).toHaveTextContent('Q. 근거만 주세요');

    const sent = view.mutations('/rag-searches');
    expect(sent).toHaveLength(2);
    expect(sent[0]!.headers.get('X-Source-System')).toBe('backoffice-web');
    expect(sent[0]!.headers.get('Idempotency-Key')).toBeTruthy();
    expect(sent[1]!.headers.get('Idempotency-Key')).not.toBe(sent[0]!.headers.get('Idempotency-Key'));
    expect(await sent[0]!.json()).toEqual({ question: '반품 기한은?' });
  });

  it('주문 질문: 서버 문장 + 주문 카드(참고용 표시 없음)', async () => {
    view = renderAt('/assistant', as.cs);
    await send('주문 12345678 어디쯤이에요?');
    expect(await screen.findByTestId('rag-order-answer')).toHaveTextContent('주문번호 12345678(목 라면 외 1건): 배송 중');
    expect(screen.getByTestId('rag-order')).toHaveTextContent('15,800');
    expect(screen.queryByText('참고용 — 근거를 확인하세요')).not.toBeInTheDocument();
  });

  it('찾지 못하면 "관련 문서를 찾지 못했습니다"', async () => {
    view = renderAt('/assistant', as.cs);
    await send('없는 이야기');
    expect(await screen.findByText('관련 문서를 찾지 못했습니다')).toBeInTheDocument();
  });

  it('결과 불명(503)은 실패로 단정하지 않고, 다시 확인은 같은 키·같은 질문', async () => {
    let calls = 0;
    server.use(
      http.post(`${API_BASE}/rag-searches`, () => {
        calls += 1;
        if (calls === 1) return HttpResponse.json({ code: 'DEPENDENCY_UNAVAILABLE', status: 503 }, { status: 503, headers: { 'content-type': 'application/problem+json' } });
        return HttpResponse.json({ exit: 'NO_ANSWER', answer: null, evidence: [], decision: {}, embeddingCalls: 0, millis: {} });
      }),
    );
    view = renderAt('/assistant', as.cs);
    const user = await send('잠깐 끊김');
    const recheck = await screen.findByRole('button', { name: '같은 요청으로 결과 확인' });
    expect(screen.getByRole('textbox', { name: '질문' })).toBeDisabled(); // 결과 불명이면 질문을 바꾸지 않는다
    await user.click(recheck);
    expect(await screen.findByText('관련 문서를 찾지 못했습니다')).toBeInTheDocument();
    const sent = view.mutations('/rag-searches');
    expect(sent).toHaveLength(2);
    expect(sent[1]!.headers.get('Idempotency-Key')).toBe(sent[0]!.headers.get('Idempotency-Key'));
    expect(await sent[1]!.json()).toEqual({ question: '잠깐 끊김' });
  });

  it('옛 채팅·답변 주소는 업무 도우미로 간다', async () => {
    view = renderAt('/assistant/chats/S-1', as.cs);
    expect(await screen.findByRole('textbox', { name: '질문' })).toBeInTheDocument();
    view.stop();
    view.unmount();
    view = renderAt('/assistant/answers/ans-1', as.cs);
    expect(await screen.findByRole('textbox', { name: '질문' })).toBeInTheDocument();
  });
});
