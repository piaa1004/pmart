// 실서버 한 건 돌리기 상태 — 패널(설정 탭) 밖에 둔다. 3D 를 누르면 왼쪽 패널이 구역 탭으로 바뀌며 설정 탭이 닫혀
// 진행 단계·PDA 코드 팝업이 함께 사라지던 것(사용자 2026-11-26 "화면 누르니까 팝업창이 없어졌어"). 돌던 실행은 그대로 이어지고 화면만 다시 붙는다.
import { useSyncExternalStore } from 'react';
import type { RunStep, ScanCode } from '../backend/http/lanRun';

/** 이름·코드만(토큰·개인정보 없음) */
export interface KeptRun {
  trfId: string;
  mfcId: string;
  name: string;
  scan: ScanCode[];
}

export interface LanRunState {
  steps: RunStep[] | null;
  busy: boolean;
  mfcId: string;
  mode: 'auto' | 'pda';
  /** PDA 코드 창을 접었나. null = 고른 적 없음(할 일이 있으면 펼침). PDA 단계로 넘어가거나 멈추면 다시 펼친다 */
  hideScan: boolean | null;
  /** 새로고침으로 끊긴 실행의 마지막 코드 — 이어 하기 전까지 그대로 보인다 */
  kept?: KeptRun | null;
  lastStep?: string;
  /** 오른쪽 탭에 흐름을 보일 TRF(실서버) */
  trfId?: string;
}

const KEEP = 'cdc-sim-lan-trf';
const KEEP_RUN = 'cdc-sim-lan-run';
const KEEP_MINI = 'cdc-sim-scan-mini';
const store = typeof sessionStorage === 'undefined' ? null : sessionStorage;
const kept = store?.getItem(KEEP) ?? null;
function keptRun(): KeptRun | null {
  try {
    return JSON.parse(store?.getItem(KEEP_RUN) ?? 'null') as KeptRun | null;
  } catch {
    return null;
  }
}
const mini = store?.getItem(KEEP_MINI) ?? null;
let state: LanRunState = { steps: null, busy: false, mfcId: 'MFC-BJG-01', mode: 'pda', hideScan: mini == null ? null : mini === '1', kept: keptRun(), ...(kept ? { trfId: kept } : {}) };
const subs = new Set<() => void>();

/** 새로고침 뒤 이어 하기로 남길 것 — PDA 모드의 도는 단계(코드가 없어도). 자동 모드는 남기지 않는다 */
export function keepRun(cur: Pick<RunStep, 'name' | 'scan' | 'trfId'>, s: Pick<LanRunState, 'mode' | 'mfcId'>): KeptRun | null {
  if (!cur.trfId || (s.mode !== 'pda' && !cur.scan?.length)) return null;
  return { trfId: cur.trfId, mfcId: s.mfcId, name: cur.name, scan: cur.scan ?? [] };
}

export function setLanRun(p: Partial<LanRunState>) {
  const next = { ...state, ...p };
  const cur = next.steps?.at(-1);
  const name = cur && `${cur.name}${cur.state === 'fail' ? '|fail' : ''}`;
  if (p.steps && name !== state.lastStep) {
    next.lastStep = name;
    if (cur && (cur.name.startsWith('PDA') || cur.state === 'fail')) next.hideScan = false;
  }
  // 실행이 끝나거나 새로 시작하면 지우고, 도는 동안에는 마지막 단계를 남긴다 — 코드가 없는 단계(배차·입차 등)도 이어 하기가 남게(PDA 모드)
  if (p.busy !== undefined) next.kept = null;
  if (p.steps && next.busy && cur?.state === 'run' && cur.trfId) next.kept = keepRun(cur, next);
  if (next.kept !== state.kept) {
    if (next.kept) store?.setItem(KEEP_RUN, JSON.stringify(next.kept));
    else store?.removeItem(KEEP_RUN);
  }
  if (next.hideScan !== state.hideScan && next.hideScan != null) store?.setItem(KEEP_MINI, next.hideScan ? '1' : '0');
  state = next;
  // 보던 TRF 는 새로고침해도 남김(사용자 2026-11-26 "도착 보내기 단추가 있던 탭이 없어졌어")
  if ('trfId' in p && typeof sessionStorage !== 'undefined') {
    if (next.trfId) sessionStorage.setItem(KEEP, next.trfId);
    else sessionStorage.removeItem(KEEP);
  }
  for (const f of subs) f();
}

export function useLanRun(): LanRunState {
  return useSyncExternalStore(
    (f) => {
      subs.add(f);
      return () => subs.delete(f);
    },
    () => state,
  );
}

/** 지금 값(훅 밖) */
export function lanRunSnapshot(): LanRunState {
  return state;
}
