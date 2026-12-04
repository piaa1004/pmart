// 업무 도우미의 지금 계정(subject).
// 계정이 바뀌거나 로그아웃하면(세션 subject 변경) TanStack Query 의 ['assistant'] 캐시(내 채팅 목록·채팅)를 지운다.
// 2026-12-02: 옛 ai-assistant 포트(port·httpAssistant·draftMock)는 뺐다 — 마지막 사용처(상담 도우미 자유 질문)도 새 RAG 로 옮김.
import { useQueryClient } from '@tanstack/react-query';
import { createContext, useContext, useEffect, useMemo, useRef, type ReactNode } from 'react';

import { useSession } from '../../app/SessionContext';

interface AssistantValue {
  /** 지금 계정(subject). 화면·캐시 키에 넣어 이전 사용자 데이터와 섞이지 않게 한다. */
  readonly owner: string | null;
}

const AssistantContext = createContext<AssistantValue | null>(null);

export const assistantQueryKey = (owner: string | null, ...rest: readonly string[]) => ['assistant', owner ?? '-', ...rest];

export function AssistantProvider({ children }: { readonly children: ReactNode }) {
  const { session } = useSession();
  const owner = session?.subject ?? null;
  const queryClient = useQueryClient();
  const lastOwner = useRef(owner);

  useEffect(() => {
    if (lastOwner.current === owner) return;
    lastOwner.current = owner;
    // 이전 계정 캐시만 지운다. 새 계정 조회는 이미 시작됐을 수 있어 같이 지우면 응답을 받을 관찰자가 사라진다.
    const mine = owner ?? '-';
    queryClient.removeQueries({ queryKey: ['assistant'], predicate: (q) => q.queryKey[1] !== mine });
  }, [owner, queryClient]);

  const value = useMemo(() => ({ owner }), [owner]);
  return <AssistantContext value={value}>{children}</AssistantContext>;
}

export function useAssistant(): AssistantValue {
  const v = useContext(AssistantContext);
  if (!v) throw new Error('AssistantProvider 가 없다');
  return v;
}
