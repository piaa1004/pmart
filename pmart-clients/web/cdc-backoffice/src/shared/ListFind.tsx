// 목록 찾기 한 줄(2026-12-10 사용자 "DC 백오피스 목록에도 번호 찾기 넣어") — [번호 칸][조회](찾는 중이면 [지우기]).
// 값은 주소 `n` 에 둔다(새로 고쳐도·링크로 보내도 그대로). 서버에 번호 거르기가 있는 목록(출발 검증 number)은 서버로,
// 없는 목록(운송·피킹·상품 취급·보충)은 불러온 줄 안에서 거른다 — 그때 0건은 "없음"이 아니라 "불러온 줄에 없음".
import { useState, type FormEvent } from 'react';
import { useSearchParams } from 'react-router';

import { messages } from './messages';

const m = messages.listFind;
const norm = (v: string) => v.replace(/[\s-]/g, '').toUpperCase();

/** 찾는 글이 줄의 번호·코드 중 하나에 들어 있나(공백·하이픈·대소문자 무시) */
export function matchesFind(q: string, ...values: ReadonlyArray<string | null | undefined>): boolean {
  const want = norm(q);
  if (!want) return true;
  return values.some((v) => !!v && norm(v).includes(want));
}

/** 주소 `n` 읽기·쓰기 — 쓰면 쪽(page)은 처음으로 */
export function useFindParam(): readonly [string, (v: string) => void] {
  const [params, setParams] = useSearchParams();
  const value = params.get('n') ?? '';
  const set = (v: string) => {
    const q = new URLSearchParams(params);
    if (v) q.set('n', v);
    else q.delete('n');
    q.delete('page');
    setParams(q, { replace: true });
  };
  return [value, set] as const;
}

export function ListFind({ value, onChange, placeholder, testId = 'list-find' }: { readonly value: string; readonly onChange: (v: string) => void; readonly placeholder: string; readonly testId?: string }) {
  const [v, setV] = useState(value);
  const submit = (e: FormEvent) => {
    e.preventDefault();
    onChange(v.trim());
  };
  return (
    <form className="join" role="search" onSubmit={submit} data-testid={testId}>
      <input aria-label={placeholder} placeholder={placeholder} className="input input-sm join-item w-60 font-mono" value={v} onChange={(e) => setV(e.target.value)} />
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

/** 불러온 줄 안에서 찾았는데 0건 */
export function NotLoaded({ q, testId = 'find-not-loaded' }: { readonly q: string; readonly testId?: string }) {
  return (
    <p className="rounded-box border border-base-300 bg-base-100 p-4 text-sm text-base-content/70" data-testid={testId}>
      {m.notLoaded(q)}
    </p>
  );
}
