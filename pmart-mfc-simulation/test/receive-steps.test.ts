// PDA 입고 → 수령 코드 순서가 PDA 화면(clients mfc_app inbound_screen.dart)과 같은지 — 2026-12-12
import { describe, expect, it } from 'vitest';
import { receiveSteps } from '../src/sim/receiveSteps';
import type { DcArrivalTrf } from '../src/sim/inboundTrack';

const trf = (extra: Partial<DcArrivalTrf> = {}): DcArrivalTrf => ({
  trfId: 'TRF-1',
  label: 'TRF:TRF-1:1',
  state: 'RECEIVING',
  canReceipt: true,
  products: [
    { sku: 'SKU-A', name: '우유', expected: 6, barcodes: ['8801234567893'] },
    { sku: 'SKU-B', name: '두부', expected: 2, barcodes: [] },
  ],
  ...extra,
});

describe('receiveSteps', () => {
  it('박스 목록이 있으면 도착 → 박스 → 낱개(박스 열기 → 상품) → 확인(입고칸)', () => {
    const steps = receiveSteps(
      trf({ boxes: [{ lpn: 'BOX-1', sku: 'SKU-A', qty: 6 }, { lpn: 'BOX-2', sku: 'SKU-A', qty: 0 }, { lpn: 'BOX-2', sku: 'SKU-B', qty: 2 }], zones: ['CHILLED'] }),
      ['BOX-1', 'BOX-2'],
      'AMBIENT',
    );
    expect(steps.map((s) => s.title)).toEqual(['도착', '박스', '낱개', '확인']);
    expect(steps[0].codes.map((c) => c.value)).toEqual(['TRF:TRF-1:1']);
    expect(steps[1].codes.map((c) => c.value)).toEqual(['BOX-1', 'BOX-2']);
    // 섞인 박스 BOX-2 는 열고 나서 상품 둘(바코드 없는 두부는 안내만)
    expect(steps[2].codes.map((c) => c.value ?? '-')).toEqual(['BOX-1', '8801234567893', 'BOX-2', '8801234567893', '-']);
    expect(steps[3].codes.map((c) => c.value)).toEqual(['RCV-C-01']);
  });

  it('박스 목록이 없으면 도착 → 수령(상품) → 확인, 온도대를 모르면 차량 온도대 입고칸', () => {
    const steps = receiveSteps(trf(), ['BOX-9'], 'FROZEN');
    expect(steps.map((s) => s.title)).toEqual(['도착', '수령', '확인']);
    expect(steps[2].codes.map((c) => c.value)).toEqual(['RCV-F-01']);
    expect(steps.at(-1)!.codes[0].label).toBe('3 확인 · 냉동 입고칸');
  });

  it('온도대가 둘이면 입고칸도 둘 — 입고칸은 늘 마지막', () => {
    const steps = receiveSteps(trf({ zones: ['AMBIENT', 'FROZEN'] }), [], 'AMBIENT');
    expect(steps.at(-1)!.codes.map((c) => c.value)).toEqual(['RCV-A-02', 'RCV-F-01']);
  });
});
