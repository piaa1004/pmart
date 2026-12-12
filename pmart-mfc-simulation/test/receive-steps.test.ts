// PDA 입고 → 수령 코드 순서가 PDA 화면(clients mfc_app inbound_screen.dart)과 같은지 — 2026-12-12
import { describe, expect, it } from 'vitest';
import { popupIndex, receiveFlow, receiveLead, receiveSteps, receivingCodes } from '../src/sim/receiveSteps';
import { receiveZonesOf, type DcArrivalTrf } from '../src/sim/inboundTrack';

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
  it('도착 등록 전(EXPECTED) — 박스 목록이 있으면 도착 → 박스 → 낱개(박스 열기 → 상품) → 확인(입고칸)', () => {
    const steps = receiveSteps(
      trf({ state: 'EXPECTED', boxes: [{ lpn: 'BOX-1', sku: 'SKU-A', qty: 6 }, { lpn: 'BOX-2', sku: 'SKU-A', qty: 0 }, { lpn: 'BOX-2', sku: 'SKU-B', qty: 2 }], zones: ['CHILLED'] }),
      ['BOX-1', 'BOX-2'],
      'AMBIENT',
    );
    expect(steps.map((s) => s.title)).toEqual(['도착', '박스', '낱개', '확인']);
    expect(steps[0].codes.map((c) => c.value)).toEqual(['TRF:TRF-1:1']);
    expect(steps[1].codes.map((c) => c.value)).toEqual(['BOX-1', 'BOX-2']);
    // 섞인 박스 BOX-2 는 열고 나서 상품 둘(바코드 없는 두부는 안내만)
    expect(steps[2].codes.map((c) => c.value ?? '-')).toEqual(['BOX-1', '8801234567893', 'BOX-2', '8801234567893', '-']);
    expect(steps[3].codes.map((c) => c.value)).toEqual(['RCV-C-01']);
    // 파손·안 온 박스는 낱개 단계에서 열지 않는다
    expect(steps[2].codes[0].hint).toContain('파손');
  });

  it('이미 수령 중(RECEIVING)이면 도착 없이 박스부터, 번호는 PDA 와 같이 박스 = 2', () => {
    const t = trf({ boxes: [{ lpn: 'BOX-1', sku: 'SKU-A', qty: 6 }], zones: ['CHILLED'] });
    const steps = receiveSteps(t, [], 'CHILLED');
    expect(steps.map((s) => [s.n, s.title])).toEqual([[2, '박스'], [3, '낱개'], [4, '확인']]);
    expect(steps.flatMap((s) => s.codes.map((c) => c.value))).not.toContain(t.label);
    expect(receiveFlow([t])).toBe('박스 → 낱개(박스 열고 상품) → 확인(입고칸)');
    expect(receiveFlow([{ ...t, state: 'EXPECTED' }])).toMatch(/^도착\(송장\) → 박스/);
  });

  it('보는 중에 도착 등록되어 송장 코드가 빠져도 보던 코드를 그대로 가리킨다', () => {
    const boxes = [{ lpn: 'BOX-1', sku: 'SKU-A', qty: 3 }, { lpn: 'BOX-2', sku: 'SKU-A', qty: 3 }];
    const codeAt = (state: string, pos: number) => {
      const t = trf({ state, boxes });
      const codes = receiveSteps(t, [], 'AMBIENT').flatMap((s) => s.codes);
      return codes[popupIndex(pos, receiveLead(t), codes.length)].value;
    };
    expect(codeAt('EXPECTED', 0)).toBe('TRF:TRF-1:1');
    expect(codeAt('RECEIVING', 0)).toBe('BOX-1');
    for (const pos of [1, 2, 3]) expect(codeAt('RECEIVING', pos)).toBe(codeAt('EXPECTED', pos));
    expect(popupIndex(99, 1, 4)).toBe(3);
  });

  it('박스 목록이 없으면 수령(상품) → 확인, 온도대를 모르면 차량 온도대 입고칸', () => {
    const steps = receiveSteps(trf(), ['BOX-9'], 'FROZEN');
    expect(steps.map((s) => s.title)).toEqual(['수령', '확인']);
    expect(steps[1].codes.map((c) => c.value)).toEqual(['RCV-F-01']);
    expect(steps.at(-1)!.codes[0].label).toBe('3 확인 · 냉동 입고칸');
  });

  it('온도대가 둘이면 입고칸도 둘 — 입고칸은 늘 마지막', () => {
    const steps = receiveSteps(trf({ zones: ['AMBIENT', 'FROZEN'] }), [], 'AMBIENT');
    expect(steps.at(-1)!.codes.map((c) => c.value)).toEqual(['RCV-A-02', 'RCV-F-01']);
  });

  it('온도대를 모르는 줄은 입고칸을 따로 한 번 더(칸은 차량 온도대)', () => {
    const zones = receiveZonesOf([{ temperatureZone: 'CHILLED' }, { temperatureZone: null }, {}, { temperatureZone: 'CHILLED' }]);
    expect(zones).toEqual(['CHILLED', 'ANY']);
    const codes = receiveSteps(trf({ zones }), [], 'FROZEN').at(-1)!.codes;
    expect(codes.map((c) => c.value)).toEqual(['RCV-C-01', 'RCV-F-01']);
    expect(codes[1].label).toBe('3 확인 · 온도대 모름 입고칸');
    expect(receivingCodes(['FROZEN', 'ANY'], 'FROZEN')).toEqual(['RCV-F-01']);
  });
});
