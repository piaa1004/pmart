// 작업자 이름표: 고른 실제 PDA 작업자(ObservedWorker) 머리 위에 "누가 지금 무엇을 찍나" 한 줄. 찍을 코드 그림은 ScanWindow(늘 같은 자리)에 있다 —
// 머리 위에 두면 3D 를 돌리거나 작업자가 걷는 동안 사라진다.
// 고른 것만 띄운다: 3D 에서 그 작업자를 클릭했거나, 실제 주문 탭에서 그 출고 줄을 눌렀을 때. 선택 취소는 ✕, Esc, 고른 주문 줄 다시 누르기.
// 위치는 매 프레임(requestAnimationFrame) 카메라로 바꿔 DOM 에 바로 쓴다 — React 상태로 올리지 않는다.
// 출하대기 랙 카드(RackBubble)는 라이더 인계용 포장 QR 이라 여기 그대로 둔다.
import { workerRoleName } from '../domain/workerName';
import { useEffect, useRef, useState } from 'react';
import * as THREE from 'three';
import { useApp, useTick, useView } from '../app/context';
import { cameraTap } from '../render/cameraTap';
import type { ObservedWorker, ScanCue } from '../sim/observedWorker';
import { Barcode, CodeImage } from './Barcode';
import { orderStatus } from './OrderCards';
import { TEMP_KO } from './text';

const HEAD_Y = 2.0;
/** 위 막대(상단 바) 아래부터 띄운다(px) */
// 말풍선이 올라갈 수 있는 맨 위 — 머리줄·확인할 일 띠·구역 칩 줄(약 150px) 아래(사용자 2026-11-20 확대 때 랙 말풍선이 칩 줄에 가림)
const EDGE_TOP = 160;

export function ScanBubbles() {
  const { sim } = useApp();
  useTick();
  const view = useView();
  const refs = useRef(new Map<string, HTMLDivElement>());

  useEffect(() => {
    let raf = 0;
    const v = new THREE.Vector3();
    const loop = () => {
      const cam = cameraTap.camera;
      for (const w of sim.observedWorkers) {
        const el = refs.current.get(w.workerId);
        if (!el) continue;
        let show = !!cam && !!w.cue && !w.moving;
        if (show) {
          v.set(w.pos.x, HEAD_Y, w.pos.z).project(cam!);
          show = v.z < 1 && Math.abs(v.x) < 1.1 && Math.abs(v.y) < 1.1;
          // 화면 밖으로 잘리지 않게 — 위쪽이 모자라면 머리 아래로 내리고, 좌우는 안쪽으로 민다
          const x = ((v.x + 1) / 2) * cameraTap.width;
          const y = ((1 - v.y) / 2) * cameraTap.height;
          const bw = el.offsetWidth || 300;
          const bh = el.offsetHeight || 200;
          const below = y - bh - 14 < EDGE_TOP;
          const top = Math.min(below ? y + 24 : y - bh - 10, cameraTap.height - bh - 8);
          const left = Math.max(8, Math.min(x - bw / 2, cameraTap.width - bw - 8));
          el.style.transform = `translate(${left}px, ${Math.max(EDGE_TOP, top)}px)`;
          el.classList.toggle('below', below);
        }
        el.style.display = show ? 'block' : 'none';
      }
      raf = requestAnimationFrame(loop);
    };
    raf = requestAnimationFrame(loop);
    return () => cancelAnimationFrame(raf);
  }, [sim]);

  // Esc = 선택 취소(크게 보기가 열려 있으면 그쪽이 먼저 닫힌다)
  const { controller } = useApp();
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== 'Escape' || document.querySelector('.scan-zoom')) return;
      if (controller.scanShipment || controller.selection?.kind === 'worker') controller.clearScanSelection();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [controller]);

  // 출하대기 랙 말풍선 위치(랙마다 그 랙 위) — 작업자 말풍선과 같은 방식
  const rackRefs = useRef(new Map<string, HTMLDivElement>());
  useEffect(() => {
    let raf = 0;
    const loop = () => {
      // 인계 랙 카드는 3D 위에 띄우지 않고 고정 자리 — 왼쪽·오른쪽 패널 사이 빈 칸(.stage-gap)의 왼쪽 아래에 랙 1·2 를 나란히.
      // 패널·장면 이름표와 겹치지 않는다(사용자 2026-11-20 "인계 팝업이 다 가린다고", "팝업창 겹치고 난리났다").
      const gap = document.querySelector('.stage-gap')?.getBoundingClientRect();
      let x0 = (gap?.left ?? 0) + 10;
      const bottom = (gap?.bottom ?? cameraTap.height) - 10;
      const maxW = Math.max(220, ((gap?.width ?? cameraTap.width) - 30) / 2);
      for (const rack of [...rackRefs.current.keys()].sort()) {
        const el = rackRefs.current.get(rack)!;
        el.style.maxWidth = `${maxW}px`;
        const bw = el.offsetWidth || 300;
        const bh = el.offsetHeight || 120;
        el.style.transform = `translate(${x0}px, ${Math.max(EDGE_TOP, bottom - bh)}px)`;
        el.style.display = 'block';
        x0 += bw + 8;
      }
      raf = requestAnimationFrame(loop);
    };
    raf = requestAnimationFrame(loop);
    return () => cancelAnimationFrame(raf);
  }, [sim]);

  const sel = view.selection?.kind === 'worker' ? view.selection.id : null;
  const ws = sim.observedWorkers.filter((w) => w.cue && (w.id === sel || (!!view.scanShipment && w.pda?.shipmentId === view.scanShipment)));
  return (
    <div className="scan-bubbles">
      {ws.map((w) => (
        <div
          key={w.workerId}
          className="scan-bubble"
          ref={(el) => {
            if (el) refs.current.set(w.workerId, el);
            else refs.current.delete(w.workerId);
          }}
        >
          <Bubble w={w} />
        </div>
      ))}
      {sim.racks.map((rack) => (
        <RackBubble
          key={rack}
          rack={rack}
          innerRef={(el) => {
            if (el) rackRefs.current.set(rack, el);
            else rackRefs.current.delete(rack);
          }}
          shipmentId={view.scanShipment ?? null}
        />
      ))}
    </div>
  );
}

/** 한 번에 보이는 포장 수 — 넘으면 "외 N개 더 보기" */
const RACK_MAX = 6;

/**
 * 출하대기 랙 말풍선(사용자 2026-11-18 "배차 대기 랙에 있는 패킹 완료 상품들의 qr 코드도 말풍선 넣어줘"):
 * 출고가 출하 대기(READY·부분 인계)인 밀봉 포장(SEALED)의 라벨 QR(`Package.qrCode` — 라이더 인계 때 찍음)·주문번호·숫자 인계 코드(F-8).
 * 서버는 포장이 어느 랙에 있는지 모른다(BR-52 R20) — 랙 1 위에 모아 보인다. 주문을 고르면 그 주문 것만.
 */
function RackBubble({ rack, innerRef, shipmentId }: { rack: string; innerRef: (el: HTMLDivElement | null) => void; shipmentId: string | null }) {
  const { sim, controller } = useApp();
  // 처음부터 펼침 — 접기·펼치기는 머리 오른쪽 큰 버튼(사용자 2026-11-20 "삼각형을 크게 키우던가 … 거기 클릭 안 하면 QR도 못보게")
  const [open, setOpen] = useState(true);
  // 한눈에는 화면 번호(주문번호·라벨 번호)만, 줄을 누르면 그 포장의 QR·시스템 번호(ADR-0070 — 사용자 2026-11-20 "버튼을 누르면 세부적으로, 관리자가 바로 볼 때는 직관적으로")
  const [pick, setPick] = useState<string | null>(null);
  // "외 N개"를 누르면 이 랙의 포장을 다 펼친다(사용자 2026-11-20 "4개가 더 쌓여있다는 거야? 그럼 그 4개는 어떻게 확인해?")
  const [all, setAll] = useState(false);
  // 펼친 줄이 카드 밖으로 나가 있으면 한 번만 끌어온다(펼칠 때만 — 4Hz 다시 그릴 때마다 스크롤을 뺏지 않게)
  const openRef = useRef<HTMLDivElement | null>(null);
  useEffect(() => openRef.current?.scrollIntoView({ block: 'nearest' }), [pick]);
  const real = sim.board;
  const list = (real?.shipments() ?? [])
    .filter((r) => r.info && (r.info.state === 'READY' || r.info.state === 'PARTIALLY_HANDED_OVER') && sim.onRack(r.shipmentId) && sim.rackFor(r.shipmentId) === rack)
    .filter((r) => !shipmentId || r.shipmentId === shipmentId)
    .flatMap((r) => (r.info!.packages ?? []).filter((p) => p.state === 'SEALED').map((p) => ({ r, p })));
  if (!list.length) return null;
  const guess = list.some(({ r }) => !sim.serverRack(r.shipmentId));
  return (
    <div className="scan-bubble rack" ref={innerRef} style={{ display: 'none' }}>
      {/* 제목을 누르면 이 랙의 주문 팝업(PlaceCard) — 말풍선이 랙을 덮어 3D 랙을 누르기 어렵다 */}
      <div className="sb-head clickable" onClick={() => controller.showPlace(rack)} title="이 랙의 주문을 오른쪽에">
        인계 랙 {rack === 'DSP-A-02' ? 2 : 1} · 포장 {list.length}개 <span className="sb-more">주문 ›</span>
        {guess && <span className="guess" title="PDA 가 랙을 서버에 안 올린 포장 — 화면에서 고른 랙, 모르면 랙 1">추정</span>}
        <button
          className="sb-toggle"
          onClick={(e) => {
            e.stopPropagation();
            setOpen(!open);
          }}
          title={open ? '목록 접기' : '목록 펼치기'}
        >
          {open ? '접기 ▴' : '펼치기 ▾'}
        </button>
      </div>
      {open && (
        // 줄을 펼치면 목록 높이 제한을 풀고(큰 QR 이 잘려 안에서 스크롤해야 보이던 것, 사용자 2026-11-25) 펼친 줄이 다 보이게 끌어온다
        <div className={`rk ${pick ? 'open' : ''}`}>
          {list.slice(0, all ? list.length : RACK_MAX).map(({ r, p }, i) => {
            const t = p.temperatureZone ?? 'AMBIENT';
            const on = pick === p.packageId;
            // 주문마다 머리 한 줄(주문번호 · 지금 단계), 그 밑에 포장 줄(온도 · 인계 번호)
            const first = i === 0 || list[i - 1].r.shipmentId !== r.shipmentId;
            const st = first ? orderStatus(sim, r) : null;
            return (
              <div key={p.packageId} className={`rk-row ${on ? 'on' : ''}`}>
                {st && (
                  <div className={`rk-ord tone-${st.tone}`}>
                    <b>{r.info!.orderNumber ?? p.orderNumber ?? <span className="muted">번호 없음</span>}</b>
                    <span>{st.text}</span>
                  </div>
                )}
                <button className="rk-line" onClick={() => setPick(on ? null : p.packageId)} title={on ? '접기' : 'QR·시스템 번호 보기'}>
                  <span className={`rk-t t-${t}`}>{TEMP_KO[t]}</span>
                  <span className="rk-o muted">인계 번호</span>
                  {p.handoverCode && <span className="rk-c">{p.handoverCode}</span>}
                  {/* QR·4자리 번호는 처음부터(사용자 2026-11-20 "123 다해" — 고정 카드안 1) — 줄을 누르면 크게·시스템 번호 */}
                  <span className="rk-qr">
                    <CodeImage value={p.qrCode} kind="code128" mode="qr" size={40} />
                  </span>
                </button>
                {on && (
                  <div className="rk-d" ref={openRef}>
                    <Barcode value={p.qrCode} height={32} showValue={false} />
                    <div className="rk-kv">
                      <span>봉투</span>
                      <b>{p.bagCount}</b>
                      {p.handoverCode && (
                        <>
                          <span>번호</span>
                          <b>{p.handoverCode} — QR 이 안 되면 라이더가 입력</b>
                        </>
                      )}
                    </div>
                    <details className="rk-sys">
                      <summary>시스템 번호</summary>
                      <code>{p.packageId}</code> v{p.packageVersion}
                      <button className="link" onClick={() => void navigator.clipboard?.writeText(p.packageId)}>
                        복사
                      </button>
                    </details>
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
      {open && list.length > RACK_MAX && (
        <button className="link rk-more" onClick={() => setAll(!all)}>
          {all ? '접기 ▴' : `외 ${list.length - RACK_MAX}개 더 보기 ▾`}
        </button>
      )}
    </div>
  );
}

/** 말풍선 머리 이름 — 서버에서 읽은 지금 이름(처음 만들 때 못 읽었어도 나중에 읽으면 그 이름), 모르면 "PDA 작업자" */
function nameOf(sim: ReturnType<typeof useApp>['sim'], w: ObservedWorker, state?: string): string {
  const n = sim.board?.workerName(w.workerId);
  return n && n !== '작업자 확인 중' ? n.split(' · ')[0] : workerRoleName(w.id, state);
}

/** 지금 찍을 것 한 줄 */
function cueText(c: ScanCue): string {
  switch (c.kind) {
    case 'CART':
      return `장바구니 ${c.cart}`;
    case 'PICK':
      return `${c.index}/${c.total} 선반 ${c.stop.location} · ${c.stop.line.productName ?? c.stop.line.sku} ${c.stop.qty}개`;
    case 'PACK':
      return { STATION: `패킹대 ${c.station}`, CART: `장바구니 ${c.cart}`, DISPATCH: '배차 요청', BAG: '상품 담고 밀봉', RACK: '출하대기 랙' }[c.step];
    case 'RETURN':
      return c.step === 'FROM' ? `복귀 ${c.index}/${c.total} 출발 ${c.piece.from}` : `복귀 ${c.index}/${c.total} 선반 ${c.piece.suggested[0] ?? '추천 칸 없음'}`;
    case 'NEXT':
      return '피킹 끝 · 다음 작업 받기 전';
  }
}

function Bubble({ w }: { w: ObservedWorker }) {
  const { sim, controller } = useApp();
  return (
    <>
      <div className="sb-head">
        {nameOf(sim, w, w.cue?.kind === 'PACK' ? 'PACKING' : undefined)}
        <button className="sb-x" onClick={() => controller.clearScanSelection()} title="선택 취소 (Esc)">
          ✕
        </button>
      </div>
      <div>{cueText(w.cue!)}</div>
    </>
  );
}
