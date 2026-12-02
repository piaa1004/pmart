// 도우미 동그라미(업무 도우미 대화 말풍선 왼쪽). 옛 AnswerView.tsx 에서 옮김(2026-12-02 — 옛 ai-assistant 답 화면 정리).
export function BotAvatar() {
  return (
    <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-primary text-primary-content" aria-hidden="true">
      <svg viewBox="0 0 24 24" className="h-4 w-4 fill-none stroke-current" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round">
        <path d="M12 3v3m-6 4h12a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2v-6a2 2 0 0 1 2-2Zm3 4h.01M15 14h.01" />
      </svg>
    </span>
  );
}
