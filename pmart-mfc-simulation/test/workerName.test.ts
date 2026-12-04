import { describe, expect, it } from 'vitest';
import { workerShortName } from '../src/domain/workerName';

describe('workerShortName', () => {
  it('가상 작업자 계정은 역할 + 번호', () => {
    expect(workerShortName('mfcw-pp-01')).toBe('피킹1');
    expect(workerShortName('W04')).toBe('피킹4');
    expect(workerShortName('IB2')).toBe('입고2');
    expect(workerShortName('mfcw-qc-10')).toBe('검사10');
    expect(workerShortName('mfcw-rcv-03')).toBe('적치3');
  });
  it('긴 값은 끝만', () => {
    expect(workerShortName('OP-72be6776-21ca-4210-b65d-5ee07318d053')).toBe('OP·d053');
    expect(workerShortName('W1')).toBe('피킹1');
  });
  it('실제 PDA 작업자는 서버 작업자마다 다른 id — 이름을 못 읽었거나 이름이 같아도 한 명으로 합쳐지지 않는다(2026-12-02)', async () => {
    const { observedWorkerId, setObservedWorkerName } = await import('../src/domain/workerName');
    const a = observedWorkerId('OP-aaaa1111-0000-0000-0000-000000000001');
    const b = observedWorkerId('OP-bbbb2222-0000-0000-0000-000000000002');
    expect(a).not.toBe(b);
    expect(observedWorkerId('OP-aaaa1111-0000-0000-0000-000000000001')).toBe(a);
    // 운영자 ID 는 화면 id 에 넣지 않는다(ADR-0070)
    expect(a).not.toContain('OP-');
    // 이름을 아직 못 읽음 → "PDA 작업자N"(사람마다 다름, 끝을 잘라 "…자 확인 중" 이 되지 않게)
    setObservedWorkerName(a, '작업자 확인 중');
    setObservedWorkerName(b, null);
    expect(workerShortName(a)).toMatch(/^PDA 작업자\d+$/);
    expect(workerShortName(a)).not.toBe(workerShortName(b));
    // 이름을 읽으면 이름만(사번 빼고) — 같은 이름이어도 id 는 따로
    setObservedWorkerName(a, '김민수 · 1234');
    setObservedWorkerName(b, '김민수 · 5678');
    expect(workerShortName(a)).toBe('김민수');
    expect(workerShortName(b)).toBe('김민수');
  });
});

describe('입고 번호', () => {
  it('검사·적치 계정을 켠 순서대로 입고N, 도는 동안은 그대로', async () => {
    const { assignInboundNumbers } = await import('../src/domain/workerName');
    assignInboundNumbers(['mfcw-qc-01', 'mfcw-qc-02', 'mfcw-rcv-01']);
    expect(workerShortName('mfcw-rcv-01')).toBe('입고3');
    assignInboundNumbers(['mfcw-qc-01', 'mfcw-rcv-01', 'mfcw-qc-03']);
    expect(workerShortName('mfcw-rcv-01')).toBe('입고3');
    expect(workerShortName('mfcw-qc-03')).toBe('입고2');
    assignInboundNumbers([]);
    expect(workerShortName('mfcw-qc-01')).toBe('검사1');
  });
});
