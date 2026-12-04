// 회수품 상태 검사(실제 PDA "반품 검사" 화면) 안내 — 반입이 끝나 검수 대기(inspectionState PENDING)인 건을 PDA 화면 순서대로(사용자 2026-12-02 "회수품 상태 검사하는 거 창 언제 떠" → "만들어").
// 근거: pmart-clients apps/mfc_app/lib/features/quality/presentation/quality_screens.dart ReturnInspectScreen·quality_controllers.dart ReturnDecision
// - PDA 는 코드를 찍지 않는다. 줄마다 온도대·신선은 상품 정보(작업자가 못 바꿈), 작업자는 개봉·파손·기한 지남만 고르고 판정은 자동
// - 냉장·냉동 = 폐기(온도대), 신선 = 폐기(신선), 개봉·파손·기한 지남 중 하나라도 = 폐기. 폐기 줄은 사진 필수. 온도대·신선 정보가 없으면 판정 못 함
// - 반입한 사람은 검수할 수 없음(SELF_APPROVAL, realWorker.returnInspect 와 같은 기준)
// 서버가 아는 끝 = 검수 끝(INSPECTED) → 다음 검수 대기 건으로(키가 바뀜)
import type { ReturnReceipt } from '../domain/contract';

export interface ReturnInspectStep {
  step: string;
  hint: string;
  /** PDA 가 판정할 내용 */
  verdict: string;
  /** 'auto' = 상품 정보로 폐기 확정, 'check' = 작업자 확인, 'none' = 정보 없음 */
  kind: 'auto' | 'check' | 'none' | 'submit';
}

export interface ReturnInspectView {
  key: string;
  returnReceiptId: string;
  label: string;
  steps: ReturnInspectStep[];
}

const ZONE_KO = { AMBIENT: '상온', CHILLED: '냉장', FROZEN: '냉동' } as const;

/** 검수 대기 중 가장 오래된 반입(재고 반영 APPLIED 만 — 서버 검수 대기 큐와 같음). skip = 이 화면 가상 작업자가 맡은 건 */
export function pendingReturnInspection(receipts: ReturnReceipt[], skip: (id: string) => boolean = () => false): ReturnInspectView | null {
  const list = receipts
    .filter((r) => r.inspectionState === 'PENDING' && r.inventoryApplyStatus === 'APPLIED' && !skip(r.returnReceiptId))
    .sort((a, b) => (Date.parse(a.receivedAt ?? '') || 0) - (Date.parse(b.receivedAt ?? '') || 0));
  const r = list[0];
  if (!r) return null;
  const more = list.length > 1 ? ` · 검수 대기 ${list.length}건` : '';
  const n = r.lines.length;
  const steps: ReturnInspectStep[] = r.lines.map((l, i) => {
    const name = l.productName ?? l.sku;
    const base = { step: `상태 확인 ${i + 1}/${n}`, hint: `${name} × ${l.qty}` };
    const z = l.temperatureZone ?? null;
    const fresh = l.fresh ?? null;
    if (!z || fresh == null) return { ...base, kind: 'none', verdict: '상품 정보(온도대·신선) 없음 — PDA 에서 판정 못 함, 관리자 확인' };
    if (z !== 'AMBIENT') return { ...base, kind: 'auto', verdict: `${ZONE_KO[z]} 상품 → 자동 폐기(온도대) · 사진 찍기` };
    if (fresh) return { ...base, kind: 'auto', verdict: '신선 상품 → 자동 폐기(신선) · 사진 찍기' };
    return { ...base, kind: 'check', verdict: '상온 · 신선 아님 → 개봉됨·파손·기한 지남 확인. 없으면 재판매, 하나라도 있으면 폐기 · 사진 찍기' };
  });
  const dispose = steps.some((s) => s.kind === 'auto');
  steps.push({
    step: '검사 결과 등록',
    hint: '반입한 사람 말고 다른 계정으로',
    kind: 'submit',
    verdict: `${dispose ? '폐기 줄 사진을 다 찍고 ' : ''}"검사 결과 등록" — 재판매는 적치 작업, 폐기는 격리 이동 작업이 생김`,
  });
  return { key: `rtninsp:${r.returnReceiptId}`, returnReceiptId: r.returnReceiptId, label: `회수품 검수 · 반입 ${r.returnReceiptId}${more}`, steps };
}
