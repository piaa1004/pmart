// "PDA 로 찍을 코드" 창 — MFC 시뮬레이터 src/ui/ScanWindow.tsx 와 같은 모양·동작(떠 있는 창·끌어 옮기기·접기·새 창·이전/다음).
// - 어느 탭·3D 를 눌러도 그대로 있다. 한 번에 코드 하나만 크게(옆 QR 을 카메라가 잘못 읽지 않게).
// - 실서버에서는 지금 도는 TRF 의 단계(lanRun)를 따라가고, 새로고침으로 실행이 끊기면 보던 코드를 남겨 두고 "이어 하기"를 보인다.
// - MOCK 화면이면 PDA 앱 목 모드 연습 코드(sim/pdaPractice).
import { useEffect, useReducer, useRef, useState, type CSSProperties, type KeyboardEvent, type PointerEvent, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { useApp, useView } from '../app/context';
import { PRACTICE_JOBS } from '../sim/pdaPractice';
import { runJob, stepIndex } from '../sim/scanJobs';
import { CodeImage } from './Barcode';
import { startLanRun } from './LanIncoming';
import { shortIds, TrfWaveRef, useRefs } from './lanRefs';
import { setLanRun, useLanRun } from './lanRunStore';
import { useScanView } from './scanView';

const STATE_KEY = 'pmart-cdc-sim-scan';
const PLACE_KEY = 'pmart-cdc-sim-scan-place';
/** 기억하는 단계 수 — 넘으면 오래된 것부터 지운다 */
const KEEP = 40;

interface Memo {
  /** 고른 연습 묶음 */
  jobId: string | null;
  /** 단계마다 보던 코드 */
  spots: Record<string, string>;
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
  const { real } = useApp();
  const view = useView();
  const codeView = useScanView();
  const refs = useRefs();
  const { steps, busy, mode, mfcId, hideScan, kept } = useLanRun();
  const memo = useRef<Memo>(read(() => sessionStorage, STATE_KEY, { jobId: null, spots: {} }));
  const [, redraw] = useReducer((n: number) => n + 1, 0);
  const save = () => {
    const keys = Object.keys(memo.current.spots);
    for (const k of keys.slice(0, Math.max(0, keys.length - KEEP))) delete memo.current.spots[k];
    write(() => sessionStorage, STATE_KEY, memo.current);
    redraw();
  };

  const practice = !real;
  const cur = steps?.at(-1);
  const stopped = !!real && !busy && !!kept;
  const live = real ? (busy ? (cur?.state === 'run' ? runJob(cur) : null) : runJob(kept)) : null;
  const jobs = practice ? PRACTICE_JOBS : live ? [live] : [];
  const job = jobs.find((j) => j.id === memo.current.jobId) ?? jobs[0] ?? null;
  const i = job ? stepIndex(job, memo.current.spots[job.id]) : 0;
  const step = job?.steps[i] ?? null;
  // 실행이 멈췄으면 이 창에서 알린다 — PDA 를 들고 있으면 설정 탭의 단계 목록을 못 본다
  const [shut, setShut] = useState('');
  const failed = !!real && !busy && cur?.state === 'fail' ? cur : null;
  const failKey = failed ? `${failed.trfId ?? ''}|${failed.name}|${failed.detail}` : '';
  const showFail = failed && shut !== failKey ? failed : null;

  const [pop, setPop] = useState<Window | null>(null);
  const [blocked, setBlocked] = useState(false);
  useEffect(() => {
    if (!pop) return;
    const gone = () => setPop(null);
    const close = () => pop.close();
    pop.addEventListener('pagehide', gone);
    pop.addEventListener('resize', redraw);
    window.addEventListener('pagehide', close);
    return () => {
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

  // 고른 적이 없으면 찍을 것이 있을 때만 펼친다(MOCK 은 연습할 때만 연다)
  const mini = hideScan ?? (practice || (!job && !showFail && !stopped));
  const choose = (id: string) => {
    memo.current.jobId = id;
    save();
  };
  const move = (d: number) => {
    const to = job?.steps[i + d];
    if (!job || !to) return;
    delete memo.current.spots[job.id]; // 맨 뒤로 — 오래된 것부터 지워지게
    memo.current.spots[job.id] = to.id;
    save();
  };
  const onKey = (e: KeyboardEvent) => {
    if (e.key !== 'ArrowRight' && e.key !== 'ArrowLeft') return;
    e.preventDefault();
    e.stopPropagation();
    move(e.key === 'ArrowRight' ? 1 : -1);
  };
  const resume = (trfId: string, mfc: string, pda: boolean) => {
    if (!real) return;
    setLanRun({ hideScan: false }); // 다음 코드가 나올 때까지도 창을 열어 둔다
    startLanRun(real, { mfcId: mfc, pda, resumeTrfId: trfId });
  };

  const size = pop ? Math.max(180, Math.min(pop.innerWidth - 56, pop.innerHeight - 290)) : 232;
  const body = showFail ? (
    <div className="scw-body scw-fail" role="alert">
      <div className="scw-title">{showFail.trfId && <TrfWaveRef trfId={showFail.trfId} />}</div>
      <b>멈춤 · {showFail.name.split(' (')[0]}</b>
      <p>{shortIds(showFail.detail, refs)}</p>
      <div className="scw-act">
        <button onClick={() => setShut(failKey)}>닫기</button>
        {showFail.trfId && (
          <button className="next" onClick={() => resume(showFail.trfId!, mfcId, mode === 'pda')}>
            이 단계부터 이어 하기
          </button>
        )}
      </div>
    </div>
  ) : job && step ? (
    <div className="scw-body" tabIndex={-1} onKeyDown={onKey}>
      {jobs.length > 1 && (
        <div className="scw-tabs" role="tablist" aria-label="연습할 일">
          {jobs.map((j) => (
            <button key={j.id} role="tab" aria-selected={j.id === job.id} className={j.id === job.id ? 'on' : undefined} onClick={() => choose(j.id)}>
              {j.tab}
            </button>
          ))}
        </div>
      )}
      <div className="scw-title">
        {job.trfId && <TrfWaveRef trfId={job.trfId} />}
        <span>{job.title}</span>
      </div>
      <div className="scw-step">
        <b>{step.step}</b>
        <span>{step.hint}</span>
      </div>
      {step.value ? (
        <div className="scw-code">
          <CodeImage value={step.value} kind="code128" mode={codeView.mode} size={codeView.mode === 'qr' ? size : size + 100} height={120} />
          <code>{step.value}</code>
        </div>
      ) : (
        <div className="scw-code scw-note">{step.note}</div>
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
      {stopped && kept ? (
        <>
          <div className="scw-empty">화면을 새로 열어 진행이 멈췄어요. 이어 하기를 누르면 서버의 지금 단계부터 다시 따라가요.</div>
          <div className="scw-act">
            <button className="next" onClick={() => resume(kept.trfId, kept.mfcId, true)}>
              이어 하기
            </button>
          </div>
        </>
      ) : (
        !practice && i === job.steps.length - 1 && <div className="scw-foot">PDA 에서 이 단계를 마치면 다음 일로 저절로 넘어가요</div>
      )}
    </div>
  ) : stopped && kept ? (
    // 찍을 코드가 없는 단계(배차·입차 등)에서 끊겨도 이어 하기는 남긴다
    <div className="scw-body">
      <div className="scw-title">
        <TrfWaveRef trfId={kept.trfId} />
        <span>{kept.name.split(' (')[0]}</span>
      </div>
      <div className="scw-empty">화면을 새로 열어 진행이 멈췄어요. 이어 하기를 누르면 서버의 지금 단계부터 다시 따라가요.</div>
      <div className="scw-act">
        <button className="next" onClick={() => resume(kept.trfId, kept.mfcId, true)}>
          이어 하기
        </button>
      </div>
    </div>
  ) : null;
  const empty = (
    <div className="scw-empty">
      {busy && cur ? `시뮬레이터가 하는 중이에요: ${cur.name.split(' (')[0]}` : '지금 PDA 로 하는 TRF 가 없어요. 새 작업에서 "PDA 로 직접"을 누르면 찍을 코드가 여기에 나와요.'}
    </div>
  );

  return (
    <>
      <Floating mini={mini || !!pop}>
        {(grip) => (
          <>
            <div className="scw-h" {...grip}>
              <b>PDA 로 찍을 코드</b>
              <span>{pop ? '새 창에 떠 있어요' : practice ? '목업 앱 연습' : mini && step ? step.step : ''}</span>
              {pop ? (
                <button onClick={() => pop.close()}>여기로 가져오기</button>
              ) : (
                <>
                  <button onClick={() => void popOut()} title="코드만 있는 작은 창으로">
                    새 창
                  </button>
                  <button onClick={() => setLanRun({ hideScan: !mini })}>{mini ? '펼치기' : '접기'}</button>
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
