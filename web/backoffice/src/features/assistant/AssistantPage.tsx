// 업무 도우미(BO 내부 운영자용 정책·업무 절차·주문 질의응답). 읽기 전용 — 어떤 도메인 변경 버튼·자동 실행도 두지 않는다(지우는 것은 내 채팅뿐).
// 2026-11-30: 옛 ai-assistant(11-29 중지) 대신 새 RAG(rag-query `POST /rag-searches`)로 묻는다 — 사용자 "기존 화면을 쓰라고".
// 2026-12-01: 새 RAG 대화 기록(rag-query 0.9.0, BR-115 ①)으로 내 채팅 목록·이어 묻기·지난 대화 열기·지우기를 되살림(사용자 "이대로 해줘").
//   화면 모양(왼쪽 대화창 + 아래 질문 칸, 오른쪽 내 채팅)은 그대로. 서버는 질문 원문을 저장하지 않는다 — 앞 질문은 화면에 있는 것을
//   previousQuestions(최대 3)로 보내고, 지난 대화의 질문 글은 이 탭에서 물은 것만 보인다(askedQuestions.ts).
// 질의는 useCommand: 새 전송 = 새 Idempotency-Key. 결과 불명(타임아웃·503·응답 유실)은 실패로 단정하지 않고 같은 키로 다시 확인한다.
// 권한 판정은 서버(403·404). 메뉴를 숨겨 대신하지 않는다.
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { type ReactNode, useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { Link, useMatch, useNavigate } from 'react-router';

import { request, requestNoContent } from '@pmart/web-core';
// 질의는 조회라 "반영됐어요" 알림이 뜨는 shared/Feedback 대신 공용 표시를 쓴다(지우기는 shared/Feedback)
import { CommandFeedback, formatSeoul, formatSeoulDate, QueryState, uiStateFromError, useCommand } from '@pmart/web-ui';
import { commandParams } from '../../api/command';
import type { components } from '../../api/generated/hybrid-query';
import { useApi } from '../../app/ApiContext';
import { PageHeader } from '../../shared/admin';
import { CommandFeedback as ChangeFeedback } from '../../shared/Feedback';
import { messages as m } from '../../shared/messages';
import { RagAnswer, type RagResult } from '../ragSearch/RagSearchPage';
import { askedQuestion, rememberQuestion } from './askedQuestions';
import { assistantQueryKey, useAssistant } from './AssistantContext';
import { BotAvatar } from './AnswerView';
import { RagRecordView } from './RagRecordView';

const MAX_QUESTION = 500; // 계약 rag-query RagSearchRequest.question maxLength
const MAX_PREVIOUS = 3; // 계약 previousQuestions maxItems

type ChatSummary = components['schemas']['RagChatSessionSummary'];
type ChatList = { items: ChatSummary[] };

interface Turn {
  readonly id: number;
  readonly question: string;
  readonly result: RagResult;
}

const chatPath = (sessionId: string) => `/assistant/chats/${encodeURIComponent(sessionId)}`;
const listKey = (owner: string | null) => assistantQueryKey(owner, 'rag-chats');
const chatKey = (owner: string | null, sessionId: string) => assistantQueryKey(owner, 'rag-chat', sessionId);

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

const seoulTime = new Intl.DateTimeFormat('ko-KR', { timeZone: 'Asia/Seoul', hour: 'numeric', minute: '2-digit' });
const seoulMonthDay = new Intl.DateTimeFormat('ko-KR', { timeZone: 'Asia/Seoul', month: 'long', day: 'numeric', weekday: 'short' });

/** 날짜 묶음 이름(표시 전용): 오늘·어제·"11월 17일 (월)" */
function dayLabel(iso: string, now: Date): string {
  const d = formatSeoulDate(iso);
  if (d === formatSeoulDate(now.toISOString())) return m.assistant.today;
  if (d === formatSeoulDate(new Date(now.getTime() - 86_400_000).toISOString())) return m.assistant.yesterday;
  return seoulMonthDay.format(new Date(iso));
}

/** 채팅 한 줄: 제목(서버 — 첫 답 앞부분) · 질문 수 · 마지막 질문 시각. 지우기 단추는 링크 밖. */
function ChatRow({ c, active, onDelete }: { readonly c: ChatSummary; readonly active: boolean; readonly onDelete: () => void }) {
  const title = c.title ?? m.assistant.chatUntitled;
  return (
    <li data-testid="chat-item" className="group relative flex items-stretch">
      <Link
        to={chatPath(c.sessionId)}
        className={`relative flex min-w-0 flex-1 gap-3 py-3 pl-4 pr-1 transition-colors hover:bg-primary/5 ${active ? 'bg-primary/5' : ''}`}
        aria-current={active ? 'true' : undefined}
      >
        <span className={`absolute inset-y-2 left-0 w-1 rounded-r-full bg-primary transition-opacity ${active ? 'opacity-100' : 'opacity-0 group-hover:opacity-60'}`} aria-hidden="true" />
        <span className="min-w-0 flex-1 space-y-1">
          <span className={`line-clamp-2 text-sm ${c.title ? 'font-semibold text-base-content' : 'italic text-base-content/50'}`} data-testid="chat-title">
            {title}
          </span>
          <span className="flex items-center gap-3 text-[11px] text-base-content/50">
            <span>{m.assistant.questionCount(c.questionCount)}</span>
            <span className="ml-auto tabular-nums" title={formatSeoul(c.lastAskedAt)}>
              {seoulTime.format(new Date(c.lastAskedAt))}
            </span>
          </span>
        </span>
      </Link>
      <button
        type="button"
        className="btn btn-ghost btn-xs btn-square my-auto mr-2 text-base-content/50 hover:text-error"
        aria-label={m.assistant.deleteChatNamed(title)}
        title={m.assistant.deleteChat}
        onClick={onDelete}
      >
        <svg viewBox="0 0 24 24" className="h-4 w-4 fill-none stroke-current" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          <path d="M4 7h16M10 11v6m4-6v6M6 7l1 12a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2l1-12M9 7V4h6v3" />
        </svg>
      </button>
    </li>
  );
}

/** 지우기 확인(되돌릴 수 없음). DELETE /rag-chat-sessions/{sessionId}. 결과 불명이면 같은 키로 다시 확인한다(useCommand). */
function DeleteChat({ target, activeId, onActiveDeleted, onClose }: { readonly target: ChatSummary; readonly activeId: string | null; readonly onActiveDeleted: () => void; readonly onClose: () => void }) {
  const api = useApi();
  const { owner } = useAssistant();
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const del = useCommand(async ({ sessionId }: { sessionId: string }, key) => {
    await requestNoContent('DELETE', api.hybridQuery.DELETE('/rag-chat-sessions/{sessionId}', commandParams(key, { path: { sessionId } })));
    // 204 — 목록에서 빼고, 보고 있던 채팅이면 새 채팅 화면으로(먼저 옮긴 뒤 그 채팅 캐시를 지운다 — 보는 중에 지우면 다시 읽어 404 가 잠깐 보인다)
    queryClient.setQueryData<ChatList>(listKey(owner), (d) => (d ? { ...d, items: d.items.filter((i) => i.sessionId !== sessionId) } : d));
    if (sessionId === activeId) {
      onActiveDeleted();
      await navigate('/assistant');
    }
    queryClient.removeQueries({ queryKey: chatKey(owner, sessionId) });
    void queryClient.invalidateQueries({ queryKey: listKey(owner) });
    onClose();
    return null;
  });
  const title = target.title ?? m.assistant.chatUntitled;
  return (
    <div className="modal modal-open" role="dialog" aria-modal="true" aria-labelledby="chat-delete-title" data-testid="chat-delete-confirm">
      <div className="modal-box space-y-3">
        <h3 id="chat-delete-title" className="text-lg font-bold">
          {m.assistant.deleteConfirmTitle}
        </h3>
        <p className="line-clamp-2 text-sm font-semibold">{title}</p>
        <p className="text-sm text-base-content/75">{m.assistant.deleteConfirmBody(target.questionCount)}</p>
        {del.phase.kind !== 'idle' && del.phase.kind !== 'running' && <ChangeFeedback command={del}>{() => null}</ChangeFeedback>}
        <div className="modal-action">
          <button type="button" className="btn btn-sm btn-ghost" disabled={del.busy} onClick={onClose}>
            {m.assistant.deleteCancel}
          </button>
          <button
            type="button"
            className="btn btn-sm btn-error"
            disabled={del.busy}
            onClick={() => {
              if (del.phase.kind === 'rejected') del.reset();
              void del.run({ sessionId: target.sessionId });
            }}
          >
            {m.assistant.deleteConfirm}
          </button>
        </div>
      </div>
      <button type="button" className="modal-backdrop" aria-hidden="true" tabIndex={-1} onClick={() => !del.busy && onClose()} />
    </div>
  );
}

/** 오른쪽 칸: 내 채팅 목록(서버, 마지막 질문 최근 순, 최대 50). 조회 실패는 "채팅 없음"이 아니라 오류로 보인다. */
function ChatListSide({ activeId, onActiveDeleted }: { readonly activeId: string | null; readonly onActiveDeleted: () => void }) {
  const api = useApi();
  const { owner } = useAssistant();
  const [deleting, setDeleting] = useState<ChatSummary | null>(null);
  const query = useQuery({
    queryKey: listKey(owner),
    queryFn: () => request('GET', api.hybridQuery.GET('/rag-chat-sessions', {})),
  });
  const items = query.data?.items ?? [];
  // 날짜별 묶음(서버 순서 그대로 — 최근 순, 같은 날이 이어지는 동안 한 묶음)
  const now = new Date();
  const groups: { label: string; rows: ChatSummary[] }[] = [];
  for (const c of items) {
    const label = dayLabel(c.lastAskedAt, now);
    const last = groups.at(-1);
    if (last?.label === label) last.rows.push(c);
    else groups.push({ label, rows: [c] });
  }
  return (
    <section className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm lg:sticky lg:top-4" data-testid="chat-list">
      <div className="space-y-2 border-b border-base-300 bg-gradient-to-br from-primary/10 to-transparent px-4 py-3">
        <div className="flex items-center gap-2">
          <h2 className="flex items-center gap-2 font-semibold">
            {m.assistant.chats}
            {items.length > 0 && <span className="badge badge-sm badge-ghost tabular-nums">{items.length}</span>}
          </h2>
          <Link to="/assistant" className="btn btn-primary btn-xs ml-auto">
            <span aria-hidden="true">+</span>
            {m.assistant.newChat}
          </Link>
        </div>
        <p className="text-[11px] text-base-content/55" data-testid="chat-retention">
          {m.assistant.retention}
        </p>
      </div>
      {query.isError ? (
        <div className="p-3">
          <QueryState state={uiStateFromError(query.error)} onRetry={() => void query.refetch()}>
            {() => null}
          </QueryState>
        </div>
      ) : query.isPending ? (
        <div className="p-3">
          <QueryState state={{ kind: 'loading' }}>{() => null}</QueryState>
        </div>
      ) : items.length === 0 ? (
        <p className="px-4 py-6 text-center text-sm text-base-content/60">{m.assistant.chatsEmpty}</p>
      ) : (
        <div className="max-h-[70vh] overflow-y-auto">
          {groups.map((g) => (
            <div key={g.label} data-testid="chat-day">
              <p className="sticky top-0 z-10 border-b border-base-300/60 bg-base-100/95 px-4 py-1.5 text-[11px] font-bold uppercase tracking-wide text-base-content/45 backdrop-blur">{g.label}</p>
              <ul className="divide-y divide-base-300/50">
                {g.rows.map((c) => (
                  <ChatRow key={c.sessionId} c={c} active={c.sessionId === activeId} onDelete={() => setDeleting(c)} />
                ))}
              </ul>
            </div>
          ))}
        </div>
      )}
      {deleting && <DeleteChat target={deleting} activeId={activeId} onActiveDeleted={onActiveDeleted} onClose={() => setDeleting(null)} />}
    </section>
  );
}

/** 내 질문 말풍선(오른쪽). 질문 글을 모르면(서버는 원문을 저장하지 않음) 그렇다고 밝힌다. */
function QuestionBubble({ question }: { readonly question: string | null }) {
  return (
    <div className="flex justify-end">
      {question ? (
        <p className="max-w-[85%] whitespace-pre-wrap rounded-box rounded-br-none bg-primary px-4 py-2.5 text-sm text-primary-content shadow-sm" data-testid="chat-question">
          {`Q. ${question}`}
        </p>
      ) : (
        <p className="text-xs italic text-base-content/45" data-testid="chat-question-unknown">
          {m.assistant.questionUnknown}
        </p>
      )}
    </div>
  );
}

/** 도우미 답(왼쪽): 머리글자 + 답. */
function AnswerBubble({ children }: { readonly children: ReactNode }) {
  return (
    <div className="flex items-start gap-3" data-testid="chat-answer">
      <BotAvatar />
      <div className="min-w-0 flex-1">{children}</div>
    </div>
  );
}

/**
 * 채팅 하나. sessionId 없음 = 새 채팅(질문을 sessionId 없이 보내고, 서버가 준 sessionId 의 채팅 주소로 옮긴다).
 * 대화 = 서버 기록(지난 답, 질문 순) + 이 화면에서 방금 물은 것(받은 답 그대로 — 주문 카드 포함).
 */
function ChatView({ routeId }: { readonly routeId: string | null }) {
  const api = useApi();
  const { owner } = useAssistant();
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const [question, setQuestion] = useState('');
  // Ctrl+Enter 줄바꿈 뒤 커서 자리 — 값이 바뀐 바로 그 그리기에서 맞춘다(다음 글자가 끼어들지 않게)
  const box = useRef<HTMLTextAreaElement>(null);
  const caret = useRef<number | null>(null);
  useLayoutEffect(() => {
    if (caret.current === null || !box.current) return;
    box.current.setSelectionRange(caret.current, caret.current);
    caret.current = null;
  }, [question]);
  const [sent, setSent] = useState('');
  const [turns, setTurns] = useState<readonly Turn[]>([]);
  /** 새 채팅에서 서버가 만든 채팅 — 주소가 바뀌기 전에도 그 채팅으로 이어 묻는다 */
  const [created, setCreated] = useState<string | null>(null);
  /** 방금 만든 채팅으로 옮긴 경우 — 그때는 대화를 이어 보이고, 다른 채팅을 고르면 새로 시작한다 */
  const adopted = useRef<string | null>(null);
  const sessionId = routeId ?? created;

  const chat = useQuery({
    queryKey: chatKey(owner, sessionId ?? '-'),
    queryFn: () => request('GET', api.hybridQuery.GET('/rag-chat-sessions/{sessionId}', { params: { path: { sessionId: sessionId ?? '' } } })),
    // 이 화면에서 방금 만든 채팅은 받은 답이 다 있어 읽지 않는다
    enabled: sessionId !== null && sessionId !== created,
  });
  // 이 화면에서 받은 답과 같은 기록은 한 번만 보인다
  const records = (chat.data?.messages ?? []).filter((r) => !turns.some((t) => t.result.answerId === r.answerId));

  const ask = useCommand(async ({ q, sid, previous }: { q: string; sid: string | null; previous: string[] }, key) => {
    try {
      const body = { question: q, ...(sid ? { sessionId: sid } : {}), ...(previous.length > 0 ? { previousQuestions: previous } : {}) };
      const result = await request('POST', api.hybridQuery.POST('/rag-searches', { ...commandParams(key), body }));
      if (result.answerId) rememberQuestion(owner, result.answerId, q);
      // 답을 받으면 대화에 쌓고 질문 칸을 비운다(진행·결과 불명·거절은 아래 대기 칸에 남는다)
      setTurns((t) => [...t, { id: t.length + 1, question: q, result }]);
      setQuestion('');
      if (sid === null && result.sessionId) {
        adopted.current = result.sessionId;
        setCreated(result.sessionId);
        void navigate(chatPath(result.sessionId));
      }
      return result;
    } finally {
      void queryClient.invalidateQueries({ queryKey: listKey(owner) });
    }
  });
  const { phase, reset } = ask;

  /** 새 채팅으로(대화·보내던 질문을 지운다) */
  const startOver = useCallback(() => {
    adopted.current = null;
    setCreated(null);
    setTurns([]);
    reset();
    setQuestion('');
    setSent('');
  }, [reset]);
  // 다른 채팅·새 채팅을 고르면 새로 시작한다(방금 만든 채팅으로 옮긴 것은 이어 보인다)
  const shownFor = useRef(routeId);
  useEffect(() => {
    if (shownFor.current === routeId) return;
    shownFor.current = routeId;
    if (routeId !== null && routeId === adopted.current) return;
    startOver();
  }, [routeId, startOver]);

  // 앞 질문 = 화면에 있는 질문 글(오래된 것부터, 최대 3) — 서버는 저장하지 않는다
  const known = [...records.map((r) => askedQuestion(owner, r.answerId)).filter((q): q is string => q !== null), ...turns.map((t) => t.question)];
  const previous = known.slice(-MAX_PREVIOUS);

  const trimmed = question.trim();
  const locked = ask.busy; // 진행 중·결과 불명이면 질문을 바꾸거나 새로 보내지 않는다(같은 키 재확인만)
  const chatBroken = sessionId !== null && chat.isError;
  const canSend = trimmed.length > 0 && trimmed.length <= MAX_QUESTION && !locked && !chatBroken;
  const pending = phase.kind !== 'idle' && phase.kind !== 'done';
  const loading = sessionId !== null && sessionId !== created && chat.isPending;
  const empty = records.length === 0 && turns.length === 0 && !pending && !loading && !chatBroken;

  return (
    <div className="grid items-start gap-4 lg:grid-cols-3 [&>*]:min-w-0">
      <div className="min-w-0 overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm lg:col-span-2">
        <div className="min-h-64 space-y-6 bg-base-200/30 p-4" data-testid="chat-thread">
          {loading && <QueryState state={{ kind: 'loading' }}>{() => null}</QueryState>}
          {chatBroken && (
            <QueryState state={uiStateFromError(chat.error)} onRetry={() => void chat.refetch()}>
              {() => null}
            </QueryState>
          )}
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
          {records.map((r) => (
            <div key={r.answerId} className="space-y-3" data-testid="chat-turn">
              <QuestionBubble question={askedQuestion(owner, r.answerId)} />
              <AnswerBubble>
                <RagRecordView record={r} />
              </AnswerBubble>
            </div>
          ))}
          {turns.map((t) => (
            <div key={t.id} className="space-y-3" data-testid="chat-turn">
              <QuestionBubble question={t.question} />
              <AnswerBubble>
                <RagAnswer result={t.result} />
              </AnswerBubble>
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
            void ask.run({ q: trimmed, sid: sessionId, previous });
          }}
        >
          <p className="text-xs text-base-content/60" data-testid="chat-one-shot">
            {m.assistant.oneShot}
          </p>
          <label className="block">
            <span className="text-sm font-bold">{m.assistant.questionLabel}</span>
            <textarea
              ref={box}
              className="textarea mt-1 w-full resize-y"
              rows={3}
              maxLength={MAX_QUESTION}
              placeholder={sessionId === null ? m.assistant.questionPlaceholder : m.assistant.followUpPlaceholder}
              value={question}
              disabled={locked}
              onChange={(e) => setQuestion(e.target.value)}
              // Enter = 보내기, Ctrl+Enter = 줄바꿈(사용자 2026-12-02). 한글 조합 중 Enter 는 글자 확정이라 보내지 않는다. Shift+Enter 는 기본(줄바꿈) 그대로.
              onKeyDown={(e) => {
                if (e.key !== 'Enter' || e.shiftKey || e.altKey || e.nativeEvent.isComposing) return;
                e.preventDefault();
                const el = e.currentTarget;
                if (e.ctrlKey || e.metaKey) {
                  const { selectionStart: s, selectionEnd: end, value } = el;
                  if (value.length - (end - s) >= MAX_QUESTION) return; // 한도를 넘기지 않는다
                  caret.current = s + 1;
                  setQuestion(`${value.slice(0, s)}\n${value.slice(end)}`);
                  return;
                }
                el.form?.requestSubmit(); // 보낼 수 없으면 onSubmit 이 막는다(빈 질문·진행 중)
              }}
            />
          </label>
          <div className="flex items-center gap-2">
            <span className="mr-auto text-xs opacity-60">
              {m.assistant.counter(question.length, MAX_QUESTION)} · {m.assistant.enterHint}
            </span>
            <button type="submit" className="btn btn-primary btn-sm" disabled={!canSend}>
              {m.assistant.send}
            </button>
          </div>
        </form>
      </div>

      <ChatListSide activeId={sessionId} onActiveDeleted={startOver} />
    </div>
  );
}

export function AssistantPage() {
  const { owner } = useAssistant();
  // 하위 주소 /assistant/chats/:sessionId(App.tsx) — 같은 화면이 그대로 있고 채팅만 바뀐다
  const sessionId = useMatch('/assistant/chats/:sessionId')?.params.sessionId ?? null;
  return (
    <section className="space-y-4">
      <Header />
      {/* 계정이 바뀌면 대화·명령 상태를 새로 시작한다(이전 사용자 질문이 남지 않게). 채팅이 바뀔 때는 ChatView 안에서 */}
      <ChatView key={owner ?? '-'} routeId={sessionId} />
    </section>
  );
}
