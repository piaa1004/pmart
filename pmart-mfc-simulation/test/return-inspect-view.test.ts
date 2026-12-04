import { describe, expect, it } from 'vitest';
import { pendingReturnInspection } from '../src/sim/returnInspectView';
import type { ReturnReceipt } from '../src/domain/contract';

const rc = (id: string, at: string, over: Partial<ReturnReceipt> = {}): ReturnReceipt => ({
  returnReceiptId: id,
  mfcId: 'MFC-BJG-01',
  inventoryApplyStatus: 'APPLIED',
  inspectionState: 'PENDING',
  receivedAt: at,
  toLocationCode: 'RTN-A-01',
  receivedBy: 'w1',
  lines: [{ sku: 'A', qty: 2, productName: '라면', temperatureZone: 'AMBIENT', fresh: false }],
  ...over,
});

describe('회수품 검수 팝업 안내', () => {
  it('검수 대기·재고 반영 끝 중 가장 오래된 건, 검수 끝·반영 전·가상 작업자 몫은 뺀다', () => {
    const list = [
      rc('R3', '2026-12-02T03:00:00Z'),
      rc('R1', '2026-12-02T01:00:00Z', { inspectionState: 'INSPECTED' }),
      rc('R2', '2026-12-02T02:00:00Z', { inventoryApplyStatus: 'SUBMITTED' }),
      rc('R0', '2026-12-02T00:00:00Z'),
      rc('R4', '2026-12-02T04:00:00Z'),
    ];
    expect(pendingReturnInspection(list)?.returnReceiptId).toBe('R0');
    const v = pendingReturnInspection(list, (id) => id === 'R0');
    expect(v?.returnReceiptId).toBe('R3');
    expect(v?.label).toContain('검수 대기 2건');
    expect(pendingReturnInspection([rc('X', '2026-12-02T00:00:00Z', { inspectionState: 'INSPECTED' })])).toBeNull();
  });

  it('PDA 판정 기준: 냉장·냉동·신선은 자동 폐기, 상온 신선 아님은 작업자 확인, 정보 없으면 판정 못 함, 끝은 등록', () => {
    const v = pendingReturnInspection([
      rc('R', '2026-12-02T00:00:00Z', {
        lines: [
          { sku: 'A', qty: 1, temperatureZone: 'AMBIENT', fresh: false },
          { sku: 'B', qty: 1, temperatureZone: 'CHILLED', fresh: true },
          { sku: 'C', qty: 1, temperatureZone: 'AMBIENT', fresh: true },
          { sku: 'D', qty: 1, temperatureZone: 'AMBIENT', fresh: null },
        ],
      }),
    ])!;
    expect(v.steps.map((s) => s.kind)).toEqual(['check', 'auto', 'auto', 'none', 'submit']);
    expect(v.steps[1].verdict).toContain('냉장');
    expect(v.steps[4].verdict).toContain('사진');
    expect(v.key).toBe('rtninsp:R');
  });
});
