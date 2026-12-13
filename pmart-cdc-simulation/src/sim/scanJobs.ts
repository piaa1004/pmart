// "PDA 로 찍을 코드" 창(ui/ScanWindow)의 내용 — 실서버 한 건의 지금 단계(backend/http/lanRun)를 코드 한 줄로 세운다. MFC 시뮬레이터 sim/scanJobs 와 같은 모양.
import type { RunStep, ScanCode } from '../backend/http/lanRun';

export interface ScanStep {
  /** 보던 자리를 찾는 이름 — 끝난 코드가 앞에서 빠져도 같은 코드를 가리킨다 */
  id: string;
  /** 무엇을 찍나(크게) */
  step: string;
  /** 한 줄 설명 */
  hint: string;
  /** 찍을 코드 — 없으면 note 안내만 */
  value?: string;
  note?: string;
}

export interface ScanJob {
  /** 단계가 바뀌면 다른 이름 — 자리를 처음부터 센다 */
  id: string;
  tab: string;
  title: string;
  trfId?: string;
  steps: ScanStep[];
}

/** 이름의 " — " 뒤는 설명으로. 같은 이름이 여럿이면 1/3 처럼 번호를 붙인다 */
export function codeSteps(codes: ScanCode[]): ScanStep[] {
  const count = new Map<string, number>();
  for (const c of codes) count.set(c.label, (count.get(c.label) ?? 0) + 1);
  const seen = new Map<string, number>();
  return codes.map((c) => {
    const n = (seen.get(c.label) ?? 0) + 1;
    seen.set(c.label, n);
    const [step, ...rest] = c.label.split(' — ');
    const total = count.get(c.label)!;
    return { id: c.id ?? c.value, step: total > 1 ? `${step} ${n}/${total}` : step, hint: rest.join(' — '), value: c.value };
  });
}

/** 지금 단계 → 창 한 건. PDA 가 찍을 코드가 없는 단계면 null */
export function runJob(s: Pick<RunStep, 'name' | 'scan' | 'trfId'> | null | undefined): ScanJob | null {
  if (!s?.scan?.length) return null;
  const name = s.name.split(' — ')[0];
  return { id: `run:${s.trfId ?? ''}:${name}`, tab: name.replace(/^PDA /, ''), title: name, ...(s.trfId ? { trfId: s.trfId } : {}), steps: codeSteps(s.scan) };
}

/** 보던 코드의 번호 — 그 코드를 다 찍어 빠졌으면 남은 첫 코드 */
export function stepIndex(job: Pick<ScanJob, 'steps'>, id: string | undefined): number {
  return Math.max(0, job.steps.findIndex((s) => s.id === id));
}

/** 새 박스 번호 n 개 — 이미 쓴 박스 번호는 건너뛴다(닫은 박스를 다시 찍으면 PDA 가 거절) */
export function freeBoxes(base: string, used: readonly string[], n: number): string[] {
  const out: string[] = [];
  for (let i = 1; out.length < n; i++) if (!used.includes(`${base}-${i}`)) out.push(`${base}-${i}`);
  return out;
}
