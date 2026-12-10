// 목록 번호 찾기(2026-12-10 사용자 "실시간 배송이랑 포장 인계에도 번호 찾기 넣어") — 통합 백오피스와 같은 모양.
// 배송 현황·포장 인계 API(bff live-delivery·packing-handover)는 번호 거르기가 없어 불러온 줄 안에서 거른다. 없으면 "없음"이 아니라 "불러온 줄에 없음".
import { useState, type FormEvent } from 'react';

import { messages } from './messages';

const m = messages.numberFind;
const norm = (v: string) => v.replace(/[\s-]/g, '').toUpperCase();

/** 찾는 번호가 줄의 번호(배송 D10000002·주문 10000002) 중 하나에 들어 있나 */
export function matchesNumber(q: string, ...numbers: ReadonlyArray<string | null | undefined>): boolean {
  const want = norm(q);
  if (!want) return true;
  return numbers.some((n) => !!n && norm(n).includes(want));
}

export function NumberFind({ value, onChange, testId = 'number-find' }: { readonly value: string; readonly onChange: (v: string) => void; readonly testId?: string }) {
  const [v, setV] = useState(value);
  const submit = (e: FormEvent) => {
    e.preventDefault();
    onChange(v.trim());
  };
  return (
    <form className="join" onSubmit={submit} data-testid={testId}>
      <input aria-label={m.label} placeholder={m.placeholder} className="input input-sm join-item w-56 bg-base-100 font-mono" value={v} onChange={(e) => setV(e.target.value)} />
      {value && (
        <button
          type="button"
          className="btn btn-sm join-item"
          onClick={() => {
            setV('');
            onChange('');
          }}
        >
          {m.clear}
        </button>
      )}
      <button type="submit" className="btn btn-sm join-item">
        {m.go}
      </button>
    </form>
  );
}

export function NumberNotLoaded({ q }: { readonly q: string }) {
  return (
    <p className="rounded-box border border-base-300 p-4 text-sm text-base-content/70" data-testid="number-not-loaded">
      {m.notLoaded(q.trim())}
    </p>
  );
}
