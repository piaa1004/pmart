// 목록 번호 찾기(2026-12-10 사용자 "실시간 배송이랑 포장 인계에도 번호 찾기 넣어")
// 실시간 배송·포장 인계 화면 API 는 번호 거르기가 없어(bff live-delivery·packing-handover) 불러온 줄 안에서 거른다.
// 불러온 줄에 없으면 "없음"으로 끝내지 않고 — 끝난 배송·다음 쪽일 수 있다 — 서버 번호 조회(execution/order)로 상세를 바로 연다.
import { useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router';

import { useApi } from '../app/ApiContext';
import { messages } from './messages';
import { deliveryIdOfNumber, isDeliveryNumber, isOrderNumber, orderIdOfNumber } from './numberLookups';

const m = messages.numberFind;

const norm = (v: string) => v.replace(/[\s-]/g, '').toUpperCase();

/** 찾는 번호가 줄의 번호(배송 D74939255·주문 74939255) 중 하나에 들어 있나 — 앞 D 없이 주문번호만 넣어도 배송 줄이 맞는다 */
export function matchesNumber(q: string, ...numbers: ReadonlyArray<string | null | undefined>): boolean {
  const want = norm(q);
  if (!want) return true;
  return numbers.some((n) => !!n && norm(n).includes(want));
}

/** 찾기 한 줄 [번호 칸][조회] — 값은 부모가 주소(URL)에 둔다 */
export function NumberFind({ value, onChange, testId = 'number-find' }: { readonly value: string; readonly onChange: (v: string) => void; readonly testId?: string }) {
  const [v, setV] = useState(value);
  const submit = (e: FormEvent) => {
    e.preventDefault();
    onChange(v.trim());
  };
  return (
    <form className="join" onSubmit={submit} data-testid={testId}>
      <input aria-label={m.label} placeholder={m.placeholder} className="input input-sm join-item w-60 bg-base-100 font-mono" value={v} onChange={(e) => setV(e.target.value)} />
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

/** 불러온 줄에 없을 때 — 서버 번호 조회로 배송(D…)·주문(8자리) 상세를 바로 연다. 못 찾음과 조회 실패를 나눈다 */
export function NumberNotLoaded({ q }: { readonly q: string }) {
  const api = useApi();
  const navigate = useNavigate();
  const [state, setState] = useState<'idle' | 'busy' | 'notFound' | 'failed'>('idle');
  const value = q.trim();
  const kind = isDeliveryNumber(value) ? 'delivery' : isOrderNumber(value) ? 'order' : null;
  const open = async () => {
    setState('busy');
    try {
      const id = kind === 'delivery' ? await deliveryIdOfNumber(api, value) : await orderIdOfNumber(api, value.replace(/[\s-]/g, ''));
      if (!id) {
        setState('notFound');
        return;
      }
      void navigate(kind === 'delivery' ? `/deliveries/${encodeURIComponent(id)}` : `/orders/${encodeURIComponent(id)}`);
    } catch {
      setState('failed');
    }
  };
  return (
    <div className="flex flex-wrap items-center gap-3 rounded-box border border-base-300 px-4 py-6 text-sm" data-testid="number-not-loaded">
      <span className="text-base-content/70">{m.notLoaded(value)}</span>
      {kind && state !== 'notFound' && (
        <button type="button" className="btn btn-sm" disabled={state === 'busy'} onClick={() => void open()}>
          {kind === 'delivery' ? m.openDelivery : m.openOrder}
        </button>
      )}
      {state === 'notFound' && <span role="status" className="text-warning">{m.notFound}</span>}
      {state === 'failed' && <span role="status" className="text-error">{m.failed}</span>}
    </div>
  );
}
