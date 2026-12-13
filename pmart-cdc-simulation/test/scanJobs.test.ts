// "PDA 로 찍을 코드" 창의 내용과 자리, 새로고침 뒤에도 남는 실행 기억
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { qrEncode } from '../src/domain/qr';
import { PRACTICE_JOBS } from '../src/sim/pdaPractice';
import { codeSteps, freeBoxes, runJob, stepIndex } from '../src/sim/scanJobs';

describe('runJob', () => {
  const scan = [
    { label: '위치 — 여기서 B-6 2개 집기', value: 'LOC-1', id: 'K1|LOC-1|B-6|loc' },
    { label: '상품 B-6 — 2번 찍기', value: 'B-6', id: 'K1|LOC-1|B-6|sku' },
    { label: '위치 — 여기서 B-6 1개 집기', value: 'LOC-2', id: 'K1|LOC-2|B-6|loc' },
    { label: '상품 B-6 — 1번 찍기', value: 'B-6', id: 'K1|LOC-2|B-6|sku' },
  ];
  it('찍을 코드가 없는 단계는 없음', () => {
    expect(runJob({ name: 'Wave 만들기' })).toBeNull();
    expect(runJob({ name: 'PDA 피킹', scan: [] })).toBeNull();
  });
  it('이름과 설명을 나누고, 같은 이름은 번호를 붙인다', () => {
    const j = runJob({ name: 'PDA 상차 — 도크 스캔 → 차량 스캔', scan, trfId: 'T1' })!;
    expect([j.tab, j.title, j.id]).toEqual(['상차', 'PDA 상차', 'run:T1:PDA 상차']);
    expect(j.steps[0]).toMatchObject({ step: '위치', hint: '여기서 B-6 2개 집기', value: 'LOC-1' });
    expect(codeSteps([{ label: '검품할 박스', value: 'A' }, { label: '검품할 박스', value: 'B' }]).map((s) => s.step)).toEqual(['검품할 박스 1/2', '검품할 박스 2/2']);
  });
  it('보던 코드를 다 찍어 빠지면 남은 첫 코드 — 같은 상품이 다음 칸에 또 있어도 그 칸 위치부터', () => {
    const seen = scan[1].id;
    expect(stepIndex(runJob({ name: 'PDA 피킹', scan })!, seen)).toBe(1);
    const left = runJob({ name: 'PDA 피킹', scan: scan.slice(2) })!;
    expect(left.steps[stepIndex(left, seen)].value).toBe('LOC-2');
  });
});

describe('freeBoxes', () => {
  it('닫은 박스 번호를 다시 내지 않는다', () => {
    expect(freeBoxes('BOX-X', [], 2)).toEqual(['BOX-X-1', 'BOX-X-2']);
    expect(freeBoxes('BOX-X', ['BOX-X-1'], 1)).toEqual(['BOX-X-2']);
  });
});

describe('PDA 목업 앱 연습 코드', () => {
  it('일마다 이름이 다르고, 찍을 코드는 모두 QR 로 그려진다', () => {
    expect(new Set(PRACTICE_JOBS.map((j) => j.id)).size).toBe(PRACTICE_JOBS.length);
    for (const s of PRACTICE_JOBS.flatMap((j) => j.steps)) expect(qrEncode(s.value!), s.value).not.toBeNull();
  });
});

describe('lanRunStore — 새로고침', () => {
  beforeEach(() => {
    const m = new Map<string, string>();
    vi.stubGlobal('sessionStorage', { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => void m.set(k, v), removeItem: (k: string) => void m.delete(k) });
    vi.resetModules();
  });
  const run = { name: 'PDA 검품', state: 'run' as const, detail: '', trfId: 'T1', scan: [{ label: '검품할 박스', value: 'BOX-1' }] };
  it('도는 중의 코드는 새로 열어도 남고, 끝나면 지워진다', async () => {
    const a = await import('../src/ui/lanRunStore');
    a.setLanRun({ busy: true, steps: [], mfcId: 'MFC-SEJ-01' });
    a.setLanRun({ steps: [run] });
    vi.resetModules();
    const b = await import('../src/ui/lanRunStore');
    expect(b.lanRunSnapshot()).toMatchObject({ busy: false, kept: { trfId: 'T1', mfcId: 'MFC-SEJ-01', name: 'PDA 검품', scan: run.scan } });
    b.setLanRun({ busy: true, steps: [] });
    expect(b.lanRunSnapshot().kept).toBeNull();
    b.setLanRun({ steps: [run] });
    b.setLanRun({ busy: false });
    vi.resetModules();
    expect((await import('../src/ui/lanRunStore')).lanRunSnapshot().kept).toBeNull();
  });
  it('PDA 모드에서 코드가 없는 단계(배차·입차 등)에 새로고침해도 이어 하기가 남는다 — 자동 모드는 남기지 않는다', async () => {
    const a = await import('../src/ui/lanRunStore');
    a.setLanRun({ busy: true, steps: [], mfcId: 'MFC-SEJ-01', mode: 'pda' });
    a.setLanRun({ steps: [{ name: '입차 (trips check-ins)', state: 'run', detail: '', trfId: 'T2' }] });
    vi.resetModules();
    const b = await import('../src/ui/lanRunStore');
    expect(b.lanRunSnapshot().kept).toMatchObject({ trfId: 'T2', name: '입차 (trips check-ins)', scan: [] });
    expect(b.keepRun({ name: '분류', trfId: 'T2' }, { mode: 'auto', mfcId: 'M' })).toBeNull();
    expect(b.keepRun({ name: '할당' }, { mode: 'pda', mfcId: 'M' })).toBeNull();
  });
  it('접어 두면 그대로, PDA 단계가 바뀌거나 멈추면 다시 펼친다', async () => {
    const a = await import('../src/ui/lanRunStore');
    a.setLanRun({ busy: true, steps: [run] });
    a.setLanRun({ hideScan: true });
    a.setLanRun({ steps: [{ ...run, detail: '다시 읽음' }] });
    expect(a.lanRunSnapshot().hideScan).toBe(true);
    a.setLanRun({ steps: [{ ...run, name: '출차' }] });
    expect(a.lanRunSnapshot().hideScan).toBe(true);
    a.setLanRun({ steps: [{ ...run, name: 'PDA 상차' }] });
    expect(a.lanRunSnapshot().hideScan).toBe(false);
  });
});
