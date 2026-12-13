// "PDA 로 찍을 코드" 창의 내용과 자리 — 코드가 보던 중에 사라지거나 앞으로 되돌아가지 않는지
import { describe, expect, it } from 'vitest';
import { code128, ean13 } from '../src/domain/barcode';
import { qrEncode } from '../src/domain/qr';
import { PRACTICE_JOBS } from '../src/sim/pdaPractice';
import { cueJob, packOrder, returnJob, settle, stepIndex } from '../src/sim/scanJobs';
import type { TemperatureZone } from '../src/domain/contract';
import type { ScanCue } from '../src/sim/observedWorker';

const who = { workerId: 'OP-1', shipmentId: 'SHP-1', name: '피커', cart: 'CRT-A-01' };
const line = { orderLineId: 'L1', sku: 'SKU-A', productName: '우유', barcode: '8801115114154' };
const stop = (qty: number) => ({ location: 'A-C1-05-1-04', lotId: 'LOT-1', line, qty, otherLocations: [] as string[] });
const pack = (step: string, left: number[]) =>
  ({ kind: 'PACK', taskId: 'T2', shipmentId: 'SHP-1', step, station: 'PAK-A-02', cart: 'CRT-A-01', bag: left.map((n, i) => ({ line: { ...line, orderLineId: `L${i}` }, left: n })) }) as unknown as ScanCue;

describe('settle — 보던 자리', () => {
  it('처음에는 서버가 아는 자리, 서버가 앞서가면 따라가고 그대로면 보던 자리를 지킨다', () => {
    const first = settle(undefined, { at: 0, sig: 'a' });
    expect(first.pos).toBe(0);
    const seen = { ...first, pos: 2 };
    expect(settle(seen, { at: 0, sig: 'a' })).toBe(seen);
    expect(settle(seen, { at: 1, sig: 'a' }).pos).toBe(2);
    expect(settle(seen, { at: 3, sig: 'a' }).pos).toBe(3);
  });
  it('남은 수량이 바뀌면 서버가 아는 자리부터 다시', () => {
    expect(settle({ at: 1, sig: '2', pos: 2 }, { at: 1, sig: '1' })).toEqual({ at: 1, sig: '1', pos: 1 });
  });
  it('앞 코드가 빠져도(도착 등록) 보던 코드, 범위를 넘지 않는다', () => {
    const steps = PRACTICE_JOBS[0].steps.slice(0, 3);
    expect(stepIndex({ at: 0, sig: '', pos: 2 }, { steps, lead: 1 })).toBe(1);
    expect(stepIndex({ at: 0, sig: '', pos: 0 }, { steps, lead: 1 })).toBe(0);
    expect(stepIndex({ at: 0, sig: '', pos: 9 }, { steps })).toBe(2);
  });
});

describe('cueJob — 피킹·포장 코드 순서', () => {
  it('피킹은 장바구니 → 선반 → 상품. 장바구니를 찍어도 같은 줄이라 자리가 이어진다', () => {
    const cart = cueJob({ kind: 'CART', taskId: 'T1', cart: 'CRT-A-01', next: stop(2) } as unknown as ScanCue, who);
    const pick = cueJob({ kind: 'PICK', taskId: 'T1', index: 1, total: 2, stop: stop(2) } as unknown as ScanCue, who);
    expect(cart.steps.map((s) => s.value)).toEqual(['CRT-A-01', 'A-C1-05-1-04', '8801115114154']);
    expect([cart.key, cart.sig]).toEqual([pick.key, pick.sig]);
    expect([cart.at, pick.at]).toEqual([0, 1]);
    expect(pick.steps[0].value).toBe('CRT-A-01');
    expect(pick.steps[2].hint).toContain('2번 찍기');
  });
  it('포장은 패킹대 → 장바구니 → 배차(안내) → 상품 → 랙, 다 담으면 랙 자리', () => {
    const j = cueJob(pack('STATION', [2, 1]), who);
    expect(j.steps.map((s) => s.value ?? '-')).toEqual(['PAK-A-02', 'CRT-A-01', '-', '8801115114154', '8801115114154', 'DSP-A-01', 'DSP-A-02']);
    expect(j.at).toBe(0);
    const bag = cueJob(pack('BAG', [1]), who);
    expect(bag.steps[bag.at].value).toBe('8801115114154');
    const rack = cueJob(pack('RACK', []), who);
    expect(rack.steps[rack.at].rack).toBe('DSP-A-01');
    expect(rack.key).toBe(j.key);
  });
  it('바코드가 없는 상품은 코드 대신 안내', () => {
    const s = { ...stop(1), line: { ...line, barcode: null } };
    const j = cueJob({ kind: 'PICK', taskId: 'T1', index: 1, total: 1, stop: s } as unknown as ScanCue, who);
    expect(j.steps[2]).toMatchObject({ noteKind: 'none' });
    expect(j.steps[2].value).toBeUndefined();
  });
});

describe('포장 — 온도대마다 묶어 담고 봉투마다 밀봉(PDA 는 봉투 하나에 한 온도대)', () => {
  const zoned = (...zs: (TemperatureZone | null)[]) => zs.map((zone, i) => ({ line: { ...line, orderLineId: `L${i}`, barcode: `B${i}` }, left: 1, zone }));
  const packCue = (step: string, bag: unknown[]) => ({ kind: 'PACK', taskId: 'T3', shipmentId: 'SHP-1', step, station: 'PAK-A-02', cart: 'CRT-A-01', bag }) as unknown as ScanCue;
  const shown = (bag: unknown[], step = 'BAG') => cueJob(packCue(step, bag), who).steps.map((s) => s.value ?? s.step);

  it('처음 나온 온도대 순으로 묶고, 같은 온도대 안은 원래 순서, 모르는 온도대는 맨 뒤', () => {
    const order = packOrder(zoned('AMBIENT', 'FROZEN', null, 'AMBIENT', 'CHILLED', 'FROZEN'));
    expect(order.map((b) => b.line.orderLineId)).toEqual(['L0', 'L3', 'L1', 'L5', 'L4', 'L2']);
  });

  it('온도대가 바뀌는 자리마다 밀봉 안내, 한 온도대(또는 모름)뿐이면 밀봉 안내를 더하지 않는다', () => {
    expect(shown(packOrder(zoned('CHILLED', 'FROZEN', 'CHILLED')))).toEqual(['PAK-A-02', 'CRT-A-01', '배차 요청', 'B0', 'B2', '봉투 밀봉', 'B1', 'DSP-A-01', 'DSP-A-02']);
    expect(shown(packOrder(zoned('CHILLED', null, 'FROZEN')))).toEqual(['PAK-A-02', 'CRT-A-01', '배차 요청', 'B0', '봉투 밀봉', 'B2', 'B1', 'DSP-A-01', 'DSP-A-02']);
    expect(shown(zoned('CHILLED', 'CHILLED'))).not.toContain('봉투 밀봉');
    expect(shown(zoned(null, null))).not.toContain('봉투 밀봉');
  });

  it('담기는 첫 상품부터, 앞 봉투를 밀봉하면(그 줄이 빠짐) 다음 온도대 첫 상품부터 다시, 다 담으면 랙', () => {
    const all = packOrder(zoned('CHILLED', 'FROZEN', 'CHILLED'));
    const j = cueJob(packCue('BAG', all), who);
    expect(j.steps[j.at].value).toBe('B0');
    const after = cueJob(packCue('BAG', all.filter((b) => b.zone === 'FROZEN')), who);
    expect(after.steps.map((s) => s.value ?? s.step).slice(3)).toEqual(['B1', 'DSP-A-01', 'DSP-A-02']);
    const spot = settle({ at: j.at, sig: j.sig, pos: 5 }, after);
    expect(after.steps[stepIndex(spot, after)].value).toBe('B1');
    const rack = cueJob(packCue('RACK', []), who);
    expect(rack.steps[rack.at].rack).toBe('DSP-A-01');
  });
});

describe('returnJob', () => {
  it('기다리는 반납이 없으면 없다', () => {
    expect(returnJob({ returnArrivals: [], skuBarcodes: new Map() } as never)).toBeNull();
  });
  it('반품 칸은 상품 온도대마다 하나(모르면 상온 칸), 그다음 상품', () => {
    const arrival = (...zones: (string | null)[]) => ({
      returnArrivals: [{ arrivalId: 'A1', purpose: 'CLAIM_RETURN', lines: zones.map((temperatureZone, i) => ({ sku: `S-${i}`, qty: 1, temperatureZone })) }],
      skuBarcodes: new Map(),
    });
    const values = (...zones: (string | null)[]) => returnJob(arrival(...zones) as never)!.steps.map((s) => s.value);
    expect(values('CHILLED', 'AMBIENT', 'CHILLED')).toEqual(['RTN-A-01', 'RTN-C-01', 'S-0', 'S-1', 'S-2']);
    expect(values('FROZEN')).toEqual(['RTN-F-01', 'S-0']);
    expect(values(null)).toEqual(['RTN-A-01', 'S-0']);
  });
  it('줄 온도대가 없으면 재고에서 읽은 상품 온도대로, 그래도 모르면 상온 칸에 이유를 적는다', () => {
    const real = {
      returnArrivals: [{ arrivalId: 'A2', purpose: 'CLAIM_RETURN', lines: [{ sku: 'S-C', qty: 1, temperatureZone: null }, { sku: 'S-X', qty: 2, temperatureZone: null }] }],
      skuBarcodes: new Map(),
    };
    const j = returnJob(real as never, (s) => (s === 'S-C' ? 'CHILLED' : null))!;
    expect(j.steps.map((s) => s.value)).toEqual(['RTN-A-01', 'RTN-C-01', 'S-C', 'S-X']);
    expect(j.steps[0].hint).toContain('온도대 모르는');
    expect(j.steps[1].hint).not.toContain('온도대 모르는');
    expect(j.steps[2].hint).not.toContain('온도대 모름');
    expect(j.steps[3].hint).toContain('온도대 모름');
    // 재고에서 온도대를 나중에 읽으면 칸이 바뀌고 처음 코드부터
    const later = returnJob(real as never, (s) => (s === 'S-C' ? 'CHILLED' : 'FROZEN'))!;
    expect(later.steps.map((s) => s.value)).toEqual(['RTN-C-01', 'RTN-F-01', 'S-C', 'S-X']);
    expect(later.key).not.toBe(j.key);
    expect(later.steps.some((s) => s.hint.includes('온도대 모름'))).toBe(false);
  });
});

describe('PDA 목업 앱 연습 코드', () => {
  it('일마다 이름이 다르고, 찍을 코드는 모두 QR 로 그려진다', () => {
    expect(new Set(PRACTICE_JOBS.map((j) => j.id)).size).toBe(PRACTICE_JOBS.length);
    for (const j of PRACTICE_JOBS)
      for (const s of j.steps) {
        if (!s.value) expect(s.note).toBeTruthy();
        else expect(qrEncode(s.value), s.value).not.toBeNull();
      }
  });
  it('1차원 바코드로 바꿔 봐도 모두 그려진다(검사 숫자가 안 맞는 예시 상품은 Code128)', () => {
    for (const v of PRACTICE_JOBS.flatMap((j) => j.steps.flatMap((s) => (s.value ? [s.value] : [])))) expect(ean13(v) ?? code128(v), v).not.toBeNull();
  });
});
