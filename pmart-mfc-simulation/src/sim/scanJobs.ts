// "PDA 로 찍을 코드" 창(ui/ScanWindow)의 내용 — 지금 PDA 가 하는 일마다 찍을 코드를 PDA 화면 순서대로 한 줄로 세운다.
// 피킹·포장·취소품 복귀는 관찰 작업자의 cue(sim/observedWorker), 입고는 inboundJobs, 회수품은 RealBoard 의 대기 목록에서 만든다.
// 서버는 스캔 하나하나를 모른다(R-17) → 한 단계 안에서는 "다음"으로 넘기고, 서버가 아는 실적이 오면 settle() 이 그 자리로 옮긴다.
import type { TemperatureZone } from '../domain/contract';
import { returnCellsOf } from '../domain/locationCodes';
import type { InboundJob } from './inboundTrack';
import type { PackStep, ScanCue } from './observedWorker';
import type { RealBoard } from './realBoard';
import { receiveLead, receiveSteps } from './receiveSteps';
import type { ReturnInspectView } from './returnInspectView';

export interface ScanStep {
  /** 무엇을 찍나(크게) */
  step: string;
  /** 한 줄 설명 */
  hint: string;
  /** 찍을 코드 — 없으면 note 안내만 */
  value?: string;
  note?: string;
  noteKind?: 'auto' | 'check' | 'none' | 'submit';
  /** 3D 에서 볼 수 있는 백엔드 위치 코드 */
  place?: string;
  /** 출하대기 랙 — "이 랙에 두었어요"를 누를 수 있다 */
  rack?: string;
}

export interface ScanJob {
  /** 일하는 사람·건 — 다음 칸으로 넘어가도 같다(창에서 고른 것이 풀리지 않게) */
  id: string;
  /** 코드 한 줄이 바뀌는 단위(칸·작업) — 바뀌면 자리를 새로 센다 */
  key: string;
  /** 고르는 단추에 쓰는 짧은 이름 */
  tab: string;
  title: string;
  steps: ScanStep[];
  /** 서버(또는 화면의 "찍음")가 아는 지금 자리 — 앞에서 빠진 코드(lead)까지 센다 */
  at: number;
  /** 바뀌면 at 부터 다시(남은 수량이 줄었다) */
  sig: string;
  /** 앞에서 빠진 코드 수 */
  lead?: number;
  /** 이 자리에서 "다음"을 누르면 화면의 작업자도 넘긴다(서버가 모르는 스캔) */
  passAt?: number;
  workerId?: string;
  shipmentId?: string;
  /** 마지막 코드 뒤 안내 */
  done?: string;
}

/** 창이 기억하는 자리(건마다) */
export interface ScanSpot {
  at: number;
  sig: string;
  pos: number;
}

/** 기억한 자리와 지금 일을 맞춘다 — 서버가 앞서가면 따라가고, 아니면 보던 자리 그대로 */
export function settle(prev: ScanSpot | undefined, job: Pick<ScanJob, 'at' | 'sig'>): ScanSpot {
  if (!prev || prev.sig !== job.sig) return { at: job.at, sig: job.sig, pos: job.at };
  if (job.at > prev.at) return { at: job.at, sig: job.sig, pos: Math.max(prev.pos, job.at) };
  return prev.at === job.at ? prev : { ...prev, at: job.at };
}

/** 보일 코드 번호(0부터) */
export function stepIndex(spot: ScanSpot, job: Pick<ScanJob, 'lead' | 'steps'>): number {
  return Math.min(Math.max(spot.pos - (job.lead ?? 0), 0), Math.max(job.steps.length - 1, 0));
}

const product = (name: string, sku: string, barcode: string | null | undefined, hint: string): ScanStep =>
  barcode ? { step: name, hint, value: barcode } : { step: name, hint, note: `상품 바코드가 없어요(${sku}). PDA 에서 수량을 직접 넣어요`, noteKind: 'none' };
const times = (n: number) => (n > 1 ? `상품 · ${n}번 찍기` : '상품 · 1번 찍기');
const KIND_KO: Record<ScanCue['kind'], string> = { CART: '피킹', PICK: '피킹', PACK: '패킹', RETURN: '취소품 복귀', NEXT: '피킹 끝' };
const TEMP_KO: Record<TemperatureZone, string> = { AMBIENT: '상온', CHILLED: '냉장', FROZEN: '냉동' };

/**
 * 포장에 담는 순서 — PDA 는 봉투 하나에 한 온도대만 받는다(mfc_app packing_controller scan → otherZone).
 * 온도대마다 묶는다: 처음 나온 온도대 순, 같은 온도대 안은 원래 순서. 온도대를 모르는 줄은 맨 뒤(PDA 는 어느 봉투에든 받는다).
 */
export function packOrder<T extends { zone?: TemperatureZone | null }>(bag: readonly T[]): T[] {
  const zones: (TemperatureZone | null)[] = [];
  for (const b of bag) if (b.zone && !zones.includes(b.zone)) zones.push(b.zone);
  zones.push(null);
  return zones.flatMap((z) => bag.filter((b) => (b.zone ?? null) === z));
}

type PackBag = Extract<ScanCue, { kind: 'PACK' }>['bag'];

/** 담기 코드 — 온도대가 바뀌는 자리마다 밀봉 안내(PDA 는 봉투가 차면 스캔을 잠그고 밀봉만 받는다). 밀봉하면 그 줄이 빠져 다음 온도대부터 다시 센다 */
function bagSteps(bag: PackBag): ScanStep[] {
  const out: ScanStep[] = [];
  let cur: TemperatureZone | null = null;
  for (const { line: l, left, zone } of bag) {
    if (zone && cur && zone !== cur)
      out.push({ step: '봉투 밀봉', hint: `${TEMP_KO[cur]} 봉투 끝 · 찍을 코드가 없는 단계`, note: `PDA 에서 밀봉을 누르고 ${TEMP_KO[zone]} 상품은 새 봉투에`, noteKind: 'check' });
    if (zone) cur = zone;
    out.push(product(l.productName ?? l.sku, l.sku, l.barcode, zone ? `${times(left)} · ${TEMP_KO[zone]} 봉투` : `${times(left)} · 온도대별로 담고 밀봉`));
  }
  return out;
}

/** 피킹·포장·복귀 — 관찰 작업자의 지금 할 일 */
export function cueJob(c: ScanCue, w: { workerId: string; shipmentId: string | null; name: string; cart: string | null }): ScanJob {
  const base = { id: `w:${w.workerId}`, workerId: w.workerId, shipmentId: w.shipmentId ?? undefined, tab: `${w.name} · ${KIND_KO[c.kind]}` };
  if (c.kind === 'CART' || c.kind === 'PICK') {
    const s = c.kind === 'CART' ? c.next : c.stop;
    const cart = c.kind === 'CART' ? c.cart : w.cart;
    const others = s.otherLocations.length ? ` · 비었으면 ${s.otherLocations.join(', ')}` : '';
    return {
      ...base,
      key: `${c.taskId}:${s.location}:${s.lotId ?? s.line.sku}`,
      title: c.kind === 'PICK' ? `피킹 ${c.index}/${c.total}번째 상품` : '피킹 시작',
      steps: [
        cart ? { step: `장바구니 ${cart}`, hint: '이 주문을 담을 장바구니', value: cart } : { step: '장바구니', hint: '', note: 'PDA 에서 이미 찍은 장바구니를 그대로 써요', noteKind: 'none' },
        { step: `선반 ${s.location}`, hint: `${s.line.productName ?? s.line.sku} 칸${others}`, value: s.location, place: s.location },
        product(s.line.productName ?? s.line.sku, s.line.sku, s.line.barcode, times(s.qty)),
      ],
      at: c.kind === 'CART' ? 0 : 1,
      sig: String(s.qty),
      passAt: c.kind === 'CART' ? 0 : undefined,
      done: '다 찍으면 다음 칸으로 저절로 넘어가요',
    };
  }
  if (c.kind === 'PACK') {
    const bag = bagSteps(c.bag);
    const at: Record<PackStep, number> = { STATION: 0, CART: 1, DISPATCH: 2, BAG: 3, RACK: 3 + bag.length };
    return {
      ...base,
      key: `${c.taskId}:pack`,
      title: '패킹',
      steps: [
        { step: `패킹대 ${c.station}`, hint: '포장할 패킹대', value: c.station, place: c.station },
        { step: `장바구니 ${c.cart}`, hint: '이 주문을 담은 장바구니', value: c.cart },
        { step: '배차 요청', hint: '찍을 코드가 없는 단계', note: 'PDA 에서 예상 포장 시간을 고르고 배차 요청을 누르세요', noteKind: 'check' },
        ...bag,
        { step: '출하대기 랙 1', hint: '밀봉한 봉투를 올릴 랙(둘 중 하나)', value: 'DSP-A-01', place: 'DSP-A-01', rack: 'DSP-A-01' },
        { step: '출하대기 랙 2', hint: '밀봉한 봉투를 올릴 랙(둘 중 하나)', value: 'DSP-A-02', place: 'DSP-A-02', rack: 'DSP-A-02' },
      ],
      at: at[c.step],
      sig: c.bag.map((b) => `${b.line.orderLineId}=${b.left}`).join(','),
      passAt: c.step === 'STATION' ? 0 : c.step === 'CART' ? 1 : undefined,
    };
  }
  if (c.kind === 'RETURN') {
    const p = c.piece;
    const to = p.suggested[0];
    return {
      ...base,
      key: `${c.taskId}:${p.line.orderLineId}:${p.lotId}`,
      title: `취소품 복귀 ${c.index}/${c.total}`,
      steps: [
        { step: `출발 ${p.from}`, hint: '취소된 상품이 놓인 곳', value: p.from, place: p.from },
        product(p.line.productName ?? p.line.sku, p.line.sku, p.line.barcode, `${times(p.left)} · 다 찍으면 "실었어요"`),
        to ? { step: `선반 ${to}`, hint: p.suggested.length > 1 ? `돌려놓을 칸 · 다른 추천 ${p.suggested.slice(1).join(', ')}` : '돌려놓을 칸', value: to, place: to } : { step: '선반', hint: '돌려놓을 칸', note: '추천 칸이 없어요. PDA 에서 돌려놓을 칸을 직접 찍어요', noteKind: 'none' },
      ],
      at: c.step === 'FROM' ? 0 : 2,
      sig: String(p.left),
      passAt: c.step === 'FROM' ? 1 : undefined,
      done: '선반을 찍으면 다음 상품으로 저절로 넘어가요',
    };
  }
  return {
    ...base,
    key: `${c.taskId}:next`,
    title: '피킹 끝',
    steps: [
      { step: '다음 작업 받기', hint: '찍을 코드가 없는 단계', note: 'PDA 에서 다음 작업 받기를 누르면 이 주문의 패킹이 나와요', noteKind: 'check' },
    ],
    at: 0,
    sig: '',
  };
}

/** 지금 하는 입고 건들(앞이 먼저) — PDA 가 받은 검사·적치 → PDA 하차 → PDA 수령 */
export function liveInbound(jobs: InboundJob[]): InboundJob[] {
  const of = (stage: InboundJob['stage']) => jobs.filter((j) => j.stage === stage && j.arrival?.mode !== 'VIRTUAL');
  return [...new Set([...jobs.filter((j) => j.pdaBusy), ...of('UNLOAD'), ...of('RECEIVE')])];
}

/** 입고 한 건의 지금 단계. name = 화면 번호(T…) */
export function inboundJob(j: InboundJob, name: string): ScanJob | null {
  const a = j.arrival;
  const done = 'PDA 에서 이 단계를 마치면 다음 일로 저절로 넘어가요';
  if (j.stage === 'UNLOAD' && a) {
    // 하차는 정차 하나에 한 번(그 차의 송장 모두) — 송장이 여럿이어도 같은 일
    const id = `in:${a.key}:unload`;
    const n = a.boxes.length;
    return n ? { id, key: id, tab: `${name} · 하차`, title: 'PDA 입고 → 하차', steps: a.boxes.map((b, i) => ({ step: `하차 박스 ${i + 1}/${n}`, hint: '박스를 다 찍으면 PDA 에서 인계', value: b.lpn })), at: 0, sig: '', done } : null;
  }
  if (j.stage === 'RECEIVE' && a) {
    const lead = receiveLead(j.trf);
    const steps = receiveSteps(j.trf, a.boxes.filter((b) => b.trfId === j.trfId).map((b) => b.lpn), a.tempClass).flatMap((s) =>
      s.codes.map((c): ScanStep => (c.value ? { step: c.label, hint: c.hint, value: c.value } : { step: c.label, hint: '', note: c.hint, noteKind: 'none' })),
    );
    // 재고 반영이 거절되면 PDA 는 박스(또는 수령)부터 다시 — 거절된 수령마다 새 키로 처음 코드부터
    return { id: `in:${j.key}:receive`, key: `${j.key}:receive:${j.trf?.rejectedReceiptId ?? ''}`, tab: `${name} · 수령`, title: 'PDA 입고 → 수령', steps, at: lead, lead, sig: '', done };
  }
  const it = j.open.find((x) => !!x.task.assigneeId);
  if (!it) return null;
  const t = it.task;
  const inspect = t.taskType === 'INSPECT';
  const kind = inspect ? '품질검사' : t.taskType === 'PUTAWAY' ? '적치' : '격리 이동';
  return {
    id: `in:${j.key}:task`,
    // 작업이 바뀌거나 수량이 줄면(서버 반영) 처음부터
    key: `${t.taskId}:${t.doneQty}`,
    tab: `${name} · ${kind}`,
    title: `${kind} · 남은 ${it.remain}개`,
    steps: [
      { step: `출발 ${t.locationCode}`, hint: '물건이 있는 칸', value: t.locationCode, place: t.locationCode },
      product(t.productName ?? t.sku, t.sku, t.barcodes?.[0], inspect ? '상품 확인 · 1번 찍기' : `${times(it.remain)} · 다 찍으면 "실었어요"`),
      ...(inspect ? [] : it.dest.slice(0, 1).map((d): ScanStep => ({ step: `도착 ${d.code}`, hint: '내려놓을 칸', value: d.code, place: d.code }))),
    ],
    at: 0,
    sig: '',
    done,
  };
}

const PURPOSE_KO: Record<string, string> = { CLAIM_RETURN: '고객 반품', MISDELIVERY_RECOVERY: '오배송 회수', FAILED_DELIVERY_RETURN: '전달 실패 반납' };

/**
 * 회수품 반입 — 반납 도착 대기 중 가장 오래된 건. 온도대가 섞이면 반품 칸도 온도대마다 하나씩. 반입하면 다음 대기 건으로.
 * 줄 온도대가 없으면 zoneOf(재고에서 읽은 상품 온도대)로 한 번 더 보고, 그래도 모르면 상온 칸 + 그 이유를 안내에 적는다.
 */
export function returnJob(real: Pick<RealBoard, 'returnArrivals' | 'skuBarcodes'>, zoneOf?: (sku: string) => TemperatureZone | null): ScanJob | null {
  const a = real.returnArrivals[0];
  if (!a) return null;
  const { cells, cellOf, unknown } = returnCellsOf(a.lines, zoneOf);
  const guessed = new Set(unknown.map(cellOf));
  const n = real.returnArrivals.length;
  return {
    id: 'return-intake',
    // 칸이 바뀌면(재고에서 온도대를 늦게 읽음) 처음 코드부터
    key: `rtn:${a.arrivalId}:${a.lines.map(cellOf).join(',')}`,
    tab: `회수품 반입${n > 1 ? ` ${n}건` : ''}`,
    title: `${PURPOSE_KO[a.purpose] ?? '회수품'} 반입`,
    steps: [
      ...cells.map(
        (loc, i): ScanStep => ({
          step: `반품 칸 ${loc}`,
          hint: `${i ? '이 온도대 상품을 넣을 칸' : 'PDA 에서 반납 건을 고른 다음 찍기'}${guessed.has(loc) ? ' · 온도대 모르는 상품도 여기' : ''}`,
          value: loc,
          place: loc,
        }),
      ),
      ...a.lines.map((l) => {
        const bc = l.sku ? real.skuBarcodes.get(l.sku) : undefined;
        const hint = unknown.includes(l) ? `${times(l.qty)} · 온도대 모름 → 상온 칸` : `${times(l.qty)} · 맞으면 "반납 수량 그대로"를 눌러도 돼요`;
        return product(l.productName ?? l.sku ?? '상품 코드 없음', l.sku ?? '상품 코드 없음', Array.isArray(bc) && bc.length ? bc[0] : l.sku, hint);
      }),
    ],
    at: 0,
    sig: '',
    done: '반입하면 다음 건으로 저절로 넘어가요',
  };
}

/** 회수품 검수 — PDA 가 코드를 찍지 않아 줄마다 판정 안내만 */
export function returnInspectJob(v: ReturnInspectView | null): ScanJob | null {
  if (!v) return null;
  return {
    id: 'return-inspect',
    key: v.key,
    tab: '반품 검사',
    title: v.label,
    steps: v.steps.map((s) => ({ step: s.step, hint: s.hint, note: s.verdict, noteKind: s.kind })),
    at: 0,
    sig: '',
    done: 'PDA 에서 검사 결과를 등록하면 다음 일로 저절로 넘어가요',
  };
}
