// 업무 도우미(BO 내부 운영자용 정책·업무 절차·주문 질의응답). 읽기 전용 — 어떤 도메인 변경 버튼·자동 실행도 두지 않는다.
// 2026-11-30: 옛 ai-assistant(11-29 중지) 대신 새 RAG(rag-query 0.5.0 `POST /rag-searches`)로 묻는다 — 사용자 "기존 화면을 쓰라고".
// 화면 모양(왼쪽 대화창 + 아래 질문 칸, 오른쪽 칸)은 그대로. 새 RAG 에 없는 채팅 목록·이어 묻기·답변 다시 보기·지우기는 뺐다
// (백엔드에 요청). 대화는 이 화면에 있는 동안만 보이고(서버에 기록 없음) 질문은 하나씩 독립이다.
// 질의는 useCommand: 새 전송 = 새 Idempotency-Key. 결과 불명(타임아웃·503·응답 유실)은 실패로 단정하지 않고 같은 키로 다시 확인한다.
// 권한 판정은 서버(403). 메뉴를 숨겨 대신하지 않는다.
import { useState } from 'react';

import { request } from '@pmart/web-core';
// 조회라 "반영됐어요" 알림이 뜨는 shared/Feedback 대신 공용 표시를 쓴다
import { CommandFeedback, useCommand } from '@pmart/web-ui';
import { commandParams } from '../../api/command';
import { useApi } from '../../app/ApiContext';
import { PageHeader } from '../../shared/admin';
import { messages as m } from '../../shared/messages';
import { RagAnswer, type RagResult } from '../ragSearch/RagSearchPage';
import { useAssistant } from './AssistantContext';
import { BotAvatar } from './AnswerView';

const MAX_QUESTION = 500; // 계약 rag-query RagSearchRequest.question maxLength

interface Turn {
  readonly id: number;
  readonly question: string;
  readonly result: RagResult;
}

function Header() {
  return (
    <PageHeader
      title={
        <>
          {m.assistant.title}
          {import.meta.env.VITE_PMART_ENV === 'mock' && <span className="badge badge-warning ml-2 align-middle">{m.assistant.mockBadge}</span>}
        </>
      }
    />
  );
}

/** 내 질문 말풍선(오른쪽). */
function QuestionBubble({ question }: { readonly question: string }) {
  return (
    <div className="flex justify-end">
      <p className="max-w-[85%] whitespace-pre-wrap rounded-box rounded-br-none bg-primary px-4 py-2.5 text-sm text-primary-content shadow-sm" data-testid="chat-question">
        {`Q. ${question}`}
      </p>
    </div>
  );
}

/** 도우미 답(왼쪽): 머리글자 + 새 RAG 답(문서 답·근거·주문 답). */
function AnswerBubble({ result }: { readonly result: RagResult }) {
  return (
    <div className="flex items-start gap-3" data-testid="chat-answer">
      <BotAvatar />
      <div className="min-w-0 flex-1">
        <RagAnswer result={result} />
      </div>
    </div>
  );
}

/** 오른쪽 칸: 옛 "내 채팅" 자리. 새 RAG 에 대화 기록이 아직 없다고 알린다(빈 목록으로 보이지 않게). */
function HistorySide() {
  return (
    <section className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm lg:sticky lg:top-4" data-testid="chat-list">
      <div className="border-b border-base-300 bg-gradient-to-br from-primary/10 to-transparent px-4 py-3">
        <h2 className="font-semibold">{m.assistant.chats}</h2>
      </div>
      <p className="px-4 py-6 text-sm text-base-content/60" data-testid="chat-history-pending">
        {m.assistant.historyPending}
      </p>
    </section>
  );
}

function ChatView() {
  const api = useApi();
  const [question, setQuestion] = useState('');
  const [sent, setSent] = useState('');
  const [turns, setTurns] = useState<readonly Turn[]>([]);
  const ask = useCommand(async ({ q }: { q: string }, key) => {
    const result = await request('POST', api.ragQuery.POST('/rag-searches', { ...commandParams(key), body: { question: q } }));
    // 답을 받으면 대화에 쌓고 질문 칸을 비운다(진행·결과 불명·거절은 아래 대기 칸에 남는다)
    setTurns((t) => [...t, { id: t.length + 1, question: q, result }]);
    setQuestion('');
    return result;
  });
  const { phase, reset } = ask;

  const trimmed = question.trim();
  const locked = ask.busy; // 진행 중·결과 불명이면 질문을 바꾸거나 새로 보내지 않는다(같은 키 재확인만)
  const canSend = trimmed.length > 0 && trimmed.length <= MAX_QUESTION && !locked;
  const pending = phase.kind !== 'idle' && phase.kind !== 'done';
  const empty = turns.length === 0 && !pending;

  return (
    <div className="grid items-start gap-4 lg:grid-cols-3 [&>*]:min-w-0">
      <div className="min-w-0 overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm lg:col-span-2">
        <div className="min-h-64 space-y-6 bg-base-200/30 p-4" data-testid="chat-thread">
          {empty && (
            <div className="flex flex-col items-center justify-center gap-2 py-12 text-center text-sm text-base-content/60" data-state="idle">
              <span className="flex h-12 w-12 items-center justify-center rounded-full bg-primary/10 text-primary" aria-hidden="true">
                <svg viewBox="0 0 24 24" className="h-6 w-6 fill-none stroke-current" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round">
                  <path d="M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.4A8 8 0 1 1 21 12Z" />
                </svg>
              </span>
              {m.assistant.emptyThread}
            </div>
          )}
          {turns.map((t) => (
            <div key={t.id} className="space-y-3" data-testid="chat-turn">
              <QuestionBubble question={t.question} />
              <AnswerBubble result={t.result} />
            </div>
          ))}
          {pending && (
            <div className="space-y-3" data-testid="chat-turn">
              <QuestionBubble question={sent} />
              {phase.kind === 'running' ? (
                <div role="status" className="flex items-center gap-2 text-sm">
                  <BotAvatar />
                  <span className="flex items-center gap-2 rounded-box bg-base-100 px-4 py-3 shadow-sm">
                    <span className="loading loading-dots loading-sm" />
                    {m.assistant.asking}
                  </span>
                </div>
              ) : (
                <CommandFeedback command={ask} unknown={{ body: m.assistant.unknownBody }}>
                  {() => null}
                </CommandFeedback>
              )}
            </div>
          )}
        </div>

        <form
          className="space-y-2 border-t border-base-300 p-4"
          onSubmit={(e) => {
            e.preventDefault();
            if (!canSend) return;
            if (phase.kind !== 'idle') reset();
            setSent(trimmed);
            void ask.run({ q: trimmed });
          }}
        >
          <p className="text-xs text-base-content/60" data-testid="chat-one-shot">
            {m.assistant.oneShot}
          </p>
          <label className="block">
            <span className="text-sm font-bold">{m.assistant.questionLabel}</span>
            <textarea
              className="textarea mt-1 w-full resize-y"
              rows={3}
              maxLength={MAX_QUESTION}
              placeholder={m.assistant.questionPlaceholder}
              value={question}
              disabled={locked}
              onChange={(e) => setQuestion(e.target.value)}
            />
          </label>
          <div className="flex items-center gap-2">
            <span className="mr-auto text-xs opacity-60">{m.assistant.counter(question.length, MAX_QUESTION)}</span>
            <button type="submit" className="btn btn-primary btn-sm" disabled={!canSend}>
              {m.assistant.send}
            </button>
          </div>
        </form>
      </div>

      <HistorySide />
    </div>
  );
}

export function AssistantPage() {
  const { owner } = useAssistant();
  return (
    <section className="space-y-4">
      <Header />
      {/* 계정이 바뀌면 대화·명령 상태를 새로 시작한다(이전 사용자 질문이 남지 않게) */}
      <ChatView key={owner ?? '-'} />
    </section>
  );
}
