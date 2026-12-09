// 머리줄 실시간 시계(2026-11-21 사용자 "레퍼런스 제대로 참고" — corap/mfc-control-tower 머리줄의 살아 있음 점 + KST 시계).
// 화면 표시만(판정에 쓰지 않음). 좁은 화면에서는 숨긴다.
import { useQueryClient } from '@tanstack/react-query';
import { useEffect, useState } from 'react';

import { useNow } from '../shared/motion';

const fmt = new Intl.DateTimeFormat('ko-KR', { timeZone: 'Asia/Seoul', hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false });

export function LiveClock() {
  const now = useNow(1000);
  return (
    <span className="hidden items-center gap-2 lg:inline-flex" data-testid="live-clock">
      <span className="pm-live h-1.5 w-1.5 rounded-full bg-success" aria-hidden="true" />
      <time className="pm-mono text-[13px] font-semibold text-base-content/85" dateTime={new Date(now).toISOString()}>
        {fmt.format(now)}
        <small className="ml-1 font-normal text-base-content/45">KST</small>
      </time>
    </span>
  );
}

/**
 * 이 화면 숫자가 언제 것인지(2026-12-10 — 작업·재고 화면에 기준 시각이 없었다). 마지막으로 서버에서 받은 시각 + 다시 읽는 간격.
 * 조회 캐시에서 성공한 응답을 볼 때마다 바뀐다.
 */
export function LastReadStamp({ everyMs }: { readonly everyMs: number }) {
  const qc = useQueryClient();
  const [at, setAt] = useState<number | null>(null);
  useEffect(
    () =>
      qc.getQueryCache().subscribe((e) => {
        if (e.type === 'updated' && e.action.type === 'success') setAt(Date.now());
      }),
    [qc],
  );
  if (at === null) return null;
  return (
    <span className="hidden text-xs text-base-content/55 md:inline" data-testid="last-read">
      {fmt.format(at)} 기준 · {Math.round(everyMs / 1000)}초마다 다시 읽어요
    </span>
  );
}
