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
