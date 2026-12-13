// "PDA 로 찍을 코드" 창 — 피킹·패킹·입고·회수품 어느 일이든 같은 자리에 코드 하나씩 크게.
// - 3D 장면·오른쪽 패널과 따로 떠 있다: 화면을 돌리거나 다른 메뉴를 눌러도 그대로. 머리를 끌어 옮기고(자리는 이 브라우저가 기억), 접으면 같은 자리에 막대로 남는다.
// - 새로고침해도 보던 일·순서로 돌아온다(sessionStorage — 일 이름과 순서만, 토큰·개인정보 없음).
// - "새 창"은 코드만 있는 작은 창(항상 위에 뜨는 창을 지원하는 브라우저면 그것으로). 같은 화면을 옮겨 그리는 것이라 서버를 더 부르지 않는다.
import { useCallback, useEffect, useReducer, useRef, useState, type CSSProperties, type KeyboardEvent, type PointerEvent, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { useApp, useTick, useView } from '../app/context';
import { ean13 } from '../domain/barcode';
import { workerRoleName } from '../domain/workerName';
import { inboundJobs } from '../sim/inboundTrack';
import type { ObservedWorker, ScanCue } from '../sim/observedWorker';
import { PRACTICE_JOBS } from '../sim/pdaPractice';
import { returnInspectClaimed } from '../sim/realWorker';
import { pendingReturnInspection } from '../sim/returnInspectView';
import { cueJob, inboundJob, liveInbound, returnInspectJob, returnJob, settle, stepIndex, type ScanJob, type ScanSpot } from '../sim/scanJobs';
import type { Simulation } from '../sim/simulation';
import { CodeImage } from './Barcode';
import { OrderNo } from './OrderNo';
import { useScanView } from './scanView';

const STATE_KEY = 'pmart-sim-scan';
const PLACE_KEY = 'pmart-sim-scan-place';
/** 기억하는 건 수 — 넘으면 오래된 것부터 지운다 */
const KEEP = 60;

interface Memo {
  jobId: string | null;
  mini: boolean | null;
  spots: Record<string, ScanSpot>;
}

function read<T>(store: () => Storage, key: string, fallback: T): T {
  try {
    const raw = store().getItem(key);
    return raw ? { ...fallback, ...(JSON.parse(raw) as T) } : fallback;
  } catch {
    return fallback;
  }
}
function write(store: () => Storage, key: string, v: unknown) {
  try {
    store().setItem(key, JSON.stringify(v));
  } catch {
    /* 저장소를 못 쓰면 이번 화면에서만 기억한다 */
  }
}

/** 13자리 상품 바코드는 EAN-13, 검사 숫자가 안 맞는 예시 값은 Code128 로(둘 다 PDA 가 같은 값으로 읽는다) */
const kindOf = (v: string) => (ean13(v) ? 'ean13' : 'code128');

/** 서버에서 읽은 지금 이름, 모르면 역할 이름 */
function nameOf(sim: Simulation, w: ObservedWorker): string {
  const n = sim.board?.workerName(w.workerId);
  return n && n !== '작업자 확인 중' ? n.split(' · ')[0] : workerRoleName(w.id);
}

/** 지금 PDA 로 하는 일 모두 — 피킹·패킹 → 입고 → 회수품. MOCK 화면이면 PDA 앱 목 모드 연습 코드 */
function useJobs(): { jobs: readonly ScanJob[]; practice: boolean; putOnRack: (w: string) => void } {
  const { sim } = useApp();
  // 출하대기 랙 코드는 서버에 랙이 올라가거나 "두었어요"를 누를 때까지 남긴다 — 3D 작업자는 그 전에 다음 자리로 간다(REAL_LINK.rackAutoSec)
  const racks = useRef(new Map<string, { cue: Extract<ScanCue, { kind: 'PACK' }>; name: string }>());
  const placed = useRef(new Set<string>());
  const putOnRack = useCallback((taskId: string) => void placed.current.add(taskId), []);
  if (!sim.real) return { jobs: PRACTICE_JOBS, practice: true, putOnRack };
  const jobs: ScanJob[] = [];
  for (const w of sim.observedWorkers) {
    const name = nameOf(sim, w);
    const c = w.cue;
    const rack = racks.current.get(w.workerId);
    if (c?.kind === 'PACK' && c.step === 'RACK') racks.current.set(w.workerId, { cue: c, name });
    else if (c) racks.current.delete(w.workerId);
    else if (rack && (placed.current.has(rack.cue.taskId) || sim.serverRack(rack.cue.shipmentId))) racks.current.delete(w.workerId);
    const held = racks.current.get(w.workerId)?.cue;
    const cue = c ?? held ?? null;
    if (!cue || (cue.kind === 'PACK' && placed.current.has(cue.taskId))) continue;
    const shipmentId = 'shipmentId' in cue ? cue.shipmentId : (w.pda?.shipmentId ?? null);
    const cart = cue.kind === 'PICK' && shipmentId ? (sim.serverCart(shipmentId) ?? sim.cartFor(shipmentId)) : null;
    jobs.push(cueJob(cue, { workerId: w.workerId, shipmentId, name, cart }));
  }
  for (const j of liveInbound(inboundJobs(sim.dcArrivals, sim.inboundScan.items, sim.inboundScan.done))) {
    const trf = j.trfId ? sim.trfInfo(j.trfId) : null;
    const job = inboundJob(j, trf?.short ?? j.label);
    if (job && !jobs.some((x) => x.id === job.id)) jobs.push(job);
  }
  if (sim.board) {
    const a = returnJob(sim.board, (sku) => sim.skuZone(sku));
    if (a) jobs.push(a);
    const b = returnInspectJob(pendingReturnInspection(sim.board.returnReceipts, returnInspectClaimed));
    if (b) jobs.push(b);
  }
  return { jobs, practice: false, putOnRack };
}

/** 새 창 — 항상 위에 뜨는 작은 창(Document Picture-in-Picture), 없으면 보통 팝업 */
async function openPop(): Promise<Window | null> {
  const pip = (window as unknown as { documentPictureInPicture?: { requestWindow(o: { width: number; height: number }): Promise<Window> } }).documentPictureInPicture;
  if (pip) {
    try {
      return await pip.requestWindow({ width: 420, height: 600 });
    } catch {
      /* 막혔으면 보통 팝업으로 */
    }
  }
  return window.open('', 'pmart-scan', 'popup,width=440,height=640');
}

export function ScanWindow() {
  const { sim, controller } = useApp();
  useTick();
  const view = useView();
  const codeView = useScanView();
  const { jobs, practice, putOnRack } = useJobs();
  const memo = useRef<Memo>(read(() => sessionStorage, STATE_KEY, { jobId: null, mini: null, spots: {} }));
  const [, redraw] = useReducer((n: number) => n + 1, 0);
  const save = () => {
    const keys = Object.keys(memo.current.spots);
    for (const k of keys.slice(0, Math.max(0, keys.length - KEEP))) delete memo.current.spots[k];
    write(() => sessionStorage, STATE_KEY, memo.current);
    redraw();
  };

  // 3D 나 주문 목록에서 작업자·주문을 고르면 이 창도 그 일로(고른 것을 풀어도 창은 그대로)
  const worker = view.selection?.kind === 'worker' ? view.selection.id : null;
  const wantWorker = worker ? (sim.observedWorkers.find((w) => w.id === worker)?.workerId ?? null) : null;
  const wantShipment = view.scanShipment;
  const want = jobs.find((j) => (wantWorker && j.workerId === wantWorker) || (wantShipment && j.shipmentId === wantShipment))?.id ?? null;
  const lastWant = useRef<string | null>(null);
  if (want !== lastWant.current) {
    lastWant.current = want;
    if (want) memo.current.jobId = want;
  }

  const [pop, setPop] = useState<Window | null>(null);
  const [blocked, setBlocked] = useState(false);
  useEffect(() => {
    if (!pop) return;
    const gone = () => setPop(null);
    const close = () => pop.close();
    pop.addEventListener('pagehide', gone);
    pop.addEventListener('resize', redraw);
    window.addEventListener('pagehide', close);
    // 본 화면 탭이 가려지면 화면 박자(useFrame)가 멈춘다 — 새 창이 스스로 다시 그린다
    const t = pop.setInterval(redraw, 500);
    return () => {
      pop.clearInterval(t);
      pop.removeEventListener('pagehide', gone);
      pop.removeEventListener('resize', redraw);
      window.removeEventListener('pagehide', close);
    };
  }, [pop]);
  useEffect(() => {
    if (pop) pop.document.documentElement.dataset.theme = view.theme;
  }, [pop, view.theme]);
  const popOut = async () => {
    const w = await openPop();
    setBlocked(!w);
    if (!w) return;
    w.document.title = 'PDA 로 찍을 코드';
    w.document.documentElement.lang = 'ko';
    w.document.head.replaceChildren(...[...document.querySelectorAll('style, link[rel="stylesheet"]')].map((n) => n.cloneNode(true)));
    w.document.body.replaceChildren();
    w.document.body.className = 'scan-pop';
    setPop(w);
  };

  const job = jobs.find((j) => j.id === memo.current.jobId) ?? jobs[0] ?? null;
  const spot = job ? settle(memo.current.spots[job.key], job) : null;
  const i = job && spot ? stepIndex(spot, job) : 0;
  const step = job?.steps[i] ?? null;
  // 처음에는 실서버면 펼침, MOCK 이면 접힘(연습할 때만 연다)
  const mini = memo.current.mini ?? practice;
  const setMini = (v: boolean) => {
    memo.current.mini = v;
    save();
  };
  const choose = (id: string) => {
    memo.current.jobId = id;
    save();
  };
  const move = (d: number) => {
    if (!job || !spot) return;
    const to = i + d;
    if (to < 0 || to >= job.steps.length) return;
    memo.current.jobId = job.id;
    delete memo.current.spots[job.key]; // 맨 뒤로 — 오래된 것부터 지워지게
    memo.current.spots[job.key] = { ...spot, pos: to + (job.lead ?? 0) };
    if (d > 0 && job.workerId && job.passAt === i) sim.passScan(job.workerId);
    save();
  };
  const onKey = (e: KeyboardEvent) => {
    if (e.key !== 'ArrowRight' && e.key !== 'ArrowLeft') return;
    e.preventDefault();
    e.stopPropagation();
    move(e.key === 'ArrowRight' ? 1 : -1);
  };

  const size = pop ? Math.max(180, Math.min(pop.innerWidth - 56, pop.innerHeight - 290)) : 232;
  const body = job && step && (
    <div className="scw-body" tabIndex={-1} onKeyDown={onKey}>
      {jobs.length > 1 && (
        <div className="scw-tabs" role="tablist" aria-label="지금 하는 일">
          {jobs.map((j) => (
            <button key={j.id} role="tab" aria-selected={j.id === job.id} className={j.id === job.id ? 'on' : undefined} onClick={() => choose(j.id)}>
              {j.tab}
            </button>
          ))}
        </div>
      )}
      <div className="scw-title">
        {job.shipmentId && (
          <b>
            주문 <OrderNo shipmentId={job.shipmentId} />
          </b>
        )}
        <span>{job.title}</span>
      </div>
      <div className="scw-step">
        <b>{step.step}</b>
        <span>{step.hint}</span>
      </div>
      {step.value ? (
        <div className="scw-code">
          <CodeImage value={step.value} kind={kindOf(step.value)} mode={codeView.mode} size={codeView.mode === 'qr' ? size : size + 100} height={120} />
          <code>{step.value}</code>
        </div>
      ) : (
        <div className={`scw-code scw-note k-${step.noteKind ?? 'check'}`}>{step.note}</div>
      )}
      <div className="scw-nav">
        <button disabled={i === 0} onClick={() => move(-1)}>
          이전
        </button>
        <span>
          {i + 1} / {job.steps.length}
        </span>
        <button className="next" disabled={i >= job.steps.length - 1} onClick={() => move(1)}>
          다음
        </button>
      </div>
      {(step.rack || step.place || (i === job.steps.length - 1 && job.done)) && (
        <div className="scw-foot">
          {i === job.steps.length - 1 && job.done && <span>{job.done}</span>}
          {step.rack && job.workerId && (
            <button
              className="link"
              onClick={() => {
                putOnRack(job.key.replace(/:pack$/, ''));
                sim.passScan(job.workerId!, step.rack);
                save();
              }}
            >
              이 랙에 두었어요
            </button>
          )}
          {step.place && !practice && !pop && (
            <button className="link" onClick={() => controller.focusBackendCode(step.place!)}>
              3D 에서 보기
            </button>
          )}
        </div>
      )}
    </div>
  );
  const empty = <div className="scw-empty">지금 PDA 가 하는 일이 없어요. PDA 에서 작업을 시작하면 찍을 코드가 여기에 나와요.</div>;

  return (
    <>
      <Floating mini={mini || !!pop}>
        {(grip) => (
          <>
            <div className="scw-h" {...grip}>
              <b>PDA 로 찍을 코드</b>
              <span>{pop ? '새 창에 떠 있어요' : mini && step ? (practice ? '목업 앱 연습' : step.step) : practice ? '목업 앱 연습' : ''}</span>
              {pop ? (
                <button onClick={() => pop.close()}>여기로 가져오기</button>
              ) : (
                <>
                  <button onClick={() => void popOut()} title="코드만 있는 작은 창으로">
                    새 창
                  </button>
                  <button onClick={() => setMini(!mini)}>{mini ? '펼치기' : '접기'}</button>
                </>
              )}
            </div>
            {blocked && !pop && <div className="scw-empty">브라우저가 새 창을 막았어요. 주소창의 팝업 차단을 풀고 다시 눌러 주세요.</div>}
            {!mini && !pop && (body ?? empty)}
          </>
        )}
      </Floating>
      {pop && createPortal(<div className="scw scw-popped">{body ?? empty}</div>, pop.document.body)}
    </>
  );
}

interface Place {
  x: number | null;
  y: number | null;
}
interface Grip {
  onPointerDown: (e: PointerEvent<HTMLDivElement>) => void;
  onPointerMove: (e: PointerEvent<HTMLDivElement>) => void;
  onPointerUp: (e: PointerEvent<HTMLDivElement>) => void;
}

/** 끌어 옮기는 틀 — 옮긴 적이 없으면 3D 칸 오른쪽 아래(CSS), 옮겼으면 그 자리. 창이 작아져도 화면 밖으로 나가지 않는다 */
function Floating({ mini, children }: { mini: boolean; children: (grip: Grip) => ReactNode }) {
  const view = useView();
  const ref = useRef<HTMLDivElement | null>(null);
  const drag = useRef<{ dx: number; dy: number } | null>(null);
  const [place, setPlace] = useState<Place>(() => read(() => localStorage, PLACE_KEY, { x: null, y: null }));
  const clamp = (x: number, y: number): Place => {
    const el = ref.current;
    return { x: Math.max(8, Math.min(x, window.innerWidth - (el?.offsetWidth ?? 380) - 8)), y: Math.max(8, Math.min(y, window.innerHeight - (el?.offsetHeight ?? 60) - 8)) };
  };
  // 펼치거나 브라우저 창 크기가 바뀌면 화면 안으로
  useEffect(() => {
    const fit = () => setPlace((p) => (p.x == null || p.y == null ? p : clamp(p.x, p.y)));
    fit();
    window.addEventListener('resize', fit);
    return () => window.removeEventListener('resize', fit);
  }, [mini]);
  const grip: Grip = {
    onPointerDown: (e) => {
      if ((e.target as HTMLElement).closest('button') || !ref.current) return;
      const r = ref.current.getBoundingClientRect();
      drag.current = { dx: e.clientX - r.left, dy: e.clientY - r.top };
      e.currentTarget.setPointerCapture(e.pointerId);
    },
    onPointerMove: (e) => {
      if (drag.current) setPlace(clamp(e.clientX - drag.current.dx, e.clientY - drag.current.dy));
    },
    onPointerUp: () => {
      if (!drag.current) return;
      drag.current = null;
      setPlace((p) => {
        write(() => localStorage, PLACE_KEY, p);
        return p;
      });
    },
  };
  const style: CSSProperties | undefined = place.x == null || place.y == null ? undefined : { left: place.x, top: place.y, right: 'auto', bottom: 'auto' };
  return (
    <div ref={ref} className={`scw${mini ? ' mini' : ''}`} data-right={view.rightView ? 'open' : 'closed'} style={style} role="region" aria-label="PDA 로 찍을 코드">
      {children(grip)}
    </div>
  );
}
