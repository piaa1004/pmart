// 시뮬레이션 본체: 시계, 주문 유입(mock), 작업 배정, 작업자·라이더, 지표.
//
// 역할 구분 (실서버에서 누가 하는 일인가)
//  - 주문 유입·재고 예약·ConfirmOrder  → order-service / order-orchestration / mfc-inventory  (mock 모드에서만 시뮬이 대신)
//  - 작업 배정(AssignmentPublished)    → mfc-capacity                                       (mock 모드에서만 시뮬이 대신)
//  - 배차·라이더                      → delivery-dispatch / delivery-execution            (Delivery 미구현 — 가상 라이더)
//  - 입고 차량·입고 예정(TRF)         → replenishment / CDC / TMS                         (mock 모드에서만 시뮬이 대신)
//  - 피킹·패킹·밀봉·QR 인계            → 현장(점원 PDA·라이더 앱) = 이 시뮬레이터가 가상 현장으로서 계약 API 를 부른다
//  - 하차·검수·수령 등록·적치·보충      → 현장(입고 작업자 PDA) — 적치·보충 단말 API 는 계약 공백(R-10)

import { assignInboundNumbers, observedWorkerId, setObservedWorkerName } from '../domain/workerName';
import { cdcName, INBOUND_TRACK, INBOUND_UNLOAD, REAL_DC, TRUCK_QUEUE_GAP, BACKEND_FACTS, DEFAULT_PARAMS, INBOUND_ORDER, MOCK_BUNDLE, MOCK_HIGH_TURNOVER_TOP, REAL_LINK, REAL_TRUCK, REAL_WORKERS, RETURN_FLOW, TEST_INBOUND, type SimParams, MFC_SITES, activeSite } from '../config';
import { QUARANTINE_OF, ReturnRider, quarantineSlot, returnSlot, type ReturnItem } from './returns';
import { inboundCandidates, receiptTemp, recommendationLines, splitOrder, type InboundTemp, type OrderDraftLine, type SearchHit } from '../domain/testInbound';
import { buildCatalog, type Sku } from '../domain/catalog';
import { ResultUnknown, type ConfirmOrderRequest, type Package, type PackageContentLine, type TemperatureZone } from '../domain/contract';
import { buildLayout, type DockSlot, type Layout, type Location, type ReserveSpot } from '../domain/layout';
import { buildLocationCodeMap, SIM_POINT, type LocationCodeMap } from '../domain/locationCodes';
import { NavGrid } from '../domain/navgrid';
import { MockBackend } from '../backend/mock/MockBackend';
import { MockReader } from '../backend/mock/MockReader';
import { AdminDesk } from './admin';
import { HttpBackend } from '../backend/http/HttpBackend';
import { TokenSource } from '../backend/http/tokens';
import type { ApiCallRecord, DomainEventRecord, FulfillmentPort } from '../backend/port';
import { Rng } from '../util/rng';
import type { CenterStock, InboundPromise, InboundReceipt, StockUnitRow, SupplyTransfer, InboundTask, InitialStockLoad, PromiseReceiptLine, SupplyRequest, TmsTrip } from '../domain/contract';
import { supplyFlowSteps, supplyMiniStage, type FlowStep } from './supplyFlow';
import { trfFlowView, type TrfFlowView } from './trfFlow';
import { srShort, trfShort } from './inboundTrack';
import type { InboundAlert } from './inboundTrack';
import { dcArrivalsOf, inboundScanItems, mockTrack, trfLabelOf, packageLines, realLine, receiveZonesOf, STAGE_ORDER, stageOf, tripInfo, type DcArrival, type InboundScanDone, type InboundScanItem, type InboundTrack, type MockTruckTrack } from './inboundTrack';
import type { SiteContext } from './context';
import { Metrics } from './metrics';
import { RealBoard, type RealTask } from './realBoard';

/** 랙 하나의 실제 재고 — 단(level)마다 칸·상품·수량 */
export interface RackStock {
  rackId: string;
  qty: number;
  skus: Set<string>;
  levels: Map<number, { code: string; sku: string; name: string; qty: number; quarantined: boolean }[]>;
}
import { RealRider, type SiteRider } from './realRider';
import { CartPool } from './cartPool';
import { ObservedWorker, type PackStep, type ScanCue } from './observedWorker';
import { packOrder } from './scanJobs';
import { nextPickStop } from '../domain/pickStop';
import { suggestCarts } from '../domain/cartSuggest';
import { applyWideCells } from '../domain/wideCells';
import { buildSejongLayout } from '../domain/layoutSejong';
import { buildChuncheonLayout } from '../domain/layoutChuncheon';
import { applyMokpo } from '../domain/layoutMokpo';
import { buildBusanNamguLayout } from '../domain/layoutBusanNamgu';
import { buildBusanjinLayout } from '../domain/layoutBusanjin';
import { nextReturnPiece } from '../domain/returnPiece';
import { RealWorker, SIM_DEVICE_PREFIX, tempOfCode, type RealSiteContext, type UnloadJob } from './realWorker';
import type { SiteWorker } from './worker';
import { Rider } from './rider';
import { ShippingRack, StationPool } from './site';
import { Worker } from './worker';
import { StockFeed } from './stockFeed';
import { StockStream } from '../backend/http/stockStream';
import { InboundWorker, type DockItem, type InboundContext, type InboundJob, type Truck } from './inbound';

const TEMP_KO = { AMBIENT: '상온', CHILLED: '냉장', FROZEN: '냉동' } as const;

/** 결과 불명(응답 없음)이면 같은 호출(같은 Idempotency-Key)을 두 번까지 다시 — 서버 확정 거절은 그대로 던진다 */
/** 그림 DC 차량 이름표(겹치면 안 됨 — 화면 키) — 운행 TO-20261127-001 → "칠곡 DC 11/27", 같은 날 둘째 차부터 "-2" */
function dcTruckLabel(cdcId: string, tripId: string): string {
  const m = /(\d{4})(\d{2})(\d{2})-(\d+)$/.exec(tripId);
  return m ? `${cdcName(cdcId)} ${Number(m[2])}/${Number(m[3])}${Number(m[4]) > 1 ? `-${Number(m[4])}` : ''}` : `${cdcName(cdcId)} ${tripId.slice(-6)}`;
}

/** 동시에 n 개까지만 부른다(읽기 여러 건) */
async function runLimited<T>(items: readonly T[], n: number, f: (x: T) => Promise<unknown>): Promise<void> {
  let i = 0;
  await Promise.all(Array.from({ length: Math.min(n, items.length) }, async () => {
    while (i < items.length) await f(items[i++]);
  }));
}

async function retryUnknown<T>(f: () => Promise<T>): Promise<T> {
  for (let i = 0; ; i++) {
    try {
      return await f();
    } catch (e) {
      if (!(e instanceof ResultUnknown) || i >= 2) throw e;
    }
  }
}

const BASE_DATE = '2026-11-02';
const SUBSTEP = 0.25;
const RING = 300;

export type Mode = 'mock' | 'http';

export interface HttpSettings {
  baseUrl: string;
}

/** 실서버 모드의 시계: 그 PC 의 오늘 자정부터 지난 초 (SIM-1 — 실제 시각 1×) */
/** 포장 단계 표시 이름(PDA 포장 화면 단계) */
const PACK_STEP_KO: Record<PackStep, string> = { STATION: '포장 ① 패킹대', CART: '포장 ② 카트', DISPATCH: '포장 ③ 배차 요청', BAG: '포장 ④ 담기·밀봉', RACK: '포장 ⑤ 출하대기 랙' };

function wallClockSec(): number {
  const d = new Date();
  return d.getHours() * 3600 + d.getMinutes() * 60 + d.getSeconds() + d.getMilliseconds() / 1000;
}

export class Simulation {
  readonly layout: Layout;
  /** 시뮬레이터 평면 코드 ↔ 백엔드 위치 코드 (SIM-6) */
  readonly codes: LocationCodeMap;
  private readonly locByCode: Map<string, Location>;
  readonly nav: NavGrid;
  readonly catalog: Sku[];
  readonly skuMap: Map<string, Sku>;
  readonly metrics = new Metrics();
  readonly stations: StationPool;
  /** 실서버 가상 작업자의 장바구니(한 출고 = 한 장바구니, fulfillment 0.8.0) */
  readonly carts = new CartPool(BACKEND_FACTS.cartLocations.map((c) => c.code));
  readonly shipRack: ShippingRack;
  readonly workers: Worker[] = [];
  readonly inboundWorkers: InboundWorker[] = [];
  readonly reserveMap: Map<string, ReserveSpot>;
  trucks: Truck[] = [];
  readonly dockItems: DockItem[] = [];
  /** 회수품(MOCK) — 반납 도착 → 반입 → 검수 → 선반 적치 / 격리 구역(사용자 2026-11-22 "넣어") */
  readonly returnItems: ReturnItem[] = [];
  private nextReturnAt = Infinity;
  private returnSeq = 0;
  private readonly quarantineCount: Record<string, number> = {};
  private retRng: Rng;
  riders: SiteRider[] = [];
  readonly apiLog: ApiCallRecord[] = [];
  readonly events: DomainEventRecord[] = [];
  readonly logs: { at: number; msg: string }[] = [];
  readonly mock: MockBackend | null;
  readonly port: FulfillmentPort;
  /** 실서버 관찰(읽기 전용). MOCK 모드에서는 null */
  readonly real: RealBoard | null = null;
  readonly realTokens: TokenSource | null = null;
  /** 관리 탭(실서버 전용) — 지난 주문·재배정·내놓기·인계 확인. 쓰기는 센터 관리자 계정(REAL_LINK.supervisorAccount) */
  readonly admin: AdminDesk | null = null;
  /** 실서버의 실제 PDA 작업자 — 서버가 확정한 마지막 집품 칸에 세운다(그리기만, SIM-2a) */
  readonly observedWorkers: ObservedWorker[] = [];
  private observedPoll = -1;
  /** 실서버 가상 작업자(mfcw-pp-01~10) — 기본 0명, setVirtualWorkers 로 켠다 */
  readonly virtualWorkers: RealWorker[] = [];
  private realCtx: RealSiteContext | null = null;
  private realBaseUrl = '/api/v1';
  readonly runId = Math.random().toString(36).slice(2, 8);

  time: number;
  /** MOCK 처음 배속 — 사용자 2026-11-20 "기본 속도 ×5"(전에는 15) */
  speed = 5;
  /** 주문 흐름 전용 난수 — 인원·설비를 바꿔도 같은 주문이 들어와 비교할 수 있다 */
  private rng: Rng;
  /** 현장 작업(결품·라이더 도착) 난수 */
  private opsRng: Rng;
  private nextOrderAt: number;
  private orderSeq = 0;
  private riderSeq = 0;
  private readonly fulfillmentOrder = new Map<string, string>();
  private readonly shipmentOrder = new Map<string, string>();
  private readonly orderShipments = new Map<string, Set<string>>();
  private readonly stagedShipments = new Set<string>();
  private readonly handedShipments = new Set<string>();
  /** 배차 요청된 출고 — 알뜰 묶음이면 한 라이더에 1~3건(MOCK_BUNDLE) */
  private readonly pendingRiders: { at: number; shipmentIds: string[]; bundled: boolean }[] = [];
  /** MOCK 알뜰배달(BUNDLED) 주문의 출고 */
  private readonly bundledShipments = new Set<string>();
  private readonly bundleRng: Rng;
  private readonly packOwner = new Map<string, string>(); // shipmentId → PICK 작업자
  private readonly ctx: SiteContext;
  private readonly cumulativeByTemp: Record<TemperatureZone, { skus: Sku[]; cum: number[] }>;
  private inCtx!: InboundContext;
  private nextTruckAt = Infinity;
  private truckSeq = 0;
  private lastReplenishScan = -Infinity;
  private readonly dockUsed = new Set<string>();
  private readonly replenishQueue: { sku: string; urgent: boolean }[] = [];
  private readonly replenishActive = new Set<string>();
  private readonly receiving = new Set<string>();
  private readonly claimed = new Set<string>();
  /** SKU → 이미 차량에 실려 오는 수량 (중복 발주 방지) */
  private readonly inTransit = new Map<string, number>();

  constructor(
    readonly params: SimParams = { ...DEFAULT_PARAMS },
    readonly mode: Mode = 'mock',
    http?: HttpSettings,
  ) {
    this.rng = new Rng(params.seed);
    this.opsRng = new Rng(params.seed ^ 0x5f3759df);
    this.retRng = new Rng(params.seed ^ 0x2a7e1d);
    this.bundleRng = new Rng(params.seed ^ 0x6b3d29);
    this.time = params.startHour * 3600;
    this.nextOrderAt = this.time + this.rng.exp(3600 / Math.max(1, params.ordersPerHour));
    // 지점 평면 — 세종(R-41)은 따로, 1호점·목포는 같은 평면
    const site = activeSite().layout;
    this.layout = site === 'SEJONG' ? buildSejongLayout() : site === 'CHUNCHEON' ? buildChuncheonLayout() : site === 'MOKPO' ? applyMokpo(buildLayout()) : site === 'BUSAN_NAMGU' ? buildBusanNamguLayout() : site === 'BUSANJIN' ? buildBusanjinLayout() : buildLayout();
    this.codes = buildLocationCodeMap(this.layout);
    // 넓은 칸·닫힌 칸(백엔드 layout-v3-wide, 2026-11-18) — 칸 코드로 맞춘다. 세종도 같은 규칙(PC3 R-41 계획: 같은 코드 넓은 칸 58·닫힘 86, #390)
    applyWideCells(this.layout, this.codes);
    this.locByCode = new Map(this.layout.locations.map((l) => [l.code, l]));
    this.nav = new NavGrid(this.layout);
    this.catalog = buildCatalog(this.layout, params.mockSkuCount, BACKEND_FACTS.slotFillRate, params.seed, MOCK_HIGH_TURNOVER_TOP);
    this.reserveMap = new Map([...this.layout.reserves, ...this.layout.reserveRackSpots].map((r) => [r.id, r]));
    this.skuMap = new Map(this.catalog.map((s) => [s.sku, s]));
    this.stations = new StationPool(this.layout.stations, params.packingStations);
    this.shipRack = new ShippingRack(this.layout.shippingSlots);

    this.cumulativeByTemp = { AMBIENT: { skus: [], cum: [] }, CHILLED: { skus: [], cum: [] }, FROZEN: { skus: [], cum: [] } };
    for (const s of this.catalog) {
      const b = this.cumulativeByTemp[s.temp];
      b.skus.push(s);
      b.cum.push((b.cum[b.cum.length - 1] ?? 0) + s.weight);
    }

    if (mode === 'mock') {
      const mock = new MockBackend({ mfcId: this.centerId, now: () => this.time, baseDate: BASE_DATE, fenceTtlSec: params.fenceTtlSec });
      // 시작 재고: 칸 한도의 일부 + 일부 SKU 는 보충재고 [시뮬] (실제는 승인된 초기 보유 반입, ADR-0014)
      const stockRng = new Rng(params.seed ^ 0x1234567);
      const [f0, f1] = params.initialShelfFill;
      for (const s of this.catalog) {
        const shelf = Math.max(1, Math.round(s.shelfCap * stockRng.range(f0, f1)));
        const reserve = stockRng.next() < params.initialReserveShare ? s.caseQty * stockRng.int(1, 3) : 0;
        mock.inventory.seed(s.sku, shelf, reserve);
      }
      mock.onApi((r) => this.push(this.apiLog, r));
      mock.onEvent((e) => this.onEvent(e));
      this.mock = mock;
      // 재고 변동 탭(MOCK) — 원장이 바뀔 때마다 실서버 스트림과 같은 모양으로. 처음 값은 시작 재고
      const feed = new StockFeed(500, () => this.nowMs());
      this.stockFeed = feed;
      feed.setState('open');
      for (const s of this.catalog) {
        const b = mock.inventory.get(s.sku)!;
        feed.setSnapshot(s.sku, [{ onHand: b.H, quarantined: b.Q, sellable: b.E, reserved: b.R, available: b.E - b.R }], 0, s.name);
      }
      feed.snapshotState('done');
      mock.inventory.onChange = (c) =>
        feed.apply({
          type: 'stock-changed',
          eventId: c.commitId,
          commitId: c.commitId,
          cause: c.cause,
          occurredAt: new Date(this.nowMs()).toISOString(),
          items: c.items.map((i) => ({ sku: i.sku, onHandQty: i.H, quarantinedQty: i.Q, sellableQty: i.E, reservedQty: i.R, availableQty: i.E - i.R, availableDelta: i.dA, version: i.version })),
          units: c.items.map((i) => ({ sku: i.sku, lotId: 'MOCK', locationCode: c.loc, qualityState: 'NORMAL', workState: 'STORED', delta: i.dH })),
        });
      this.mockBoard = new RealBoard(
        new MockReader(mock, {
          workers: () => this.workers,
          // 묶음 라이더는 배송마다 한 줄(같은 라이더 ID)
          riders: () =>
            this.riders
              .filter((r): r is Rider => r instanceof Rider)
              .flatMap((r) => (r.legs.length ? r.legs : [{ shipmentId: '', deliveryId: '', orderId: '' }]).map((l) => ({ id: r.id, shipmentId: l.shipmentId, deliveryId: l.deliveryId, carrying: r.carrying, done: r.done, activity: r.activity }))),
          rackOf: (sid) => {
            const sl = this.shipRack.ofShipment(sid)[0]?.slot;
            return sl && sl.rackIndex >= 0 ? `DSP-A-0${sl.rackIndex + 1}` : null;
          },
          shelfStock: () => {
            const out: { code: string; sku: string; name: string; qty: number }[] = [];
            for (const k of this.catalog) {
              const q = mock.inventory.get(k.sku)?.shelf ?? 0;
              const code = this.codes.toBackend(k.location.code);
              if (q > 0 && code) out.push({ code, sku: k.sku, name: k.name, qty: q });
            }
            return out;
          },
          skuInfo: (sku) => {
            const k = this.skuMap.get(sku);
            return k ? { name: k.name, barcode: k.barcode } : null;
          },
          nowMs: () => this.nowMs(),
        }),
        params.mfcId,
        {
          pollSec: REAL_LINK.pollSec,
          workerRefreshSec: REAL_LINK.workerRefreshSec,
          recentKeepSec: REAL_LINK.recentKeepSec,
          openStates: REAL_LINK.openStates,
          stockRefreshSec: REAL_LINK.stockRefreshSec,
          maxStockPerPoll: REAL_LINK.maxStockPerPoll,
          shipmentRefreshSec: 2,
          maxShipmentPerPoll: 30,
          handoverKeepSec: REAL_LINK.handoverKeepSec,
          maxDetailPerPoll: 40,
        },
      );
      this.mockBoard.fullStockOpt = { everySec: 5, maxPages: 1 };
      this.port = mock;
    } else {
      // 실서버 관찰: 시험 계정 토큰(개발 서버가 발급) + 주기 조회. 가상 작업자·가짜 주문 없음(SIM-4), 실제 시각(SIM-1)
      const tokens = new TokenSource(REAL_LINK.observerAccount, REAL_LINK.tokenRefreshMarginSec);
      const h = new HttpBackend({
        baseUrl: http?.baseUrl ?? '/api/v1',
        token: () => tokens.get(),
        sourceSystem: 'mfc-simulator',
        now: () => this.time,
        timeoutMs: 8000,
      });
      h.onApi((r) => this.push(this.apiLog, r));
      this.mock = null;
      this.port = h;
      this.realHttp = h;
      this.realTokens = tokens;
      // 관리 탭 쓰기 계정 — 토큰은 이 PC(loopback)에만 나온다. 다른 기기에서 연 화면은 조회만(쓰기 버튼은 화면이 숨김)
      const supTokens = new TokenSource(REAL_LINK.supervisorAccount, REAL_LINK.tokenRefreshMarginSec);
      const sup = new HttpBackend({ baseUrl: http?.baseUrl ?? '/api/v1', token: () => supTokens.get(), sourceSystem: 'mfc-simulator-admin', now: () => this.time, timeoutMs: 8000 });
      sup.onApi((r) => this.push(this.apiLog, { ...r, note: '관리자' }));
      this.supHttp = sup;
      (this as { admin: AdminDesk | null }).admin = new AdminDesk(h, sup, params.mfcId, () => Date.now(), REAL_LINK.historyMaxPages, () => supTokens.operatorId, async (ids) => {
        const need = ids.filter((id) => !this.real?.labels.has(id));
        for (let i = 0; i < need.length; i += 50) for (const l of await h.getEmployeeLabels(need.slice(i, i + 50))) this.real?.labels.set(l.operatorId, l);
      });
      this.real = new RealBoard(h, params.mfcId, {
        pollSec: REAL_LINK.pollSec,
        workerRefreshSec: REAL_LINK.workerRefreshSec,
        recentKeepSec: REAL_LINK.recentKeepSec,
        openStates: REAL_LINK.openStates,
        stockRefreshSec: REAL_LINK.stockRefreshSec,
        maxStockPerPoll: REAL_LINK.maxStockPerPoll,
        shipmentRefreshSec: REAL_LINK.shipmentRefreshSec,
        maxShipmentPerPoll: REAL_LINK.maxShipmentPerPoll,
        handoverKeepSec: REAL_LINK.handoverKeepSec,
        returnPickupRefreshSec: REAL_LINK.returnPickupRefreshSec,
        returnShownMin: REAL_LINK.returnShownMin,
        returnReceiptLookMin: REAL_LINK.returnReceiptLookMin,
        backfillSec: REAL_LINK.backfillSec,
      });
      this.real.fullStockOpt = { everySec: REAL_LINK.fullStockSec, maxPages: REAL_LINK.fullStockMaxPages };
      this.time = wallClockSec();
      this.speed = 1;
      this.realBaseUrl = http?.baseUrl ?? '/api/v1';
      // 재고 변동 탭 — 재고 실시간 스트림(mfc-inventory 0.46.0). 바뀐 SKU 는 주문 재고도 먼저 다시 읽는다
      const feed = new StockFeed();
      this.stockFeed = feed;
      this.stockStream = new StockStream({
        url: `${this.realBaseUrl}/stock-stream?${new URLSearchParams({ mfcId: params.mfcId })}`,
        token: () => tokens.get(),
        onUnauthorized: () => tokens.invalidate(),
        onState: (st, why) => feed.setState(st, why),
        onEvent: (e) => {
          feed.apply(e);
          for (const it of e.items ?? []) this.real?.markStale(it.sku);
          if (feed.needSnapshot) void this.loadStockSnapshot();
        },
      });
    }

    this.ctx = {
      runId: this.runId,
      port: this.port,
      params: this.params,
      layout: this.layout,
      nav: this.nav,
      skuMap: this.skuMap,
      rng: this.opsRng,
      metrics: this.metrics,
      stations: this.stations,
      shipRack: this.shipRack,
      now: () => this.time,
      log: (m) => this.log(m),
      orderOf: (f) => this.fulfillmentOrder.get(f),
      wireCode: (c) => (this.mode === 'mock' ? c : (this.codes.toBackend(c) ?? c)),
      simLocation: (c) => this.locByCode.get(this.mode === 'mock' ? c : (this.codes.toSim(c) ?? c)) ?? null,
      awaitPackAssignment: (s, w) => this.assignPack(s, w),
      stagePackages: (s, p) => this.onStaged(s, p),
      dispatchRequested: (s) => this.onDispatchRequested(s),
      shelfQty: (sku) => this.mock?.inventory.get(sku)?.shelf ?? Infinity,
      requestReplenish: (sku) => this.requestReplenish(sku, true),
    };
    if (this.mock) {
      this.inCtx = {
        runId: this.runId,
        mock: this.mock,
        layout: this.layout,
        nav: this.nav,
        skuMap: this.skuMap,
        reserveMap: this.reserveMap,
        metrics: this.metrics,
        now: () => this.time,
        log: (m) => this.log(m),
        placeOnDock: (it) => this.placeOnDock(it),
        releaseDock: (it) => this.releaseDock(it),
        onReceived: (t) => this.onTruckReceived(t),
        onStowed: (trfId, sku, loc, qty) => this.onStowed(trfId, sku, loc, qty),
        onReplenishDone: (sku) => this.replenishActive.delete(sku),
        mfcId: params.mfcId,
        rng: () => this.retRng.next(),
        quarantineSpot: (temp) => this.quarantineSpot(temp),
      };
      this.nextReturnAt = Math.max(8 * 3600, this.time) + this.retRng.exp(RETURN_FLOW.mockEveryMin * 60);
      this.nextTruckAt = this.time + params.firstInboundAfterSec;
      this.setInboundWorkers(params.inboundWorkers);
    }

    // 실서버 모드의 가상 작업자는 기본 0명 — 실서버 작업·재고를 바꾸므로 화면에서 켤 때만(setVirtualWorkers)
    if (mode === 'mock') this.setWorkers(params.workers);
    else {
      this.params.workers = 0;
      this.realCtx = {
        runId: this.runId,
        mfcId: params.mfcId,
        layout: this.layout,
        nav: this.nav,
        stations: this.stations,
        params: this.params,
        now: () => this.time,
        log: (m) => this.log(m),
        location: (c) => this.backendLocation(c),
        point: (c) => this.backendPoint(c),
        wire: (c) => this.codes.toBackend(c),
        carts: this.carts,
        speedFactor: (id) => (this.real?.speedFactor(id) ?? 1) * this.speedBoost,
        pickRack: () => this.pickRack(),
        takeUnload: () => this.unloadQueue.shift() ?? null,
        skuZone: (sku) => this.skuZone(sku),
        pdaInUse: (id) => this.pdaInUse(id),
        ownWork: (id) => this.ownWork(id),
        onSkipped: (account) => {
          this.pdaAccounts.set(account, Date.now());
          this.setVirtualWorkers(this.virtualTarget);
        },
      };
    }
  }

  /** 화면이 그리는 작업자 — MOCK 작업자 + 실서버 가상 작업자 */
  siteWorkers(): SiteWorker[] {
    if (!this.virtualWorkers.length && !this.observedWorkers.length) return this.workers;
    return [...this.workers, ...this.virtualWorkers.filter((w) => !w.left), ...this.observedWorkers];
  }

  /** 가상 작업자 운영자 ID — 실제 작업 표시(PDA 기둥)에서 뺀다 */
  /** 화면에서 고른 가상 작업자 수 */
  private virtualTarget = 0;
  /** 관찰 계정 어댑터(실서버 모드) — 시험 입고처럼 사용자가 누른 쓰기에만 쓴다 */
  private realHttp: HttpBackend | null = null;
  /** 센터 관리자 계정(REAL_LINK.supervisorAccount) — 발주·승인·거절(MFC_SUPERVISOR) */
  private supHttp: HttpBackend | null = null;
  /** 재고 변동(실서버만) — startLive() 가 스트림을 연다 */
  stockFeed: StockFeed | null = null;
  private stockStream: StockStream | null = null;
  private snapBusy = false;
  /**
   * 전체 재고 스냅샷 — 스트림 ready(이어 받기 아님)·resync 뒤(계약: ready 를 받은 뒤 스냅샷).
   * 어떤 SKU 가 있는지는 센터 stock-units, 값(H·Q·E·R·A)은 /stocks 100개씩. 그 사이 바뀐 것은 스트림이 이긴다.
   */
  private async loadStockSnapshot() {
    const feed = this.stockFeed;
    const h = this.realHttp;
    if (!feed || !h || this.snapBusy) return;
    this.snapBusy = true;
    feed.needSnapshot = false;
    const started = Date.now();
    feed.snapshotState('busy');
    try {
      const units = await h.listAllStockUnits(this.params.mfcId, REAL_LINK.fullStockMaxPages);
      const names = new Map<string, string>();
      for (const u of units) if (u.productName) names.set(u.sku, u.productName);
      const skus = [...new Set([...units.map((u) => u.sku), ...(this.real?.stock.keys() ?? []), ...feed.skus.keys()])];
      for (let i = 0; i < skus.length; i += 100) {
        for (const c of await h.getCenterStocks(this.params.mfcId, skus.slice(i, i + 100))) feed.setSnapshot(c.sku, c.lots, started, c.productName ?? names.get(c.sku));
        feed.version++;
      }
      feed.snapshotState('done');
    } catch (e) {
      feed.snapshotState('error', (e as Error).message);
    } finally {
      this.snapBusy = false;
    }
    if (feed.needSnapshot) void this.loadStockSnapshot();
  }

  /** 화면이 뜬 뒤 한 번 — 재고 실시간 스트림 연결(시험은 부르지 않음) */
  startLive() {
    this.stockStream?.start();
    this.startDcPoll();
  }
  /** MOCK 화면용 관찰판 — 실서버 화면(주문 카드·구역 재고·바코드)을 MOCK 에서도 보게. 시뮬 동작은 쓰지 않음(사용자 2026-11-20) */
  private mockBoard: RealBoard | null = null;
  /** 3D 라이더 이름표 — 실서버면 라이더 번호·가린 이름(ADR-0070), 모르면 그대로(사용자 2026-11-20 "RD-… 왜 또 이렇게 뜨냐", PC 5 요청) */
  riderLabel(id: string): string {
    const base = id.replace(/ \(.*\)$/, '');
    return this.board?.riderLabel(base) ?? (id.startsWith('RD-') ? '라이더' : id);
  }
  /** 화면의 "지금"(ms) — 실서버는 실제 시각, MOCK 은 MOCK 시계(서버 시각과 같은 기준) */
  nowMs(): number {
    return this.real ? Date.now() : Date.parse(`${BASE_DATE}T00:00:00+09:00`) + this.time * 1000;
  }
  /** 화면이 읽는 관찰판 — 실서버면 실서버, MOCK 이면 MOCK 관찰판 */
  get board(): RealBoard | null {
    return this.real ?? this.mockBoard;
  }
  /** PDA 가 쓰는 중이라 건너뛴 계정 → 그때(ms). REAL_LINK.pdaSkipSec 동안 다시 고르지 않는다 */
  private readonly pdaAccounts = new Map<string, number>();
  /** 가상 작업자로 마지막에 쓴 운영자 ID → 그때(ms) — 그 뒤 서버 활동만 PDA 것으로 본다 */
  private readonly virtualUsed = new Map<string, number>();

  /**
   * 이 탭의 가상 작업자가 쓴 운영자 ID → 계정. 새로고침해도 남게 sessionStorage(토큰 아님 — 운영자 ID 만, 이 탭에서만).
   * 피킹만 하고 끊겨 서버에 남은 "자기가 피킹한 배정 전 PACK"(시작 기기 정보가 없음)도 이어 하기로 찾는다.
   */
  private readonly knownVirtual: Map<string, string> = loadKnownVirtual();

  private rememberVirtual() {
    let changed = false;
    for (const w of this.virtualWorkers)
      if (w.workerId && !w.skipped && this.knownVirtual.get(w.workerId) !== w.account) {
        this.knownVirtual.set(w.workerId, w.account);
        changed = true;
      }
    if (changed) saveKnownVirtual(this.knownVirtual);
  }

  /** 가상 작업자 하나를 만들어 일을 시작한다(resumeOnly = 끊긴 작업만 이어 하기) */
  /** 실서버 입고 작업(입고·검수 카드 — 사용자 2026-11-20 "작업 내역 횡하니 별거 없어 … 칸은 왜 만든거지?") */
  realInbound: { readAt: number | null; ready: InboundTask[]; doneToday: InboundTask[]; error: string | null; loading: boolean } = { readAt: null, ready: [], doneToday: [], error: null, loading: false };
  /** 입고 작업 목록을 다시 읽는다 — 화면이 열려 있을 때 부른다. 너무 잦으면 건너뜀 */
  async refreshRealInbound(minGapMs = 4000) {
    const h = this.realHttp;
    const r = this.realInbound;
    if (!h || r.loading || (r.readAt && Date.now() - r.readAt < minGapMs)) return;
    r.loading = true;
    try {
      const [ready, done] = await Promise.all([h.listInboundTasks(this.params.mfcId, 'READY'), h.listInboundTasks(this.params.mfcId, 'COMPLETED')]);
      const today = new Date(Date.now() + 9 * 3600_000).toISOString().slice(0, 10);
      const ofToday = (t: InboundTask) => !!t.createdAt && new Date(Date.parse(t.createdAt) + 9 * 3600_000).toISOString().slice(0, 10) === today;
      this.realInbound = { readAt: Date.now(), ready, doneToday: done.filter(ofToday), error: null, loading: false };
    } catch (e) {
      this.realInbound = { ...r, error: (e as Error).message, loading: false, readAt: Date.now() };
    }
  }

  /** 입고 작업자 목표 인원(사용자 2026-11-20 "입고 작업자는 왜 1명밖에 안 되냐?") */
  inboundTarget = 0;

  /**
   * 입고 가상 작업자 n명 — 품질검사(mfcw-qc)·적치(mfcw-rcv) 계정을 나눠 켠다(검사 ≈ 2/3, 적치 나머지, 2명 이상이면 적치 최소 1).
   * 줄이면 뒤에서부터 하던 일을 마치고 퇴근. 입고·검수 칸 대기 자리에서 시작.
   */
  setInboundVirtual(n: number) {
    if (!this.realCtx || this.realTokens?.serverInjected) return;
    const total = Math.max(0, Math.min(REAL_LINK.inboundMax, n));
    this.inboundTarget = total;
    let qc = total === 0 ? 0 : Math.max(1, Math.round((total * 2) / 3));
    let rcv = total - qc;
    if (total >= 2 && rcv === 0) {
      rcv = 1;
      qc = total - 1;
    }
    const qcs = REAL_LINK.inboundAccounts.filter((a) => a.includes('-qc-'));
    const rcvs = REAL_LINK.inboundAccounts.filter((a) => a.includes('-rcv-'));
    const want = new Set([...qcs.slice(0, qc), ...rcvs.slice(0, rcv)]);
    // 이름표 "입고N" — 계속 도는 계정은 번호 그대로, 새로 켠 계정만 빈 번호
    assignInboundNumbers([...this.inboundVirtual().filter((w) => want.has(w.account)).map((w) => w.account), ...want]);
    let slot = 0;
    for (const account of want) {
      const w = this.virtualWorkers.find((x) => x.account === account && !x.left);
      if (w) w.leaving = false;
      else this.spawnVirtual(account, slot, false, this.layout.points.inboundIdle[slot % this.layout.points.inboundIdle.length]);
      slot++;
    }
    for (const w of this.virtualWorkers) if (REAL_LINK.inboundAccounts.includes(w.account) && !w.left && !want.has(w.account)) w.leaving = true;
  }

  /** 시험 입고 "가상 작업자로" — 입고 작업자가 없으면 기본 인원으로 켠다 */
  ensureInboundVirtual() {
    if (this.inboundVirtual().filter((w) => !w.leaving).length === 0) this.setInboundVirtual(REAL_LINK.inboundDefault);
  }

  /** 입고 가상 작업자 끄기(하던 일은 마치고 퇴근) */
  stopInboundVirtual() {
    this.setInboundVirtual(0);
  }

  /** 지금 도는 입고 가상 작업자 */
  inboundVirtual(): RealWorker[] {
    return this.virtualWorkers.filter((w) => REAL_LINK.inboundAccounts.includes(w.account) && !w.left);
  }

  private spawnVirtual(account: string, slot: number, resumeOnly: boolean, at?: { x: number; z: number }): RealWorker {
    const old = this.virtualWorkers.find((w) => w.account === account);
    if (old) this.virtualWorkers.splice(this.virtualWorkers.indexOf(old), 1);
    const tokens = new TokenSource(account, REAL_LINK.tokenRefreshMarginSec);
    const be = new HttpBackend({ baseUrl: this.realBaseUrl, token: () => tokens.get(), sourceSystem: 'mfc-simulator', now: () => this.time, timeoutMs: 8000 });
    be.onApi((r) => this.push(this.apiLog, { ...r, note: account }));
    const w = new RealWorker(account, at ?? this.layout.points.idle[slot % this.layout.points.idle.length], this.realCtx!, be, tokens);
    w.resumeOnly = resumeOnly;
    this.virtualWorkers.push(w);
    void w.run();
    return w;
  }

  /**
   * 끊긴 가상 작업자 작업 — 서버에 열린 작업인데 시작한 기기가 이 시뮬레이터 가상 작업자(activeStart.deviceId `SIM-mfcw-pp-NN`)이고,
   * 이 화면에 그 계정 가상 작업자가 돌고 있지 않은 것(새로고침·오류·탭 닫힘). 화면에서 "이어 하기"로 붙인다(사용자 2026-11-19).
   */
  interruptedVirtual(): { account: string; taskId: string; taskType: string; orderNumber: string | null }[] {
    const real = this.real;
    if (!real || this.realTokens?.serverInjected) return [];
    this.rememberVirtual();
    const running = new Set(this.virtualWorkers.filter((w) => !w.left).map((w) => w.account));
    const out: { account: string; taskId: string; taskType: string; orderNumber: string | null }[] = [];
    for (const t of real.tasks.values()) {
      if (t.closed) continue;
      const s = t.summary;
      const dev = t.detail?.activeStart?.deviceId ?? '';
      // 1) 시작 기기가 가상 작업자, 2) 이 탭 가상 작업자의 운영자에게 배정됨, 3) 그가 피킹한 배정 전 PACK
      let account = dev.startsWith(SIM_DEVICE_PREFIX) ? dev.slice(SIM_DEVICE_PREFIX.length) : null;
      if (!account && s.assignment?.workerId) account = this.knownVirtual.get(s.assignment.workerId) ?? null;
      if (!account && s.taskType === 'PACK' && !s.assignment?.workerId && s.pickedBy && (s.state === 'READY' || s.state === 'WAITING'))
        account = this.knownVirtual.get(s.pickedBy) ?? null;
      if (!account || !REAL_LINK.virtualAccounts.includes(account) || running.has(account)) continue;
      if (out.some((x) => x.account === account)) continue;
      out.push({ account, taskId: s.taskId, taskType: s.taskType, orderNumber: s.orderNumber ?? null });
    }
    return out;
  }

  /** 끊긴 작업 이어 하기 — 그 계정 가상 작업자를 붙인다(들고 있던 작업·자기가 피킹한 PACK 까지 하고 퇴근) */
  resumeVirtual(account: string) {
    if (!this.realCtx || this.realTokens?.serverInjected) return;
    if (this.virtualWorkers.some((w) => w.account === account && !w.left)) return;
    this.spawnVirtual(account, Math.max(0, REAL_LINK.virtualAccounts.indexOf(account)), true);
  }

  /** 서버에 남은 이 운영자의 일 — 열린 작업의 담당, 또는 자기가 피킹한 배정 전 PACK(capacity 0.19.0: 피커에게 먼저) */
  ownWork(workerId: string): boolean {
    const real = this.real;
    if (!real) return false;
    for (const t of real.tasks.values()) {
      if (t.closed) continue;
      const s = t.summary;
      if (s.assignment?.workerId === workerId) return true;
      if (s.taskType === 'PACK' && !s.assignment?.workerId && s.pickedBy === workerId && (s.state === 'READY' || s.state === 'WAITING')) return true;
    }
    return false;
  }

  /**
   * 이 운영자 계정을 실제 PDA 가 쓰는 중인가 — 서버가 로그인 여부를 알려 주지 않아(세션 조회는 본인만) 최근 작업으로 본다:
   * 열린 작업의 담당·피킹한 사람이거나, 최근(pdaSkipSec 안) 활동한 작업. 이 화면의 가상 작업자가 그 계정으로 일한 시각 이전 활동은 뺀다.
   * 첫 조회 전이면 null(모름).
   */
  pdaInUse(workerId: string): boolean | null {
    const real = this.real;
    if (!real || real.polls === 0) return null;
    const since = Math.max(this.virtualUsed.get(workerId) ?? 0, Date.now() - REAL_LINK.pdaSkipSec * 1000);
    // 시뮬레이터 가상 작업자가 시작한 흔적(activeStart.deviceId SIM-…)이 있거나 이 탭 가상 작업자의 운영자면 PDA 가 아니라 끊긴 가상 작업자 — 이어 하기 대상
    if (this.knownVirtual.has(workerId)) return false;
    for (const t of real.tasks.values()) {
      const s = t.summary;
      if ((s.assignment?.workerId === workerId || s.pickedBy === workerId) && (t.detail?.activeStart?.deviceId ?? '').startsWith(SIM_DEVICE_PREFIX)) return false;
    }
    for (const t of real.tasks.values()) {
      const s = t.summary;
      if (s.assignment?.workerId !== workerId && s.pickedBy !== workerId) continue;
      const at = Date.parse(s.lastActivityAt ?? s.createdAt ?? '') || 0;
      if (!t.closed && at > (this.virtualUsed.get(workerId) ?? 0)) return true;
      if (at > since) return true;
    }
    return false;
  }

  virtualWorkerIds(): Set<string> {
    return new Set(this.virtualWorkers.map((w) => w.workerId).filter((x): x is string => !!x));
  }

  /**
   * 실서버 가상 작업자 수(0~10). 늘리면 REAL_LINK.virtualAccounts 앞에서부터 각자 토큰으로 일을 시작한다.
   * 줄이면 들고 있는 작업을 마친 뒤 멈춘다(작업을 버려 두지 않음). 다른 기기(조회 전용)에서는 켜지 않는다.
   */
  /** 실서버 속도 배수(화면 슬라이더) — 서버 speedFactor 위에 곱한다. 1 = 그대로 */
  speedBoost = 1;
  setSpeedBoost(v: number) {
    this.speedBoost = Math.max(1, Math.min(REAL_WORKERS.speedBoostMax, v));
    for (const w of this.observedWorkers) w.setSpeed(this.params.walkSpeed * (this.real?.speedFactor(w.workerId) ?? 1) * this.speedBoost);
  }

  /**
   * 그 자리(패킹대 PAK-·출하대기 랙 DSP-)에 있는 출고 — 서버 값으로만(사용자 2026-11-20 "작업 중인 패킹대 … 인계랙 클릭하면 주문내역 팝업").
   * 랙: 출하 대기(READY·일부 인계)이고 랙에 있는 것(서버 랙 → 화면 랙 → 랙 1 추정). 패킹대: PACK 이 시작됐고 끝나지 않은 것 —
   * 그 작업자의 안내(PACK 패킹대) 또는 포장 packingLocation(0.20.0), 모르면 PAK-A-01(추정, 서버가 패킹대를 주지 않음).
   */
  shipmentsAt(code: string): { shipmentId: string; guess: boolean }[] {
    const real = this.board;
    if (!real) return [];
    const out: { shipmentId: string; guess: boolean }[] = [];
    // MOCK: 패킹대를 차지한 점원의 주문
    if (!this.real && code.startsWith('PAK-A-')) {
      const st = this.layout.stations[Number(code.slice(-2)) - 1];
      const wid = st ? this.stations.occupant(st.id) : undefined;
      const sid = wid ? this.workers.find((w) => w.id === wid)?.pda?.shipmentId : null;
      return sid ? [{ shipmentId: sid, guess: false }] : [];
    }
    for (const r of real.shipments()) {
      if (code.startsWith('DSP-')) {
        const st = r.info?.state;
        if ((st === 'READY' || st === 'PARTIALLY_HANDED_OVER') && this.onRack(r.shipmentId) && this.rackFor(r.shipmentId) === code)
          out.push({ shipmentId: r.shipmentId, guess: !this.serverRack(r.shipmentId) });
        continue;
      }
      const pk = r.pack;
      const pst = pk?.closed?.state ?? pk?.summary.state;
      if (!pk || (pst !== 'IN_PROGRESS' && pst !== 'ASSIGNED')) continue;
      const cue = [...this.observedWorkers, ...this.virtualWorkers].map((w) => ('cue' in w ? (w as { cue?: ScanCue | null }).cue : null)).find((c) => c?.kind === 'PACK' && c.shipmentId === r.shipmentId);
      const fromPkg = r.info?.packages?.find((p) => p.packingLocation)?.packingLocation ?? null;
      const station = (cue && cue.kind === 'PACK' ? cue.station : null) ?? fromPkg;
      if ((station ?? 'PAK-A-01') === code) out.push({ shipmentId: r.shipmentId, guess: !station });
    }
    return out;
  }

  private rackStockCache: { ver: number; byRack: Map<string, RackStock> } | null = null;
  /**
   * 랙별·단별 실제 재고(센터 전체 stock-units → 평면 칸). 평면에 없는 위치는 빠진다(카트·패킹대·랙 등 바닥 자리).
   * 사용자 2026-11-20 "구역별 랙 갯수랑 적치 상품 갯수랑 랙별 상품 갯수랑 단별 적치 제품 및 갯수"
   */
  rackStock(): Map<string, RackStock> {
    const real = this.board;
    if (!real) return new Map();
    if (this.rackStockCache?.ver === real.fullStockVersion) return this.rackStockCache.byRack;
    const byRack = new Map<string, RackStock>();
    for (const u of real.fullStock) {
      const loc = this.backendLocation(u.locationCode);
      if (!loc) continue;
      let r = byRack.get(loc.rackId);
      if (!r) byRack.set(loc.rackId, (r = { rackId: loc.rackId, qty: 0, skus: new Set(), levels: new Map() }));
      r.qty += u.qty;
      r.skus.add(u.sku);
      let lv = r.levels.get(loc.level);
      if (!lv) r.levels.set(loc.level, (lv = []));
      const same = lv.find((x) => x.code === u.locationCode && x.sku === u.sku);
      if (same) same.qty += u.qty;
      else lv.push({ code: u.locationCode, sku: u.sku, name: u.productName ?? u.sku, qty: u.qty, quarantined: u.qualityState !== 'NORMAL' });
    }
    this.rackStockCache = { ver: real.fullStockVersion, byRack };
    return byRack;
  }

  /** 화면에 보일 센터 이름 — 실서버는 center-master 이름, 못 읽었으면 ID, MOCK 은 "가상 센터" (사용자 2026-11-20 "MFC 식별값 말고 이름으로") */
  /** 보이는·MOCK 이 쓰는 센터 ID — MOCK 은 지점 mockId(부산진구 MFC-BJG-01), 실서버는 params.mfcId 그대로 */
  get centerId(): string {
    return this.mode === 'mock' ? (MFC_SITES.find((s) => s.id === this.params.mfcId)?.mockId ?? this.params.mfcId) : this.params.mfcId;
  }

  get centerLabel(): string {
    if (this.mode === 'mock') return `가상 ${MFC_SITES.find((s) => s.id === this.params.mfcId)?.name ?? '센터'} (${this.centerId})`;
    return this.real?.centerName ?? this.params.mfcId;
  }

  /** 입고 발주표 — 상품 하나의 판매 가능 수량·온도대를 관찰 계정으로 읽는다(읽기만). 못 읽으면 available null */
  private async readSkuForOrder(sku: string): Promise<{ available: number | null; temp: InboundTemp }> {
    const h = this.realHttp;
    let available: number | null = null;
    let temp: InboundTemp | null = null;
    try {
      const st = await h!.getCenterStock(this.params.mfcId, sku);
      available = st.lots.reduce((a, l) => a + l.available, 0);
      for (const u of st.units) temp ??= this.backendLocation(u.locationCode)?.temp ?? null;
    } catch {
      /* 못 읽은 SKU 는 뒤로 */
    }
    return { available, temp: temp ?? this.skuTemp(sku) };
  }

  /** 상품 온도대 = 센터 재고 줄 값, 없으면 그 상품이 놓인 선반 칸의 온도대, 모르면 상온 */
  private skuTemp(sku: string): InboundTemp {
    return this.skuZone(sku) ?? 'AMBIENT';
  }

  /** skuTemp 와 같은 경로로 읽은 상품 온도대 — 모르면 null(상온으로 채우지 않는다) */
  skuZone(sku: string): TemperatureZone | null {
    for (const u of this.real?.fullStock ?? []) {
      if (u.sku !== sku) continue;
      const z = u.temperatureZone;
      if (z === 'AMBIENT' || z === 'CHILLED' || z === 'FROZEN') return z;
      const t = this.backendLocation(u.locationCode)?.temp;
      if (t) return t;
    }
    return null;
  }

  private requireRealHttp(): HttpBackend {
    const h = this.realHttp;
    if (!h || this.realTokens?.serverInjected) throw new Error('이 화면(실서버 모드)에서만');
    return h;
  }

  /** 발주표에 넣을 수 있는 상품 — 센터 취급·판매 중지 아님(search 색인 사본, 한 번 읽고 둔다) */
  async inboundCatalog(): Promise<{ sku: string; name: string }[]> {
    const h = this.requireRealHttp();
    return inboundCandidates(await this.searchHits(h), Number.POSITIVE_INFINITY, () => 0.5);
  }
  /** search 원본(판매 상태·취급 여부 포함) — 센터마다 한 번 읽고 둔다. 추천은 품절 먼저 고르려고 원본으로 거른다 */
  private async searchHits(h: HttpBackend): Promise<SearchHit[]> {
    if (this.searchCache?.mfcId !== this.params.mfcId) this.searchCache = { mfcId: this.params.mfcId, hits: await h.searchProducts(this.params.mfcId) };
    return this.searchCache.hits;
  }
  private searchCache: { mfcId: string; hits: SearchHit[] } | null = null;

  /** 직접 넣은 상품 한 줄 — 지금 재고·온도대를 읽어 채운다 */
  async manualOrderLine(sku: string, name: string, qty: number): Promise<OrderDraftLine> {
    this.requireRealHttp();
    const r = await this.readSkuForOrder(sku);
    return { sku, name, qty, available: r.available, temp: r.temp, source: 'MANUAL' };
  }

  private requireSupHttp(): HttpBackend {
    this.requireRealHttp();
    if (!this.supHttp) throw new Error('센터 관리자 계정이 없습니다');
    return this.supHttp;
  }

  /** 상품 이름(search 사본) — 발주 줄은 SKU·수량만 와서 */
  productName(sku: string): string {
    return this.searchCache?.hits.find((h) => h.representativeSku === sku)?.name ?? this.extraNames.get(sku) ?? sku;
  }
  /** 검색 사본에 없는 상품 이름(입고 예정 줄 productName 등) */
  private extraNames = new Map<string, string>();
  rememberName(sku: string, name: string) {
    this.extraNames.set(sku, name);
  }

  /**
   * 추천으로 채우기 — 백엔드 발주 수량 추천(mfc-inbound 0.21.0 MI-4, R-48)을 센터 취급 상품 전부에 묻는다(100개씩).
   * 추천 0 초과만 줄로, 추천 안 함(null)은 사유별 개수만(0 으로 채우지 않음). 시뮬 임시 규칙은 지움(11-24)
   */
  async recommendInbound(): Promise<{ lines: OrderDraftLine[]; zero: number; skipped: Record<string, number>; asked: number; salesThrough: string | null }> {
    const h = this.requireRealHttp();
    const skus = inboundCandidates(await this.searchHits(h), Number.POSITIVE_INFINITY, () => 0.5).map((c) => c.sku);
    const items = [];
    let salesThrough: string | null = null;
    for (let i = 0; i < skus.length; i += INBOUND_ORDER.recommendBatch) {
      const r = await h.listSupplyRecommendations(this.params.mfcId, skus.slice(i, i + INBOUND_ORDER.recommendBatch));
      items.push(...r.items);
      salesThrough = r.salesThrough;
    }
    return { ...recommendationLines(items, (s) => this.productName(s), (s) => this.skuTemp(s)), asked: skus.length, salesThrough };
  }

  /**
   * 발주 넣기 — 센터 관리자 계정으로 온도대마다(200줄씩) 발주(SUBMITTED). 승인(approveSupply)하면 서버가 입고 예정(EXPECTED)을 만든다.
   * 온도대마다 따로 = 입고 예정 하나가 입고칸 하나(R-31). 응답이 없으면 같은 Idempotency-Key 로 다시
   */
  async placeInboundOrder(lines: readonly OrderDraftLine[]): Promise<SupplyRequest[]> {
    const h = this.requireSupHttp();
    const tag = `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
    const ready = new Date(Date.now() + INBOUND_ORDER.readyAfterHours * 3600_000).toISOString();
    const out: SupplyRequest[] = [];
    for (const [i, part] of splitOrder(lines).entries()) {
      const rec = part.lines.filter((l) => l.source === 'RECOMMEND').length;
      const reason = `시뮬레이터 입고 발주 ${TEMP_KO[part.temp]} — 추천 ${rec}줄 · 직접 ${part.lines.length - rec}줄`;
      const body = { mfcId: this.params.mfcId, requestedReadyAt: ready, urgency: 'NORMAL' as const, reason, lines: part.lines.map((l) => ({ sku: l.sku, qty: l.qty })) };
      const req = await retryUnknown(() => h.createSupplyRequest(body, `sim-sr:${tag}:${part.temp}:${i}`));
      out.push(req);
      this.supplyVersion++;
      this.log(`입고 ${srShort(req.supplyRequestId)} — ${TEMP_KO[part.temp]} ${part.lines.length}품목 ${part.lines.reduce((a, l) => a + l.qty, 0)}개 승인 대기`);
    }
    return out;
  }

  /** DC 로 보낸 발주(0.23.0 R-27) — 최근 승인된 공급 요청의 이관(TRF)마다 한 줄, 새것이 위 */
  async dcSupplies(): Promise<{ req: SupplyRequest; t: SupplyTransfer; promise: InboundPromise | null }[]> {
    const since = Date.now() - REAL_DC.supplyShowDays * 86_400_000;
    const reqs = await this.requireSupHttp().listSupplyRequests(this.params.mfcId, ['APPROVED']);
    const rows = reqs
      .filter((r) => (r.transfers?.length ?? 0) > 0 && Date.parse(r.decidedAt ?? r.submittedAt ?? '') >= since)
      .sort((a, b) => (b.decidedAt ?? '').localeCompare(a.decidedAt ?? ''))
      .flatMap((req) => (req.transfers ?? []).map((t) => ({ req, t })));
    // 입고 예정 — 상품 이름(SKU 대신)·수령 상태(0.23.0 은 승인 때 바로 생김)
    const h = this.requireRealHttp();
    const out: { req: SupplyRequest; t: SupplyTransfer; promise: InboundPromise | null }[] = [];
    await runLimited(rows, 4, async (r) => {
      const promise = await h.getInboundPromise(r.t.trfId).catch(() => null);
      for (const l of promise?.lines ?? []) if (l.productName) this.rememberName(l.sku, l.productName);
      this.noteTrf(r.t.trfId, r.t);
      if (promise) this.noteTrf(promise.trfId, promise);
      out.push({ ...r, promise });
    });
    this.loadTrfNumbers(rows.map((r) => r.t.trfId));
    const list = rows.map((r) => out.find((o) => o.t.trfId === r.t.trfId)!);
    this.lastSupplies = list;
    return list;
  }
  private lastSupplies: { req: SupplyRequest; t: SupplyTransfer; promise: InboundPromise | null }[] = [];

  /** 입고 추적 "TRF 흐름" 칩 — 최근 DC 송장(운행에 실린 것 + 보낸 발주 + 입고 추적 DC 건), 지금 일하는 건이 앞 */
  flowTrfIds(): { trfId: string; live: boolean }[] {
    const ids = new Map<string, boolean>();
    const busy = new Set(this.inboundScan.items.filter((x) => !!x.task.assigneeId && x.source.trfId).map((x) => x.source.trfId!));
    for (const a of this.dcArrivals) for (const id of a.trfIds) ids.set(id, true);
    for (const id of busy) ids.set(id, true);
    for (const x of this.inboundScan.items) if (x.source.trfId && !ids.has(x.source.trfId)) ids.set(x.source.trfId, false);
    for (const s of this.lastSupplies) if (!ids.has(s.t.trfId)) ids.set(s.t.trfId, false);
    for (const t of this.inboundTracks.items) if (t.kind === 'DC' && !ids.has(t.id)) ids.set(t.id, false);
    const out = [...ids.entries()].map(([trfId, live]) => ({ trfId, live }));
    this.loadTrfNumbers(out.map((x) => x.trfId));
    return out.slice(0, 12);
  }

  /** 송장 하나 흐름(읽기만) — 입고 예정·운행·작업·재고 기록·발주 */
  async trfFlow(trfId: string): Promise<TrfFlowView> {
    const h = this.requireRealHttp();
    const mfc = this.params.mfcId;
    const [promise, trips] = await Promise.all([h.getInboundPromise(trfId).catch(() => null), h.listMfcInboundTrips(mfc).catch(() => [] as TmsTrip[])]);
    let link: { trip: TmsTrip; stop: TmsTrip['stops'][number] } | null = null;
    for (const trip of trips) for (const stop of trip.stops) if (stop.mfcId === mfc && stop.trfIds.includes(trfId)) link = { trip, stop };
    const tasks: InboundTask[] = [];
    for (const r of promise?.receipts ?? []) tasks.push(...(await h.listInboundTasks(mfc, undefined, undefined, r.receiptId).catch(() => [] as InboundTask[])));
    const skus = [...new Set(tasks.map((t) => t.sku))].slice(0, 6);
    const ledger = (await Promise.all(skus.map((s) => h.stockLedger(mfc, s, 50).catch(() => [])))).flat();
    const refs = new Set([...tasks.map((t) => t.taskId), ...(promise?.receipts ?? []).map((r) => r.receiptId)]);
    const supply = this.lastSupplies.find((x) => x.t.trfId === trfId) ?? null;
    if (promise) this.noteTrf(trfId, promise);
    this.loadTrfNumbers([trfId]);
    return trfFlowView({
      trfId,
      promise,
      link,
      tasks,
      ledger: ledger.filter((e) => e.sourceRef && refs.has(e.sourceRef)),
      supply: supply ? { req: supply.req, t: supply.t } : null,
      name: (s) => this.productName(s),
      who: (id) => (id ? (this.board?.workerName(id) ?? undefined) : undefined),
      mfcName: this.centerLabel,
    });
  }

  /** 목록 한 줄 — 6칸 단계와 글(운행은 DC 운행 읽기 마지막 값) */
  dcSupplyMini(t: SupplyTransfer, promise: InboundPromise | null): ReturnType<typeof supplyMiniStage> & { done: boolean } {
    const m = supplyMiniStage(t, this.dcTrips.get(t.trfId) ?? null, promise);
    // 수령 뒤 열린 검사·적치가 없으면 끝(바코드 탭 입고 작업 읽기 기준)
    const done = m.at === 5 && this.inboundScan.readAt !== null && !this.inboundScan.items.some((x) => x.source.trfId === t.trfId);
    return done ? { at: 5, text: '검사·적치까지 끝 — 판매 가능', tone: 'ok', done } : { ...m, tone: m.at === 5 ? 'run' : m.tone, done };
  }

  /** 입고 신청 한 건 흐름(발주 → 승인 → DC 로 → 운행 → 도착 → 인계 → 수령 → 검사 → 적치) — 그때그때 서버에서 읽음(읽기만) */
  async supplyFlow(req: SupplyRequest, t: SupplyTransfer): Promise<FlowStep[]> {
    const h = this.requireRealHttp();
    const mfc = this.params.mfcId;
    const [fresh, trips, promise] = await Promise.all([
      this.requireSupHttp().getSupplyRequest(req.supplyRequestId).catch(() => req),
      h.listMfcInboundTrips(mfc).catch(() => [] as TmsTrip[]),
      h.getInboundPromise(t.trfId).catch(() => null),
    ]);
    const ft = fresh.transfers?.find((x) => x.trfId === t.trfId) ?? t;
    let link: { trip: TmsTrip; stop: TmsTrip['stops'][number] } | null = null;
    for (const trip of trips) for (const stop of trip.stops) if (stop.mfcId === mfc && stop.trfIds.includes(t.trfId)) link = { trip, stop };
    const tasks: InboundTask[] = [];
    for (const r of promise?.receipts ?? []) tasks.push(...(await h.listInboundTasks(mfc, undefined, undefined, r.receiptId).catch(() => [] as InboundTask[])));
    this.loadTrfNumbers([t.trfId]);
    const no = this.trfInfo(t.trfId);
    const label = `${no.short}${no.waveNumber ? ` · ${no.waveNumber}` : ''}`;
    // 긴 송장 ID 는 화면 번호로(사용자 2026-11-27 "짧은 정해진 번호로")
    return supplyFlowSteps(fresh, ft, link, promise, tasks, (s) => this.productName(s)).map((st) => ({ ...st, lines: st.lines.map((l) => l.split(t.trfId).join(label)) }));
  }

  /** 이관 하나가 지금 어디(서버 이관 기록 + 운행 마지막 읽기) */
  dcTransferStage(t: SupplyTransfer): string {
    return this.dcTransferState(t).text;
  }

  /** 화면 — 진행 글과 색(warn = 서버가 다시 보내는 중, ok = 받음). 서버는 실패해도 transfer_next_try_at 으로 다시 보낸다(0.23.0) — "실패"로 단정하지 않는다 */
  dcTransferState(t: SupplyTransfer): { text: string; tone: 'warn' | 'run' | 'ok' } {
    if (t.error && !t.sentAt) return { text: `DC 로 보내는 중 — 서버가 다시 시도 중(지난 시도: ${/UNKNOWN_RESULT/.test(t.error) ? '결과 모름' : t.error.slice(0, 40)})`, tone: 'warn' };
    if (!t.sentAt) return { text: 'DC 로 보내는 중', tone: 'run' };
    const s = this.supplyDcStage(t.trfId, t.trfId)?.text;
    return { text: s ?? 'DC 가 받음 — 피킹·배차 기다림', tone: s === '받음' ? 'ok' : 'run' };
  }

  /** 발주·승인·거절이 있을 때 오른다 — 오른쪽 입고 탭 목록이 다시 읽게(왼쪽 단추와 따로 그려짐) */
  supplyVersion = 0;

  /** 승인 대기 발주(SUBMITTED) */
  async pendingSupply(): Promise<SupplyRequest[]> {
    return this.requireSupHttp().listSupplyRequests(this.params.mfcId, ['SUBMITTED']);
  }

  /** 승인 — 줄인 줄만 보낸다(없는 줄 = 요청 수량 그대로). 줄였으면 note 필수(서버 400). 승인하면 입고 예정이 생긴다 */
  async approveSupply(req: SupplyRequest, approved: Record<string, number>, note: string): Promise<SupplyRequest> {
    const h = this.requireSupHttp();
    const cut = req.lines.filter((l) => approved[l.sku] !== undefined && approved[l.sku] !== l.qty).map((l) => ({ sku: l.sku, approvedQty: approved[l.sku] }));
    const body = { ...(cut.length ? { lines: cut } : {}), ...(note.trim() ? { note: note.trim() } : {}) };
    const key = `sim-sr-ok:${req.supplyRequestId}:${cut.map((c) => `${c.sku}=${c.approvedQty}`).join(',')}`;
    const r = await retryUnknown(() => h.approveSupplyRequest(req.supplyRequestId, req.version, body, key));
    this.supplyVersion++;
    this.log(`${srShort(req.supplyRequestId)} 승인${cut.length ? `(${cut.length}줄 줄임)` : ''} → ${r.transfers?.length ? `${cdcName(r.transfers[0].cdcId)} 이관 ${r.transfers.map((t) => t.trfId).join(', ')}` : r.transferCdcId ? `${cdcName(r.transferCdcId)} 이관 ${r.linkedTrfId ?? '?'}` : REAL_DC.supplyViaDc ? `${cdcName('CDC01')} 로(DC 시뮬레이터 다리)` : `입고 예정 ${r.linkedReceiptId ?? '?'}`}`);
    return r;
  }

  /** 거절(사유 필수) */
  async rejectSupply(req: SupplyRequest, reason: string): Promise<SupplyRequest> {
    const h = this.requireSupHttp();
    const r = await retryUnknown(() => h.rejectSupplyRequest(req.supplyRequestId, req.version, reason, `sim-sr-no:${req.supplyRequestId}`));
    this.supplyVersion++;
    this.log(`${srShort(req.supplyRequestId)} 거절 — ${reason}`);
    return r;
  }

  /** 수령 전 입고 예정 목록(이 센터 EXPECTED — 시험 발주·정식 승인 모두) */
  async expectedInbound(): Promise<InitialStockLoad[]> {
    return this.requireRealHttp().listInitialStockLoads(this.params.mfcId, ['EXPECTED']);
  }

  /** 하차 기다리는 입고 예정(가상 작업자가 승강기에서 입고칸으로 옮긴 뒤 수령) */
  private unloadQueue: UnloadJob[] = [];
  private unloading = new Set<string>();
  /** 이 입고 예정을 지금 하차 중(또는 하차 대기) — 화면에서 수령 버튼을 막는다 */
  isUnloading(receiptId: string): boolean {
    return this.unloading.has(receiptId);
  }

  /** 서버 수령 한 번 — 줄 온도대의 입고칸(R-31)에 예정 수량 그대로. 저온 입고칸이 없으면(4xx) 상온 입고칸으로. 받은 위치를 돌려준다 */
  private async postReceipt(load: InitialStockLoad, at0: string): Promise<string> {
    const h = this.requireRealHttp();
    const body = load.lines.map((l) => ({ sku: l.sku, receivedQty: l.qty }));
    let at = at0;
    try {
      await retryUnknown(() => h.receiveInitialStock(load.receiptId, at, body, `sim-inb-rcv:${load.receiptId}`));
    } catch (e) {
      if (at === TEST_INBOUND.receivingLocation || e instanceof ResultUnknown) throw e;
      this.log(`입고 ${load.receiptId} ${at} 수령 거절(${e instanceof Error ? e.message : e}) → ${TEST_INBOUND.receivingLocation} 로`);
      at = TEST_INBOUND.receivingLocation;
      await retryUnknown(() => h.receiveInitialStock(load.receiptId, at, body, `sim-inb-rcv:${load.receiptId}:${at}`));
    }
    return at;
  }

  /**
   * 입고 예정 하나 수령(입고 차량 부르기). 차량이 입고 차량문에 선다.
   * withVirtual: 입고 가상 작업자가 승강기에서 롤테이너를 빼 그 온도대 입고칸으로 옮기고, 다 내린 뒤 서버 수령(사용자 2026-11-24 "입고재고 구역에서 상품이
   * 갑자기 생기고 … 승강기에서 가져오고") — 이 함수는 하차를 맡기고 바로 돌아온다(queued). 그다음 품질검사·적치도 가상 작업자가.
   * PDA: 사람이 하차하므로 바로 수령(관찰 계정, 그 센터 운영자) — 품질검사·적치는 PDA "다음 작업 받기"
   */
  async receiveInbound(load: InitialStockLoad, withVirtual: boolean): Promise<{ units: number; at: string; queued: boolean }> {
    this.requireRealHttp();
    // 입고 신청 승인이 만든 예정은 DC 가 실제로 보낸다 — 이걸 받으면 DC 입고와 재고가 두 번(2026-11-27 점검)
    if (REAL_DC.supplyViaDc && load.receiptId.startsWith('RCV-SR-')) throw new Error('입고 신청 건은 칠곡 DC 차량으로 받습니다 — 이 예정은 받지 않아요');
    const temp = receiptTemp(load.lines.map((l) => l.sku), (s) => this.skuTemp(s));
    const at = TEST_INBOUND.receivingByTemp[temp];
    const units = load.lines.reduce((a, l) => a + l.qty, 0);
    if (this.unloading.has(load.receiptId)) return { units, at, queued: true };
    // 실서버엔 차량이 없다 — 그림 차량이 입고 차량문까지 와서 선다(사용자 2026-11-20). 가상 작업자 하차면 다 내릴 때까지 서 있는다
    const truck: Truck = { trfId: `입고 ${load.receiptId.slice(-6)}`, lines: load.lines.map((l) => ({ sku: l.sku, qty: l.qty })), state: 'APPROACHING', x: this.truckSpawnX(), unloaded: withVirtual ? 0 : load.lines.length, scheduledAt: this.time, hold: withVirtual };
    this.trucks.push(truck);
    if (!withVirtual) {
      const got = await this.postReceipt(load, at);
      this.log(`입고 ${load.receiptId} — ${TEMP_KO[temp]} ${load.lines.length}품목 ${units}개 수령(${got}) → 하차·품질검사·적치는 PDA`);
      return { units, at: got, queued: false };
    }
    this.unloading.add(load.receiptId);
    this.unloadQueue.push({
      receiptId: load.receiptId,
      temp,
      at,
      lines: load.lines.map((l) => ({ sku: l.sku, qty: l.qty, name: l.productName })),
      receive: () => this.postReceipt(load, at),
      onRoll: (n) => {
        truck.unloaded += n;
      },
      done: (ok, why) => {
        this.unloading.delete(load.receiptId);
        truck.hold = false;
        truck.scheduledAt = Math.min(truck.scheduledAt, this.time - REAL_TRUCK.dockSec + 5); // 다 내렸으면 곧 떠남
        if (!ok) this.log(`입고 ${load.receiptId} 하차 뒤 수령 실패 — ${why}`);
      },
    });
    this.log(`입고 ${load.receiptId} — ${TEMP_KO[temp]} ${load.lines.length}품목 ${units}개 하차 맡김(가상 작업자가 승강기 → ${at}, 다 내리면 수령)`);
    // 검사·적치는 입고 권한이 있는 계정이 — 피킹포장(mfcw-pp)은 입고 업무가 없다(사용자 2026-11-20)
    this.ensureInboundVirtual();
    return { units, at, queued: true };
  }

  // ── 입고 추적(DC 이관·센터 발주) — 사용자 2026-11-26 "DC에서 입고 받은 거 적치하고, 입고받아서 추가되는 재고 추적" ──
  /** 화면이 보는 입고 추적 목록. 실서버는 refreshInboundTracks 가, MOCK 은 입고 차량이 채운다 */
  inboundTracks: { readAt: number | null; items: InboundTrack[]; error: string | null; loading: boolean } = { readAt: null, items: [], error: null, loading: false };
  /** MOCK 입고 차량 추적(trfId →) */
  private mockTracks = new Map<string, MockTruckTrack & { ref: Truck }>();

  /** MOCK 추적 목록 다시 만들기(값이 바뀔 때) */
  private rebuildMockTracks() {
    const items = [...this.mockTracks.values()].map((t) => mockTrack({ ...t, truck: t.ref.state }, (s) => this.skuMap.get(s)?.name));
    items.sort((a, b) => STAGE_ORDER[a.stage] - STAGE_ORDER[b.stage] || (b.atMs ?? 0) - (a.atMs ?? 0));
    this.inboundTracks = { readAt: this.nowMs(), items: items.slice(0, INBOUND_TRACK.keep), error: null, loading: false };
  }

  /**
   * 실서버 입고 추적 읽기 — 화면이 열려 있을 때 부른다(minGapMs 안이면 건너뜀). 읽기만.
   * DC 이관: 끝나지 않은 예정 + 수령된 예정 중 오늘 작업이 있는 것. 센터 발주: 수령 전 예정 + 오늘 작업이 있는 수령.
   * 줄마다 그 입고의 작업(receiptId)·그 LOT 의 센터 재고 단위 행으로 검사·적치·놓인 칸·입고칸 남은 양을 센다.
   */
  async refreshInboundTracks(minGapMs: number = INBOUND_TRACK.refreshMs) {
    if (this.mock) {
      this.rebuildMockTracks();
      return;
    }
    const h = this.realHttp;
    const r = this.inboundTracks;
    if (!h || r.loading || (r.readAt && Date.now() - r.readAt < minGapMs)) return;
    r.loading = true;
    try {
      const mfc = this.params.mfcId;
      await this.refreshRealInbound(0);
      const recent = new Set([...this.realInbound.ready, ...this.realInbound.doneToday].map((t) => t.receiptId));
      const [open, posted, loads, trips] = await Promise.all([
        h.listInboundPromises(mfc),
        h.listInboundPromises(mfc, 'TIN_POSTED').catch(() => [] as InboundPromise[]),
        h.listInitialStockLoads(mfc, ['EXPECTED', 'PENDING', 'APPLIED']),
        h.listMfcInboundTrips(mfc).catch(() => [] as TmsTrip[]),
      ]);
      // DC 간선 운행(TMS) — TRF 마다 이 센터 정차. 그림 차량도 맞춘다
      this.dcTrips = new Map();
      for (const trip of trips) for (const stop of trip.stops) if (stop.mfcId === mfc) for (const id of stop.trfIds) this.dcTrips.set(id, { trip, stop });
      this.syncDcTrucks(trips);
      const today = new Date(Date.now() + 9 * 3600_000).toISOString().slice(0, 10);
      const kstDay = (iso?: string | null) => (iso ? new Date(Date.parse(iso) + 9 * 3600_000).toISOString().slice(0, 10) : null);
      const dcs = [...open, ...posted.filter((p) => (p.receipts ?? []).some((x) => recent.has(x.receiptId) || kstDay(x.postedAt ?? x.receivedAt) === today))];
      const orders = loads.filter((l) => (l.state !== 'APPLIED' || recent.has(l.receiptId)) && !(REAL_DC.supplyViaDc && l.state === 'EXPECTED' && l.receiptId.startsWith('RCV-SR-')));
      // 작업 — 수령된 것만, 수령 ID 마다
      const rids = [...new Set([...dcs.flatMap((p) => (p.receipts ?? []).map((x) => x.receiptId)), ...orders.filter((l) => l.state === 'APPLIED').map((l) => l.receiptId)])];
      const tasksBy = new Map<string, InboundTask[]>();
      await runLimited(rids, 4, async (rid) => tasksBy.set(rid, await h.listInboundTasks(mfc, undefined, undefined, rid)));
      // 센터 재고 — 수령된 SKU 만(그 입고 LOT 이 지금 어디에)
      const dcLines = (p: InboundPromise) => (p.lines.length ? p.lines.map((l) => ({ sku: l.sku, name: l.productName, expected: l.expectedQty, received: l.receivedQty ?? 0 })) : packageLines(p, (s) => this.productName(s)));
      const skus = new Set<string>();
      for (const p of dcs) for (const l of dcLines(p)) skus.add(l.sku); // 받기 전 것도 — 상품 이름(재고 사본)
      for (const l of orders) if (l.state === 'APPLIED') for (const x of l.lines) skus.add(x.sku);
      const stocks = new Map<string, CenterStock>();
      await runLimited([...skus].slice(0, INBOUND_TRACK.maxStockSkus), 6, async (s) => {
        stocks.set(s, await h.getCenterStock(mfc, s));
      });
      const items: InboundTrack[] = [];
      for (const p of dcs) {
        const tasks = (p.receipts ?? []).flatMap((x) => tasksBy.get(x.receiptId) ?? []);
        const lines = dcLines(p).map((l) => realLine(l.sku, l.name, l.expected, l.received, tasks, stocks.get(l.sku)));
        const link = this.dcTrips.get(p.trfId);
        const stopIn = link && link.stop.state !== 'PLANNED';
        const server = p.state === 'EXPECTED' ? (stopIn ? 'ARRIVED' : 'EXPECTED') : p.state === 'RECEIVING' ? 'ARRIVED' : p.state === 'TIN_POSTED' ? 'RECEIVED' : 'CANCELLED';
        items.push({
          key: `dc:${p.trfId}`,
          kind: 'DC',
          id: p.trfId,
          from: cdcName(p.fromCdc),
          trip: link ? tripInfo(link.trip, link.stop) : null,
          stage: this.unloading.has(p.trfId) ? 'ARRIVED' : stageOf(server, lines, tasks.some((t) => t.state === 'READY')),
          serverState: p.state,
          lines,
          receiptIds: (p.receipts ?? []).map((x) => x.receiptId),
          // 0.23.0 은 승인 때 예정이 생김 — 출발 전이면 "DC 작업 중"(오류처럼 빨갛게 보이던 것)
          blockedWhy: (p.state === 'EXPECTED' || p.state === 'RECEIVING') && !p.departureId ? (link && (link.stop.state !== 'PLANNED') ? '도착·인계는 됨 · 수령은 출발 기록 대기(요청함)' : null) : null,
          canReceive: (p.state === 'EXPECTED' || p.state === 'RECEIVING') && (link ? link.stop.state === 'ARRIVED' || (link.stop.state !== 'PLANNED' && !!p.departureId) : !!p.departureId),
          atMs: Date.parse(p.arrivedAt ?? p.departedAt ?? p.plannedArrivalAt ?? '') || null,
        });
      }
      // 입고 예정이 아직 없는 운행(DC 에서 상차 중 — 출발해야 예정이 생긴다)도 보인다. 상품은 출발 뒤에
      const known = new Set(dcs.map((p) => p.trfId));
      for (const [id, link] of this.dcTrips) {
        if (known.has(id) || link.stop.state === 'DEPARTED' || link.trip.state === 'CANCELLED') continue;
        items.push({
          key: `trip:${id}`,
          kind: 'DC',
          id,
          from: cdcName(link.trip.cdcId),
          trip: tripInfo(link.trip, link.stop),
          stage: 'EXPECTED',
          serverState: link.trip.state,
          lines: [],
          receiptIds: [],
          canReceive: link.stop.state === 'ARRIVED',
          atMs: Date.parse(link.stop.estimatedArrivalAt ?? link.stop.plannedArrivalAt ?? '') || null,
        });
      }
      for (const l of orders) {
        const tasks = tasksBy.get(l.receiptId) ?? [];
        const lines = l.lines.map((x) => realLine(x.sku, x.productName, x.qty, x.receivedQty ?? (l.state === 'APPLIED' ? x.qty : 0), tasks, stocks.get(x.sku)));
        const server = l.state === 'EXPECTED' ? 'EXPECTED' : l.state === 'PENDING' ? 'ARRIVED' : l.state === 'APPLIED' ? 'RECEIVED' : 'CANCELLED';
        items.push({
          key: `order:${l.receiptId}`,
          kind: 'ORDER',
          id: l.receiptId,
          stage: this.unloading.has(l.receiptId) ? 'ARRIVED' : stageOf(server, lines, tasks.some((t) => t.state === 'READY')),
          serverState: l.state,
          lines,
          receiptIds: l.state === 'APPLIED' ? [l.receiptId] : [],
          atMs: Date.parse(tasks.map((t) => t.createdAt ?? '').sort()[0] ?? '') || null,
        });
      }
      // 같은 단계면 최근 것 위 — 오는 중은 먼저 올 것 위
      items.sort((a, b) => STAGE_ORDER[a.stage] - STAGE_ORDER[b.stage] || (a.stage === 'EXPECTED' ? (a.atMs ?? Infinity) - (b.atMs ?? Infinity) : (b.atMs ?? 0) - (a.atMs ?? 0)));
      this.inboundTracks = { readAt: Date.now(), items, error: null, loading: false };
    } catch (e) {
      this.inboundTracks = { ...r, error: (e as Error).message, loading: false, readAt: Date.now() };
    }
  }

  /** DC 이관 도착 등록(EXPECTED → RECEIVING) — 화면 버튼(실서버 쓰기) */
  async arriveDc(trfId: string): Promise<void> {
    const h = this.requireRealHttp();
    const p = await h.getInboundPromise(trfId);
    if (p.state !== 'EXPECTED') return;
    await retryUnknown(() => h.recordInboundArrival(trfId, p.version, new Date().toISOString(), `sim-dc-arr:${trfId}`));
    this.log(`DC 입고 ${trfId} 도착 등록(${cdcName(p.fromCdc)} → 하차 시작)`);
  }

  /** DC 간선 운행(TMS) — trfId → 운행·이 센터 정차(마지막 읽기) */
  private dcTrips = new Map<string, { trip: TmsTrip; stop: TmsTrip['stops'][number] }>();
  /** 그림 차량(운행 정차마다) — 서버 기록과 무관한 그림. 도착 예정이 가까우면 들어와 서 있고, 정차 출발이면 떠난다 */
  private dcTrucks = new Map<string, Truck>();

  /** 정차마다 고른 하차 방법(tripId:seq →) — 가상 작업자 / PDA(사람이 PDA 앱 "하차"로) */
  private dcUnloadMode = new Map<string, 'VIRTUAL' | 'PDA'>();
  /** 화면 — 이 센터에 와 있는 DC 차량(정차 ARRIVED·HANDED_OVER, 정차 출발 전) */
  dcArrivals: DcArrival[] = [];
  dcArrivalsVersion = 0;

  /** 송장 화면 번호·Wave(서버가 주면 — 요청 R-52). 입고 예정·발주 이관·운행에서 모은다 */
  private trfNos = new Map<string, { trfNumber?: string | null; waveId?: string | null; waveNumber?: string | null }>();
  noteTrf(trfId: string, x: { trfNumber?: string | null; waveId?: string | null; waveNumber?: string | null }) {
    const cur = this.trfNos.get(trfId) ?? {};
    // 빈 글자("")도 "번호 없음" — transport-execution 은 trfIds 와 자리를 맞추려 null 대신 ""(CCdc 2026-11-27). 있던 번호를 지우지 않게
    const v = (a?: string | null, b?: string | null) => (a ? a : b);
    this.trfNos.set(trfId, { trfNumber: v(x.trfNumber, cur.trfNumber), waveId: v(x.waveId, cur.waveId), waveNumber: v(x.waveNumber, cur.waveNumber) });
  }
  /** 화면 번호가 없는 송장을 개발 서버 /sim-auth/trf-numbers 로 채운다(DC 계정 읽기만, 사용자 2026-11-27 "허락"). 실서버 모드에서만, 한 번에 30개 */
  private trfNoAsked = new Map<string, number>();
  loadTrfNumbers(ids: Iterable<string>) {
    if (!this.realHttp || typeof fetch === 'undefined') return;
    const now = Date.now();
    const need = [...new Set(ids)].filter((id) => !this.trfNos.get(id)?.waveNumber && now - (this.trfNoAsked.get(id) ?? 0) > 60_000).slice(0, 30);
    if (!need.length) return;
    for (const id of need) this.trfNoAsked.set(id, now);
    const q = need.map((id) => `id=${encodeURIComponent(id)}`).join('&');
    void fetch(`/sim-auth/trf-numbers?${q}`)
      .then((r) => (r.ok ? r.json() : null))
      .then((b: { items?: { trfId: string; trfNumber: string | null; waveId: string | null; waveNumber: string | null }[] } | null) => {
        for (const x of b?.items ?? []) this.noteTrf(x.trfId, x);
        if (b?.items?.length) {
          this.dcArrivalsVersion++;
          this.inboundScan = { ...this.inboundScan, version: this.inboundScan.version + 1 };
        }
      })
      .catch(() => undefined);
  }

  trfInfo(trfId: string): { trfId: string; trfNumber?: string | null; waveId?: string | null; waveNumber?: string | null; short: string } {
    const x = this.trfNos.get(trfId) ?? {};
    return { trfId, ...x, short: trfShort(trfId, x.trfNumber) };
  }

  /** 입고 알림 카드(화면 오른쪽 위) — 배차·출발·도착·인계·수령·검사·적치 끝. sticky 는 닫을 때까지, 아니면 화면이 잠시 뒤 지움 */
  alerts: InboundAlert[] = [];
  alertsVersion = 0;
  private alertSeq = 0;
  pushAlert(a: Omit<InboundAlert, 'id' | 'at'>) {
    if (this.alerts.some((x) => x.key === a.key)) return;
    this.alerts = [{ ...a, id: ++this.alertSeq, at: Date.now() }, ...this.alerts].slice(0, 8);
    this.alertsVersion++;
  }
  dismissAlert(id: number) {
    this.alerts = this.alerts.filter((x) => x.id !== id);
    this.alertsVersion++;
  }

  /** 바코드 탭 "입고 검사·적치" — 센터의 열린 입고 작업과 놓을 칸(사용자 2026-11-27 "너한테 적치 입고 바코드가 없는데") */
  inboundScan: { items: InboundScanItem[]; done: InboundScanDone[]; readAt: number | null; error: string | null; version: number } = { items: [], done: [], readAt: null, error: null, version: 0 };
  private inboundScanBusy = false;
  private receiptTrf = new Map<string, string>();
  private reserveUnits = new Map<string, { at: number; rows: StockUnitRow[] }>();
  /** 이 센터 보충재고 칸 코드(X-R…) — 평면 칸·바닥 팔레트에서(locationCodes 대응표) */
  private reserveCodes(): string[] {
    const out = new Set<string>();
    for (const loc of this.layout.locations) {
      const c = this.codes.toBackend(loc.code);
      if (c && /^[ACF]-R\d/.test(c)) out.add(c);
    }
    for (const rs of this.layout.reserves) {
      const c = this.codes.toBackend(rs.id);
      if (c && /^[ACF]-R\d/.test(c)) out.add(c);
    }
    return [...out];
  }
  async refreshInboundScan(minGapMs = 8000): Promise<void> {
    const h = this.realHttp;
    if (!h || this.inboundScanBusy || (this.inboundScan.readAt && Date.now() - this.inboundScan.readAt < minGapMs)) return;
    this.inboundScanBusy = true;
    try {
      const mfc = this.params.mfcId;
      const tasks = await h.listInboundTasks(mfc, 'READY');
      const noHintTasks = tasks.filter((t) => t.taskType === 'PUTAWAY' && !t.suggestedPlacements?.length && !t.suggestedToLocations?.length);
      const noHint = [...new Set(noHintTasks.map((t) => t.sku))].slice(0, 100);
      const stocks = noHint.length ? await h.getCenterStocks(mfc, noHint) : [];
      const units = stocks.flatMap((s) => s.units.map((u) => ({ sku: s.sku, locationCode: u.locationCode, qty: u.qty })));
      // 서버 추천이 빈 적치 — 그 온도대 보충재고 칸에 무엇이 있나(빈 칸 찾기)
      // 보충재고 칸 점유는 1분 사본(LAN 429 RATE_LIMITED — 사용자 2026-11-27 캡처, 읽기를 줄임)
      const letters = [...new Set(noHintTasks.map((t) => ({ AMBIENT: 'A', CHILLED: 'C', FROZEN: 'F' })[t.storageType ?? 'AMBIENT']))];
      for (const l of letters) {
        const c = this.reserveUnits.get(l);
        const rows = c && Date.now() - c.at < 60_000 ? c.rows : await h.listAllStockUnits(mfc, 3, `${l}-R`);
        if (!c || c.rows !== rows) this.reserveUnits.set(l, { at: Date.now(), rows });
        for (const u of rows) units.push({ sku: u.sku, locationCode: u.locationCode, qty: u.qty });
      }
      // 수령 ID → TRF(입고 예정 receipts) — 모르는 DC 수령이 있을 때만 다시 읽음
      if (tasks.some((t) => t.receiptId.startsWith('RCV-TRF-') && !this.receiptTrf.has(t.receiptId))) {
        const [open, posted] = await Promise.all([h.listInboundPromises(mfc), h.listInboundPromises(mfc, 'TIN_POSTED').catch(() => [] as InboundPromise[])]);
        for (const p of [...open, ...posted]) for (const x of p.receipts ?? []) this.receiptTrf.set(x.receiptId, p.trfId);
      }
      const items = inboundScanItems(tasks, units, (rid) => this.receiptTrf.get(rid), this.reserveCodes());
      this.loadTrfNumbers([...this.receiptTrf.values()]);
      // 목록에서 빠진 작업 = 끝났거나 예외 — 서버에서 한 번 읽어 COMPLETED 면 "끝"으로 남기고 알림(사용자 2026-11-27 "작업 끝내기 하면 작업 완료 처리해주고 화면에도").
      // PDA "작업 끝내기"는 서버에 아무것도 안 보낸다(첫 화면으로) — 완료는 "적치했어요"(putaways)에서 서버가 이미 정한다
      const nowIds = new Set(items.map((x) => x.task.taskId));
      const now = Date.now();
      let done = this.inboundScan.done.filter((d) => now - d.atMs < INBOUND_TRACK.doneKeepMs);
      for (const gone of this.inboundScan.items.filter((x) => !nowIds.has(x.task.taskId))) {
        try {
          const t = await h.getInboundTask(gone.task.taskId);
          if (t.state !== 'COMPLETED') continue;
          done = [{ task: t, source: gone.source, atMs: now }, ...done.filter((d) => d.task.taskId !== t.taskId)];
          const kind = t.taskType === 'INSPECT' ? '품질검사' : t.taskType === 'PUTAWAY' ? '적치' : '격리 이동';
          this.log(`✅ ${kind} 끝 — ${gone.source.label} · ${t.productName ?? t.sku} ${t.doneQty}개${t.assigneeId ? ` · ${this.board?.workerName(t.assigneeId) ?? ''}` : ''}`);
          this.pushAlert({ key: `${t.taskId}:done`, tone: 'ok', title: `✅ ${kind} 끝`, lines: [gone.source.trfId ? `송장 ${this.trfInfo(gone.source.trfId).short}` : gone.source.label, `${t.productName ?? t.sku} ${t.doneQty}개`], view: 'scan' });
          if (!items.some((x) => x.source.key === gone.source.key)) {
            this.log(`✅ ${gone.source.label} 입고 작업 모두 끝(검사·적치)`);
            this.pushAlert({ key: `${gone.source.key}:alldone`, tone: 'ok', title: '✅ 입고 끝 — 판매 가능', lines: [gone.source.trfId ? `송장 ${this.trfInfo(gone.source.trfId).short}` : gone.source.label, ...[...new Map(done.filter((d) => d.source.key === gone.source.key).map((d) => [d.task.sku, `${d.task.productName ?? d.task.sku} ${d.task.doneQty}개`])).values()], '검사·적치 모두 끝'], sticky: true, view: 'inbound' });
          }
        } catch {
          // 다음 읽기에 다시 보지 않음(목록에서 빠졌으니) — 알림만 놓침
        }
      }
      const changed = JSON.stringify(items) !== JSON.stringify(this.inboundScan.items) || done.length !== this.inboundScan.done.length;
      this.inboundScan = { items, done, readAt: now, error: null, version: this.inboundScan.version + (changed ? 1 : 0) };
    } catch (e) {
      this.inboundScan = { ...this.inboundScan, error: e instanceof Error ? e.message : String(e), version: this.inboundScan.version + 1 };
    } finally {
      this.inboundScanBusy = false;
    }
  }
  private dcPollTimer: ReturnType<typeof setInterval> | null = null;
  private dcPollBusy = false;
  /** 알림용 — 정차마다 마지막 본 `운행상태/정차상태`, TRF 마다 마지막 입고 예정 상태, 첫 읽기 끝났나 */
  private dcSeen = new Map<string, string>();
  private dcTrfState = new Map<string, string>();
  private dcPolledOnce = false;

  /** DC 운행을 주기로 읽는다(실서버, 읽기만) — DC 시뮬레이터가 "MFC 도착 보내기"를 누르면 여기서 차량이 와 서고 하차 고르기가 뜬다 */
  private startDcPoll() {
    if (!this.realHttp || this.dcPollTimer) return;
    void this.pollDcTrips();
    this.dcPollTimer = setInterval(() => void this.pollDcTrips(), REAL_DC.pollMs);
  }

  async pollDcTrips() {
    const h = this.realHttp;
    if (!h || this.dcPollBusy) return;
    this.dcPollBusy = true;
    try {
      const mfc = this.params.mfcId;
      const trips = await h.listMfcInboundTrips(mfc);
      // 알림 — 배차(상차 중)·DC 출발(오는 중). 첫 읽기는 지난 운행이라 알리지 않음(사용자 2026-11-27 "알림은 완벽해?")
      for (const trip of trips)
        for (const stop of trip.stops) {
          if (stop.mfcId !== mfc) continue;
          const k = `${trip.tripId}:${stop.seq}`;
          const was = this.dcSeen.get(k);
          const now = `${trip.state}/${stop.state}`;
          if (this.dcPolledOnce && was !== now) {
            const who = `${cdcName(trip.cdcId)} 차량 ${dcTruckLabel(trip.cdcId, trip.tripId)}`;
            const ids = [`운행 ${trip.tripId} · 정차 ${stop.seq}`, ...stop.trfIds.map((x) => `송장 ${this.trfInfo(x).short}`)];
            const boxes = (trip.transfers ?? []).filter((x) => x.stopSeq === stop.seq).reduce((n, x) => n + x.lpns.length, 0);
            const wasStop = was?.split('/')[1];
            if (!was && stop.state === 'PLANNED' && trip.state !== 'DEPARTED') {
              this.log(`${who} 배차 — DC 에서 상차 중(TRF ${stop.trfIds.join(', ')})`);
              this.pushAlert({ key: `${k}:plan`, tone: 'info', title: `${cdcName(trip.cdcId)} 배차 — DC 에서 상차 중`, lines: ids, view: 'inbound' });
            }
            if (trip.state === 'DEPARTED' && stop.state === 'PLANNED' && !was?.startsWith('DEPARTED/')) {
              const eta = stop.estimatedArrivalAt ?? stop.plannedArrivalAt;
              const etaKo = eta ? new Date(eta).toLocaleTimeString('ko-KR', { hour: '2-digit', minute: '2-digit', hour12: false }) : null;
              this.log(`${who} DC 출발 — 이 센터로 오는 중${etaKo ? ` · 도착 예정 ${etaKo}` : ''}`);
              this.pushAlert({ key: `${k}:depart`, tone: 'info', title: `${cdcName(trip.cdcId)} 출발 — 오는 중${etaKo ? ` · ${etaKo} 도착 예정` : ''}`, lines: [...ids, `박스 ${boxes}개`], view: 'inbound' });
            }
            // 도착 — 읽는 사이에 인계까지 끝났어도(도착을 못 봄) 알린다(사용자 2026-11-27 "알림이랑 하차작업 팝업 좀 바로바로 띄워")
            const arrivedNow = stop.state === 'ARRIVED' || ((stop.state === 'HANDED_OVER' || stop.state === 'DEPARTED') && (wasStop === 'PLANNED' || !wasStop));
            if (arrivedNow && wasStop !== 'ARRIVED' && wasStop !== 'HANDED_OVER' && wasStop !== 'DEPARTED') {
              this.pushAlert({
                key: `${k}:arrive`,
                tone: stop.state === 'ARRIVED' ? 'act' : 'info',
                title: stop.state === 'ARRIVED' ? `🚚 ${cdcName(trip.cdcId)} 차량 도착 — 하차하세요` : `🚚 ${cdcName(trip.cdcId)} 차량 도착 · 하차 인계 이미 끝`,
                lines: [...ids, `박스 ${boxes}개${stop.arrivedAt ? ` · ${new Date(stop.arrivedAt).toLocaleTimeString('ko-KR', { hour: '2-digit', minute: '2-digit', hour12: false })} 도착` : ''}`],
                sticky: true,
                view: 'scan',
              });
            }
            if ((stop.state === 'HANDED_OVER' || stop.state === 'DEPARTED') && stop.handover && wasStop !== 'HANDED_OVER' && wasStop !== 'DEPARTED')
              this.pushAlert({ key: `${k}:handover`, tone: stop.handover.result === 'MATCHED' ? 'ok' : 'warn', title: `하차 인계 끝 — 박스 ${stop.handover.result === 'MATCHED' ? '맞음' : '차이 있음'}`, lines: [...ids, `보냄 ${stop.handover.shippedBoxes ?? '?'} · 받음 ${stop.handover.receivedBoxes ?? '?'}`], view: 'scan' });
          }
          this.dcSeen.set(k, now);
          for (const id of stop.trfIds) this.dcTrips.set(id, { trip, stop });
        }
      this.syncDcTrucks(trips);
      const before = new Map(this.dcArrivals.map((a) => [a.key, a]));
      const next = dcArrivalsOf(trips, mfc, (k) => this.dcUnloadMode.get(k) ?? null, (sku) => this.productName(sku));
      for (const a of next) {
        const was = before.get(a.key);
        if (!was && a.stop === 'ARRIVED') this.log(`${cdcName(a.cdcId)} 차량 도착 — 박스 ${a.boxes.length}개, 하차 방법을 고르세요(가상 작업자 / PDA)`);
        if (was && was.stop === 'ARRIVED' && a.stop === 'HANDED_OVER') {
          this.log(`${cdcName(a.cdcId)} 차량 하차 인계 끝${a.handover ? ` — 박스 ${a.handover === 'MATCHED' ? '맞음' : '차이 있음'}` : ''}`);
          this.inboundTracks.readAt = null;
        }
      }
      const lastRejected = (p: InboundPromise) => ((p.receipts ?? []).some((r) => r.inventoryApplyStatus === 'APPLIED') ? undefined : (p.receipts ?? []).filter((r) => r.inventoryApplyStatus === 'REJECTED').pop());
      // 와 있는 정차의 입고 예정(읽기만) — PDA 수령 화면이 찍으라는 송장 라벨·상품 바코드
      const ids = [...new Set(next.flatMap((a) => a.trfIds))];
      const got = new Map<string, InboundPromise>();
      await runLimited(ids, 4, async (id) => {
        try {
          got.set(id, await h.getInboundPromise(id));
        } catch {
          // 예정이 아직 없음(DC 출발 전) — 송장 라벨 없이
        }
      });
      for (const p of got.values()) this.noteTrf(p.trfId, p);
      this.loadTrfNumbers([...this.dcTrips.keys()]);
      for (const trip of trips) for (const x of trip.transfers ?? []) this.noteTrf(x.trfId, x);
      for (const a of next)
        a.trfs = a.trfIds
          .map((id) => got.get(id))
          .filter((p): p is InboundPromise => !!p)
          .map((p) => {
            // PDA 수령이 서버에서 확정되면 한 번 알림
            if (this.dcPolledOnce && p.state === 'TIN_POSTED' && this.dcTrfState.get(p.trfId) && this.dcTrfState.get(p.trfId) !== 'TIN_POSTED') {
              if (a.mode !== 'VIRTUAL') this.log(`DC 입고 ${p.trfId} 수령 확정(재고 반영) — 다음은 검사·적치(PDA 다음 작업 받기)`);
              this.pushAlert({ key: `${p.trfId}:receipt`, tone: 'ok', title: '수령 확정 — 재고 반영', lines: [`송장 ${this.trfInfo(p.trfId).short}`, ...p.lines.map((l) => `${l.productName ?? this.productName(l.sku)} ${l.receivedQty ?? 0}/${l.expectedQty}`), '다음: 검사·적치(PDA 다음 작업 받기)'], view: 'scan' });
            }
            this.dcTrfState.set(p.trfId, p.state);
            return p;
          })
          .map((p) => ({
            trfId: p.trfId,
            label: trfLabelOf(p),
            state: p.state,
            canReceipt: !!p.departureId && p.lines.length > 0,
            // 마지막 수령이 거절이고 반영된 수령이 없으면 그 까닭(PDA 다시 수령 안내)
            rejected: lastRejected(p)?.rejectReason ?? null,
            rejectedReceiptId: lastRejected(p)?.receiptId ?? null,
            products: p.lines.map((l) => ({ sku: l.sku, name: l.productName ?? this.productName(l.sku), expected: l.expectedQty, barcodes: l.barcodes ?? [] })),
            // PDA 수령이 박스 → 낱개로 가는지·온도대마다 입고칸(receiveSteps) — PDA 와 같은 값에서
            boxes: (p.packages ?? []).flatMap((b) => (b.lpn?.trim() ? [{ lpn: b.lpn.trim(), sku: b.sku, qty: b.qty }] : [])),
            zones: receiveZonesOf(p.lines),
          }));
      // 정차 출발 뒤에도 PDA 수령 전이면 남긴다(차량이 먼저 떠나도 송장·상품 바코드를 찍을 수 있게). 수령 끝·오래된 것은 뺀다
      const keepMs = REAL_DC.keepDepartedHours * 3600_000;
      const live = next.filter(
        (a) =>
          a.stop !== 'DEPARTED' ||
          (!!a.arrivedAtMs && Date.now() - a.arrivedAtMs < keepMs && a.mode !== 'VIRTUAL' && !!a.trfs?.length && a.trfs.some((t) => t.canReceipt && t.state !== 'TIN_POSTED' && t.state !== 'CLOSED')),
      );
      next.splice(0, next.length, ...live);
      this.dcPolledOnce = true;
      // 머리줄 "지금 하는 입고 일"·끝난 작업 알림이 바코드 탭을 안 열어도 돌게(같은 주기)
      void this.refreshInboundScan();
      const changed = JSON.stringify(next) !== JSON.stringify(this.dcArrivals);
      this.dcArrivals = next;
      if (changed) this.dcArrivalsVersion++;
    } catch {
      // 다음 주기에 다시(읽기만)
    } finally {
      this.dcPollBusy = false;
    }
  }

  /** 하차 방법 고르기 — 가상 작업자면 바로 하차 시작(실서버 기록), PDA 면 서버에 아무것도 안 보내고 표시만(사람이 PDA 앱 "하차") */
  async startDcUnload(key: string, mode: 'VIRTUAL' | 'PDA'): Promise<void> {
    const a = this.dcArrivals.find((x) => x.key === key);
    if (!a) throw new Error('그 차량이 목록에 없어요');
    if (a.stop !== 'ARRIVED') throw new Error('이미 하차 인계가 끝났어요');
    if (mode === 'PDA') {
      this.dcUnloadMode.set(key, 'PDA');
      this.log(`${cdcName(a.cdcId)} 차량 — PDA 로 하차(PDA 입고 → 하차에서 박스 ${a.boxes.length}개를 찍기, 박스 바코드는 바코드 탭)`);
    } else {
      this.dcUnloadMode.set(key, 'VIRTUAL');
      await this.receiveDc(a.trfIds[0], true);
    }
    this.dcArrivals = this.dcArrivals.map((x) => (x.key === key ? { ...x, mode } : x));
    this.dcArrivalsVersion++;
  }

  /** 입고 신청(공급 요청)이 DC 에서 어디까지 왔나 — 그 TRF(REAL_DC.supplyTrfIds 후보)의 운행·정차(마지막 읽기). 운행이 아직 없으면 null */
  supplyDcStage(supplyRequestId: string, linkedTrfId?: string | null): { trfId: string; text: string } | null {
    // 후보 번호 그대로, 없으면 온도대 꼬리 붙은 번호(PC3 브랜치 R-27 구현 `TRF-SR-{id}-{온도대}`) — 어느 백엔드 구현이 배포돼도 따라감
    const cands = REAL_DC.supplyTrfIds(supplyRequestId, linkedTrfId);
    const trfId = cands.find((id) => this.dcTrips.has(id)) ?? [...this.dcTrips.keys()].find((k) => cands.some((c) => k.startsWith(`${c}-`)));
    const link = trfId ? this.dcTrips.get(trfId) : undefined;
    if (!trfId || !link) return null;
    const { trip, stop } = link;
    const text =
      stop.state === 'ARRIVED'
        ? '도착 — 하차하세요'
        : stop.state === 'HANDED_OVER'
          ? '인계 끝 — 수령하세요'
          : stop.state === 'DEPARTED'
            ? '받음'
            : trip.state === 'DEPARTED'
              ? '오는 중'
              : 'DC 에서 상차 중';
    return { trfId, text };
  }

  /** 하차 방법 표시만 바꾼다(서버에 안 보냄) — PDA 로 직접 */
  setDcUnloadMode(key: string, mode: 'VIRTUAL' | 'PDA') {
    this.dcUnloadMode.set(key, mode);
    this.dcArrivals = this.dcArrivals.map((x) => (x.key === key ? { ...x, mode } : x));
    this.dcArrivalsVersion++;
  }

  private syncDcTrucks(trips: TmsTrip[]) {
    const mfc = this.params.mfcId;
    for (const trip of trips) {
      if (trip.state !== 'DEPARTED' && trip.state !== 'COMPLETED') continue;
      for (const stop of trip.stops) {
        if (stop.mfcId !== mfc) continue;
        const key = `${trip.tripId}:${stop.seq}`;
        const eta = Date.parse(stop.estimatedArrivalAt ?? stop.plannedArrivalAt ?? '') || Infinity;
        const near = stop.state === 'ARRIVED' || stop.state === 'HANDED_OVER' || (stop.state === 'PLANNED' && eta - Date.now() <= REAL_DC.showBeforeMin * 60_000);
        const t = this.dcTrucks.get(key);
        if (stop.state === 'DEPARTED') {
          if (t && t.hold) {
            t.hold = false;
            t.scheduledAt = Math.min(t.scheduledAt, this.time - REAL_TRUCK.dockSec + 5);
          }
          continue;
        }
        if (near && !t) {
          const truck: Truck = { trfId: dcTruckLabel(trip.cdcId, trip.tripId), lines: [], state: 'APPROACHING', x: this.truckSpawnX(), unloaded: 0, scheduledAt: this.time, hold: true };
          this.trucks.push(truck);
          this.dcTrucks.set(key, truck);
        }
      }
    }
  }

  /**
   * DC 차량 하차(가상 작업자) — 그 TRF 가 실린 운행의 이 센터 정차를 한 번에(인계는 정차마다 한 번 — TMS 계약).
   * MFC 도착·정차 출발은 DC 시뮬레이터(기사 대신 운영자 단추 "MFC 도착 보내기"·"정차 출발")가 보낸다 — 여기서는 보내지 않는다(사용자 2026-11-26
   * "Dc 시뮬레이션에서 mfc 도착보내기 누르면 … 하차 시작"). 정차가 ARRIVED 일 때:
   *  ① 입고 예정 도착 등록(EXPECTED → RECEIVING) ② 하차(가상 작업자: 승강기 → 입고칸 롤테이너) ③ TMS 인계 — 박스 바코드(상차 스캔 LPN) 그대로
   *  ④ 수령(TRF 마다, 출발 정보가 있는 것만 — 없으면 R-49 로 남김). 검사·적치는 입고 가상 작업자. 운행이 없는 예정(출발 정보만)은 ②·④ 만.
   * PDA 로 하차하면 이 함수를 부르지 않는다(PDA 앱 "하차"가 인계·수령을 한다).
   */
  async receiveDc(trfId: string, withVirtual: boolean): Promise<{ units: number; queued: boolean; receiptBlocked: boolean }> {
    const h = this.requireRealHttp();
    const mfc = this.params.mfcId;
    if (this.unloading.has(trfId)) return { units: 0, queued: true, receiptBlocked: false };
    let link = this.dcTrips.get(trfId);
    if (link) {
      const trip = await h.getTrip(link.trip.tripId);
      const stop = trip.stops.find((s) => s.mfcId === mfc && s.trfIds.includes(trfId));
      link = stop ? { trip, stop } : undefined;
    }
    const trfIds = link ? link.stop.trfIds : [trfId];
    const promises = new Map<string, InboundPromise>();
    for (const id of trfIds) {
      try {
        promises.set(id, await h.getInboundPromise(id));
      } catch {
        // 입고 예정이 아직 없는 TRF — 인계만
      }
    }
    const canReceipt = (p: InboundPromise) => !!p.departureId && p.lines.length > 0 && (p.state === 'EXPECTED' || p.state === 'RECEIVING');
    if (!link && ![...promises.values()].some(canReceipt)) throw new Error('아직 못 받음 — 운행 정보도, DC 출발 기록도 없음');
    const tag = link ? `${cdcName(link.trip.cdcId)} 차량` : `DC 입고 ${trfId}`;
    if (link && link.stop.state === 'PLANNED') throw new Error('차량이 아직 안 왔어요 — DC 시뮬레이터에서 "MFC 도착 보내기"를 누르면 하차할 수 있어요');
    // ① 입고 예정 도착 등록
    for (const p of promises.values()) if (p.state === 'EXPECTED') await this.arriveDc(p.trfId);
    // 하차할 것(그림·롤테이너) — 출발 줄, 없으면 박스 목록
    const unloadLines: { sku: string; qty: number; name?: string | null }[] = [];
    for (const p of promises.values()) {
      if (p.lines.length) for (const l of p.lines) unloadLines.push({ sku: l.sku, qty: l.expectedQty - (l.receivedQty ?? 0), name: l.productName });
      else for (const l of packageLines(p, (s) => this.productName(s))) unloadLines.push({ sku: l.sku, qty: l.expected, name: l.name });
    }
    const units = unloadLines.reduce((a, l) => a + Math.max(0, l.qty), 0);
    const temp: InboundTemp = link?.trip.tempClass ?? receiptTemp(unloadLines.map((l) => l.sku), (s) => this.skuTemp(s));
    let receiptBlocked = false;
    // ④~⑥ 하차가 끝난 뒤
    const finish = async (): Promise<string> => {
      if (link) {
        const { tripId } = link.trip;
        const seq = link.stop.seq;
        const cur = await h.getTrip(tripId);
        const st = cur.stops.find((s) => s.seq === seq);
        if (st?.state === 'ARRIVED') {
          const transfers = st.trfIds.map((id) => ({ trfId: id, receivedLpns: (cur.transfers ?? []).filter((x) => x.trfId === id && x.stopSeq === seq).flatMap((x) => x.lpns) }));
          const after = await retryUnknown(() => h.handoverTripStop(tripId, seq, transfers, `sim-tms-ho:${tripId}:${seq}`));
          const ho = after.stops.find((s) => s.seq === seq)?.handover;
          this.log(`${tag} 인계 — 박스 ${transfers.reduce((a, x) => a + x.receivedLpns.length, 0)}개 스캔${ho ? ` · ${ho.result === 'MATCHED' ? '맞음' : '차이 있음'}` : ''}`);
        }
      }
      for (const p0 of promises.values()) {
        const p = await h.getInboundPromise(p0.trfId);
        // 다른 곳(PDA·다른 세션)에서 이미 받은 TRF — 인계만 기록하고 수령은 건너뜀(R-49 로 잘못 알리던 것, 2026-11-27)
        if (p.state === 'TIN_POSTED' || p.state === 'CLOSED') {
          this.log(`DC 입고 ${p.trfId} 은 이미 수령됨(${p.state === 'CLOSED' ? '종결' : '재고 반영'}) — 수령은 건너뜀`);
          continue;
        }
        if (!canReceipt(p)) {
          receiptBlocked = true;
          this.log(`DC 입고 ${p.trfId} 수령은 대기 — MFC 입고에 DC 출발 기록이 없음(R-49)`);
          continue;
        }
        const lines: PromiseReceiptLine[] = p.lines
          .map((l) => ({ l, q: l.expectedQty - (l.receivedQty ?? 0) }))
          .filter((x) => x.q > 0)
          .map(({ l, q }) => ({
            sku: l.sku,
            ...(l.lotId ? { lotId: l.lotId } : {}),
            ...(l.expiryDate ? { expiryDate: l.expiryDate } : {}),
            normalQty: q,
            quarantinedQty: 0,
            pendingQty: 0,
            toLocationCode: TEST_INBOUND.receivingByTemp[(l.temperatureZone ?? this.skuTemp(l.sku)) as InboundTemp],
          }));
        if (!lines.length) continue;
        const units = lines.reduce((a, l) => a + l.normalQty, 0);
        // 수령은 202 뒤 재고 반영이 따로 끝난다 — 서버가 APPLIED 를 줄 때만 "받음"(LAN 에서 LOCATION_CLOSED 로 나중에 거절된 일, 2026-11-27)
        const post = async (to: string | null): Promise<InboundReceipt | null> => {
          const cur = await h.getInboundPromise(p.trfId);
          const had = new Set((cur.receipts ?? []).map((x) => x.receiptId));
          const ls = to ? lines.map((l) => ({ ...l, toLocationCode: to })) : lines;
          const r = await retryUnknown(() => h.recordInboundReceipt(p.trfId, cur.version, ls, to ? `sim-dc-rcv:${p.trfId}:${to}` : `sim-dc-rcv:${p.trfId}`));
          if (r.status === 'REJECTED') {
            this.log(`DC 입고 ${p.trfId} 수령 거절 ${r.nextAction ?? ''}`);
            return null;
          }
          let last: InboundReceipt | null = null;
          for (let i = 0; i < REAL_DC.receiptWaitTries; i++) {
            const got = await h.getInboundPromise(p.trfId);
            const mine = (got.receipts ?? []).filter((x) => !had.has(x.receiptId));
            last = mine[mine.length - 1] ?? null;
            if (last && (last.inventoryApplyStatus === 'APPLIED' || last.inventoryApplyStatus === 'REJECTED')) return last;
            await new Promise((res) => setTimeout(res, REAL_DC.receiptWaitMs));
          }
          return last;
        };
        let got = await post(null);
        if (got?.inventoryApplyStatus === 'REJECTED' && /LOCATION_CLOSED|LOCATION_NOT_FOUND/.test(got.rejectReason ?? '')) {
          this.log(`DC 입고 ${p.trfId} 재고 반영 거절(${got.rejectReason}) → ${TEST_INBOUND.receivingLocation} 로 다시`);
          got = await post(TEST_INBOUND.receivingLocation);
        }
        if (!got) continue;
        if (got.inventoryApplyStatus === 'APPLIED') this.log(`DC 입고 ${p.trfId} 수령 ${units}개 확정(재고 반영) → 검사·적치`);
        else if (got.inventoryApplyStatus === 'REJECTED') throw new Error(`수령이 재고 반영에서 거절됨 — ${got.rejectReason ?? '사유 없음'}`);
        else this.log(`DC 입고 ${p.trfId} 수령 보냄 — 재고 반영 결과 아직(${got.inventoryApplyStatus ?? '모름'}), 입고 추적에서 확인`);
      }
      this.inboundTracks.readAt = null;
      return TEST_INBOUND.receivingByTemp[temp];
    };
    const key = link ? `${link.trip.tripId}:${link.stop.seq}` : `trf:${trfId}`;
    let truck = this.dcTrucks.get(key);
    if (!truck || truck.state === 'LEAVING' || truck.state === 'GONE') {
      truck = { trfId: link ? dcTruckLabel(link.trip.cdcId, link.trip.tripId) : `DC ${trfId.slice(-4)}`, lines: [], state: 'APPROACHING', x: this.truckSpawnX(), unloaded: 0, scheduledAt: this.time, hold: true };
      this.trucks.push(truck);
      this.dcTrucks.set(key, truck);
    }
    const tr = truck;
    tr.lines = unloadLines.map((l) => ({ sku: l.sku, qty: l.qty }));
    // 운행 차량은 DC 쪽 "정차 출발"까지 서 있는다(syncDcTrucks 가 떠나보냄). 운행 없는 것만 하차 끝에 떠남
    const release = () => {
      if (link) return;
      tr.hold = false;
      tr.scheduledAt = Math.min(tr.scheduledAt, this.time - REAL_TRUCK.dockSec + 5);
    };
    if (!withVirtual) {
      tr.unloaded = tr.lines.length;
      await finish();
      release();
      return { units, queued: false, receiptBlocked };
    }
    tr.unloaded = 0;
    this.unloading.add(trfId);
    this.unloadQueue.push({
      receiptId: trfId,
      temp,
      at: TEST_INBOUND.receivingByTemp[temp],
      lines: unloadLines,
      receive: finish,
      onRoll: (n) => {
        tr.unloaded += n;
      },
      done: (ok, why) => {
        this.unloading.delete(trfId);
        release();
        if (!ok) this.log(`${tag} 하차 뒤 인계·수령 실패 — ${why}`);
        this.inboundTracks.readAt = null;
      },
    });
    if (link) this.dcUnloadMode.set(`${link.trip.tripId}:${link.stop.seq}`, 'VIRTUAL');
    this.log(`${tag} — ${unloadLines.length}품목 ${units}개 하차 맡김(가상 작업자: 승강기 → 입고칸, 다 내리면 인계 → 수령 → 검사 → 적치)`);
    this.ensureInboundVirtual();
    return { units, queued: true, receiptBlocked: [...promises.values()].some((p) => !canReceipt(p)) };
  }

  setVirtualWorkers(n: number) {
    const ctx = this.realCtx;
    if (!ctx || this.realTokens?.serverInjected) return;
    this.virtualTarget = Math.max(0, Math.min(REAL_LINK.virtualAccounts.length, this.layout.points.idle.length, n));
    const target = this.virtualTarget;
    for (const w of this.virtualWorkers) if (w.workerId && !w.skipped) this.virtualUsed.set(w.workerId, Date.now());
    // 이어 하기 작업자(resumeOnly)는 인원 수에 넣지 않는다 — 슬라이더가 그 계정까지 닿으면 보통 작업자로 바꾼다
    const active = this.virtualWorkers.filter((w) => !w.leaving && !w.left && !w.resumeOnly && REAL_LINK.virtualAccounts.includes(w.account));
    // 켜는 순서: 서버에 끊긴 작업이 남은 계정부터(그 계정이 켜지면 다음 작업 받기가 들고 있던 작업·자기 PACK 을 먼저 준다), 나머지는 번호 순
    // (사용자 2026-11-19 "이미 주문에 대해서 피킹 시작한 계정있으면 그것부터 먼저 걸리는거지?")
    const cut = new Set(this.interruptedVirtual().map((c) => c.account));
    const order = [...REAL_LINK.virtualAccounts.filter((a) => cut.has(a)), ...REAL_LINK.virtualAccounts.filter((a) => !cut.has(a))];
    for (let k = 0; k < order.length && active.length < target; k++) {
      const account = order[k];
      const i = REAL_LINK.virtualAccounts.indexOf(account);
      const existing = this.virtualWorkers.find((w) => w.account === account);
      if (existing && !existing.left) {
        if (existing.resumeOnly) {
          existing.resumeOnly = false;
          active.push(existing);
        } else if (existing.leaving) {
          existing.leaving = false;
          active.push(existing);
        }
        continue;
      }
      const skippedAt = this.pdaAccounts.get(account);
      if (skippedAt !== undefined && Date.now() - skippedAt < REAL_LINK.pdaSkipSec * 1000) continue; // PDA 가 쓰는 중이던 계정
      active.push(this.spawnVirtual(account, i, false));
    }
    // 뒤에서부터 퇴근 요청
    for (let i = active.length - 1; i >= target; i--) active[i].leaving = true;
  }

  /**
   * 실제 PDA 작업자(가상 작업자 아님)를 열린 PICK·PACK 의 서버 상태로 세운다. 조회(polls)가 바뀔 때만 맞춘다.
   * PICK: 집품 등록된 칸 중 방문 순서가 가장 늦은 칸 앞(없으면 카트 자리), PACK: 패킹 대기 지점. 열린 작업이 없어지면 2분 뒤 뺀다.
   */
  private syncObservedWorkers() {
    const real = this.real;
    if (!real || real.polls === this.observedPoll) return;
    this.observedPoll = real.polls;
    this.rememberVirtual();
    const now = Date.now();
    const virtualIds = this.virtualWorkerIds();
    const rank: Record<string, number> = { IN_PROGRESS: 0, BLOCKED: 1, ASSIGNED: 2 };
    const byWorker = new Map<string, ReturnType<typeof real.tasks.get> & object>();
    for (const t of real.tasks.values()) {
      const s = t.summary;
      const wid = s.assignment?.workerId;
      if (t.closed || !wid || virtualIds.has(wid) || !(s.state in rank) || (s.taskType !== 'PICK' && s.taskType !== 'PACK' && s.taskType !== 'RETURN')) continue;
      const cur = byWorker.get(wid);
      if (!cur || rank[s.state] < rank[cur.summary.state]) byWorker.set(wid, t);
    }
    // 밀봉 끝 뒤 ⑤ 출하대기 랙: 서버는 마지막 밀봉에서 PACK 을 COMPLETED·출고 READY 로 바꾸고 랙 스캔은 모른다(BR-52 R20).
    // 그 작업자가 다른 작업을 받기 전이고 화면에서 "랙 찍음"을 안 눌렀으면 랙 단계로 둔다(사용자 2026-11-18 "랙 스캔이 안되는데 자동으로 랙에 옮겨졌어")
    for (const t of real.tasks.values()) {
      const wid = t.summary.assignment?.workerId;
      if (!wid || virtualIds.has(wid) || byWorker.has(wid) || !this.rackPending(t)) continue;
      byWorker.set(wid, t);
    }
    // 피킹 끝 ~ PDA "다음 작업 받기" 전: 그 주문 PACK 은 배정 전(READY·WAITING)이고 서버 pickedBy 만 이 사람 → 사라지지 않게
    // 카트를 끌고 포장대 앞에서 기다리는 모습으로 둔다(사용자 2026-11-19 "패킹하러가야하는데 말풍선도 안떠", "카트도 같이 안끌고가는데")
    // 서버가 PACK 에 pickedBy 를 적기 전이면 같은 출고 PICK 의 담당으로(사용자 2026-11-19 "패킹 한번 끊기고")
    const picker = new Map<string, string>();
    for (const t of real.tasks.values()) {
      const s = t.summary;
      if (s.taskType === 'PICK' && s.shipmentId && s.assignment?.workerId) picker.set(s.shipmentId, s.assignment.workerId);
    }
    for (const t of real.tasks.values()) {
      const s = t.summary;
      const wid = s.pickedBy ?? (s.shipmentId ? picker.get(s.shipmentId) : undefined);
      if (t.closed || !wid || s.assignment?.workerId || s.taskType !== 'PACK' || (s.state !== 'READY' && s.state !== 'WAITING')) continue;
      if (virtualIds.has(wid) || byWorker.has(wid)) continue;
      byWorker.set(wid, t);
    }
    const cart = this.backendPoint('CRT-A-01') ?? this.layout.points.cartDepot;
    for (const [wid, t] of byWorker) {
      const s = t.summary;
      let w = this.observedWorkers.find((x) => x.workerId === wid);
      const name = real.workerName(wid);
      const view = {
        taskId: s.taskId,
        taskType: s.taskType as 'PICK' | 'PACK' | 'RETURN',
        orderId: s.fulfillmentId,
        shipmentId: s.shipmentId ?? '',
        step: '',
        progress: '',
        location: null as string | null,
        nextLocation: null as string | null,
        temp: null as string | null,
        productName: null as string | null,
        barcode: null as string | null,
        plannedQty: null as number | null,
        pickedQty: null as number | null,
      };
      let target = cart;
      let key = `${s.taskId}:cart`;
      if (s.taskType === 'PICK') {
        const lines = t.detail?.lines ?? [];
        const stops = lines
          .flatMap((l) =>
            (l.picks ?? []).map((p) => {
              const locs = p.locations ?? [];
              const code = (locs.find((x) => (x.allocatedQty ?? 0) > 0) ?? locs[0])?.locationCode ?? l.locationId ?? null;
              return { l, p, code, seq: p.visitSeq ?? 9999 };
            }),
          )
          .sort((a, b) => a.seq - b.seq);
        const done = stops.filter((x) => x.p.remainingQty <= 0);
        const last = done[done.length - 1];
        const next = stops.find((x) => x.p.remainingQty > 0);
        const lastLoc = last?.code ? this.backendLocation(last.code) : null;
        if (lastLoc) {
          target = lastLoc.pick;
          key = `${s.taskId}:${last.code}`;
        }
        if (!w) {
          w = new ObservedWorker(observedWorkerId(wid), wid, lastLoc ? target : cart, this.nav, this.params.walkSpeed);
          this.observedWorkers.push(w);
        }
        // 스캔 안내: PDA 와 같은 순서(nextPickStop)로 카트 → 지금 갈 칸에 세우고, 도착하면 찍을 바코드를 띄운다
        w.cue = null;
        const stop = s.state === 'ASSIGNED' || s.state === 'IN_PROGRESS' ? nextPickStop(lines) : null;
        // PDA 따라가기: 서버에 집품이 새로 오면(완료+접수 수량이 늘면) PDA 는 방금 그 칸을 지났다 → 아직 못 갔으면 그 칸으로 순간이동.
        // 서버는 다 집은 조각을 상세에서 빼므로 방금 집은 칸 = 본 조각(picksOf) 중 다 집은 것의 방문 순서 마지막
        const doneQty = lines.reduce((a, l) => a + l.completedQty + l.pendingQty, 0);
        const mark = `${s.taskId}:${doneQty}`;
        if (w.progressMark && w.progressMark !== mark && w.progressMark.startsWith(`${s.taskId}:`) && s.shipmentId) {
          const justDone = real.picksOf(s.shipmentId).filter((x) => x.gone && x.loc);
          const code = justDone.length ? justDone[justDone.length - 1].loc : (last?.code ?? null);
          const at = code ? this.backendLocation(code) : null;
          if (at) w.snapTo(at.pick);
        }
        w.progressMark = mark;
        // 카트를 찍었다 = 화면에서 "카트 QR 찍음"을 눌렀거나 서버에 집품이 생김(PDA 는 카트를 찍어야 칸·상품으로 넘어간다). 서버는 카트 스캔을 모른다
        const started = lines.some((l) => l.completedQty > 0 || l.pendingQty > 0) || w.passed.has(`${s.taskId}:CART`);
        if (stop) {
          const stopLoc = this.backendLocation(stop.location);
          if (!started) {
            target = cart;
            key = `${s.taskId}:cart`;
            w.cue = { kind: 'CART', taskId: s.taskId, cart: this.cartFor(s.shipmentId), next: stop };
          } else if (stopLoc) {
            target = stopLoc.pick;
            key = `${s.taskId}:${stop.location}:${stop.line.orderLineId}`;
            const total = lines.reduce((a, l) => a + l.plannedQty - l.cancelledQty, 0);
            const left = lines.reduce((a, l) => a + l.remainingQty, 0);
            w.cue = { kind: 'PICK', taskId: s.taskId, stop, index: total - left + 1, total };
          }
        }
        w.state = s.state === 'IN_PROGRESS' ? 'PICKING' : s.state === 'BLOCKED' ? 'ERROR' : 'TO_CART';
        // 카트는 카트 QR 을 찍은 뒤에만 든다(사용자 2026-11-17 "카트 큐알찍어야지 작업자가 카트 들게")
        w.hasCart = started;
        w.carrying = started ? this.cartLoad(s.shipmentId) : [];
        w.currentTarget = stop ? this.backendLocation(stop.location) : next?.code ? this.backendLocation(next.code) : null;
        view.progress = `${done.length} / ${stops.length}`;
        view.location = last?.code ?? null;
        view.nextLocation = stop?.location ?? next?.code ?? null;
        view.productName = stop?.line.productName ?? next?.l.productName ?? null;
        view.barcode = stop?.line.barcode ?? null;
        view.plannedQty = stop?.qty ?? next?.p.remainingQty ?? null;
        view.step = s.state === 'ASSIGNED' ? '배정됨 — 시작 전' : s.state === 'BLOCKED' ? '막힘(결품 등)' : last ? `집품 등록 ${last.code}` : '시작 — 카트';
        w.activity = `${s.state === 'IN_PROGRESS' ? '피킹' : view.step} ${view.progress}${last?.code ? ` · 마지막 ${last.code}` : ''}`;
      } else if (s.taskType === 'RETURN') {
        // 취소품 복귀: PDA 복귀 화면과 같은 조각(nextReturnPiece) — 출발 위치(장바구니·패킹대)에서 싣고 추천 선반 칸으로
        const lines = t.detail?.lines ?? [];
        const piece = s.state === 'ASSIGNED' || s.state === 'IN_PROGRESS' ? nextReturnPiece(lines) : null;
        if (!w) {
          w = new ObservedWorker(observedWorkerId(wid), wid, (piece && this.backendPoint(piece.from)) ?? cart, this.nav, this.params.walkSpeed);
          this.observedWorkers.push(w);
        }
        w.cue = null;
        w.hasCart = false;
        w.carrying = [];
        w.currentTarget = null;
        target = cart;
        key = `${s.taskId}:ret`;
        const total = lines.reduce((a, l) => a + l.plannedQty - l.cancelledQty, 0);
        const left = lines.reduce((a, l) => a + l.remainingQty, 0);
        if (piece) {
          // "실었어요"는 서버가 모른다 — 화면에서 넘긴 표시(passScan). 실적이 서버에 오면 다음 조각으로 넘어간다
          const loaded = w.passed.has(`${s.taskId}:${piece.line.orderLineId}:${piece.lotId}:LOADED`);
          const to = piece.suggested[0] ?? null;
          const toLoc = to ? this.backendLocation(to) : null;
          if (loaded && toLoc) {
            target = toLoc.pick;
            key = `${s.taskId}:${to}:${piece.line.orderLineId}`;
            w.currentTarget = toLoc;
            w.hasCart = true;
          } else {
            target = this.backendPoint(piece.from) ?? cart;
            key = `${s.taskId}:${piece.from}:${piece.line.orderLineId}`;
          }
          w.cue = { kind: 'RETURN', taskId: s.taskId, step: loaded && toLoc ? 'TO' : 'FROM', piece, index: total - left + 1, total };
          view.location = piece.from;
          view.nextLocation = to;
          view.productName = piece.line.productName ?? null;
          view.barcode = piece.line.barcode ?? null;
          view.plannedQty = piece.left;
        }
        w.state = s.state === 'IN_PROGRESS' ? 'PICKING' : 'TO_CART';
        view.progress = `${total - left} / ${total}`;
        view.step = !piece ? (s.state === 'ASSIGNED' ? '복귀 배정됨' : '복귀 확정 대기') : w.cue?.kind === 'RETURN' && w.cue.step === 'TO' ? '복귀 ③ 선반 칸' : '복귀 ①② 출발 위치·싣기';
        w.activity = `${view.step} ${view.progress}`;
      } else {
        target = this.layout.points.packQueue;
        key = `${s.taskId}:pack`;
        if (!w) {
          w = new ObservedWorker(observedWorkerId(wid), wid, target, this.nav, this.params.walkSpeed);
          this.observedWorkers.push(w);
        }
        w.state = s.state === 'IN_PROGRESS' ? 'PACKING' : 'WAIT_STATION';
        w.cue = null;
        w.hasCart = false;
        w.carrying = [];
        w.currentTarget = null;
        view.step = s.state === 'IN_PROGRESS' ? '포장 중' : '패킹 대기';
        // 스캔 안내(포장): PDA 포장 화면 단계 그대로(clients packing_screen.dart — 패킹대 → 카트 → 배차 요청 → 담기·밀봉 → 출하대기 랙)
        const pc = s.state === 'ASSIGNED' || s.state === 'IN_PROGRESS' || this.rackPending(t) ? this.packCue(w, t) : null;
        if (pc?.kind === 'PACK') {
          w.cue = pc;
          const at = this.backendPoint(pc.step === 'RACK' ? pc.rack : pc.station);
          if (at) {
            target = at;
            key = `${s.taskId}:${pc.step === 'RACK' ? pc.rack : pc.station}`;
          }
          // 피킹한 카트를 끌고 와 포장대에서 내린다 — PDA 가 배차 요청까지 빨리 가도 아바타가 포장대에 닿기 전엔 카트를 든 채로
          const stPt = this.backendPoint(pc.station);
          const atStation = !!stPt && !w.moving && Math.hypot(w.pos.x - stPt.x, w.pos.z - stPt.z) < 1.2;
          const cartScanned = w.passed.has(`${s.taskId}:PACK-CART`);
          w.hasCart = pc.step === 'STATION' || pc.step === 'CART' || (pc.step === 'DISPATCH' && !atStation && !cartScanned);
          // PDA 따라가기: 담기(서버에 배차 요청이 옴)·랙(밀봉 끝, READY) 단계면 PDA 는 이미 패킹대를 거쳤다 → 아직 걷는 중이면 패킹대로 순간이동.
          // 단계가 바뀔 때 한 번만(랙으로 걷는 중에 되돌리지 않게)
          const st = this.backendPoint(pc.station);
          const mark = `${s.taskId}:${pc.step}`;
          if (st && (pc.step === 'BAG' || pc.step === 'RACK') && w.progressMark !== mark) w.snapTo(st);
          w.progressMark = mark;
          w.carrying = w.hasCart ? this.cartLoad(s.shipmentId) : [];
          view.step = PACK_STEP_KO[pc.step];
          // ⑤ 랙: 아바타가 랙에 서고 rackAutoSec 지나면 랙에 둔 것으로(PDA 는 이미 다음 건, 서버는 모름) → 다음 조회 때 피킹 대기 자리로
          if (pc.step === 'RACK' && !w.moving && Math.hypot(w.pos.x - target.x, w.pos.z - target.z) < 0.6) {
            const since = this.rackArrived.get(s.taskId) ?? now;
            this.rackArrived.set(s.taskId, since);
            if (now - since >= REAL_LINK.rackAutoSec * 1000) w.passed.add(`${s.taskId}:PACK-RACK`);
          }
        } else if (!s.assignment?.workerId) {
          // 배정 전 PACK(pickedBy) — 카트 끌고 포장대 앞에서 "다음 작업 받기" 기다림
          w.cue = { kind: 'NEXT', taskId: s.taskId, shipmentId: s.shipmentId ?? '', cart: this.serverCart(s.shipmentId) };
          w.hasCart = true;
          w.carrying = this.cartLoad(s.shipmentId);
          view.step = '피킹 끝 · PDA 다음 작업 받기 전';
        }
        w.activity = view.step;
      }
      w.pda = view;
      w.lastSeenMs = now;
      setObservedWorkerName(w.id, name);
      // 걷는 속도 = 기본 × 서버 속도 배율(capacity speedFactor) — 실제 PDA 작업자 아바타도 그 사람 속도로
      w.setSpeed(this.params.walkSpeed * real.speedFactor(wid) * this.speedBoost);
      w.aim(target, key);
    }
    // 회수품 반입(실제 PDA, 사용자 2026-12-02 "회수반입 하는 단계는 그릴수있어?"): 반입은 작업이 아니고 서버는 반입 "중"·사람 위치를 모른다.
    // 끝난 반입(receivedBy·receivedAt)만 오므로 반입한 사람을 반입 자리(인계 창 안쪽)에 returnReceiptStandSec 동안 세운다(마지막 확정 기준, SIM-2a)
    const atReturn = new Set<string>();
    for (const rc of real.returnReceipts) {
      const wid = rc.receivedBy;
      const at = rc.receivedAt ? Date.parse(rc.receivedAt) : NaN;
      if (!wid || virtualIds.has(wid) || byWorker.has(wid) || atReturn.has(wid) || !(now - at < REAL_LINK.returnReceiptStandSec * 1000)) continue;
      atReturn.add(wid);
      let w = this.observedWorkers.find((x) => x.workerId === wid);
      if (!w) {
        w = new ObservedWorker(observedWorkerId(wid), wid, RETURN_FLOW.windowInside, this.nav, this.params.walkSpeed);
        this.observedWorkers.push(w);
      }
      const units = rc.lines.reduce((a, l) => a + l.qty, 0);
      const ok = rc.inventoryApplyStatus === 'APPLIED';
      w.state = 'PICKING';
      w.cue = null;
      w.hasCart = false;
      w.carrying = [];
      w.currentTarget = null;
      w.activity = ok
        ? `회수품 반입 ${rc.lines.length}품목 ${units}개 → ${rc.toLocationCode} 격리 · ${rc.inspectionState === 'PENDING' ? '검수 대기(반입한 사람 말고)' : '검수 끝'}`
        : `회수품 반입 ${rc.inventoryApplyStatus === 'REJECTED' ? '재고 거절' : '반영 확인 중'} ${rc.toLocationCode}`;
      w.pda = {
        taskId: rc.returnReceiptId,
        taskType: 'PUTAWAY',
        orderId: '',
        shipmentId: '',
        step: ok ? '반입됨 — 격리(검수 대기)' : rc.inventoryApplyStatus,
        progress: `회수품 반입 (${rc.lines.length}품목)`,
        location: rc.toLocationCode,
        nextLocation: null,
        temp: null,
        productName: rc.lines.map((l) => l.productName ?? l.sku).join(', '),
        barcode: null,
        plannedQty: units,
        pickedQty: ok ? units : null,
      };
      w.lastSeenMs = now;
      setObservedWorkerName(w.id, real.workerName(wid));
      w.setSpeed(this.params.walkSpeed * real.speedFactor(wid) * this.speedBoost);
      w.aim(RETURN_FLOW.windowInside, `rtn:${rc.returnReceiptId}`);
    }
    for (let i = this.observedWorkers.length - 1; i >= 0; i--) {
      const w = this.observedWorkers[i];
      if (byWorker.has(w.workerId) || atReturn.has(w.workerId)) continue;
      // 피킹이 막 끝나 PACK 이 그 사람 것으로 보이기 전(작업이 바뀌는 사이)은 그대로 둔다 — 바로 대기 자리로 보내면 카트를 내려놓고 갔다 다시 온다.
      // 랙까지 끝난 것(PACK·복귀)은 기다리지 않는다
      const between = w.cue?.kind === 'PICK' || w.cue?.kind === 'CART' || w.cue?.kind === 'NEXT';
      if (between && now - w.lastSeenMs < REAL_LINK.observedGraceSec * 1000) continue;
      w.state = 'IDLE';
      w.currentTarget = null;
      w.cue = null;
      w.hasCart = false;
      w.carrying = [];
      w.activity = '열린 작업 없음(서버) · 피킹 대기 자리';
      // 출하대기 랙까지 끝나면 피킹 대기 자리(카트 보관 앞)로 돌아가 다음 작업을 기다린다(사용자 2026-11-19 "출하대기 끝나면 다시 피킹대로")
      const spots = this.layout.points.idle;
      w.aim(spots[i % spots.length], 'home');
      if (now - w.lastSeenMs > REAL_LINK.observedIdleKeepSec * 1000) this.observedWorkers.splice(i, 1);
    }
  }

  /**
   * 지금 작업자가 끌고 있는 장바구니 코드 — 그 카트의 집품 재고(서버 PICKED)는 카트 보관 자리 대신 작업자 카트에 그린다.
   * 카트 ↔ 출고는 서버(PICK 실적 도착지·PACK packingLocations), 출고 ↔ 작업자는 서버 배정. 가상 작업자는 자기 카트 배정.
   */
  heldCarts(): Set<string> {
    const out = new Set<string>();
    for (const w of this.observedWorkers) {
      const sid = w.pda?.shipmentId;
      if (!w.hasCart || !sid) continue;
      const c = this.serverCart(sid);
      if (c) out.add(c);
    }
    for (const w of this.virtualWorkers) {
      const sid = w.pda?.shipmentId;
      if (!w.hasCart || !sid) continue;
      const c = this.carts.cartOf(sid) ?? this.serverCart(sid);
      if (c) out.add(c);
    }
    return out;
  }

  /** 관찰 작업자 카트 위 상자 = 서버가 아는 그 카트의 집품 수량(온도대는 집은 칸 코드 첫 글자) */
  private cartLoad(shipmentId: string | null | undefined): TemperatureZone[] {
    const real = this.real;
    const cart = this.serverCart(shipmentId);
    if (!real || !cart || !shipmentId) return [];
    const temp = new Map<string, TemperatureZone>();
    for (const x of real.picksOf(shipmentId)) if (x.loc) temp.set(x.line.sku, tempOfCode(x.loc) ?? 'AMBIENT');
    const out: TemperatureZone[] = [];
    for (const u of real.stockUnits())
      if (u.locationCode === cart && u.workState === 'PICKED') for (let i = 0; i < u.qty && out.length < 12; i++) out.push(temp.get(u.sku) ?? 'AMBIENT');
    return out;
  }

  /** 스캔 안내: 실제 PDA 로 카트를 찍었다고 화면에서 넘긴다 → 그 작업자를 첫 칸으로(서버는 카트 스캔을 모름) */
  passCart(workerId: string) {
    this.passScan(workerId);
  }

  /**
   * 스캔 안내: 서버가 모르는 스캔(피킹 카트, 포장의 패킹대·카트, 복귀의 "실었어요")을 실제 PDA 로 찍었다고 화면에서 넘긴다.
   * 서버를 부르지 않는다 — 다음 단계를 그리기 위한 표시일 뿐이다.
   */
  passScan(workerId: string, rack?: string) {
    const w = this.observedWorkers.find((x) => x.workerId === workerId);
    const c = w?.cue;
    if (!w || !c) return;
    if (c.kind === 'PACK' && c.step === 'RACK' && rack) this.rackChosen.set(c.shipmentId, rack);
    if (c.kind === 'CART') w.passed.add(`${c.taskId}:CART`);
    else if (c.kind === 'PACK' && (c.step === 'STATION' || c.step === 'CART' || c.step === 'RACK')) w.passed.add(`${c.taskId}:PACK-${c.step}`);
    else if (c.kind === 'RETURN' && c.step === 'FROM') w.passed.add(`${c.taskId}:${c.piece.line.orderLineId}:${c.piece.lotId}:LOADED`);
    else return;
    this.observedPoll = -1;
    this.syncObservedWorkers();
  }

  /** ⑤ 랙 단계에서 아바타가 랙에 선 시각(작업 ID → ms) — rackAutoSec 뒤 저절로 넘김 */
  private readonly rackArrived = new Map<string, number>();

  /** 출하대기 랙 2곳(백엔드 mfc_layout.py DISPATCH_STAGING) */
  readonly racks = ['DSP-A-01', 'DSP-A-02'] as const;
  /** 화면에서 "랙 N 찍음"으로 고른 랙(출고 → 랙). 서버는 랙을 모른다(R-20) — 이 화면에서만 */
  private readonly rackChosen = new Map<string, string>();
  /** 서버가 아는 그 출고의 출하대기 랙 — 포장 `stagingLocation`(fulfillment 0.20.0, F-12). 아직 안 올렸으면 null */
  serverRack(shipmentId: string): string | null {
    const pk = this.board?.shipmentInfo.get(shipmentId)?.data.packages ?? [];
    return pk.find((p) => p.stagingLocation)?.stagingLocation ?? null;
  }

  /** 그 출고 포장을 그릴 랙 — 서버 랙(F-12), 없으면 화면에서 고른 랙, 모르면 랙 1(추정) */
  rackFor(shipmentId: string): string {
    return this.serverRack(shipmentId) ?? this.rackChosen.get(shipmentId) ?? this.racks[0];
  }

  /** 가상 작업자가 올릴 랙 — 지금 포장이 적은 쪽(같으면 랙 1) [시뮬] */
  pickRack(): string {
    const n = new Map<string, number>(this.racks.map((r) => [r, 0]));
    for (const r of this.real?.shipments() ?? []) if (r.info?.state === 'READY' && this.onRack(r.shipmentId)) n.set(this.rackFor(r.shipmentId), (n.get(this.rackFor(r.shipmentId)) ?? 0) + 1);
    return [...this.racks].sort((a, b) => (n.get(a) ?? 0) - (n.get(b) ?? 0))[0];
  }

  /** 끝난 PACK 인데 ⑤ 랙을 아직 안 찍었다고 볼 것 — 출고 출하 대기(READY·부분 인계), 화면에서 "랙 찍음" 안 누름 */
  private rackPending(t: RealTask): boolean {
    const s = t.summary;
    if (s.taskType !== 'PACK' || t.closed?.state !== 'COMPLETED' || !s.shipmentId) return false;
    const st = this.real?.shipmentInfo.get(s.shipmentId)?.data.state;
    if (st !== 'READY' && st !== 'PARTIALLY_HANDED_OVER') return false;
    if (this.serverRack(s.shipmentId)) return false; // PDA 가 랙을 찍어 서버에 올라감(F-12)
    return !this.observedWorkers.some((w) => w.passed.has(`${s.taskId}:PACK-RACK`));
  }

  /**
   * 이 출고 포장이 출하대기 랙에 올라갔다고 볼까(그리기만 — 서버는 랙을 모름, R-20). PACK 이 끝났고 다음 중 하나:
   * 화면에서 "랙 찍음"을 눌렀다 · 포장한 작업자가 다른 작업을 받았다(PDA 는 랙을 찍어야 "패킹 끝" → 다음 작업) · 가상 작업자가 포장했다
   */
  onRack(shipmentId: string): boolean {
    const real = this.board;
    if (!real) return false;
    if (this.serverRack(shipmentId)) return true; // 서버가 안다(F-12)
    const pack = [...real.tasks.values()].find((t) => t.summary.taskType === 'PACK' && t.summary.shipmentId === shipmentId);
    if (!pack || pack.closed?.state !== 'COMPLETED') return false;
    const wid = pack.summary.assignment?.workerId;
    if (!wid || this.virtualWorkerIds().has(wid)) return true;
    if (this.observedWorkers.some((w) => w.passed.has(`${pack.summary.taskId}:PACK-RACK`))) return true;
    return [...real.tasks.values()].some((t) => !t.closed && t.summary.assignment?.workerId === wid && t.summary.shipmentId !== shipmentId);
  }

  /** 포장 스캔 안내 — 서버가 아는 것(배차 요청·밀봉한 포장·출고 READY)과 화면에서 넘긴 스캔으로 지금 단계를 정한다 */
  /**
   * 서버가 아는 그 출고의 장바구니 — 같은 출고 PACK 상세의 packingLocations(PICK 실적 도착지) 중 CRT-.
   * 한 출고 = 한 장바구니(fulfillment 0.8.0). 첫 집품 전에는 서버가 모른다.
   */
  serverCart(shipmentId: string | null | undefined): string | null {
    if (!shipmentId || !this.real) return null;
    for (const x of this.real.tasks.values()) {
      if (x.summary.shipmentId !== shipmentId) continue;
      const c = (x.detail?.packingLocations ?? []).find((v) => v.startsWith('CRT-'));
      if (c) return c;
    }
    return null;
  }

  private cartHint = { polls: -1, map: new Map<string, string>() };
  /**
   * 그 출고의 장바구니 — 서버가 알면(첫 집품 뒤) 그 카트, 아니면 안내 카트(suggestCarts: 쓰는 카트를 뺀 빈 카트를 출고마다 하나씩).
   * 쓰는 카트 = 아직 안 끝난 PACK 의 packingLocations 중 CRT-(서버 PICK 실적 도착지). 조회마다 한 번 계산.
   */
  cartFor(shipmentId: string | null | undefined): string {
    const real = this.real;
    const known = this.serverCart(shipmentId);
    if (known || !real || !shipmentId) return known ?? BACKEND_FACTS.cartLocations[0].code;
    if (this.cartHint.polls !== real.polls) {
      const used = new Set<string>();
      const needing: { shipmentId: string; createdAt: string }[] = [];
      for (const t of real.tasks.values()) {
        const s = t.summary;
        if (s.taskType === 'PACK' && !t.closed && s.state !== 'COMPLETED' && s.state !== 'CANCELLED')
          for (const c of t.detail?.packingLocations ?? []) if (c.startsWith('CRT-')) used.add(c);
        if (s.taskType === 'PICK' && !t.closed && s.shipmentId && !this.serverCart(s.shipmentId)) needing.push({ shipmentId: s.shipmentId, createdAt: s.createdAt });
      }
      this.cartHint = { polls: real.polls, map: suggestCarts(BACKEND_FACTS.cartLocations.map((c) => c.code), used, needing) };
    }
    return this.cartHint.map.get(shipmentId) ?? BACKEND_FACTS.cartLocations[0].code;
  }

  private packCue(w: ObservedWorker, t: RealTask): ScanCue | null {
    const real = this.real!;
    const s = t.summary;
    const shipmentId = s.shipmentId;
    const d = t.detail;
    if (!shipmentId || !d) return null;
    const info = real.shipmentInfo.get(shipmentId)?.data ?? null;
    const live = (info?.packages ?? []).filter((p) => p.state !== 'INVALIDATED' && p.state !== 'VOIDED');
    // 패킹대: 예전 흐름(포장 위치로 집품)이면 packingLocations 의 PAK-, 아니면 패킹대 1 [시뮬] — PDA 는 PAK- 면 받는다.
    // 장바구니로 집품하면 packingLocations 는 장바구니라(fulfillment 0.8.0) 어느 패킹대인지 화면에 주는 값이 없다(Package 에 위치 없음)
    const station = (d.packingLocations ?? []).find((x) => x.startsWith('PAK-')) ?? 'PAK-A-01';
    // 카트: 서버가 아는 이 출고의 장바구니(PICK 실적 도착지) → 없으면 안내용 카트
    const cart = (d.packingLocations ?? []).find((x) => x.startsWith('CRT-')) ?? this.cartFor(shipmentId);
    const packed = new Map<string, number>();
    for (const p of live) for (const x of p.contents as { orderLineId: string; qty: number }[]) packed.set(x.orderLineId, (packed.get(x.orderLineId) ?? 0) + x.qty);
    // 담는 순서는 온도대마다 묶는다 — PDA 는 봉투 하나에 한 온도대(다른 온도대는 거절). 줄 온도대가 없으면 재고에서 읽은 값
    const bag = packOrder(
      d.lines
        .map((line) => ({ line, left: line.plannedQty - line.cancelledQty - (packed.get(line.orderLineId) ?? 0), zone: line.temperatureZone ?? this.skuZone(line.sku) }))
        .filter((x) => x.left > 0),
    );
    // PDA(packing_screen.dart, 클라이언트 cc4507c)는 패킹대·카트를 화면 안 상태로만 들어 배차 요청이 이미 있어도 ① 패킹대 → ② 카트부터 묻는다.
    // 서버로 넘었다고 볼 수 있는 건 밀봉한 포장뿐(밀봉 = 패킹대·카트를 찍은 뒤의 ④). 배차 요청은 피킹 전에도 올 수 있다(fulfillment 0.14.0)
    const serverPast = live.length > 0;
    const step: PackStep =
      !serverPast && !w.passed.has(`${s.taskId}:PACK-STATION`)
        ? 'STATION'
        : !serverPast && !w.passed.has(`${s.taskId}:PACK-CART`)
          ? 'CART'
          : !info?.dispatchRequest
            ? 'DISPATCH'
            : info.state !== 'READY'
              ? 'BAG'
              : 'RACK';
    return { kind: 'PACK', taskId: s.taskId, shipmentId, step, station, cart, rack: 'DSP-A-01', bag };
  }

  private realRiderVer = -1;
  /**
   * 앞마당 라이더(M-02, 그리기만): 배송 ARRIVED_AT_STORE 를 처음 보면 라이더를 세우고, 출고 인계됨·배송 픽업 뒤·배정 해제·화면에서 빠짐이면 떠나보낸다.
   * 배차·배송 상태가 바뀔 때(deliveryVersion)만 본다.
   */
  private syncRealRiders() {
    const real = this.real;
    if (!real || real.deliveryVersion === this.realRiderVer) return;
    this.realRiderVer = real.deliveryVersion;
    const live = new Map<string, { arrived: boolean; gone: boolean; riderId: string | null; handed: number; vehicle: string | null }>();
    for (const r of real.shipments()) {
      const d = r.delivery;
      if (!d) continue;
      const handed = (r.info?.packages ?? []).filter((p) => p.state === 'HANDED_OVER').length;
      const shipmentDone = r.info?.state === 'HANDED_OVER';
      live.set(d.deliveryId, {
        arrived: d.state === 'ARRIVED_AT_STORE',
        // 떠남: 출고 인계됨, 또는 배송이 도착·배정 상태를 벗어남(픽업 뒤·배정 해제 UNASSIGNED·취소)
        gone: shipmentDone || !['ASSIGNED', 'ARRIVED_AT_STORE'].includes(d.state),
        riderId: d.riderId,
        handed,
        vehicle: r.dispatch?.assignment?.vehicleType ?? null,
      });
    }
    const mine = this.riders.filter((x): x is RealRider => x instanceof RealRider);
    for (const rr of mine) {
      // 알뜰 묶음: 그 라이더의 배송이 모두 픽업(또는 해제)돼야 떠난다 — 들고 가는 포장은 합
      const ss = [...rr.deliveryIds].map((id) => live.get(id));
      if (ss.every((s) => !s || s.gone)) rr.depart(ss.reduce((n, s) => n + (s?.handed ?? 0), 0));
      else rr.updateVehicle(ss.find((s) => s && !s.gone)?.vehicle); // 배차 상세가 늦게 오면 처음엔 기본 수단 — 오면 바꾼다
    }
    for (const [deliveryId, s] of live) {
      if (!s.arrived || s.gone || mine.some((x) => x.deliveryIds.has(deliveryId))) continue;
      // 같은 라이더가 이미 가게에 와 있으면(알뜰 묶음) 새로 그리지 않고 그 사람의 배송으로 더한다
      const here = s.riderId ? mine.find((x) => !x.done && !x.leaving && x.id.split(' (')[0] === s.riderId) : undefined;
      if (here) {
        here.deliveryIds.add(deliveryId);
        continue;
      }
      const used = new Set(mine.filter((x) => !x.done).map((x) => `${x.parking.x},${x.parking.z}`));
      // 같은 라이더가 묶음 배송 여러 건이면 같은 칸(수단 하나) — 다른 라이더는 한 칸씩 띄워 빈 칸부터(겹침 방지, 사용자 2026-11-20)
      const same = s.riderId ? mine.find((x) => !x.done && x.id.split(' (')[0] === s.riderId) : undefined;
      const bays = this.layout.points.riderParking;
      const parking =
        same?.parking ?? bays.find((p, k) => k % 2 === 0 && !used.has(`${p.x},${p.z}`)) ?? bays.find((p) => !used.has(`${p.x},${p.z}`)) ?? bays[0];
      let id = s.riderId ?? deliveryId.slice(0, 12);
      if (this.riders.some((x) => x.id === id)) id = `${id} (${deliveryId.slice(4, 8)})`;
      const rr = new RealRider(id, deliveryId, parking, this.layout.points.riderEntry, this.layout.points.riderPickup, this.nav, s.vehicle);
      this.riders.push(rr);
      mine.push(rr);
      void rr.run();
      this.log(`라이더 ${id} 가게 도착 (배송 ${deliveryId.slice(0, 12)}…)`);
    }
  }

  get virtualWorkerCount(): number {
    return this.virtualWorkers.filter((w) => !w.leaving && !w.left && REAL_LINK.virtualAccounts.includes(w.account)).length;
  }

  // ── 설정 변경 ───────────────────────────────────────
  setWorkers(n: number) {
    if (this.mode !== 'mock') return;
    const target = Math.max(1, Math.min(this.layout.points.idle.length, n));
    while (this.workers.length < target) {
      const i = this.workers.length;
      const id = `W${String(i + 1).padStart(2, '0')}`;
      const w = new Worker(id, this.layout.points.idle[i], this.ctx);
      this.workers.push(w);
      void w.run();
    }
    // 줄일 때는 대기 중인 작업자만 퇴근
    for (let i = this.workers.length - 1; i >= 0 && this.workers.length > target; i--) {
      const w = this.workers[i];
      if (w.idle) {
        w.stop();
        w.give({ taskId: '', assignmentVersion: 0 });
        this.workers.splice(i, 1);
      }
    }
    this.params.workers = this.workers.length;
  }

  setInboundWorkers(n: number) {
    if (!this.mock) return;
    const target = Math.max(0, Math.min(this.layout.points.inboundIdle.length, n));
    while (this.inboundWorkers.length < target) {
      const i = this.inboundWorkers.length;
      const w = new InboundWorker(`IB${i + 1}`, this.layout.points.inboundIdle[i], this.inCtx);
      this.inboundWorkers.push(w);
      void w.run();
    }
    for (let i = this.inboundWorkers.length - 1; i >= 0 && this.inboundWorkers.length > target; i--) {
      const w = this.inboundWorkers[i];
      if (w.idle) {
        w.stop();
        w.give(null);
        this.inboundWorkers.splice(i, 1);
      }
    }
    this.params.inboundWorkers = this.inboundWorkers.length;
  }

  setStations(n: number) {
    this.stations.setActive(n);
    this.params.packingStations = this.stations.activeCount;
  }

  // ── 진행 ───────────────────────────────────────────
  /** 실제 경과 dtReal(초)에 배속을 곱해 진행한다. */
  async advance(dtReal: number) {
    if (this.real) {
      // 실서버 관찰: 시계는 실제 시각, 일시정지(0×)면 조회도 멈춘다. 조회는 기다리지 않는다(화면이 멈추지 않게)
      if (this.speed === 0) return;
      const prev = this.time;
      this.time = wallClockSec();
      void this.real.tick();
      this.syncRealRiders();
      this.syncObservedWorkers();
      // 입고 차량도 흐른 만큼(0.25초씩, 상한 REAL_WORKERS.catchUpSec)
      for (let t = Math.max(0, Math.min(this.time - prev, REAL_WORKERS.catchUpSec)); this.trucks.length && t > 0; t -= 0.25) this.realTruckTick(Math.min(t, 0.25));
      if (this.virtualWorkers.length || this.riders.length || this.observedWorkers.length) {
        // 가상 작업자·앞마당 라이더는 실제 시간으로 걷고 기다린다(1×). 지난 프레임부터 흐른 시간을 0.25초씩 나눠 모두 진행한다 —
        // 창이 가려지거나 탭이 뒤로 가면 프레임이 초당 1번(또는 그 밑)으로 줄어, 한 번에 0.25초만 흘리면 작업이 4배 넘게 느려졌다
        // (사용자 2026-11-21 "브라우저창 가려지면 느려지는 거 고쳐"). 따라잡기 상한 REAL_WORKERS.catchUpSec [시뮬]
        let left = Math.max(0, Math.min(this.time - prev, REAL_WORKERS.catchUpSec));
        do {
          const dt = Math.min(left, 0.25);
          left -= dt;
          for (const w of this.virtualWorkers) w.tick(dt);
          for (const r of this.riders) r.tick(dt);
          for (const w of this.observedWorkers) w.tick(dt);
          this.stations.tick(dt);
          for (let i = 0; i < 40; i++) await Promise.resolve();
        } while (left > 0);
        this.riders = this.riders.filter((r) => !r.done);
      }
      return;
    }
    if (this.mockBoard && this.speed > 0) void this.mockBoard.tick();
    let remain = Math.min(dtReal, 0.1) * this.speed;
    while (remain > 1e-6) {
      const dt = Math.min(SUBSTEP, remain);
      remain -= dt;
      this.time += dt;
      if (this.mode === 'mock') {
        this.generateOrders();
        this.dispatch();
        this.resolveShortages();
        this.inboundTick(dt);
      }
      for (const w of this.workers) w.tick(dt);
      for (const r of this.riders) r.tick(dt);
      for (const w of this.inboundWorkers) w.tick(dt);
      this.stations.tick(dt);
      this.spawnRiders();
      // 풀린 Promise 의 후속 코드(다음 walkTo/wait 등록)가 같은 시각에 이어지도록 마이크로태스크를 비운다
      for (let i = 0; i < 40; i++) await Promise.resolve();
    }
    this.riders = this.riders.filter((r) => !r.done);
  }

  // ── 주문 유입 (mock) ────────────────────────────────
  private generateOrders() {
    const hour = (this.time / 3600) % 24;
    if (hour < 8) {
      // 00~08 실제 배송 없음 [확정 정책] — 시뮬은 즉시배달만 다루므로 주문 유입도 멈춘다
      this.nextOrderAt = 8 * 3600;
      return;
    }
    while (this.time >= this.nextOrderAt) {
      this.createOrder();
      this.nextOrderAt += this.rng.exp(3600 / Math.max(0.1, this.params.ordersPerHour));
    }
  }

  private pickSku(temp: TemperatureZone): Sku {
    const b = this.cumulativeByTemp[temp];
    return b.skus[this.rng.weighted(b.cum)];
  }

  private createOrder() {
    const mock = this.mock!;
    this.orderSeq += 1;
    const orderId = `ORD-${String(this.orderSeq).padStart(5, '0')}`;
    const units = Math.max(1, Math.min(30, Math.round(this.rng.exp(this.params.unitsPerOrder - 1)) + 1));
    const mix = this.params.tempMix;
    const cum = [mix.AMBIENT, mix.AMBIENT + mix.CHILLED, mix.AMBIENT + mix.CHILLED + mix.FROZEN];
    const qty = new Map<string, number>();
    for (let i = 0; i < units; i++) {
      const temp = (['AMBIENT', 'CHILLED', 'FROZEN'] as const)[this.rng.weighted(cum)];
      const s = this.pickSku(temp);
      qty.set(s.sku, (qty.get(s.sku) ?? 0) + 1);
    }
    const lines: PackageContentLine[] = [...qty].map(([sku, q], i) => ({ orderLineId: `${orderId}-L${i + 1}`, sku, qty: q }));
    this.metrics.ordersCreated += 1;

    // S1-b 재고 예약 (전부 또는 전무). 부족하면 결제 진입 차단 — 주문이 MFC 로 오지 않는다
    const reservationId = `RSV-${orderId}`;
    if (!mock.inventory.reserve(reservationId, orderId, lines)) {
      this.metrics.ordersBlockedStock += 1;
      this.log(`${orderId} 재고 부족 — 결제 진입 차단 (INSUFFICIENT_STOCK)`);
      return;
    }

    // 총 상품중량 10,000g 초과 시 분할 [확정 정책] — 분할은 order-service 이행 계획이 정한다(여기선 흉내)
    const shipments = this.splitByWeight(orderId, lines);
    const req: ConfirmOrderRequest = {
      orderId,
      orderVersion: 1,
      mfcId: this.centerId,
      reservationId,
      // 알뜰배달 일부 [시뮬 비율 MOCK_BUNDLE.share] — 따로 뽑는 난수(다른 흐름의 순서를 바꾸지 않게)
      deliveryMode: this.bundleRng.next() < MOCK_BUNDLE.share ? 'BUNDLED' : 'SINGLE',
      shipments,
    };
    if (req.deliveryMode === 'BUNDLED') for (const s of shipments) this.bundledShipments.add(s.shipmentId);
    const temps = new Map<string, TemperatureZone>();
    const meta = new Map<string, { code: string; name: string; barcode: string }>();
    for (const l of lines) {
      const s = this.skuMap.get(l.sku)!;
      temps.set(l.sku, s.temp);
      meta.set(l.sku, { code: s.location.code, name: s.name, barcode: s.barcode });
    }
    const decision = mock.orchestrationConfirmOrder(req, temps, meta);
    if (decision.decision !== 'ACCEPTED' || !decision.fulfillmentId) {
      this.log(`${orderId} 작업 거절 ${decision.rejectReason ?? ''}`);
      return;
    }
    const fulfillmentId = decision.fulfillmentId;
    this.fulfillmentOrder.set(fulfillmentId, orderId);
    this.orderShipments.set(orderId, new Set(shipments.map((s) => s.shipmentId)));
    for (const s of shipments) this.shipmentOrder.set(s.shipmentId, orderId);
    this.metrics.traces.set(orderId, { orderId, confirmedAt: this.time, units, shipments: shipments.length });
  }

  private splitByWeight(orderId: string, lines: PackageContentLine[]): ConfirmOrderRequest['shipments'] {
    const limit = this.params.splitOverWeightG;
    const units: { line: PackageContentLine; w: number }[] = [];
    for (const l of lines) {
      const w = this.skuMap.get(l.sku)!.weightG;
      for (let i = 0; i < l.qty; i++) units.push({ line: l, w });
    }
    units.sort((a, b) => b.w - a.w);
    const bins: { w: number; qty: Map<string, number> }[] = [];
    for (const u of units) {
      let bin = bins.find((b) => b.w + u.w <= limit);
      if (!bin) {
        bin = { w: 0, qty: new Map() };
        bins.push(bin);
      }
      bin.w += u.w;
      bin.qty.set(u.line.orderLineId, (bin.qty.get(u.line.orderLineId) ?? 0) + 1);
    }
    return bins.map((b, i) => ({
      shipmentId: `SHP-${orderId.slice(4)}-${i + 1}`,
      weightG: Math.round(b.w),
      lines: [...b.qty].map(([orderLineId, qty]) => ({ orderLineId, sku: lines.find((l) => l.orderLineId === orderLineId)!.sku, qty })),
    }));
  }

  // ── 결품 사가 (mock: order-orchestration 역할) ──────────
  /** 결품 보고로 BLOCKED 된 PICK 을 사가 지연 뒤 CANCEL_ITEM 으로 푼다(고객 사전 선택 "품절 상품만 취소"). */
  private readonly blockedSince = new Map<string, number>();
  private resolveShortages() {
    const mock = this.mock!;
    for (const taskId of mock.blockedForShortage()) {
      const since = this.blockedSince.get(taskId);
      if (since === undefined) this.blockedSince.set(taskId, this.time);
      else if (this.time - since >= this.params.shortageSagaSec) {
        this.blockedSince.delete(taskId);
        mock.orchestrationResolveShortages(taskId);
      }
    }
  }

  // ── 작업 배정 (mock: mfc-capacity 역할) ───────────────
  private dispatch() {
    const mock = this.mock!;
    const idle = this.workers.filter((w) => w.idle);
    if (idle.length === 0) return;
    const ready = mock
      .allTasks()
      .filter((t) => t.taskType === 'PICK' && t.state === 'READY')
      .sort((a, b) => a.createdAt.localeCompare(b.createdAt));
    for (const t of ready) {
      const w = idle.shift();
      if (!w) break;
      const v = mock.capacityAssign(t.taskId, w.id);
      this.packOwner.set(t.shipmentId!, w.id);
      w.give({ taskId: t.taskId, assignmentVersion: v });
    }
  }

  private async assignPack(shipmentId: string, workerId: string) {
    if (this.mode === 'mock') {
      const pack = this.mock!.allTasks().find((t) => t.taskType === 'PACK' && t.shipmentId === shipmentId);
      if (!pack || pack.state === 'CANCELLED') return null;
      const v = this.mock!.capacityAssign(pack.taskId, workerId);
      return { taskId: pack.taskId, assignmentVersion: v };
    }
    // 실서버: mfc-capacity 가 같은 작업자에게 PACK 을 배정할 때까지 작업 목록을 본다
    for (let i = 0; i < 120; i++) {
      const items = await this.port.listTasks(this.centerId, ['ASSIGNED']);
      const t = items.find((x) => x.taskType === 'PACK' && x.shipmentId === shipmentId && x.assignment.workerId === workerId);
      if (t) return { taskId: t.taskId, assignmentVersion: t.assignment.assignmentVersion };
      await this.workers.find((w) => w.id === workerId)!.wait(5);
    }
    return null;
  }

  // ── 출하대기·라이더 ─────────────────────────────────
  private onStaged(shipmentId: string, pkgs: Package[]) {
    this.shipRack.place(shipmentId, pkgs);
    this.stagedShipments.add(shipmentId);
    const orderId = this.shipmentOrder.get(shipmentId);
    if (orderId) {
      const all = this.orderShipments.get(orderId);
      if (all && [...all].every((s) => this.stagedShipments.has(s) || this.isCancelled(s))) this.metrics.markReady(orderId, this.time);
    }
  }

  /**
   * MOCK: 점원이 배차를 요청하면(패킹 시작 때 — fulfillment 0.4.11, 자동 요청 없음) 그때부터 라이더가 온다.
   * 라이더는 도착 시각이 지나고 출고가 출하대기(READY)일 때 들어와 인계한다 — 포장이 늦으면 그동안 기다린다(spawnRiders).
   */
  private onDispatchRequested(shipmentId: string) {
    if (this.mode !== 'mock' || this.pendingRiders.some((p) => p.shipmentIds.includes(shipmentId))) return;
    const bundled = this.bundledShipments.has(shipmentId);
    // 알뜰이면 아직 안 온 알뜰 라이더 묶음에 붙는다(최대 MOCK_BUNDLE.maxSize 건) — 가게에서 한 번에 픽업
    const join = bundled ? this.pendingRiders.find((p) => p.bundled && p.shipmentIds.length < MOCK_BUNDLE.maxSize) : undefined;
    if (join) {
      join.shipmentIds.push(shipmentId);
      return;
    }
    const delay = this.opsRng.range(this.params.riderArrivalMinSec, this.params.riderArrivalMaxSec);
    this.pendingRiders.push({ at: this.time + delay, shipmentIds: [shipmentId], bundled });
  }

  private isCancelled(shipmentId: string): boolean {
    return this.mock?.allShipments().find((s) => s.shipmentId === shipmentId)?.state === 'CANCELLED';
  }

  private spawnRiders() {
    for (let i = this.pendingRiders.length - 1; i >= 0; i--) {
      const p = this.pendingRiders[i];
      p.shipmentIds = p.shipmentIds.filter((s) => !this.isCancelled(s)); // 출고 취소 — 그 배차도 끝(MOCK)
      if (!p.shipmentIds.length) {
        this.pendingRiders.splice(i, 1);
        continue;
      }
      // 배차 요청 뒤 도착 + 묶음 전부 출하대기 — 포장이 늦으면 그동안 기다린다(묶음은 한 번에 픽업)
      if (this.time < p.at || !p.shipmentIds.every((s) => this.stagedShipments.has(s))) continue;
      this.pendingRiders.splice(i, 1);
      this.riderSeq += 1;
      const riderId = `R${String(this.riderSeq).padStart(3, '0')}`;
      const legs = p.shipmentIds.map((shipmentId) => ({ shipmentId, deliveryId: this.mock!.deliveryAssign(shipmentId, riderId), orderId: this.shipmentOrder.get(shipmentId) ?? '' }));
      if (legs.length > 1) this.log(`라이더 ${riderId} 알뜰 묶음 ${legs.length}건 배정 — ${legs.map((l, k) => `${k + 1}번째 ${l.orderId}`).join(' → ')}`);
      // 빈 주차 칸부터(전엔 순번 나머지 — 아직 안 떠난 라이더와 같은 칸에 겹쳤다, 사용자 2026-11-20 "자동차랑 오토바이 지들끼리 겹치고")
      const usedBays = new Set(this.riders.filter((x) => !x.done).map((x) => `${x.parking.x},${x.parking.z}`));
      const bays = this.layout.points.riderParking;
      const parking = bays.find((b, k) => k % 2 === 0 && !usedBays.has(`${b.x},${b.z}`)) ?? bays.find((b) => !usedBays.has(`${b.x},${b.z}`)) ?? bays[this.riderSeq % bays.length];
      const rider = new Rider(riderId, legs, parking, this.ctx, (shipmentId, orderId) => {
        this.handedShipments.add(shipmentId);
        const all = this.orderShipments.get(orderId);
        if (all && [...all].every((s) => this.handedShipments.has(s) || this.isCancelled(s))) this.metrics.markHandedOver(orderId, this.time);
      });
      this.riders.push(rider);
      void rider.run();
    }
  }

  // ── 입고·적치·보충 (mock) ────────────────────────────
  /** 입고 차량을 지금 부른다 (화면 버튼). */
  callTruck(): string | null {
    if (!this.mock) return null;
    const lines = this.planInbound();
    if (lines.length === 0) {
      this.log('입고 차량: 보충이 필요한 SKU 가 없어 출발하지 않음');
      return null;
    }
    this.truckSeq += 1;
    const trfId = `TRF-${String(this.truckSeq).padStart(4, '0')}`;
    for (const l of lines) this.inTransit.set(l.sku, (this.inTransit.get(l.sku) ?? 0) + l.qty);
    this.mock.inboundExpect(trfId, lines);
    const truck: Truck = { trfId, lines, state: 'APPROACHING', x: this.truckSpawnX(), unloaded: 0, scheduledAt: this.time };
    this.trucks.push(truck);
    this.mockTracks.set(trfId, { trfId, lines, truck: truck.state, ref: truck, received: false, onDock: new Map(), placed: new Map(), atMs: this.nowMs() });
    for (const k of [...this.mockTracks.keys()].slice(0, Math.max(0, this.mockTracks.size - INBOUND_TRACK.keep))) this.mockTracks.delete(k);
    this.log(`${trfId} 입고 차량 출발 — ${lines.length}품목 ${lines.reduce((a, l) => a + l.qty, 0)}개`);
    return trfId;
  }

  /**
   * 보충 필요량 (시뮬 규칙): 목표 = 칸 한도 × 2 (칸 1개분 + 보충재고 1개분), 보유 = 선반 + 보충재고 + 미적치 + 수송 중.
   * 실제 공급 계산은 SCM(replenishment) 의 S·IP·N 산식이다(flows/replenishment-transfer.md §1) — 여기서는 흉내만 낸다.
   */
  private planInbound(): { sku: string; qty: number }[] {
    const inv = this.mock!.inventory;
    const cand: { sku: string; qty: number; urgency: number }[] = [];
    for (const s of this.catalog) {
      const b = inv.get(s.sku)!;
      const have = b.shelf + b.reserve + b.unstowed + (this.inTransit.get(s.sku) ?? 0);
      const need = s.shelfCap * 2 - have;
      if (need < s.shelfCap * 0.5) continue;
      const qty = Math.ceil(need / s.caseQty) * s.caseQty;
      cand.push({ sku: s.sku, qty, urgency: need / s.shelfCap + s.weight * 5 });
    }
    cand.sort((a, b) => b.urgency - a.urgency);
    return cand.slice(0, this.params.inboundMaxLines).map(({ sku, qty }) => ({ sku, qty }));
  }

  /**
   * 입고 차량 줄(사용자 2026-11-24 "입고차량 2대면 2대가 앞 뒤로 나란히 있게 해줘"): 떠나는 차를 뺀 차들이 온 순서대로 앞뒤로 — 맨 앞은 차량문(dockX), 그 뒤는 차 한 대 길이 + 간격만큼 뒤(동쪽).
   * 떠나는 차는 화면에서 바깥 차로로 비켜 나간다(Agents Truck)
   */
  /** 새 차는 도로 끝(x 80), 앞에 오는 차가 있으면 그 차 뒤에서 출발(처음부터 겹치지 않게) */
  private truckSpawnX(): number {
    const last = this.trucks.filter((t) => t.state !== 'LEAVING' && t.state !== 'GONE').reduce((a, t) => Math.max(a, t.x), -Infinity);
    return Math.max(80, last + TRUCK_QUEUE_GAP);
  }

  private truckQueueX(dockX: number): Map<Truck, number> {
    const m = new Map<Truck, number>();
    this.trucks.filter((t) => t.state !== 'LEAVING' && t.state !== 'GONE').forEach((t, k) => m.set(t, dockX + k * TRUCK_QUEUE_GAP));
    return m;
  }

  /** 실서버 그림 입고 차량: 도로 → 입고 차량문(섬) → REAL_TRUCK.dockSec 뒤 떠남. 서버 수령과 무관한 그림 */
  private realTruckTick(dt: number) {
    const dockX = this.layout.points.truckDock.x;
    const queue = this.truckQueueX(dockX);
    for (const t of this.trucks) {
      if (t.state === 'APPROACHING') {
        const target = queue.get(t) ?? dockX;
        t.x = Math.max(target, t.x - 7 * dt);
        if (t.x <= dockX + 1e-6) {
          t.state = 'DOCKED';
          t.scheduledAt = this.time;
        }
      } else if (t.state === 'DOCKED' && !t.hold && this.time - t.scheduledAt >= REAL_TRUCK.dockSec) {
        t.state = 'LEAVING';
      } else if (t.state === 'LEAVING') {
        t.x += 7 * dt;
        if (t.x > 85) t.state = 'GONE';
      }
    }
    this.trucks = this.trucks.filter((t) => t.state !== 'GONE');
    // 회수품 반납(운영 시간 08~24시에만)
    if (this.time >= this.nextReturnAt) {
      const hour = (this.time / 3600) % 24;
      if (hour >= 8) this.callReturn();
      this.nextReturnAt = this.time + this.retRng.exp(RETURN_FLOW.mockEveryMin * 60);
    }
    // 끝난 회수품(선반에 적치)은 목록에서 뺀다
    for (let i = this.returnItems.length - 1; i >= 0; i--) if (this.returnItems[i].stage === 'DONE') this.returnItems.splice(i, 1);
  }

  private inboundTick(dt: number) {
    // 정기 차량
    if (this.time >= this.nextTruckAt) {
      this.callTruck();
      this.nextTruckAt = this.time + this.params.inboundIntervalHours * 3600;
    }
    // 차량 이동 (도로 → 입고 차량문). 여러 대면 앞뒤로 줄 서고 맨 앞 차만 댄다
    const dockX = this.layout.points.truckDock.x;
    const queue = this.truckQueueX(dockX);
    for (const t of this.trucks) {
      if (t.state === 'APPROACHING') {
        const target = queue.get(t) ?? dockX;
        t.x = Math.max(target, t.x - 7 * dt);
        if (t.x <= dockX + 1e-6) {
          t.state = 'DOCKED';
          this.metrics.inbound.trucksArrived += 1;
        }
      } else if (t.state === 'DONE') {
        t.state = 'LEAVING';
      } else if (t.state === 'LEAVING') {
        t.x += 7 * dt;
        if (t.x > 85) t.state = 'GONE';
      }
    }
    this.trucks = this.trucks.filter((t) => t.state !== 'GONE');
    // 보충 점검 (15초마다): 피킹 칸 C ≤ min 이고 보충재고가 있으면 MOV (IV-04)
    if (this.time - this.lastReplenishScan >= 15) {
      this.lastReplenishScan = this.time;
      const inv = this.mock!.inventory;
      for (const s of this.catalog) {
        const b = inv.get(s.sku)!;
        if (b.shelf <= s.minQty && b.reserve > 0) this.requestReplenish(s.sku, false);
      }
    }
    this.dispatchInbound();
  }

  private requestReplenish(sku: string, urgent: boolean) {
    if (!this.mock) return;
    const b = this.mock.inventory.get(sku);
    if (!b || b.reserve <= 0 || this.replenishActive.has(sku)) return;
    const q = this.replenishQueue.find((x) => x.sku === sku);
    if (q) {
      if (urgent && !q.urgent) {
        q.urgent = true;
        this.replenishQueue.splice(this.replenishQueue.indexOf(q), 1);
        this.replenishQueue.unshift(q);
      }
      return;
    }
    if (urgent) this.replenishQueue.unshift({ sku, urgent });
    else this.replenishQueue.push({ sku, urgent });
    const meta = this.skuMap.get(sku);
    this.onEvent({
      at: this.time,
      type: 'ReplenishmentMoveCreated',
      summary: `${urgent ? '긴급 ' : ''}MOV ${sku} ${meta?.reserveId} → ${meta?.location.code}`,
    });
  }

  /** 입고 작업 배정 우선순위: 하차·검수 → 긴급 보충 → 적치(냉동·냉장 먼저) → 일반 보충. [시뮬] */
  private dispatchInbound() {
    for (const w of this.inboundWorkers) {
      if (!w.idle) continue;
      const job = this.nextInboundJob(w.id);
      if (!job) return;
      w.give(job);
    }
  }

  private nextInboundJob(workerId: string): InboundJob | null {
    // 격리 이동은 정해진 담당(반입한 사람)에게 다른 어떤 새 작업보다 먼저(capacity 0.26.0)
    const qm = this.returnItems.find((it) => it.stage === 'DISPOSE' && !it.claimed && it.receivedBy === workerId);
    if (qm) {
      qm.claimed = true;
      return { kind: 'QUARANTINE_MOVE', item: qm };
    }
    const docked = this.trucks.find((t) => t.state === 'DOCKED' && !this.receiving.has(t.trfId));
    if (docked) {
      this.receiving.add(docked.trfId);
      return { kind: 'RECEIVE', truck: docked };
    }
    const takeReplenish = (urgentOnly: boolean): InboundJob | null => {
      const i = this.replenishQueue.findIndex((q) => !urgentOnly || q.urgent);
      if (i < 0) return null;
      const [q] = this.replenishQueue.splice(i, 1);
      this.replenishActive.add(q.sku);
      return { kind: 'REPLENISH', sku: q.sku, urgent: q.urgent };
    };
    // 회수품 반입(반납 도착 대기 한 건씩) [시뮬 순서]
    const waiting = this.returnItems.find((it) => it.stage === 'WAITING' && !it.claimed);
    if (waiting) {
      const items = this.returnItems.filter((it) => it.arrivalId === waiting.arrivalId && it.stage === 'WAITING');
      for (const it of items) it.claimed = true;
      return { kind: 'RETURN_RECEIVE', items };
    }
    const urgent = takeReplenish(true);
    if (urgent) return urgent;
    // 회수품 검수 — 반입한 사람 본인은 안 됨(SELF_APPROVAL)
    const toInspect = this.returnItems.find((it) => it.stage === 'RECEIVED' && !it.claimed && it.receivedBy !== workerId);
    if (toInspect) {
      const items = this.returnItems.filter((it) => it.receiptId === toInspect.receiptId && it.stage === 'RECEIVED');
      for (const it of items) it.claimed = true;
      return { kind: 'RETURN_INSPECT', items };
    }
    const resale = this.returnItems.find((it) => it.stage === 'RESALE' && !it.claimed);
    if (resale) {
      resale.claimed = true;
      return { kind: 'RETURN_PUTAWAY', item: resale };
    }
    const ready = this.dockItems.filter((it) => it.state === 'RECEIVED' && !this.claimed.has(it.id));
    if (ready.length) {
      const rank = { FROZEN: 0, CHILLED: 1, AMBIENT: 2 } as const;
      ready.sort((a, b) => rank[a.temp] - rank[b.temp]);
      const temp = ready[0].temp;
      const items = ready.filter((it) => it.temp === temp).slice(0, this.params.putawayCartLines);
      for (const it of items) this.claimed.add(it.id);
      return { kind: 'PUTAWAY', items };
    }
    return takeReplenish(false);
  }

  private placeOnDock(it: DockItem) {
    // 입고재고 자리(검수 전)에 — 냉장·냉동은 그 저온구역 오른쪽 팔레트 2개(실서버 RCV-C-01·RCV-F-01, 사용자 2026-11-21 "냉장냉동 보충재고랑 입고재고는 다 각각 냉장냉동 구역 안에"),
    // 상온은 입고창고 입고재고 줄(WR-19~24) — 입고재고(검수 전)와 보충재고를 자리로 구분(사용자 2026-11-21)
    {
      const spots = this.layout.reserves.filter((r) => r.role === 'RECEIVING' && r.temp === it.temp);
      const k = this.dockItems.filter((d) => d.temp === it.temp && d.stand).length;
      if (spots.length && k < spots.length * 4 * INBOUND_UNLOAD.palletLayers) {
        const rs = spots[k % spots.length];
        const j = Math.floor(k / spots.length) % 4; // 팔레트 하나에 2×2
        it.floorPos = { x: (rs.rect.x0 + rs.rect.x1) / 2 + (j % 2 ? 0.25 : -0.25), z: (rs.rect.z0 + rs.rect.z1) / 2 + (j < 2 ? -0.25 : 0.25) };
        it.stand = rs.stand;
        this.dockItems.push(it);
        return;
      }
    }
    const slot: DockSlot | undefined = this.layout.dockSlots.find((s) => !this.dockUsed.has(s.id));
    if (slot) {
      this.dockUsed.add(slot.id);
      it.slot = slot;
    } else {
      // 하차 칸이 다 차면 하차 칸 위로 쌓는다(높이는 화면이 같은 자리 상자 수로) — 전엔 1호점 패킹 구역 바닥 좌표에 놓음(사용자 2026-11-24 "입고 검수에 상자들 다 차면 위로 쌓아올려야지 그걸 왜 패킹구역에 갖다놔?")
      const slots = this.layout.dockSlots;
      const n = this.dockItems.filter((d) => !d.slot && !d.stand).length;
      it.floorPos = slots.length ? { ...slots[n % slots.length].pos } : { ...this.layout.points.truckDoor };
    }
    this.dockItems.push(it);
  }

  private releaseDock(it: DockItem) {
    if (it.slot) this.dockUsed.delete(it.slot.id);
    const i = this.dockItems.indexOf(it);
    if (i >= 0) this.dockItems.splice(i, 1);
    this.claimed.delete(it.id);
  }

  private onTruckReceived(t: Truck) {
    t.state = 'DONE';
    this.receiving.delete(t.trfId);
    this.metrics.inbound.trucksReceived += 1;
    for (const l of t.lines) this.inTransit.set(l.sku, Math.max(0, (this.inTransit.get(l.sku) ?? 0) - l.qty));
    const tr = this.mockTracks.get(t.trfId);
    if (tr) {
      tr.received = true;
      for (const l of t.lines) tr.onDock.set(l.sku, (tr.onDock.get(l.sku) ?? 0) + l.qty);
    }
  }

  /** MOCK 적치 한 번 — 입고 추적(놓인 칸·하차 칸 남은 양) */
  private onStowed(trfId: string, sku: string, loc: string, qty: number) {
    const tr = this.mockTracks.get(trfId);
    if (!tr || qty <= 0) return;
    tr.onDock.set(sku, Math.max(0, (tr.onDock.get(sku) ?? 0) - qty));
    const list = tr.placed.get(sku) ?? [];
    const at = list.find((p) => p.loc === loc);
    if (at) at.qty += qty;
    else list.push({ loc, qty });
    tr.placed.set(sku, list);
  }

  /** 회수품 반납을 지금 부른다(화면 버튼·정기). 상품은 MOCK 상품에서 고름(고객 반품·전달 실패 반납) */
  callReturn(): string | null {
    if (!this.mock) return null;
    this.returnSeq += 1;
    const arrivalId = `RTD-${String(this.returnSeq).padStart(4, '0')}`;
    const n = this.retRng.int(1, RETURN_FLOW.maxLines);
    const lines: { sku: string; qty: number }[] = [];
    for (let i = 0; i < n; i++) {
      const s = this.catalog[Math.floor(this.retRng.next() * this.catalog.length)];
      if (lines.some((l) => l.sku === s.sku)) continue;
      lines.push({ sku: s.sku, qty: this.retRng.int(1, RETURN_FLOW.maxQty) });
    }
    const drop = { ...this.layout.geo.returnIntake };
    const base = this.returnItems.filter((it) => it.stage !== 'QUARANTINED' && it.stage !== 'DONE').length;
    const items: ReturnItem[] = lines.map((l, i) => ({
      id: `${arrivalId}-${i + 1}`,
      arrivalId,
      sku: l.sku,
      qty: l.qty,
      temp: this.skuMap.get(l.sku)!.temp,
      stage: 'ARRIVING',
      pos: returnSlot(drop, base + i),
    }));
    this.returnItems.push(...items);
    this.riderSeq += 1;
    const riderId = `R${String(this.riderSeq).padStart(3, '0')}`;
    const usedBays = new Set(this.riders.filter((x) => !x.done).map((x) => `${x.parking.x},${x.parking.z}`));
    const bays = this.layout.points.riderParking;
    const parking = bays.find((b) => !usedBays.has(`${b.x},${b.z}`)) ?? bays[this.riderSeq % bays.length];
    const rider = new ReturnRider(riderId, parking, { ...this.ctx, rng: this.retRng }, { x: drop.x, z: drop.z + 0.6 }, () => {
      this.mock!.returnDelivered(arrivalId, this.retRng.next() < 0.7 ? 'CLAIM_RETURN' : 'FAILED_DELIVERY_RETURN', lines);
      for (const it of items) it.stage = 'WAITING';
    });
    this.riders.push(rider);
    void rider.run();
    this.log(`회수품 반납 ${arrivalId} — 라이더 ${riderId}, ${lines.length}품목`);
    return arrivalId;
  }

  /** 격리 구역 안 다음 자리(온도대별) — 서 있을 점은 구역 가운데 */
  private quarantineSpot(temp: 'AMBIENT' | 'CHILLED' | 'FROZEN') {
    const q = QUARANTINE_OF[temp];
    const z = this.layout.zones.find((x) => x.id === q.zoneId)!;
    const k = this.quarantineCount[q.zoneId] ?? 0;
    this.quarantineCount[q.zoneId] = k + 1;
    return { stand: { x: (z.rect.x0 + z.rect.x1) / 2, z: (z.rect.z0 + z.rect.z1) / 2 }, slot: quarantineSlot(z.rect, k) };
  }

  inboundBoard() {
    const st = (s: ReturnItem['stage'][]) => this.returnItems.filter((it) => s.includes(it.stage)).length;
    return {
      returns: {
        waiting: st(['ARRIVING', 'WAITING']),
        inspecting: st(['RECEIVED']),
        toShelf: st(['RESALE']),
        toQuarantine: st(['DISPOSE', 'CARRIED']),
        quarantined: st(['QUARANTINED']),
      },
      putawayLines: this.dockItems.filter((d) => d.state !== 'TAKEN').length,
      replenishQueued: this.replenishQueue.length,
      replenishActive: this.replenishActive.size,
      trucks: this.trucks.filter((t) => t.state !== 'LEAVING').length,
      nextTruckAt: this.nextTruckAt,
    };
  }

  // ── 기록 ───────────────────────────────────────────
  private onEvent(e: DomainEventRecord) {
    this.push(this.events, e);
  }
  log(msg: string) {
    this.push(this.logs, { at: this.time, msg });
  }
  private push<T>(arr: T[], v: T) {
    arr.push(v);
    if (arr.length > RING) arr.splice(0, arr.length - RING);
  }

  /** 작업 상태별 개수 (mock: 원장 투영) */
  /**
   * 선반이 아닌 백엔드 위치(패킹대·패킹 대기·출하대기·입고·회수 자리) → 바닥 좌표. 선반 칸·평면에 없는 위치는 null.
   * 대응은 locationCodes.ts(백엔드 mfc_layout.py) 그대로.
   */
  backendPoint(code: string): { x: number; z: number } | null {
    const simCode = this.codes.toSim(code);
    if (!simCode) return null;
    const P = this.layout.points;
    const st = this.layout.stations.find((x) => x.id === simCode);
    if (st) return st.table;
    if (simCode === SIM_POINT.packQueue) return P.packQueue;
    if (simCode === SIM_POINT.packQueueFrozen) return { x: P.packQueue.x, z: P.packQueue.z + 0.9 };
    if (simCode === SIM_POINT.cartDepot) return P.cartDepot;
    if (simCode === SIM_POINT.receiving) return P.truckDoor;
    if (simCode === SIM_POINT.returnIntake) return { ...this.layout.geo.returnIntake };
    const rs = this.reserveMap.get(simCode);
    if (rs?.role === 'RECEIVING') {
      // 저온 입고칸(RCV-C-01·RCV-F-01) = 입고재고 팔레트 2개 — 둘 사이 가운데에 쌓아 그린다
      const all = this.layout.reserves.filter((r) => r.role === 'RECEIVING' && r.temp === rs.temp);
      const x0 = Math.min(...all.map((r) => r.rect.x0)), x1 = Math.max(...all.map((r) => r.rect.x1));
      const z0 = Math.min(...all.map((r) => r.rect.z0)), z1 = Math.max(...all.map((r) => r.rect.z1));
      return { x: (x0 + x1) / 2, z: (z0 + z1) / 2 };
    }
    if (rs) return { x: (rs.rect.x0 + rs.rect.x1) / 2, z: (rs.rect.z0 + rs.rect.z1) / 2 };
    // 격리 구역 칸(QRT-A/C/F-01) → 그 격리 구역 가운데(격리 이동·격리 재고)
    const qz = this.layout.zones.find((z) => z.id === simCode && z.kind === 'QUARANTINE');
    if (qz) return { x: (qz.rect.x0 + qz.rect.x1) / 2, z: (qz.rect.z0 + qz.rect.z1) / 2 };
    const rack = /^SHIP-RACK-(\d+)$/.exec(simCode);
    if (rack) {
      const slot = this.layout.shippingSlots.find((x) => x.rackIndex === Number(rack[1]) - 1);
      if (slot) return { x: slot.pos.x, z: slot.pos.z };
    }
    return null;
  }

  /** 백엔드 보충재고 칸(`{A|C|F}-R1-NN-1-01`) → 평면 팔레트 자리. 아니면 null */
  backendReserve(code: string): ReserveSpot | null {
    const sim = this.codes.toSim(code);
    return sim ? (this.reserveMap.get(sim) ?? null) : null;
  }

  /** 평면 팔레트 자리 → 백엔드 보충재고 칸 코드 */
  reserveCode(spot: ReserveSpot): string | null {
    return this.codes.toBackend(spot.id) ?? null;
  }

  /** 백엔드 위치 코드 → 평면의 선반 칸 (실서버 관찰 표시용). 평면에 없는 위치면 null */
  backendLocation(code: string): Location | null {
    const sim = this.codes.toSim(code);
    return sim ? (this.locByCode.get(sim) ?? null) : null;
  }

  taskBoard(): Record<string, number> {
    const out: Record<string, number> = {};
    for (const t of this.mock?.allTasks() ?? []) {
      const k = `${t.taskType}:${t.state}`;
      out[k] = (out[k] ?? 0) + 1;
    }
    return out;
  }

  shipmentsWaitingRider(): number {
    return this.pendingRiders.length;
  }
}

const KNOWN_VIRTUAL_KEY = 'pmart-sim-virtual-operators';

/** sessionStorage 에서(없거나 막히면 빈 것) — 운영자 ID → 가상 작업자 계정 */
function loadKnownVirtual(): Map<string, string> {
  try {
    const raw = typeof sessionStorage === 'undefined' ? null : sessionStorage.getItem(KNOWN_VIRTUAL_KEY);
    const obj = raw ? (JSON.parse(raw) as Record<string, string>) : {};
    return new Map(Object.entries(obj).filter(([, v]) => typeof v === 'string'));
  } catch {
    return new Map();
  }
}

function saveKnownVirtual(m: Map<string, string>) {
  try {
    if (typeof sessionStorage !== 'undefined') sessionStorage.setItem(KNOWN_VIRTUAL_KEY, JSON.stringify(Object.fromEntries(m)));
  } catch {
    /* 저장 못 해도 이 화면에서는 그대로 */
  }
}
