// 업무 도우미 — 기존 화면 + 새 RAG(rag-query 0.5.0 `POST /rag-searches`, 2026-11-30 사용자 "기존 화면을 쓰라고").
// 2026-12-01 대화 기록(rag-query 0.9.0): 내 채팅 목록·이어 묻기·지난 대화 열기·지우기. 목 서버 기준, 실서버 확인 아님.
import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { afterEach, describe, expect, it } from 'vitest';

import { API_BASE } from '../../api/client';
import { as, renderAt } from '../../test/render';
import { server } from '../../test/server';

let view: ReturnType<typeof renderAt> | undefined;
afterEach(() => {
  view?.stop();
  window.sessionStorage.clear(); // 이 탭 질문 기억(askedQuestions)
});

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
    expect(screen.getByTestId('chat-one-shot')).toHaveTextContent('앞 질문(최대 3개)을 이어서 참고해요');
    // 오른쪽 칸: 내 채팅(서버) — 아직 없음
    expect(await within(screen.getByTestId('chat-list')).findByText('아직 채팅이 없어요.')).toBeInTheDocument();
    expect(screen.getByTestId('chat-retention')).toHaveTextContent('14일');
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
    expect(await sent[0]!.json()).toEqual({ question: '반품 기한은?' }); // 새 채팅 = sessionId 없이
    // 두 번째는 같은 채팅에 이어 묻는다 — 서버가 준 sessionId + 화면에 있는 앞 질문
    expect(await sent[1]!.json()).toEqual({ question: '근거만 주세요', sessionId: 'mock-chat-1', previousQuestions: ['반품 기한은?'] });
    // 오른쪽 내 채팅에 이 채팅 하나(질문 2개)가 지금 보는 채팅으로
    const row = await within(screen.getByTestId('chat-list')).findByText('질문 2개');
    expect(row.closest('a')).toHaveAttribute('aria-current', 'true');
    expect(row.closest('a')).toHaveAttribute('href', '/assistant/chats/mock-chat-1');
  });

  it('주문 질문: 서버 문장 + 주문 카드(참고용 표시 없음)', async () => {
    view = renderAt('/assistant', as.cs);
    await send('주문 12345678 어디쯤이에요?');
    expect(await screen.findByTestId('rag-order-answer')).toHaveTextContent('주문번호 12345678(목 라면 외 1건): 배송 중');
    expect(screen.getByTestId('rag-order')).toHaveTextContent('15,800');
    expect(screen.queryByText('참고용 — 근거를 확인하세요')).not.toBeInTheDocument();
  });

  it('클레임 진행 질문(0.17.1): 서버 문장 + 클레임 카드', async () => {
    view = renderAt('/assistant', as.cs);
    await send('28767701 환불 진행 상황 알려줘');
    expect(await screen.findByTestId('rag-claim')).toHaveTextContent('환불 완료');
    expect(screen.getByTestId('rag-order-answer')).toHaveTextContent('취소 1건 — 완료');
    expect(screen.queryByRole('alert')).not.toBeInTheDocument();
  });

  it('Enter 는 보내기, Ctrl+Enter 는 줄바꿈(사용자 2026-12-02) — 빈 질문은 Enter 로도 안 보낸다', async () => {
    view = renderAt('/assistant', as.cs);
    const user = userEvent.setup();
    const box = await screen.findByRole('textbox', { name: '질문' });
    await user.type(box, '{Enter}');
    expect(view.mutations('/rag-searches')).toHaveLength(0);
    await user.type(box, '반품 기한은?{Control>}{Enter}{/Control}교환은?');
    expect(box).toHaveValue('반품 기한은?\n교환은?');
    expect(view.mutations('/rag-searches')).toHaveLength(0);
    expect(screen.getByText(/Enter 보내기 · Ctrl\+Enter 줄바꿈/)).toBeInTheDocument();
    await user.type(box, '{Enter}');
    await screen.findByTestId('rag-answer');
    const sent = view.mutations('/rag-searches');
    expect(sent).toHaveLength(1);
    expect(await sent[0]!.json()).toEqual({ question: '반품 기한은?\n교환은?' });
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

  it('없거나 남의 채팅 주소는 오류로 보이고(빈 대화 아님) 질문을 보낼 수 없다 · 옛 답변 주소는 업무 도우미로 간다', async () => {
    view = renderAt('/assistant/chats/S-1', as.cs);
    const thread = screen.getByTestId('chat-thread');
    await within(thread).findByRole('alert');
    expect(within(thread).queryByText('질문을 쓰면 답과 근거가 보여요')).not.toBeInTheDocument();
    await userEvent.setup().type(screen.getByRole('textbox', { name: '질문' }), '이어서');
    expect(screen.getByRole('button', { name: '질문 보내기' })).toBeDisabled();
    view.stop();
    view.unmount();
    view = renderAt('/assistant/answers/ans-1', as.cs);
    expect(await screen.findByRole('textbox', { name: '질문' })).toBeInTheDocument();
  });

  it('지난 대화 열기: 서버 기록(답·근거·주문 번호)을 보이고, 질문 글은 이 탭에서 물은 것만 — 모르면 "질문은 저장하지 않아요"', async () => {
    view = renderAt('/assistant', as.cs);
    await send('반품 기한은?');
    await screen.findByTestId('rag-answer');
    await send('주문 12345678 어디쯤이에요?');
    await screen.findByTestId('rag-order-answer');
    view.stop();
    view.unmount();

    // 같은 탭에서 다시 열기 — 질문 글이 보인다
    view = renderAt('/assistant/chats/mock-chat-1', as.cs);
    const turns = await screen.findAllByTestId('chat-turn');
    expect(turns).toHaveLength(2);
    expect(within(turns[0]!).getByTestId('chat-question')).toHaveTextContent('Q. 반품 기한은?');
    expect(within(turns[0]!).getByTestId('rag-answer')).toHaveTextContent('목 답변입니다');
    expect(within(turns[0]!).getAllByTestId('rag-evidence')).toHaveLength(2);
    // 지난 주문 답은 주문 번호만 — 지금 상태는 주문 화면에서
    const order = within(turns[1]!).getByTestId('rag-record-order');
    expect(within(order).getByRole('link', { name: '주문 mock-order-12345678' })).toHaveAttribute('href', '/orders/mock-order-12345678');
    expect(order).toHaveTextContent('지금 상태·도착 시간은 주문 화면에서 봐요');
    // 이어 묻기: 앞 질문(화면에 있는 것, 오래된 것부터)과 같은 채팅
    await send('그럼 교환은?');
    await screen.findAllByTestId('rag-answer');
    const asked = view.mutations('/rag-searches');
    expect(await asked.at(-1)!.json()).toEqual({ question: '그럼 교환은?', sessionId: 'mock-chat-1', previousQuestions: ['반품 기한은?', '주문 12345678 어디쯤이에요?'] });
    view.stop();
    view.unmount();

    // 다른 탭(이 탭 기억 없음) — 질문 글 대신 안내, 앞 질문도 보내지 않는다
    window.sessionStorage.clear();
    view = renderAt('/assistant/chats/mock-chat-1', as.cs);
    expect(await screen.findAllByTestId('chat-question-unknown')).toHaveLength(3);
    expect(screen.getAllByTestId('chat-question-unknown')[0]).toHaveTextContent('질문은 저장하지 않아요');
  });

  it('채팅 지우기: 확인 뒤 DELETE(키·출처 헤더), 목록에서 빠지고 보던 채팅이면 새 채팅으로', async () => {
    view = renderAt('/assistant', as.cs);
    await send('반품 기한은?');
    const user = userEvent.setup();
    await user.click(await screen.findByRole('button', { name: '채팅 지우기: 목 답변입니다. 근거 문서를 확인해 주세요.' }));
    const dialog = screen.getByTestId('chat-delete-confirm');
    expect(dialog).toHaveTextContent('질문 1개와 답변을 함께 지워요. 지우면 되돌릴 수 없어요.');
    await user.click(within(dialog).getByRole('button', { name: '지우기' }));
    expect(await within(screen.getByTestId('chat-list')).findByText('아직 채팅이 없어요.')).toBeInTheDocument();
    expect(screen.queryByTestId('chat-turn')).not.toBeInTheDocument();
    const del = view.mutations('/rag-chat-sessions/mock-chat-1');
    expect(del).toHaveLength(1);
    expect(del[0]!.method).toBe('DELETE');
    expect(del[0]!.headers.get('Idempotency-Key')).toBeTruthy();
    expect(del[0]!.headers.get('X-Source-System')).toBe('backoffice-web');
  });

  it('내 채팅 목록을 못 읽으면 "채팅 없음"이 아니라 오류', async () => {
    server.use(http.get(`${API_BASE}/rag-chat-sessions`, () => HttpResponse.json({ code: 'DEPENDENCY_UNAVAILABLE', status: 503 }, { status: 503, headers: { 'content-type': 'application/problem+json' } })));
    view = renderAt('/assistant', as.cs);
    const list = screen.getByTestId('chat-list');
    await within(list).findByRole('alert');
    expect(within(list).queryByText('아직 채팅이 없어요.')).not.toBeInTheDocument();
  });
});
