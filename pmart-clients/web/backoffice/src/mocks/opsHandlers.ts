// ⚠ 화면 개발·시험용 목 — 고객센터·라이더 운영(백엔드 요청 2026-11-15 cs-rider-menus). 실제 서버 동작이 아니다.
// 계약: order 0.3.0 lookups, case 0.3.0 rider-complaints, claim 0.1.0, rider 0.3.0 restrictions·reviews, dispatch 0.3.1, execution 0.3.2.
// 역할은 지금 계약 설명 그대로 흉내 낸다(PC 5 PR #17 — BOD-1~6 반영): RIDER_OPS 는 계정 제한·검토·배차 조회/취소·실패 결정, CS_AGENT 는 배차 조회·실패 결정(취소는 403).
// 응답 모양은 생성 타입을 따른다. 계약에 없는 필드는 넣지 않는다.
import { http, HttpResponse } from 'msw';

import { API_BASE, BFF_BASE } from '../api/client';
import type { components as CaseC } from '../api/generated/case';
import type { components as ClaimC } from '../api/generated/claim';
import type { components as DispatchC } from '../api/generated/delivery-dispatch';
import type { components as ExecutionC } from '../api/generated/delivery-execution';
import type { components as OrderC } from '../api/generated/order';
import type { components as RiderC } from '../api/generated/rider';
import { expectedVersion, idempotent, imageKindOf, keyOf, multipartOf, operator, problem, unauthorized } from './support';
import { MOCK_EMPLOYEE_LABELS } from './hrLabelHandlers';
import { mockCustomerOfOrder } from './customerHandlers';

/** bff 0.17.0 직원 표시(이름 · 사번) — 목 직원 표시와 같은 값, 모르는 직원이면 null */
const operatorLabel = (id: string | null | undefined) => {
  const l = id ? MOCK_EMPLOYEE_LABELS[id] : undefined;
  return id && l ? { operatorId: id, name: l.name, employeeNo: l.employeeNo } : null;
};

type StaffOrder = OrderC['schemas']['StaffOrderDetail'];
type Issue = OrderC['schemas']['FulfillmentIssue'];
type Complaint = CaseC['schemas']['RiderComplaint'];
type Claim = ClaimC['schemas']['Claim'];
type Refund = ClaimC['schemas']['Refund'];
type DispatchView = DispatchC['schemas']['Delivery'];
type Execution = ExecutionC['schemas']['DeliveryExecution'];
type RestrictionRecord = RiderC['schemas']['RiderRestrictionRecord'];
type Restriction = RiderC['schemas']['AccountRestriction'];
type Review = RiderC['schemas']['RestrictionReview'];

const HOUR = 3_600_000;
const ago = (hours: number) => new Date(Date.now() - hours * HOUR).toISOString();

/** 목 화면 주문번호(8자리, ADR-0070) — 다른 목(실시간 배송 등)과 따로 정한 값 */
const ORDER_NUMBERS: Readonly<Record<string, string>> = { 'ORD-MOCK-1001': '74939001', 'ORD-MOCK-1002': '74939002', 'ORD-MOCK-1003': '74939003', 'ORD-MOCK-1005': '74939005', 'ORD-MOCK-1007': '74939007' };

function order(orderId: string, status: StaffOrder['status'], confirmedAt: string, phone: string): StaffOrder {
  return {
    orderId,
    orderNumber: ORDER_NUMBERS[orderId] ?? null,
    status,
    confirmedAt,
    customerId: `CUS-${orderId.slice(-4)}`,
    mfcId: 'MFC-BSN-01',
    deliveryMode: 'SINGLE',
    arrivalWindow: { date: confirmedAt.slice(0, 10), start: '14:00', end: '15:00' },
    plannedShipments: 1,
    outOfStockPreference: 'CANCEL_OOS_ONLY',
    version: 3,
    weightG: 1800,
    deliveryNote: '문 앞에 두세요',
    amounts: {
      itemAmount: 12000,
      deliveryTip: 3000,
      deliveryTipBase: 3000,
      deliveryTipReason: 'STANDARD',
      firstPurchaseApplied: false,
      bagFee: 100,
      totalAmount: 15100,
      approvedAmount: 15100,
    },
    payment: { paymentAttemptId: `PAY-${orderId}`, pgTransactionId: `PG-${orderId}` },
    lines: [
      { orderLineId: `${orderId}-L1`, sku: 'E-00000001', productName: '사과 1.5kg', originalQty: 1, cancelledBeforeShipQty: 0, handedOverQty: 1, deliveredQty: 1, returnedQty: 0, unitPrice: 12000, lineAmount: 12000 },
    ],
    fulfillmentIssues: [],
    // 목 원장은 원문을 둔다 — 상세 응답은 maskedDetail() 로 가리고(0.4.0·0.5.0), 원문은 POST …/pii-reveals 로만 준다.
    shippingAddressMasked: false,
    shippingAddress: {
      receiverName: '김고객',
      receiverPhone: phone,
      roadAddress: '부산 수영구 광안로 1',
      detailAddress: '101동 1001호',
      postalCode: '48300',
      entranceMethod: 'PASSWORD',
      entranceNote: '#1234',
      capturedAt: confirmedAt,
    },
  };
}

const maskPhone = (p: string | undefined) => (p && p.length >= 8 ? `${p.slice(0, 3)}-****-${p.slice(-4)}` : null);
/** 이름 첫·끝 글자만(홍*동) */
const maskName = (n: string | undefined) => (n === undefined ? undefined : n.length <= 1 ? '*' : `${n[0]}${'*'.repeat(Math.max(1, n.length - 2))}${n.length > 2 ? n[n.length - 1] : ''}`);

type PiiField = OrderC['schemas']['StaffPiiField'];
const PII_FIELDS: readonly PiiField[] = ['NAME', 'PHONE', 'ADDRESS', 'ENTRANCE'];

/** order 0.4.0·0.5.0 직원 상세: 이름·연락처·상세주소·출입 메모·핀·배송 요청사항을 가린다. `open` 에 든 항목만 원문 */
function maskedAddress(o: StaffOrder, open: readonly PiiField[] = []): OrderC['schemas']['ShippingAddress'] {
  const a = o.shippingAddress;
  if (!a) return null;
  const has = (f: PiiField) => open.includes(f);
  const name = has('NAME') ? a.receiverName : maskName(a.receiverName ?? undefined);
  const phone = has('PHONE') ? a.receiverPhone : maskPhone(a.receiverPhone ?? undefined);
  return {
    ...a,
    ...(name !== undefined ? { receiverName: name } : {}),
    ...(phone ? { receiverPhone: phone } : {}),
    detailAddress: has('ADDRESS') ? (a.detailAddress ?? '') : '***',
    geo: has('ADDRESS') ? (a.geo ?? null) : null,
    entranceNote: has('ENTRANCE') ? (a.entranceNote ?? null) : null,
  };
}

function maskedDetail(o: StaffOrder): StaffOrder {
  return {
    ...o,
    shippingAddress: maskedAddress(o),
    shippingAddressMasked: true,
    deliveryNote: null,
    ...(o.deliveryNote ? { deliveryNoteMasked: true } : {}),
  };
}

/** 목 배송 번호 — DLV-MOCK-4 는 null("번호 없음" 대체 표시 확인용) */
const DELIVERY_SEQ: Readonly<Record<string, number>> = { 'DLV-MOCK-1': 1, 'DLV-MOCK-2': 1, 'DLV-MOCK-3': 1, 'DLV-MOCK-7': 1 };

function execution(deliveryId: string, orderId: string, state: ExecutionC['schemas']['ExecutionState'], riderId: string | undefined): Execution {
  const orderNumber = ORDER_NUMBERS[orderId] ?? null;
  return {
    deliveryId,
    orderId,
    orderNumber,
    deliveryNumber: orderNumber && DELIVERY_SEQ[deliveryId] ? `D${orderNumber}${DELIVERY_SEQ[deliveryId] > 1 ? `-${DELIVERY_SEQ[deliveryId]}` : ''}` : null, // ADR-0085
    mfcId: 'MFC-BSN-01',
    type: 'FORWARD',
    state,
    ...(riderId ? { riderId, assignedAt: ago(2) } : {}),
    version: 4,
    history: [{ state: 'ASSIGNED', actor: 'SYSTEM_EVENT', occurredAt: ago(2) }],
    incidents: [],
  };
}

function dispatch(deliveryId: string, orderId: string, state: DispatchC['schemas']['DispatchState'], riderId: string | undefined): DispatchView {
  return {
    deliveryId,
    orderId,
    mfcId: 'MFC-BSN-01',
    type: 'FORWARD',
    state,
    version: 2,
    ...(riderId
      ? { assignment: { riderId, assignedAt: ago(2), state: state === 'PICKED_UP' ? 'PICKED_UP' : 'ASSIGNED', ...(state === 'PICKED_UP' ? { pickedUpAt: ago(1) } : {}) } }
      : {}),
    attempts: [{ attemptId: `ATT-${deliveryId}`, state: riderId ? 'ASSIGNED' : 'SEARCHING', trigger: 'STORE_STAFF', startedAt: ago(2) }],
  };
}

/** execution 0.6.0 도움요청 대화 메시지 */
interface HelpMessageMock {
  messageId: string;
  seq: number;
  senderType: 'RIDER' | 'SUPPORT';
  senderId: string | null;
  body: string | null;
  photoRefs: string[];
  createdAt: string;
  masked?: boolean;
  maskedAt?: string | null;
  maskedBy?: string | null;
  maskReason?: string | null;
}

interface OpsState {
  seq: number;
  orders: StaffOrder[];
  executions: Map<string, Execution>;
  dispatches: Map<string, DispatchView>;
  complaints: Complaint[];
  claims: Claim[];
  refunds: Map<string, Refund[]>;
  riders: Map<string, { version: number; current: Restriction; history: RestrictionRecord[] }>;
  reviews: Review[];
  /** 배차 취소 짝 조회: requestId → 처리 결과(다음 조회부터 확정으로 보인다) */
  cancellations: Map<string, { deliveryId: string; outcome: 'CANCELLED_BEFORE_PICKUP' | 'REJECTED_PICKED_UP'; polled: boolean }>;
  helpMessages: HelpMessageMock[];
  helpState: 'OPEN' | 'IN_PROGRESS' | 'RESOLVED';
  /** order 0.6.0 이행 확인 필요(처리 대기 메뉴) */
  issues: Issue[];
  /** orchestration 0.2.0 멈춘 사가(bff pending-work 의 STUCK_SAGA) — resolved 면 목록에서 빠진다 */
  sagas: Array<{ sagaId: string; orderId: string; sagaType: string; state: string; step: string; reasonCode: string; reasonMessage: string; since: string; requeryable: boolean; resolved: boolean }>;
  /** bff 0.4.0 MFC 중지 실패·인계 거절(처리 대기 RETRY). retry = 다시 시도했을 때 결과(목) */
  mfcPending: Array<{ kind: 'MFC_STOP_FAILED' | 'MFC_HANDOVER_REJECTED'; refId: string; orderId: string; mfcId: string; state: string; reasonCode: string; reasonMessage: string; since: string; retry: 'APPLIED' | 'REJECTED'; done: boolean; lastRetry: { operatorId: string | null; reason: string | null; retriedAt: string } | null }>;
  /** claim 0.17.0 직원이 올린 교환 증빙 사진(photoId → 올린 직원). 클레임에 붙기 전에는 올린 사람만 쓸 수 있다 */
  evidenceUploads: Map<string, string>;
  /** bff 명령 결과(짝 조회) */
  bffResults: Map<string, { requestId: string; status: 'APPLIED'; occurredAt: string }>;
}

/** 시연용 배송의 생긴 시각 — 목록이 순번으로 만드는 시각 대신 이력과 맞춘다 */
const DEMO_CREATED: Readonly<Record<string, string>> = { 'DLV-MOCK-7': ago(2.7) };

/** 시연용(2026-11-25): 주문부터 전달 완료까지 이력이 다 찬 배송 — 주문 74939007 */
function completedDemo(): { execution: Execution; dispatch: DispatchView } {
  const e = execution('DLV-MOCK-7', 'ORD-MOCK-1007', 'COMPLETED', 'RID-MOCK-1');
  e.assignedAt = ago(2.6);
  e.completedAt = ago(2);
  e.history = [
    { state: 'ASSIGNED', actor: 'SYSTEM_EVENT', occurredAt: ago(2.6) },
    { state: 'ARRIVED_AT_STORE', actor: 'RIDER', occurredAt: ago(2.4) },
    { state: 'PICKED_UP', actor: 'RIDER', occurredAt: ago(2.3) },
    { state: 'ARRIVED_AT_CUSTOMER', actor: 'RIDER', occurredAt: ago(2.05) },
    { state: 'COMPLETED', actor: 'RIDER', occurredAt: ago(2) },
  ];
  const d = dispatch('DLV-MOCK-7', 'ORD-MOCK-1007', 'CLOSED', 'RID-MOCK-1');
  d.assignment = { riderId: 'RID-MOCK-1', assignedAt: ago(2.6), state: 'PICKED_UP', pickedUpAt: ago(2.3) };
  d.attempts = [{ attemptId: 'ATT-DLV-MOCK-7', state: 'ASSIGNED', trigger: 'AUTO', startedAt: ago(2.7) }];
  return { execution: e, dispatch: d };
}

function seed(): OpsState {
  const demo = completedDemo();
  const failed = execution('DLV-MOCK-2', 'ORD-MOCK-1002', 'FAILURE_REPORTED', 'RID-MOCK-2');
  failed.failure = { reason: 'CUSTOMER_UNREACHABLE', detail: '세 번 전화했지만 받지 않았어요.', goodsLocation: 'WITH_RIDER', contactAttempts: 3, reportedAt: ago(1) };
  return {
    seq: 100,
    sagas: [
      { sagaId: 'SAGA-MOCK-1', orderId: 'ORD-MOCK-1001', sagaType: 'S1_CHECKOUT', state: 'ESCALATED', step: 'AWAIT_PAYMENT_RESULT', reasonCode: 'PAYMENT_UNKNOWN', reasonMessage: 'PG 승인 결과를 모름 — 결제 결과 다시 확인 필요', since: ago(2), requeryable: true, resolved: false },
      { sagaId: 'SAGA-MOCK-2', orderId: 'ORD-MOCK-1003', sagaType: 'S2_FULFILLMENT', state: 'ESCALATED', step: 'REQUEST_FULFILLMENT', reasonCode: 'INSUFFICIENT_STOCK', reasonMessage: 'MFC 예약 거절 — 밖에서 처리한 뒤 완료 표시', since: ago(6), requeryable: false, resolved: false },
    ],
    bffResults: new Map(),
    mfcPending: [
      { kind: 'MFC_STOP_FAILED', refId: 'STOP-MOCK-1', orderId: 'ORD-MOCK-1002', mfcId: 'MFC-BSN-01', state: 'PENDING', reasonCode: 'INVALID_STATE', reasonMessage: '예약 상태가 바뀜(이미 인계) — 중지 확인 못 함', since: ago(4), retry: 'APPLIED', done: false, lastRetry: null },
      { kind: 'MFC_HANDOVER_REJECTED', refId: 'HO-MOCK-1', orderId: 'ORD-MOCK-1001', mfcId: 'MFC-BSN-01', state: 'REJECTED', reasonCode: 'RECORD_MISMATCH', reasonMessage: '재고와 인계 수량이 다름', since: ago(8), retry: 'REJECTED', done: false, lastRetry: { operatorId: 'op-admin-1', reason: '실물 확인 전 재시도', retriedAt: ago(2) } },
    ],
    issues: [
      { issueId: 'FI-MOCK-1', orderId: 'ORD-MOCK-1003', mfcId: 'MFC-BSN-01', sku: 'E-00000001', lotId: 'LOT-MOCK-7', blockedQty: 1, reason: 'QUALITY_HOLD', state: 'OPEN', blockedAt: ago(3), reservationId: 'RSV-MOCK-1', note: null, acknowledgedBy: null, acknowledgedAt: null, resolvedAt: null },
      { issueId: 'FI-MOCK-2', orderId: 'ORD-MOCK-1001', mfcId: 'MFC-SEL-01', sku: 'E-00000002', lotId: null, blockedQty: 2, reason: 'COUNT_LOSS', state: 'OPEN', blockedAt: ago(5), reservationId: 'RSV-MOCK-2', note: null, acknowledgedBy: null, acknowledgedAt: null, resolvedAt: null },
      { issueId: 'FI-MOCK-3', orderId: 'ORD-MOCK-1002', mfcId: 'MFC-BSN-01', sku: 'E-00000003', lotId: 'LOT-MOCK-8', blockedQty: 1, reason: 'SHORT', state: 'ACKNOWLEDGED', blockedAt: ago(30), reservationId: 'RSV-MOCK-3', note: '고객센터 연락 완료', acknowledgedBy: 'OP-admin-1', acknowledgedAt: ago(28), resolvedAt: null },
    ],
    orders: [
      order('ORD-MOCK-1001', 'IN_DELIVERY', ago(1), '01012345678'),
      order('ORD-MOCK-1002', 'IN_DELIVERY', ago(26), '01055556666'),
      order('ORD-MOCK-1003', 'PREPARING', ago(72), '01012345678'),
      // 교환 목(CLM-MOCK-EX)용 — 둘째 줄은 1+1 우유(4개 = 유상 2 + 무료 2 → 묶음 2개 단위, claim 0.18.0 부분 승인 묶음 검사)
      ((o: StaffOrder): StaffOrder => ({
        ...o,
        lines: [
          ...o.lines,
          { orderLineId: 'ORD-MOCK-1007-L2', sku: 'E-00000002', productName: '우유 900ml', originalQty: 4, paidQuantity: 2, freeQuantity: 2, offerPromotionId: 'PRM-MOCK-1P1', cancelledBeforeShipQty: 0, handedOverQty: 4, deliveredQty: 4, returnedQty: 0, unitPrice: 2500, lineAmount: 5000 },
        ],
      }))(order('ORD-MOCK-1007', 'COMPLETED', ago(3), '01023456789')),
      { ...order('ORD-MOCK-1005', 'CONFIRMED', ago(0.5), '01077778888'), lines: [{ orderLineId: 'ORD-MOCK-1005-L1', sku: 'E-00000001', productName: '사과 1.5kg', originalQty: 2, cancelledBeforeShipQty: 0, unfulfilledQty: 2, handedOverQty: 0, deliveredQty: 0, returnedQty: 0, unitPrice: 6000, lineAmount: 12000 }] },
    ],
    executions: new Map([
      ['DLV-MOCK-1', execution('DLV-MOCK-1', 'ORD-MOCK-1001', 'PICKED_UP', 'RID-MOCK-1')],
      ['DLV-MOCK-2', failed],
      ['DLV-MOCK-3', execution('DLV-MOCK-3', 'ORD-MOCK-1003', 'ASSIGNED', 'RID-MOCK-1')],
      ['DLV-MOCK-4', execution('DLV-MOCK-4', 'ORD-MOCK-1003', 'UNASSIGNED', undefined)],
      ['DLV-MOCK-7', demo.execution],
    ]),
    dispatches: new Map([
      ['DLV-MOCK-1', dispatch('DLV-MOCK-1', 'ORD-MOCK-1001', 'PICKED_UP', 'RID-MOCK-1')],
      ['DLV-MOCK-2', dispatch('DLV-MOCK-2', 'ORD-MOCK-1002', 'PICKED_UP', 'RID-MOCK-2')],
      ['DLV-MOCK-3', dispatch('DLV-MOCK-3', 'ORD-MOCK-1003', 'ASSIGNED', 'RID-MOCK-1')],
      ['DLV-MOCK-4', dispatch('DLV-MOCK-4', 'ORD-MOCK-1003', 'DISPATCHING', undefined)],
      ['DLV-MOCK-7', demo.dispatch],
    ]),
    complaints: [
      { complaintId: 'RCP-MOCK-2', complaintType: 'MISDELIVERY', deliveryId: 'DLV-MOCK-21', riderId: 'RID-MOCK-2', recordedAt: ago(20), recordedBy: 'op-cs-1', source: 'CS_AGENT', note: '옆집에 두고 감' },
      { complaintId: 'RCP-MOCK-1', complaintType: 'MISDELIVERY', deliveryId: 'DLV-MOCK-20', riderId: 'RID-MOCK-2', recordedAt: ago(48), recordedBy: 'op-cs-1', source: 'CS_AGENT', note: null },
    ],
    claims: [
      {
        claimId: 'CLM-MOCK-1',
        claimSeq: 1, // claim 0.10.0 CL-4
        orderId: 'ORD-MOCK-1002',
        type: 'CANCEL',
        state: 'CLOSED',
        reason: 'CHANGE_OF_MIND',
        openedAt: ago(25),
        decidedAt: ago(25),
        closedAt: ago(24),
        version: 4,
        lines: [{ claimLineId: 'CL-1', sku: 'E-00000001', productName: '사과 1.5kg', optionLabel: null, imageUrl: null, requestedQty: 1, approvedQty: 1, decision: 'APPROVED', refundAmount: 15100 }],
      },
      {
        claimId: 'CLM-MOCK-2',
        orderId: 'ORD-MOCK-1003',
        type: 'CANCEL',
        state: 'STOP_PENDING',
        openedAt: ago(2),
        version: 1,
        lines: [{ claimLineId: 'CL-2', sku: 'E-00000001', requestedQty: 1, decision: 'PENDING' }],
      },
      // claim 0.2.0 반품 — 회수 두 번 실패(상담원 재연락)
      {
        claimId: 'CLM-MOCK-RF',
        orderId: 'ORD-MOCK-1002',
        type: 'RETURN',
        state: 'RECOVERY_FAILED',
        channel: 'CS',
        reason: 'CHANGE_OF_MIND',
        openedAt: ago(20),
        version: 5,
        feePayment: { amount: 9000, orderName: '반품 회수비', state: 'PAID', paidAt: ago(19), paymentAttemptId: 'PAY-RET-1' },
        fees: { returnPickupFee: 9000 },
        returnDeadlineAt: ago(-148),
        pickup: { addressFixedToOrder: true, state: 'FAILED', attempts: 2, failedAttempts: 2, countedFailures: 2, retryAllowed: true, deliveryId: 'DLV-MOCK-RET-2', feeRefundOnCancel: 'AGENT_CHOOSES' },
        lines: [{ claimLineId: 'CL-RF-1', orderLineId: 'ORD-MOCK-1002-L1', sku: 'E-00000001', requestedQty: 1, decision: 'APPROVED', pickedUpQty: 0 }],
      },
      // claim 0.17.0 교환(ADR-0087) — 고객 앱 접수, 냉장·냉동 품목이라 상담원 승인 대기. 증빙 사진 2장(CEP-MOCK-GONE 은 못 보는 사진 — "불러오지 못함")
      {
        claimId: 'CLM-MOCK-EX',
        claimSeq: 1,
        orderId: 'ORD-MOCK-1007',
        type: 'EXCHANGE',
        state: 'UNDER_REVIEW',
        channel: 'CUSTOMER_APP',
        reason: 'DAMAGED_IN_DELIVERY',
        reasonDetail: '상자가 젖어 있고 사과가 물러졌어요',
        openedAt: ago(1),
        version: 2,
        evidenceRefs: ['CEP-MOCK-1', 'CEP-MOCK-GONE'],
        reshipment: { approvalRequired: true, pickupNote: '문 앞에 내놓을게요', redeliveryNote: '벨은 누르지 말아 주세요' },
        lines: [
          { claimLineId: 'CL-EX-1', orderLineId: 'ORD-MOCK-1007-L1', sku: 'E-00000001', productName: '사과 1.5kg', optionLabel: null, imageUrl: null, requestedQty: 1, decision: 'PENDING' },
          // claim 0.18.0 부분 승인 목 — 1+1 줄(묶음 2개 단위)
          { claimLineId: 'CL-EX-2', orderLineId: 'ORD-MOCK-1007-L2', sku: 'E-00000002', productName: '우유 900ml', optionLabel: null, imageUrl: null, requestedQty: 4, decision: 'PENDING' },
        ],
      },
    ],
    refunds: new Map([
      ['CLM-MOCK-1', [{ refundIntentId: 'RF-MOCK-1', claimId: 'CLM-MOCK-1', amount: 15100, state: 'COMPLETED', pgResult: 'SUCCESS', requestedAt: ago(25), completedAt: ago(24) }]],
      ['CLM-MOCK-2', [{ refundIntentId: 'RF-MOCK-2', claimId: 'CLM-MOCK-2', amount: 15100, state: 'PENDING_EXECUTION', requestedAt: ago(2) }]],
    ]),
    riders: new Map([
      ['RID-MOCK-1', { version: 1, current: 'NORMAL', history: [] }],
      [
        'RID-MOCK-2',
        {
          version: 3,
          current: 'NORMAL',
          history: [
            { riderId: 'RID-MOCK-2', previous: 'DISPATCH_RESTRICTED', restriction: 'NORMAL', reason: '소명 확인 — 제한 풀기', changedAt: ago(240), changedBy: 'op-admin-1', version: 3 },
            { riderId: 'RID-MOCK-2', previous: 'NORMAL', restriction: 'DISPATCH_RESTRICTED', reason: '오배송 반복', changedAt: ago(300), changedBy: 'op-admin-1', version: 2 },
          ],
        },
      ],
    ]),
    reviews: [
      {
        reviewId: 'REV-MOCK-1',
        riderId: 'RID-MOCK-2',
        complaintType: 'MISDELIVERY',
        state: 'OPEN',
        openedAt: ago(20),
        complaints: [
          { complaintId: 'RCP-MOCK-0', deliveryId: 'DLV-MOCK-19', recordedAt: ago(100) },
          { complaintId: 'RCP-MOCK-1', deliveryId: 'DLV-MOCK-20', recordedAt: ago(48) },
          { complaintId: 'RCP-MOCK-2', deliveryId: 'DLV-MOCK-21', recordedAt: ago(20) },
        ],
      },
    ],
    cancellations: new Map(),
    evidenceUploads: new Map(),
    /** execution 0.6.0 도움요청 대화(DLV-MOCK-1:HLP-MOCK-1) — seq 오름차순 */
    helpMessages: [
      { messageId: 'HMSG-MOCK-1', seq: 1, senderType: 'RIDER', senderId: 'RID-MOCK-1', body: '호출해도 응답이 없어요. 문 앞에 두고 가도 될까요?', photoRefs: ['PHOTO-MOCK-1'], createdAt: ago(1) },
    ],
    helpState: 'OPEN',
  };
}

let ops = seed();

/** bff 0.6.0 사건함 HELP_REQUEST 칸(caseHandlers 가 부른다) */
export function mockHelpLinked(incidentId: string) {
  if (incidentId !== 'DLV-MOCK-1:HLP-MOCK-1') return null;
  return {
    state: ops.helpState,
    lastRiderMessageAt: ops.helpMessages.filter((x) => x.senderType === 'RIDER').at(-1)?.createdAt ?? null,
    lastSupportMessageAt: ops.helpMessages.filter((x) => x.senderType === 'SUPPORT').at(-1)?.createdAt ?? null,
  };
}

/** execution 0.8.0: 접수 건을 맡으면 도움요청이 처리 중(caseHandlers 가 부른다) */
export function markMockHelpPicked(incidentId: string): void {
  if (incidentId === 'DLV-MOCK-1:HLP-MOCK-1' && ops.helpState === 'OPEN') ops.helpState = 'IN_PROGRESS';
}

/** 시험 사이에 목 상태를 처음으로 돌린다. */
/** bff 0.23.0 고객 상세 클레임 칸 — 그 주문들의 클레임(최근 순) 줄. 환불 요약은 views/claims 와 같은 셈 */
export function mockClaimRowsOf(orderIds: readonly string[]) {
  return ops.claims
    .filter((c) => c.orderId && orderIds.includes(c.orderId))
    .sort((a, b) => (b.openedAt ?? '').localeCompare(a.openedAt ?? ''))
    .map((c) => {
      const r = refundOf(c.claimId);
      // bff 0.25.0 — 사유 코드·환불 요청·환불 끝 금액·환불 끝 시각
      return { claimId: c.claimId, claimSeq: c.claimSeq ?? null, orderId: c.orderId, orderNumber: (c.orderId && ORDER_NUMBERS[c.orderId]) ?? null, type: c.type, state: c.state, channel: c.channel ?? null, openedAt: c.openedAt, closedAt: c.closedAt ?? null, refundState: r?.state ?? null, reason: c.reason ?? null, refundRequestedAmount: r?.requestedAmount ?? null, refundedAmount: r?.refundedAmount ?? null, refundCompletedAt: r?.completedAt ?? null };
    });
}

function refundOf(claimId: string | undefined) {
  const rs = (claimId && ops.refunds.get(claimId)) || [];
  if (rs.length === 0) return null;
  const done = rs.filter((r) => r.state === 'COMPLETED');
  return {
    requestedAmount: rs.reduce((n, r) => n + (r.amount ?? 0), 0),
    refundedAmount: done.reduce((n, r) => n + (r.amount ?? 0), 0),
    state: done.length === rs.length ? 'COMPLETED' : 'IN_PROGRESS',
    completedAt: done.length === rs.length ? (done.at(-1)?.completedAt ?? null) : null,
  };
}

export function resetMockOps(): void {
  ops = seed();
}

/** 역할 검사: 토큰 없음 401, 역할 없음 403. */
const allow = (request: Request, ...roles: string[]) => {
  const who = operator(request);
  if (!who) return { denied: unauthorized(), who: null };
  return who.roles.some((r) => roles.includes(r)) ? { denied: null, who } : { denied: problem(403, 'FORBIDDEN'), who };
};

const PAGE = 20;
const cursorPage = <T,>(all: T[], url: URL) => {
  const start = Number(url.searchParams.get('cursor') ?? '0');
  const size = Number(url.searchParams.get('size') ?? PAGE) || PAGE;
  return { items: all.slice(start, start + size), page: { nextCursor: start + size < all.length ? String(start + size) : null, size } };
};
const inRange = (iso: string, from: string | null, to: string | null) => (!from || iso >= new Date(from).toISOString()) && (!to || iso < new Date(to).toISOString());
const complaintSummary = (c: Complaint) => ({
  complaintId: c.complaintId,
  complaintType: c.complaintType,
  deliveryId: c.deliveryId,
  riderId: c.riderId,
  recordedAt: c.recordedAt,
  recordedBy: c.recordedBy,
  source: c.source,
  ...(c.orderId ? { orderId: c.orderId } : {}),
  ...(c.inquiryId ? { inquiryId: c.inquiryId } : {}),
  ...(c.caseId ? { caseId: c.caseId } : {}),
});

const CS = ['CS_AGENT', 'OPERATOR_ADMIN'];
/** 1x1 PNG(목 교환 증빙 사진 본문) */
const EVIDENCE_PIXEL = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='), (c) => c.charCodeAt(0));

/** claim 0.4.0 고객센터 주문 취소(상품준비 전, 주문 전체) */
function createCancel(body: ClaimC['schemas']['CreateClaimRequest']) {
  // claim 0.7.0 CL-5 배차 불가 취소 — 회사 사유라 본인 확인 없음, 인계 전(CONFIRMED·PREPARING)이면 된다
  const dispatch = body.reason === 'DISPATCH_UNAVAILABLE';
  if (!dispatch && (!body.identityCheck?.method || (body.identityCheck.method === 'OTHER' && !body.identityCheck.note))) return problem(400, 'VALIDATION_FAILED');
  if (body.faultCode || body.channel === 'CUSTOMER_APP' || body.reason === 'FULFILLMENT_REJECTED' || body.reason === 'OUT_OF_STOCK') return problem(400, 'VALIDATION_FAILED');
  const order = ops.orders.find((o) => o.orderId === body.orderId);
  if (!order) return problem(404, 'ORDER_NOT_FOUND');
  // claim 0.11.0 DC-1: 직원 회사 사유 전체 취소는 lines 를 빼면 서버가 "모든 행 × 미이행 수량"을 채운다. 그 밖엔 lines 필요(400)
  const company = dispatch || body.reason === 'OPERATOR_DECISION';
  const lines = body.lines ?? (company ? order.lines.map((l) => ({ orderLineId: l.orderLineId ?? '', qty: l.unfulfilledQty ?? 0 })) : undefined);
  if (!lines) return problem(400, 'VALIDATION_FAILED');
  if (dispatch ? !['CONFIRMED', 'PREPARING'].includes(order.status) : order.status !== 'CONFIRMED')
    return { status: 422, body: { type: 'about:blank', title: 'ORDER_NOT_CANCELLABLE', status: 422, code: 'ORDER_NOT_CANCELLABLE', traceId: 'mock', detail: '상품 준비가 시작되어 취소할 수 없습니다 — 받으신 뒤 반품으로 안내해 주세요.' } };
  const whole = order.lines.every((l) => lines.some((x) => x.orderLineId === l.orderLineId && x.qty === (l.unfulfilledQty ?? 0)));
  if (!whole || lines.length !== order.lines.length) return problem(422, 'PARTIAL_CANCEL_NOT_ALLOWED');
  if (ops.claims.some((c) => c.type === 'CANCEL' && c.orderId === body.orderId && !['CANCELLED', 'CLOSED', 'REJECTED', 'WITHDRAWN'].includes(c.state ?? ''))) return problem(422, 'DUPLICATE_CLAIM');
  const claim: Claim = {
    claimId: `CLM-CAN-${ops.claims.length + 1}`,
    orderId: body.orderId,
    type: 'CANCEL',
    channel: body.channel ?? 'CS',
    state: 'STOP_PENDING',
    reason: body.reason,
    ...(body.reasonDetail ? { reasonDetail: body.reasonDetail } : {}),
    openedAt: new Date().toISOString(),
    version: 1,
    lines: lines.map((l, i) => ({ claimLineId: `CL-CAN-${i + 1}`, orderLineId: l.orderLineId, requestedQty: l.qty, decision: 'APPROVED' as const })),
  };
  ops.claims.unshift(claim);
  return { status: 201, body: claim };
}
/** claim 0.17.0~0.19.0 직원 교환 접수(ADR-0087) — 목 규칙(서버 규칙을 줄인 것) */
const EXCHANGE_FEE_REASONS = ['CHANGE_OF_MIND', 'ADDRESS_ERROR'];
const EXCHANGE_FAULT_WINDOW = ['DEFECT', 'WRONG_ITEM', 'NOT_AS_ADVERTISED', 'DAMAGED_IN_DELIVERY'];
const DAY_MS = 86_400_000;
/** 3개월(달력 월, 없는 날은 말일) — 목은 Date 의 달 더하기로 줄인다 */
const plusMonths = (iso: string, n: number) => {
  const d = new Date(iso);
  const day = d.getUTCDate();
  d.setUTCDate(1);
  d.setUTCMonth(d.getUTCMonth() + n);
  d.setUTCDate(Math.min(day, new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate()));
  return d.getTime();
};
const seoulDay = (t: number) => new Date(t + 9 * 3_600_000).toISOString().slice(0, 10);
function createExchange(body: ClaimC['schemas']['CreateClaimRequest'], operatorId: string) {
  if (!body.identityCheck?.method || (body.identityCheck.method === 'OTHER' && !body.identityCheck.note)) return problem(400, 'VALIDATION_FAILED');
  if (body.reason === 'MISSING_ITEM' || body.faultCode || body.channel === 'CUSTOMER_APP') return problem(400, 'VALIDATION_FAILED');
  if ((body.pickupNote?.length ?? 0) > 50 || (body.redeliveryNote?.length ?? 0) > 50) return problem(400, 'VALIDATION_FAILED');
  const fee = EXCHANGE_FEE_REASONS.includes(body.reason);
  const late = body.lateDiscovery;
  // 0.19.0: 회사 잘못 기한 사유에만, 안 날은 오늘(한국)까지·메모 필수
  if (late && (!EXCHANGE_FAULT_WINDOW.includes(body.reason) || !/^\d{4}-\d{2}-\d{2}$/.test(late.discoveredAt) || late.discoveredAt > seoulDay(Date.now()) || !late.note.trim())) return problem(400, 'VALIDATION_FAILED');
  const order = ops.orders.find((o) => o.orderId === body.orderId);
  if (!order) return problem(404, 'ORDER_NOT_FOUND');
  const lines = body.lines;
  if (!lines || lines.length === 0) return problem(400, 'VALIDATION_FAILED');
  if (ops.claims.some((c) => c.type === 'EXCHANGE' && c.orderId === body.orderId && !['CANCELLED', 'CLOSED', 'REJECTED', 'WITHDRAWN'].includes(c.state ?? ''))) return problem(422, 'DUPLICATE_CLAIM');
  for (const l of lines) {
    const line = order.lines.find((x) => x.orderLineId === l.orderLineId);
    if (!line || (line.deliveredQty ?? 0) === 0) return problem(422, 'NOT_HANDED_OVER');
    const taken = ops.claims
      .filter((c) => (c.type === 'RETURN' || c.type === 'EXCHANGE') && c.orderId === body.orderId && !['CANCELLED', 'REJECTED', 'WITHDRAWN'].includes(c.state ?? ''))
      .flatMap((c) => c.lines ?? [])
      .filter((x) => x.orderLineId === l.orderLineId)
      .reduce((n, x) => n + (x.requestedQty ?? 0), 0);
    if (l.qty > (line.deliveredQty ?? 0) - (line.returnedQty ?? 0) - taken) return problem(422, 'QUANTITY_EXCEEDS_AVAILABLE');
    const paid = line.paidQuantity ?? 0;
    const free = line.freeQuantity ?? 0;
    if (paid > 0 && free > 0) {
      const gcd = (a: number, b: number): number => (b === 0 ? a : gcd(b, a % b));
      if (l.qty % ((line.originalQty ?? paid + free) / gcd(paid, free)) !== 0) return problem(422, 'RETURN_BUNDLE_REQUIRED');
    }
  }
  // 회사 잘못·기타 = 사유 내용 + 내가 올린 사진 1~3장
  const refs = body.evidenceRefs ?? [];
  if (!fee) {
    if (!body.reasonDetail?.trim() || refs.length < 1 || refs.length > 3) return problem(422, 'EVIDENCE_REQUIRED');
    if (refs.some((r) => ops.evidenceUploads.get(r) !== operatorId)) return problem(422, 'PHOTO_NOT_FOUND');
  }
  // 기한(목: 받은 시각 = 주문 확정 시각) — 고객 사유·기타 7일, 회사 잘못 3개월, 늦게 안 하자는 안 날 + 30일
  const received = order.confirmedAt;
  const now = Date.now();
  const faultWindow = EXCHANGE_FAULT_WINDOW.includes(body.reason);
  const threeMonths = plusMonths(received, 3);
  const lateDeadline = late ? Date.parse(`${late.discoveredAt}T00:00:00+09:00`) + 31 * DAY_MS - 1 : 0;
  const rule: 'GENERAL_7D' | 'DEFECT_3M' | 'DEFECT_AWARE_30D' = !faultWindow ? 'GENERAL_7D' : now <= threeMonths || !late ? 'DEFECT_3M' : 'DEFECT_AWARE_30D';
  const deadline = rule === 'GENERAL_7D' ? Date.parse(received) + 7 * DAY_MS : rule === 'DEFECT_3M' ? threeMonths : lateDeadline;
  if (now > deadline) return problem(422, 'CLAIM_WINDOW_EXPIRED', lines.map((l) => ({ field: `lines[${l.orderLineId}]`, reason: `${rule} — 받은 시각 ${received}, 기한 ${new Date(deadline).toISOString()}` })));
  const nowIso = new Date().toISOString();
  const claimId = `CLM-EXC-${ops.claims.length + 1}`;
  const claim: Claim = {
    claimId,
    claimSeq: ops.claims.filter((c) => c.type === 'EXCHANGE' && c.orderId === body.orderId).length + 1,
    orderId: body.orderId,
    type: 'EXCHANGE',
    channel: body.channel ?? 'CS',
    // 교환비 있으면 결제 먼저(FEE_PENDING), 없으면 목은 상온으로 보고 바로 진행
    state: fee ? 'FEE_PENDING' : 'IN_PROGRESS',
    reason: body.reason,
    ...(body.reasonDetail ? { reasonDetail: body.reasonDetail } : {}),
    ...(refs.length > 0 ? { evidenceRefs: refs } : {}),
    openedAt: nowIso,
    version: 1,
    fees: { exchangeRoundTripFee: fee ? 9000 : 0 },
    ...(fee ? { feePayment: { amount: 9000, orderName: '교환비', state: 'WAITING' as const, paymentAttemptId: `PAY-EXC-${ops.claims.length + 1}`, deadlineAt: new Date(now + DAY_MS).toISOString() } } : {}),
    reshipment: {
      state: fee ? 'NOT_APPLICABLE' : 'APPROVED',
      approvalRequired: false,
      ...(body.pickupNote ? { pickupNote: body.pickupNote } : {}),
      ...(body.redeliveryNote ? { redeliveryNote: body.redeliveryNote } : {}),
      // 0.19.0 적은 안 날·근거는 30일 규칙을 쓰지 않았어도(3개월 안) 기록으로 남는다(계약 Claim.reshipment.lateDiscovery)
      lateDiscovery: late ? { discoveredAt: late.discoveredAt, note: late.note, recordedBy: operatorId } : null,
    },
    // 서버처럼: 교환비 없는 상온 교환은 접수와 함께 기존 상품 회수 요청(ReturnPickupRequested), 교환비는 결제 뒤
    ...(fee ? {} : { pickup: { addressFixedToOrder: true, state: 'REQUESTED' as const, attempts: 1, failedAttempts: 0 } }),
    lines: lines.map((l, i) => {
      const line = order.lines.find((x) => x.orderLineId === l.orderLineId);
      return { claimLineId: `${claimId}-L${i + 1}`, orderLineId: l.orderLineId, sku: line?.sku ?? '', productName: line?.productName ?? null, optionLabel: line?.optionLabel ?? null, imageUrl: null, requestedQty: l.qty, decision: 'PENDING' as const, deliveredAt: received, windowDeadline: new Date(deadline).toISOString(), windowRule: rule };
    }),
  };
  // 붙은 사진은 클레임을 볼 수 있는 직원이 본다
  refs.forEach((r) => ops.evidenceUploads.delete(r));
  ops.claims.unshift(claim);
  return { status: 201, body: claim };
}

const LOOKUP = ['CS_AGENT', 'OPERATOR_ADMIN', 'RIDER_OPS'];
const ADMIN = ['OPERATOR_ADMIN'];
/** rider 0.4.0·dispatch 0.3.2·execution 0.4.0(BOD-1): 라이더 운영 역할도 계정 제한·검토·배차 취소·실패 결정 */
const RIDER_OPS_ROLES = ['OPERATOR_ADMIN', 'RIDER_OPS'];
const MAX_DAYS = 31;

/** rider 0.4.0 목 라이더(직원 찾기·상세·원문 열람). 계정 제한 상태·version 은 ops.riders 와 같은 값 */
const RIDER_PROFILES = [
  { riderId: 'RID-MOCK-1', riderNumber: 'R4785', name: '김라이더', phone: '01011112222', vehicleType: 'MOTORCYCLE' as const, operatingStatus: 'ON_DUTY' as const, newDispatchEnabled: true, operatingMfcId: 'MFC-BSN-01', joinedAt: '2026-10-01T00:00:00Z', lastHeartbeatAt: '2026-11-15T01:00:00Z' },
  { riderId: 'RID-MOCK-2', riderNumber: null as string | null, name: '이라이더', phone: '01033334444', vehicleType: 'BICYCLE' as const, operatingStatus: 'OFF_DUTY' as const, newDispatchEnabled: false, operatingMfcId: null, joinedAt: '2026-10-10T00:00:00Z', lastHeartbeatAt: null },
];

function riderSummary(r: (typeof RIDER_PROFILES)[number]) {
  const state = ops.riders.get(r.riderId);
  return {
    riderId: r.riderId,
    riderNumber: r.riderNumber, // rider 0.12.0 화면 번호(ADR-0070) — RID-MOCK-2 는 null(번호 없음 대체 표시용)
    version: state?.version ?? 1,
    // "" 머리말은 떼고 가린다("김*더") — 원문 열람(pii-reveals)은 머리말까지 그대로
    nameMasked: maskName(r.name.replace(/^\[목\] /, '')) ?? null,
    phoneMasked: `${r.phone.slice(0, 3)}****${r.phone.slice(-4)}`,
    vehicleType: r.vehicleType,
    operatingStatus: r.operatingStatus,
    newDispatchEnabled: r.newDispatchEnabled,
    operatingMfcId: r.operatingMfcId,
    restriction: state?.current ?? ('NORMAL' as const),
    joinedAt: r.joinedAt,
    stateChangedAt: r.joinedAt,
  };
}
export const opsHandlers = [
  // ---- order 0.3.0 ----
  http.get(`${API_BASE}/orders/lookups`, ({ request }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const q = new URL(request.url).searchParams;
    const orderId = q.get('orderId');
    const orderNumber = q.get('orderNumber');
    const customerId = q.get('customerId');
    const from = q.get('createdFrom');
    const to = q.get('createdTo');
    if (!orderId && !orderNumber && !customerId) {
      if (!from || !to) return problem(400, 'VALIDATION_FAILED', [{ field: 'createdFrom', reason: 'REQUIRED' }]);
      const span = Date.parse(to) - Date.parse(from);
      if (span <= 0 || span > MAX_DAYS * 24 * HOUR) return problem(400, 'VALIDATION_FAILED', [{ field: 'createdTo', reason: 'RANGE' }]);
    }
    const phone = q.get('receiverPhone')?.replace(/\D/g, '');
    if (phone !== undefined && phone !== '' && (phone.length < 9 || phone.length > 11)) return problem(400, 'VALIDATION_FAILED', [{ field: 'receiverPhone' }]);
    const all = ops.orders
      .filter(
        (o) =>
          (!orderId || o.orderId === orderId) &&
          (!orderNumber || o.orderNumber === orderNumber) &&
          (!customerId || o.customerId === customerId) &&
          (!q.get('status') || o.status === q.get('status')) &&
          (!q.get('mfcId') || o.mfcId === q.get('mfcId')) &&
          (!phone || o.shippingAddress?.receiverPhone === phone) &&
          inRange(o.confirmedAt, from, to),
      )
      .toSorted((a, b) => b.confirmedAt.localeCompare(a.confirmedAt));
    const page = Number(q.get('page') ?? '0');
    const size = Number(q.get('size') ?? '20');
    // 계약 size 1~50(실서버는 넘으면 400) — 목도 같게 막는다
    if (!Number.isInteger(size) || size < 1 || size > 50) return problem(400, 'VALIDATION_FAILED', [{ field: 'size', reason: 'RANGE' }]);
    const slice = all.slice(page * size, page * size + size);
    return HttpResponse.json({
      items: slice.map((o) => ({
        orderId: o.orderId,
        orderNumber: o.orderNumber ?? null,
        status: o.status,
        confirmedAt: o.confirmedAt,
        customerId: o.customerId,
        mfcId: o.mfcId,
        deliveryMode: o.deliveryMode,
        ...(o.arrivalWindow ? { arrivalWindow: o.arrivalWindow } : {}),
        itemCount: o.lines.reduce((n, l) => n + (l.originalQty ?? 0), 0),
        lineCount: o.lines.length,
        openFulfillmentIssues: o.fulfillmentIssues.filter((f) => f.state === 'OPEN').length,
        plannedShipments: o.plannedShipments ?? 1,
        receiverPhoneMasked: maskPhone(o.shippingAddress?.receiverPhone),
        totalAmount: o.amounts.totalAmount,
        approvedAmount: o.amounts.approvedAmount,
        version: o.version,
      })),
      page: { page, size, hasNext: (page + 1) * size < all.length },
    });
  }),
  http.get(`${API_BASE}/orders/lookups/:orderId`, ({ request, params }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const found = ops.orders.find((o) => o.orderId === params['orderId']);
    return found ? HttpResponse.json(maskedDetail(found)) : problem(404, 'ORDER_NOT_FOUND');
  }),

  // order 0.4.0·0.5.0 원문 열람 — 사유 2~200자, 열람 기록(목 ID)을 남긴 뒤 고른 항목만 원문. 같은 키면 같은 기록.
  http.post(`${API_BASE}/orders/lookups/:orderId/pii-reveals`, async ({ request, params }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const body = (await request.clone().json()) as { reason?: string; fields?: PiiField[] };
    return idempotent(request, () => {
      const reason = (body.reason ?? '').trim();
      if (reason.length < 2 || reason.length > 200) return problem(400, 'VALIDATION_FAILED', [{ field: 'reason', reason: 'INVALID_FORMAT' }]);
      const found = ops.orders.find((o) => o.orderId === params['orderId']);
      if (!found) return problem(404, 'ORDER_NOT_FOUND');
      if (!found.shippingAddress) return problem(404, 'SHIPPING_COPY_NOT_FOUND');
      const fields = body.fields && body.fields.length > 0 ? PII_FIELDS.filter((f) => body.fields!.includes(f)) : [...PII_FIELDS];
      return {
        status: 200,
        body: {
          orderId: found.orderId,
          piiAccessLogId: `PAL-MOCK-${keyOf(request).slice(0, 8)}`,
          recordedAt: new Date().toISOString(),
          fields,
          shippingAddress: maskedAddress(found, fields),
          deliveryNote: fields.includes('ENTRANCE') ? (found.deliveryNote ?? null) : null,
        },
      };
    });
  }),

  // ---- order 0.6.0 이행 확인 필요(처리 대기) — OPERATOR_ADMIN 은 mfcId 를 비우면 모든 센터, 센터 운영자는 mfcId 필수(그 센터만) ----
  http.get(`${API_BASE}/fulfillment-issues`, ({ request }) => {
    const who = operator(request);
    if (!who) return unauthorized();
    const q = new URL(request.url).searchParams;
    const mfcId = q.get('mfcId');
    const state = q.get('state') ?? 'OPEN';
    const admin = who.roles.includes('OPERATOR_ADMIN');
    if (!admin && (!mfcId || !who.centers.includes(mfcId))) return problem(403, 'FORBIDDEN');
    const items = ops.issues
      .filter((i) => i.state === state && (!mfcId || i.mfcId === mfcId))
      .sort((a, b) => (b.blockedAt ?? '').localeCompare(a.blockedAt ?? ''));
    return HttpResponse.json({ items });
  }),
  http.post(`${API_BASE}/fulfillment-issues/:issueId/acknowledgements`, async ({ request, params }) => {
    const who = operator(request);
    if (!who) return unauthorized();
    const body = (await request.clone().json()) as { note?: string };
    return idempotent(request, () => {
      const issue = ops.issues.find((i) => i.issueId === params['issueId']);
      if (!issue) return problem(404, 'NOT_FOUND');
      if (!who.roles.includes('OPERATOR_ADMIN') && !who.centers.includes(issue.mfcId ?? '')) return problem(403, 'FORBIDDEN');
      const note = (body.note ?? '').trim();
      if (note.length < 1 || note.length > 500) return problem(400, 'VALIDATION_FAILED', [{ field: 'note', reason: 'INVALID_FORMAT' }]);
      if (issue.state === 'OPEN') Object.assign(issue, { state: 'ACKNOWLEDGED', note, acknowledgedBy: who.subject, acknowledgedAt: new Date().toISOString() });
      return { status: 200, body: issue };
    });
  }),

  // ---- bff 0.2.0 처리 대기(BO-12) — OPERATOR_ADMIN. 멈춘 사가 + 열린 이행 확인 필요를 한 목록으로 ----
  http.get(`${BFF_BASE}/views/pending-work`, ({ request }) => {
    const { denied } = allow(request, ...ADMIN);
    if (denied) return denied;
    const now = new Date().toISOString();
    const stamp = (system: string) => ({ system, confidence: 'DIRECT' as const, asOf: { asOf: now, freshness: 'CURRENT' as const } });
    const items = [
      ...ops.sagas
        .filter((s) => !s.resolved)
        .map((s) => ({
          kind: 'STUCK_SAGA' as const,
          refId: s.sagaId,
          orderId: s.orderId,
          sagaType: s.sagaType,
          state: s.state,
          step: s.step,
          reasonCode: s.reasonCode,
          reasonMessage: s.reasonMessage,
          since: s.since,
          allowedActions: s.requeryable ? ['REQUERY_RESULT', 'MARK_RESOLVED'] : ['MARK_RESOLVED'],
          source: stamp('order-orchestration-service'),
        })),
      ...ops.issues
        .filter((i) => i.state === 'OPEN')
        .map((i) => ({
          kind: 'FULFILLMENT_ISSUE' as const,
          refId: i.issueId ?? '',
          orderId: i.orderId ?? '',
          mfcId: i.mfcId ?? null,
          state: i.state ?? 'OPEN',
          reasonCode: i.reason ?? null,
          reasonMessage: `${i.sku ?? ''} × ${i.blockedQty ?? 0}`,
          since: i.blockedAt ?? now,
          allowedActions: ['ACKNOWLEDGE'],
          source: stamp('order-service'),
        })),
      ...ops.mfcPending
        .filter((x) => !x.done)
        .map((x) => ({ kind: x.kind, refId: x.refId, orderId: x.orderId, mfcId: x.mfcId, state: x.state, reasonCode: x.reasonCode, reasonMessage: x.reasonMessage, since: x.since, allowedActions: ['RETRY'], lastRetry: x.lastRetry, source: stamp('mfc-fulfillment-service') })),
    ].sort((a, b) => a.since.localeCompare(b.since));
    // bff 0.24.0 BF-4 centerId — 이행 확인·MFC 항목은 mfcId 로 거르고, 멈춘 사가는 센터가 없어 그대로 + centerUnfilteredSources
    const centerId = new URL(request.url).searchParams.get('centerId');
    const scoped = centerId ? items.filter((it) => it.kind === 'STUCK_SAGA' || ('mfcId' in it && it.mfcId === centerId)) : items;
    return HttpResponse.json({ composedAt: now, sources: [stamp('order-orchestration-service'), stamp('order-service'), stamp('mfc-fulfillment-service')], unavailableSources: [], centerUnfilteredSources: centerId ? ['order-orchestration-service'] : [], items: scoped.map((it) => ({
        ...it,
        orderNumber: (it.orderId && ORDER_NUMBERS[it.orderId]) ?? null,
        ...('lastRetry' in it && it.lastRetry ? { lastRetry: { ...it.lastRetry, operator: operatorLabel(it.lastRetry.operatorId) } } : {}),
      })) });
  }),

  // bff 명령 프록시: order-orchestration-service saga-requery·saga-resolve(승인 없음, OPERATOR_ADMIN). 이미 바뀐 사가는 422.
  http.post(`${BFF_BASE}/commands/:targetService/:command`, async ({ request, params }) => {
    const { denied, who } = allow(request, ...ADMIN);
    if (denied) return denied;
    const body = (await request.clone().json()) as { targetRef?: string; reason?: string };
    // bff 0.4.0 MFC 다시 시도: 사유 필수, APPLIED 면 목록에서 빠지고 REJECTED 면 그대로(nextAction FIX_AND_RETRY)
    if (params['targetService'] === 'mfc-fulfillment-service') {
      if (!(body.reason ?? '').trim()) return problem(400, 'VALIDATION_FAILED', [{ field: 'reason', reason: 'REQUIRED' }]);
      return idempotent(request, () => {
        const kind = params['command'] === 'stop-retry' ? 'MFC_STOP_FAILED' : params['command'] === 'handover-retry' ? 'MFC_HANDOVER_REJECTED' : null;
        const item = ops.mfcPending.find((x) => x.kind === kind && x.refId === body.targetRef);
        if (!item) return problem(404, 'NOT_FOUND');
        if ((body.reason ?? '').length > 500) return problem(400, 'VALIDATION_FAILED', [{ field: 'reason', reason: 'TOO_LONG' }]);
        // bff 0.8.0: 운영자·사유가 MFC 재시도 기록으로 남는다 → 다음 목록의 lastRetry
        item.lastRetry = { operatorId: who?.subject ?? null, reason: (body.reason ?? '').trim(), retriedAt: new Date().toISOString() };
        if (item.retry === 'APPLIED') item.done = true;
        const result = item.retry === 'APPLIED' ? { requestId: keyOf(request), status: 'APPLIED' as const, occurredAt: new Date().toISOString() } : { requestId: keyOf(request), status: 'REJECTED' as const, nextAction: 'FIX_AND_RETRY', occurredAt: new Date().toISOString() };
        return { status: 200, body: result };
      });
    }
    if (params['targetService'] !== 'order-orchestration-service') return problem(404, 'NOT_FOUND');
    return idempotent(request, () => {
      const saga = ops.sagas.find((s) => s.sagaId === body.targetRef);
      if (!saga) return problem(404, 'NOT_FOUND');
      if (params['command'] === 'saga-requery') {
        if (!saga.requeryable || saga.resolved) return problem(422, 'NOT_REQUERYABLE');
        saga.requeryable = false; // 목: 다시 확인하면 PG 결과가 와서 사가가 이어진다 → 목록에서 빠진다
        saga.resolved = true;
      } else if (params['command'] === 'saga-resolve') {
        if (!(body.reason ?? '').trim()) return problem(400, 'VALIDATION_FAILED', [{ field: 'reason', reason: 'REQUIRED' }]);
        if (saga.resolved) return problem(422, 'NOT_RESOLVABLE');
        saga.resolved = true;
      } else return problem(404, 'NOT_FOUND');
      const result = { requestId: keyOf(request), status: 'APPLIED' as const, occurredAt: new Date().toISOString() };
      ops.bffResults.set(keyOf(request), result);
      return { status: 202, body: result };
    });
  }),
  // bff 0.12.0 결과 조회 — 관리자만, targetRef 필수, handover-retry·그 밖 422, 기록 없음 404(명령이 닿지 않음)
  http.get(`${BFF_BASE}/commands/:targetService/:command/:requestId`, ({ request, params }) => {
    const { denied } = allow(request, ...ADMIN);
    if (denied) return denied;
    const targetRef = new URL(request.url).searchParams.get('targetRef');
    if (!targetRef) return problem(400, 'VALIDATION_FAILED', [{ field: 'targetRef', reason: 'REQUIRED' }]);
    const key = `${String(params['targetService'])}/${String(params['command'])}`;
    if (!['order-orchestration-service/saga-requery', 'order-orchestration-service/saga-resolve', 'mfc-fulfillment-service/stop-retry'].includes(key)) return problem(422, 'UNSUPPORTED_ACTION');
    const requestId = String(params['requestId']);
    const source = { system: String(params['targetService']), asOf: { asOf: new Date().toISOString(), freshness: 'CURRENT' }, confidence: 'DIRECT' };
    if (key.startsWith('mfc-')) {
      const item = ops.mfcPending.find((x) => x.kind === 'MFC_STOP_FAILED' && x.refId === targetRef);
      if (!item) return problem(404, 'NOT_FOUND');
      return HttpResponse.json(item.done ? { requestId, status: 'APPLIED', resultId: targetRef, nextAction: null, source, detail: { state: 'RESOLVED' } } : { requestId, status: 'ACCEPTED', resultId: targetRef, nextAction: 'QUERY_RESULT', source, detail: { state: 'PENDING' } });
    }
    const saved = ops.bffResults.get(requestId);
    if (!saved) return problem(404, 'NOT_FOUND');
    return HttpResponse.json({ requestId, status: saved.status, resultId: targetRef, nextAction: null, source, detail: { state: 'SUCCEEDED' } });
  }),

  // ---- case 0.3.0 rider-complaints ----
  http.post(`${API_BASE}/rider-complaints`, async ({ request }) => {
    const { denied, who } = allow(request, ...CS);
    if (denied) return denied;
    const body = (await request.clone().json()) as { deliveryId?: string; complaintType?: Complaint['complaintType']; orderId?: string; note?: string; inquiryId?: string };
    return idempotent(request, () => {
      if (!body.deliveryId || !body.complaintType) return problem(400, 'VALIDATION_FAILED');
      // BR-120(백엔드 회신 2026-12-02): 같은 배송·같은 종류는 409 RIDER_COMPLAINT_DUPLICATE, details complaintId
      const same = ops.complaints.find((c) => c.deliveryId === body.deliveryId && c.complaintType === body.complaintType);
      if (same) return problem(409, 'RIDER_COMPLAINT_DUPLICATE', [{ field: 'complaintId', reason: same.complaintId }]);
      const d = ops.dispatches.get(body.deliveryId);
      if (!d) return problem(422, 'DELIVERY_NOT_FOUND');
      const riderId = d.assignment?.riderId;
      if (!riderId) return problem(422, 'RIDER_NOT_ASSIGNED');
      if (body.inquiryId && !body.inquiryId.startsWith('INQ-MOCK-')) return problem(422, 'INQUIRY_NOT_FOUND');
      const saved: Complaint = {
        complaintId: `RCP-MOCK-${++ops.seq}`,
        complaintType: body.complaintType,
        deliveryId: body.deliveryId,
        riderId,
        recordedAt: new Date().toISOString(),
        recordedBy: who?.subject ?? '',
        source: 'CS_AGENT',
        note: body.note ?? null,
        ...(body.orderId ? { orderId: body.orderId } : {}),
        ...(body.inquiryId ? { inquiryId: body.inquiryId, caseId: `CASE-${body.inquiryId}` } : {}),
      };
      ops.complaints.unshift(saved);
      return { status: 201, body: saved };
    });
  }),
  http.get(`${API_BASE}/rider-complaints`, ({ request }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const url = new URL(request.url);
    const q = url.searchParams;
    const all = ops.complaints.filter(
      (c) =>
        (!q.get('riderId') || c.riderId === q.get('riderId')) &&
        (!q.get('deliveryId') || c.deliveryId === q.get('deliveryId')) &&
        (!q.get('complaintType') || c.complaintType === q.get('complaintType')) &&
        inRange(c.recordedAt, q.get('from'), q.get('to')),
    );
    const page = cursorPage(all, url);
    return HttpResponse.json({ items: page.items.map(complaintSummary), page: page.page });
  }),
  // case 0.26.0 종류별 수 — :complaintId 보다 먼저(같은 모양 경로). 모든 종류 0 까지, 정확한 수(capped false)
  http.get(`${API_BASE}/rider-complaints/counts`, ({ request }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const q = new URL(request.url).searchParams;
    const hit = ops.complaints.filter((c) => (!q.get('riderId') || c.riderId === q.get('riderId')) && (!q.get('deliveryId') || c.deliveryId === q.get('deliveryId')) && inRange(c.recordedAt, q.get('from'), q.get('to')));
    const kinds: readonly string[] = ['REPORT', 'MISDELIVERY', 'DAMAGE']; // case RiderComplaintType
    const all = [...new Set([...kinds, ...hit.map((c) => c.complaintType)])];
    return HttpResponse.json({ asOf: new Date().toISOString(), counts: all.map((key) => ({ key, count: hit.filter((c) => c.complaintType === key).length, capped: false })) });
  }),
  http.get(`${API_BASE}/rider-complaints/:complaintId`, ({ request, params }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const found = ops.complaints.find((c) => c.complaintId === params['complaintId']);
    return found ? HttpResponse.json(found) : problem(404, 'NOT_FOUND');
  }),

  // ---- bff 0.18.0·0.19.0 화면용 목록(2026-11-19 — 줄마다 부르지 않게 번호를 한 번에). 원천 권한은 그대로 ----
  http.get(`${BFF_BASE}/views/claims`, ({ request }) => {
    const { denied } = allow(request, ...CS);
    if (denied) return denied;
    const url = new URL(request.url);
    const q = url.searchParams;
    // bff 0.23.0: orderNumber(bff 가 orderId 로 — 없는 주문이면 빈 목록, orderId 와 같이 주면 400)·customerId(claim 에 그대로)
    const orderNumber = (q.get('orderNumber') ?? '').replace(/[\s-]/g, '');
    if (orderNumber && q.get('orderId')) return problem(400, 'VALIDATION_FAILED');
    const byNumber = orderNumber ? (Object.entries(ORDER_NUMBERS).find(([, n]) => n === orderNumber)?.[0] ?? '') : null;
    const orderId = byNumber ?? q.get('orderId');
    const customerId = q.get('customerId');
    const all = ops.claims.filter(
      (c) => (byNumber === '' ? false : !orderId || c.orderId === orderId) && (!customerId || (c.orderId && mockCustomerOfOrder(c.orderId)) === customerId) && (!q.get('type') || c.type === q.get('type')) && (!q.get('state') || c.state === q.get('state')),
    );
    const page = cursorPage(all, url);
    return HttpResponse.json({
      composedAt: new Date().toISOString(),
      sources: [],
      unavailableSources: [],
      // claim 0.6.0 줄 값 그대로(reason·channel·refund 요약) — refund 는 이 클레임의 환불 의도 합(목). 0.23.0 claimSeq
      items: page.items.map((c) => ({ claimId: c.claimId, claimSeq: c.claimSeq ?? null, orderId: c.orderId, orderNumber: (c.orderId && ORDER_NUMBERS[c.orderId]) ?? null, type: c.type, state: c.state, openedAt: c.openedAt, reason: c.reason ?? null, channel: c.channel ?? null, refund: refundOf(c.claimId) })),
      page: page.page,
    });
  }),
  http.get(`${BFF_BASE}/views/rider-complaints`, ({ request }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const url = new URL(request.url);
    const q = url.searchParams;
    const all = ops.complaints.filter(
      (c) =>
        (!q.get('riderId') || c.riderId === q.get('riderId')) &&
        (!q.get('deliveryId') || c.deliveryId === q.get('deliveryId')) &&
        (!q.get('complaintType') || c.complaintType === q.get('complaintType')) &&
        inRange(c.recordedAt, q.get('from'), q.get('to')),
    );
    const page = cursorPage(all, url);
    return HttpResponse.json({
      composedAt: new Date().toISOString(),
      sources: [],
      unavailableSources: [],
      items: page.items.map((c) => {
        const sum = complaintSummary(c);
        const r = RIDER_PROFILES.find((x) => x.riderId === c.riderId);
        const { source, ...rest } = sum as typeof sum & { source?: string | null };
        return {
          ...rest,
          recordedVia: source ?? null,
          deliveryNumber: ops.executions.get(c.deliveryId)?.deliveryNumber ?? null,
          orderNumber: (c.orderId && ORDER_NUMBERS[c.orderId]) ?? null,
          rider: r ? { riderId: r.riderId, riderNumber: r.riderNumber, nameMasked: maskName(r.name.replace(/^\[목\] /, '')) ?? null } : null,
          recordedByLabel: operatorLabel(c.recordedBy),
        };
      }),
      page: page.page,
    });
  }),

  // ---- claim 0.1.0 (조회만) ----
  http.get(`${API_BASE}/claims`, ({ request }) => {
    const { denied } = allow(request, ...CS);
    if (denied) return denied;
    const url = new URL(request.url);
    const q = url.searchParams;
    const all = ops.claims.filter((c) => (!q.get('orderId') || c.orderId === q.get('orderId')) && (!q.get('type') || c.type === q.get('type')) && (!q.get('state') || c.state === q.get('state')));
    const page = cursorPage(all, url);
    return HttpResponse.json({
      items: page.items.map((c) => ({ claimId: c.claimId, orderId: c.orderId, type: c.type, state: c.state, openedAt: c.openedAt })),
      page: page.page,
    });
  }),
  // claim 0.10.0 CL-6: 상태별(또는 종류별) 수 — 같은 거르기(orderId·customerId·type), 모든 값 0 까지, capped 늘 false
  http.get(`${API_BASE}/claims/counts`, ({ request }) => {
    const { denied } = allow(request, ...CS);
    if (denied) return denied;
    const q = new URL(request.url).searchParams;
    const byType = q.get('by') === 'type';
    const customerId = q.get('customerId');
    const rows = ops.claims.filter((c) => (!q.get('orderId') || c.orderId === q.get('orderId')) && (!customerId || (c.orderId && mockCustomerOfOrder(c.orderId)) === customerId) && (byType || !q.get('type') || c.type === q.get('type')));
    const keys = byType
      ? ['CANCEL', 'RETURN', 'EXCHANGE']
      : ['OPENED', 'UNDER_REVIEW', 'STOP_PENDING', 'DECIDED', 'IN_PROGRESS', 'FEE_PENDING', 'RECOVERY_FAILED', 'CLOSED', 'WITHDRAWN', 'REJECTED', 'CANCELLED'];
    return HttpResponse.json({
      counts: keys.map((key) => ({ key, count: rows.filter((c) => (byType ? c.type : c.state) === key).length, capped: false })),
      asOf: new Date().toISOString(),
    });
  }),
  http.get(`${API_BASE}/claims/:claimId`, ({ request, params }) => {
    const { denied } = allow(request, ...CS);
    if (denied) return denied;
    const found = ops.claims.find((c) => c.claimId === params['claimId']);
    return found ? HttpResponse.json(found) : problem(404, 'NOT_FOUND');
  }),
  // ---- claim 0.17.0 교환 증빙 사진 올리기(한 장씩, 같은 키 = 같은 photoId) ----
  http.post(`${API_BASE}/claims/evidence-photos`, async ({ request }) => {
    const { denied, who } = allow(request, ...CS);
    if (denied) return denied;
    const form = await multipartOf(request);
    return idempotent(request, async () => {
      const file = form.get('file');
      const isFile = (x: unknown): x is Blob => typeof x === 'object' && x !== null && typeof (x as Blob).arrayBuffer === 'function';
      if (!isFile(file)) return problem(422, 'PHOTO_INVALID');
      const kind = await imageKindOf(file);
      if (!kind || file.size > 10 * 1024 * 1024) return problem(422, 'PHOTO_INVALID');
      const photoId = `CEP-UP-${ops.evidenceUploads.size + 1}-${keyOf(request).slice(0, 8)}`;
      ops.evidenceUploads.set(photoId, who?.subject ?? '');
      return { status: 201, body: { photoId, contentType: kind, sizeBytes: file.size, uploadedAt: new Date().toISOString() } };
    });
  }),
  // ---- claim 0.2.0 반품(고객센터만) ----
  http.post(`${API_BASE}/claims`, async ({ request }) => {
    const { denied, who } = allow(request, ...CS);
    if (denied) return denied;
    const body = (await request.clone().json()) as ClaimC['schemas']['CreateClaimRequest'];
    return idempotent(request, () => {
      if (body.type === 'CANCEL') return createCancel(body);
      if (body.type === 'EXCHANGE') return createExchange(body, who?.subject ?? '');
      if (body.type !== 'RETURN') return problem(422, 'UNSUPPORTED_ACTION');
      if (!body.identityCheck?.method || (body.identityCheck.method === 'OTHER' && !body.identityCheck.note)) return problem(400, 'VALIDATION_FAILED');
      const order = ops.orders.find((o) => o.orderId === body.orderId);
      if (!order) return problem(404, 'ORDER_NOT_FOUND');
      const lines = body.lines; // 0.11.0: 반품은 lines 필요(없으면 400)
      if (!lines) return problem(400, 'VALIDATION_FAILED');
      for (const l of lines) {
        const line = order.lines.find((x) => x.orderLineId === l.orderLineId);
        const taken = ops.claims
          .filter((c) => c.type === 'RETURN' && c.orderId === body.orderId && !['CANCELLED', 'CLOSED'].includes(c.state ?? ''))
          .flatMap((c) => c.lines ?? [])
          .filter((x) => x.orderLineId === l.orderLineId)
          .reduce((n, x) => n + (x.requestedQty ?? 0), 0);
        // claim 0.3.0: 전달 완료 수량 기준
        if (!line || (line.deliveredQty ?? 0) === 0) return problem(422, 'NOT_DELIVERED_YET');
        if (l.qty > (line.deliveredQty ?? 0) - (line.returnedQty ?? 0) - taken) return problem(422, 'QUANTITY_EXCEEDS_AVAILABLE');
      }
      const fee = !body.faultCode;
      const claim: Claim = {
        claimId: `CLM-RET-${ops.claims.length + 1}`,
        orderId: body.orderId,
        type: 'RETURN',
        channel: 'CS',
        state: fee ? 'FEE_PENDING' : 'IN_PROGRESS',
        reason: body.reason,
        ...(body.reasonDetail ? { reasonDetail: body.reasonDetail } : {}),
        ...(body.faultCode ? { faultCode: body.faultCode } : {}),
        openedAt: new Date().toISOString(),
        returnDeadlineAt: new Date(Date.now() + 7 * 86_400_000).toISOString(),
        version: 1,
        fees: { returnPickupFee: fee ? 9000 : 0 },
        ...(fee ? { feePayment: { amount: 9000, orderName: '반품 회수비', state: 'WAITING' as const, paymentAttemptId: 'PAY-RET-NEW', deadlineAt: new Date(Date.now() + 86_400_000).toISOString() } } : {}),
        pickup: { addressFixedToOrder: true, state: fee ? 'NOT_REQUIRED' : 'REQUESTED', attempts: fee ? 0 : 1, failedAttempts: 0 },
        lines: lines.map((l, i) => ({ claimLineId: `CL-RET-${i + 1}`, orderLineId: l.orderLineId, requestedQty: l.qty, decision: 'APPROVED' as const })),
      };
      ops.claims.unshift(claim);
      return { status: 201, body: claim };
    });
  }),
  http.post(`${API_BASE}/claims/:claimId/recovery-actions`, async ({ request, params }) => {
    const { denied } = allow(request, ...CS);
    if (denied) return denied;
    const body = (await request.clone().json()) as ClaimC['schemas']['RecoveryActionRequest'];
    return idempotent(request, () => {
      const index = ops.claims.findIndex((c) => c.claimId === params['claimId']);
      const found = ops.claims[index];
      if (!found) return problem(404, 'NOT_FOUND');
      if (found.type !== 'RETURN') return problem(422, 'UNSUPPORTED_ACTION');
      if (!body.note?.trim()) return problem(400, 'VALIDATION_FAILED');
      const expected = expectedVersion(request);
      if (expected !== undefined && expected !== found.version) return problem(409, 'VERSION_CONFLICT');
      if (body.feeRefund !== undefined && body.action !== 'CANCEL') return problem(400, 'VALIDATION_FAILED');
      const version = (found.version ?? 0) + 1;
      let next: Claim;
      if (body.action === 'CANCEL') {
        if (found.state !== 'RECOVERY_FAILED' && found.state !== 'FEE_PENDING') return problem(409, 'INVALID_STATE');
        // 0.3.0 회수비: 낸 것이 없는데 돌려주기는 422. (목은 회수 실패 사유를 따로 두지 않아 그 밖은 받는다)
        const paid = found.feePayment?.state === 'PAID';
        if (body.feeRefund && !paid) return problem(422, 'FEE_REFUND_NOT_ALLOWED');
        // 0.12.0 feeRefundOnCancel 규칙: REFUND 에 false·NO_REFUND 에 true 는 422, REFUND 는 보내지 않아도 돌려줌
        const rule = found.pickup?.feeRefundOnCancel;
        if ((rule === 'REFUND' && body.feeRefund === false) || (rule === 'NO_REFUND' && body.feeRefund === true)) return problem(422, 'FEE_REFUND_NOT_ALLOWED');
        const refundFee = paid && (rule === 'REFUND' || (rule !== 'NO_REFUND' && body.feeRefund === true));
        const fee = found.feePayment && paid ? { ...found.feePayment, refundDecision: refundFee ? ('REFUND' as const) : ('KEEP' as const), ...(refundFee ? { refundIntentId: `RF-FEE-${found.claimId ?? ''}` } : {}) } : found.feePayment;
        if (refundFee) ops.refunds.set(found.claimId ?? '', [...(ops.refunds.get(found.claimId ?? '') ?? []), { refundIntentId: `RF-FEE-${found.claimId ?? ''}`, claimId: found.claimId ?? '', kind: 'RETURN_FEE', amount: found.feePayment?.amount ?? 0, state: 'PENDING_EXECUTION', requestedAt: new Date().toISOString() }]);
        next = { ...found, state: 'CANCELLED', version, closedAt: new Date().toISOString(), ...(fee ? { feePayment: fee } : {}) };
      } else if (body.action === 'RETRY_PICKUP') {
        if (found.state !== 'RECOVERY_FAILED') return problem(409, 'INVALID_STATE');
        if (found.pickup?.retryAllowed === false) return problem(409, 'PICKUP_ATTEMPTS_EXHAUSTED');
        next = { ...found, state: 'IN_PROGRESS', version, pickup: { ...found.pickup, addressFixedToOrder: true, state: 'REQUESTED', attempts: (found.pickup?.attempts ?? 0) + 1 } };
      } else {
        if (found.state !== 'IN_PROGRESS' && found.state !== 'RECOVERY_FAILED') return problem(409, 'INVALID_STATE');
        const lines = found.lines ?? [];
        if (!lines.some((l) => (l.receivedQty ?? 0) > 0)) return problem(409, 'NOTHING_RECEIVED');
        if (lines.every((l) => (l.receivedQty ?? 0) >= (l.approvedQty ?? l.requestedQty ?? 0))) return problem(409, 'NOT_SHORT');
        next = { ...found, state: 'IN_PROGRESS', version, lines: lines.map((l) => ({ ...l, approvedQty: l.receivedQty ?? 0 })) };
      }
      ops.claims[index] = next;
      return { status: 200, body: next };
    });
  }),
  // claim 0.17.0 교환 증빙 사진 본문 — 붙은 사진은 그 클레임을 볼 수 있는 직원(CS_AGENT·OPERATOR_ADMIN), 그 밖 404
  http.get(`${API_BASE}/claims/evidence-photos/:photoId`, ({ request, params }) => {
    const { denied } = allow(request, ...CS);
    if (denied) return denied;
    const id = String(params['photoId']);
    if (id === 'CEP-MOCK-GONE' || !ops.claims.some((c) => (c.evidenceRefs ?? []).includes(id))) return problem(404, 'NOT_FOUND');
    return new HttpResponse(EVIDENCE_PIXEL, { headers: { 'content-type': 'image/png', 'cache-control': 'private' } });
  }),
  // claim 0.18.0 결정(ADR-0087 결정 3 + 부분 승인) — EXCHANGE 의 UNDER_REVIEW 만(그 밖 422 UNSUPPORTED_ACTION·409 INVALID_STATE).
  // 클레임 줄마다 한 번씩(빠지거나 겹치거나 모르는 줄 400). APPROVED 는 approvedQty(없으면 신청 수량) 1~신청 수량·묶음 배수(아니면 400), REJECTED 는 rejectReason 필수(400).
  // 하나라도 승인 → IN_PROGRESS(재발송 승인 + 회수 요청 — pickup REQUESTED), 전부 거절 → REJECTED(종료). 응답 202 CommandResponse APPLIED(동기 반영)
  http.post(`${API_BASE}/claims/:claimId/decisions`, async ({ request, params }) => {
    const { denied } = allow(request, ...CS);
    if (denied) return denied;
    const body = (await request.clone().json()) as ClaimC['schemas']['ClaimDecisionRequest'];
    return idempotent(request, () => {
      const index = ops.claims.findIndex((c) => c.claimId === params['claimId']);
      const found = ops.claims[index];
      if (!found) return problem(404, 'NOT_FOUND');
      if (found.type !== 'EXCHANGE') return problem(422, 'UNSUPPORTED_ACTION');
      if (found.state !== 'UNDER_REVIEW') return problem(409, 'INVALID_STATE');
      const expected = expectedVersion(request);
      if (expected !== undefined && expected !== found.version) return problem(409, 'VERSION_CONFLICT');
      const claimLines = found.lines ?? [];
      const sent = body.lines ?? [];
      const ids = sent.map((l) => l.claimLineId);
      // 줄마다 정확히 한 번
      if (new Set(ids).size !== ids.length || ids.length !== claimLines.length || claimLines.some((l) => !ids.includes(l.claimLineId ?? ''))) return problem(400, 'VALIDATION_FAILED');
      const orderLines = ops.orders.find((o) => o.orderId === found.orderId)?.lines ?? [];
      const bundleOf = (orderLineId: string | undefined) => {
        const ol = orderLines.find((o) => o.orderLineId === orderLineId);
        const paid = ol?.paidQuantity ?? 0;
        const free = ol?.freeQuantity ?? 0;
        if (paid <= 0 || free <= 0) return 1;
        const gcd = (a: number, b: number): number => (b === 0 ? a : gcd(b, a % b));
        return (ol?.originalQty ?? paid + free) / gcd(paid, free);
      };
      for (const d of sent) {
        const line = claimLines.find((l) => l.claimLineId === d.claimLineId)!;
        const requested = line.requestedQty ?? 0;
        if (d.decision === 'APPROVED') {
          const qty = d.approvedQty ?? requested;
          if (!Number.isInteger(qty) || qty < 1 || qty > requested || qty % bundleOf(line.orderLineId) !== 0) return problem(400, 'VALIDATION_FAILED');
        } else if (!d.rejectReason?.trim()) return problem(400, 'VALIDATION_FAILED');
      }
      const now = new Date().toISOString();
      const version = (found.version ?? 0) + 1;
      const anyApproved = sent.some((d) => d.decision === 'APPROVED');
      ops.claims[index] = {
        ...found,
        state: anyApproved ? 'IN_PROGRESS' : 'REJECTED',
        version,
        decidedAt: now,
        ...(anyApproved
          ? {
              reshipment: { ...found.reshipment, state: 'APPROVED' as const },
              // 0.18.0 기존 상품 회수는 재배달과 따로인 회수 배송(반품과 같은 pickup 칸)
              pickup: { addressFixedToOrder: true, state: 'REQUESTED' as const, attempts: 1, failedAttempts: 0, countedFailures: 0, retryAllowed: true, deliveryId: `DLV-MOCK-EXP-${String(found.claimId)}` },
            }
          : { closedAt: now }),
        lines: claimLines.map((l) => {
          const d = sent.find((x) => x.claimLineId === l.claimLineId)!;
          return d.decision === 'APPROVED'
            ? { ...l, decision: 'APPROVED' as const, approvedQty: d.approvedQty ?? l.requestedQty ?? 0, pickupRequired: true }
            : { ...l, decision: 'REJECTED' as const, approvedQty: 0, rejectReason: d.rejectReason?.trim() ?? '' };
        }),
      };
      return { status: 202, body: { requestId: keyOf(request), status: 'APPLIED', resultId: found.claimId, version, occurredAt: now } };
    });
  }),
  http.get(`${API_BASE}/claims/:claimId/refunds`, ({ request, params }) => {
    const { denied } = allow(request, ...CS);
    if (denied) return denied;
    const id = String(params['claimId']);
    if (!ops.claims.some((c) => c.claimId === id)) return problem(404, 'NOT_FOUND');
    return HttpResponse.json({ claimId: id, items: ops.refunds.get(id) ?? [], asOf: { asOf: new Date().toISOString(), freshness: 'CURRENT' } });
  }),

  // ---- delivery-execution 0.3.2 ----
  // execution 0.33.0 직원 배송 상태별 수(DE-7) — 목록과 같은 거르기(state 제외), 모든 상태를 0 까지 계약 순서대로. :deliveryId 보다 먼저(그 경로로 잡히지 않게)
  http.get(`${API_BASE}/deliveries/counts`, ({ request }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const q = new URL(request.url).searchParams;
    const STATES = ['UNASSIGNED', 'ASSIGNED', 'ARRIVED_AT_STORE', 'PICKED_UP', 'ARRIVED_AT_CUSTOMER', 'FAILURE_REPORTED', 'COMPLETED', 'FAILED', 'SUSPENDED', 'RETURN_IN_PROGRESS', 'RETURN_PICKED_UP', 'RETURNED_TO_STORE', 'CANCELLED'];
    const rows = [...ops.executions.values()].filter(
      (e) =>
        (!q.get('orderId') || e.orderId === q.get('orderId')) &&
        (!q.get('orderNumber') || e.orderNumber === q.get('orderNumber')) &&
        (!q.get('riderId') || e.riderId === q.get('riderId')) &&
        (!q.get('type') || e.type === q.get('type')) &&
        (!q.get('mfcId') || e.mfcId === q.get('mfcId')),
    );
    return HttpResponse.json({ counts: STATES.map((key) => ({ key, count: rows.filter((e) => e.state === key).length, capped: false })), asOf: new Date().toISOString() });
  }),
  http.get(`${API_BASE}/deliveries/:deliveryId`, ({ request, params }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const found = ops.executions.get(String(params['deliveryId']));
    return found ? HttpResponse.json(found) : problem(404, 'NOT_FOUND');
  }),
  http.post(`${API_BASE}/deliveries/:deliveryId/failure-decisions`, async ({ request, params }) => {
    const { denied, who } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const body = (await request.clone().json()) as { decision?: 'CONFIRM' | 'REJECT'; custody?: 'RIDER' | 'STORE'; note?: string };
    return idempotent(request, () => {
      const id = String(params['deliveryId']);
      const d = ops.executions.get(id);
      if (!d) return problem(404, 'NOT_FOUND');
      if (d.state !== 'FAILURE_REPORTED') return problem(409, 'INVALID_STATE');
      const v = expectedVersion(request);
      if (v !== undefined && v !== d.version) return problem(409, 'VERSION_CONFLICT');
      if (!body.decision) return problem(400, 'VALIDATION_FAILED');
      const at = new Date().toISOString();
      const next: Execution = {
        ...d,
        state: body.decision === 'CONFIRM' ? 'FAILED' : 'ARRIVED_AT_CUSTOMER',
        version: (d.version ?? 0) + 1,
        failure: { ...d.failure, decision: body.decision, decidedAt: at, decidedBy: who?.subject ?? '', ...(body.custody ? { custody: body.custody } : {}) },
        history: [...(d.history ?? []), { state: body.decision === 'CONFIRM' ? 'FAILED' : 'ARRIVED_AT_CUSTOMER', actor: 'OPERATOR', occurredAt: at }],
      };
      ops.executions.set(id, next);
      return { status: 200, body: { status: 'APPLIED', requestId: request.headers.get('Idempotency-Key') ?? '', resultId: id, version: next.version, occurredAt: at } };
    });
  }),

  // ---- delivery-dispatch 0.3.1 ----
  http.get(`${API_BASE}/deliveries/:deliveryId/dispatch`, ({ request, params }) => {
    // 0.3.2(BOD-1·2): 그 센터 직원·OPERATOR_ADMIN·RIDER_OPS·CS_AGENT(상담원은 조회만)
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const found = ops.dispatches.get(String(params['deliveryId']));
    return found ? HttpResponse.json(found) : problem(404, 'NOT_FOUND');
  }),
  http.post(`${API_BASE}/deliveries/:deliveryId/assignment-cancellations`, async ({ request, params }) => {
    const { denied } = allow(request, ...RIDER_OPS_ROLES);
    if (denied) return denied;
    const body = (await request.clone().json()) as { requestedBy?: string; reason?: string; reassign?: boolean; approvalRef?: string };
    return idempotent(request, () => {
      const id = String(params['deliveryId']);
      const d = ops.dispatches.get(id);
      if (!d) return problem(404, 'NOT_FOUND');
      if (d.state === 'PICKED_UP') return problem(422, 'PICKED_UP_CASE_REQUIRED');
      if (d.state !== 'ASSIGNED') return problem(409, 'INVALID_STATE');
      const v = expectedVersion(request);
      if (v !== undefined && v !== d.version) return problem(409, 'VERSION_CONFLICT');
      if (body.reason === 'OPERATOR' && !body.approvalRef) return problem(422, 'APPROVAL_REQUIRED');
      const requestId = request.headers.get('Idempotency-Key') ?? '';
      // 접수만 하고(202), 반영은 짝 조회 두 번째부터 보인다(비동기 흉내).
      ops.cancellations.set(requestId, { deliveryId: id, outcome: 'CANCELLED_BEFORE_PICKUP', polled: false });
      const reassign = body.reassign ?? true;
      const next: DispatchView = { ...d, state: reassign ? 'DISPATCHING' : 'CANCELLED_BEFORE_PICKUP', version: (d.version ?? 0) + 1 };
      delete next.assignment; // 배정 해제
      ops.dispatches.set(id, next);
      return { status: 202, body: { status: 'ACCEPTED', requestId, occurredAt: new Date().toISOString() } };
    });
  }),
  http.get(`${API_BASE}/deliveries/:deliveryId/assignment-cancellations/:requestId`, ({ request, params }) => {
    const { denied } = allow(request, ...RIDER_OPS_ROLES);
    if (denied) return denied;
    const requestId = String(params['requestId']);
    const found = ops.cancellations.get(requestId);
    if (!found || found.deliveryId !== params['deliveryId']) return problem(404, 'NOT_FOUND');
    if (!found.polled) {
      found.polled = true;
      return HttpResponse.json({ requestId, state: 'PENDING' });
    }
    return HttpResponse.json({ requestId, state: found.outcome });
  }),

  // ---- rider 0.3.0 (지금 OPERATOR_ADMIN 만) ----
  http.get(`${API_BASE}/riders/restriction-reviews`, ({ request }) => {
    const { denied } = allow(request, ...RIDER_OPS_ROLES);
    if (denied) return denied;
    const q = new URL(request.url).searchParams;
    const state = q.get('state') ?? 'OPEN';
    return HttpResponse.json({ items: ops.reviews.filter((r) => r.state === state && (!q.get('riderId') || r.riderId === q.get('riderId'))) });
  }),
  http.post(`${API_BASE}/riders/restriction-reviews/:reviewId/decisions`, async ({ request, params }) => {
    const { denied, who } = allow(request, ...RIDER_OPS_ROLES);
    if (denied) return denied;
    const body = (await request.clone().json()) as { decision?: 'RESTRICTED' | 'DISMISSED'; note?: string };
    return idempotent(request, () => {
      const index = ops.reviews.findIndex((r) => r.reviewId === params['reviewId']);
      const found = ops.reviews[index];
      if (!found) return problem(404, 'NOT_FOUND');
      if (found.state !== 'OPEN') return problem(409, 'INVALID_STATE');
      if (!body.decision) return problem(400, 'VALIDATION_FAILED');
      // 목 가정: "먼저 계정 제한을 건 뒤 RESTRICTED"(계약 요약) — 제한이 없으면 거절로 흉내 낸다.
      if (body.decision === 'RESTRICTED' && ops.riders.get(found.riderId ?? '')?.current === 'NORMAL') return problem(409, 'INVALID_STATE');
      const closed: Review = { ...found, state: body.decision, decidedAt: new Date().toISOString(), decidedBy: who?.subject ?? '', ...(body.note ? { note: body.note } : {}) };
      ops.reviews[index] = closed;
      return { status: 200, body: closed };
    });
  }),
  http.get(`${API_BASE}/riders/:riderId/restrictions`, ({ request, params }) => {
    const { denied } = allow(request, ...RIDER_OPS_ROLES);
    if (denied) return denied;
    const r = ops.riders.get(String(params['riderId']));
    return r ? HttpResponse.json({ current: r.current, items: r.history }) : problem(404, 'NOT_FOUND');
  }),
  http.post(`${API_BASE}/riders/:riderId/restrictions`, async ({ request, params }) => {
    const { denied, who } = allow(request, ...RIDER_OPS_ROLES);
    if (denied) return denied;
    const body = (await request.clone().json()) as { restriction?: Restriction; reason?: string; until?: string; evidenceRefs?: string[]; approvalRef?: string };
    return idempotent(request, () => {
      const riderId = String(params['riderId']);
      const r = ops.riders.get(riderId);
      if (!r) return problem(404, 'NOT_FOUND');
      if (!body.restriction || !body.reason) return problem(400, 'VALIDATION_FAILED');
      const v = expectedVersion(request);
      if (v !== undefined && v !== r.version) return problem(409, 'VERSION_CONFLICT');
      r.version += 1;
      const record: RestrictionRecord = {
        riderId,
        previous: r.current,
        restriction: body.restriction,
        reason: body.reason,
        changedAt: new Date().toISOString(),
        changedBy: who?.subject ?? '',
        version: r.version,
        ...(body.until ? { until: body.until } : {}),
        ...(body.evidenceRefs ? { evidenceRefs: body.evidenceRefs } : {}),
        ...(body.approvalRef ? { approvalRef: body.approvalRef } : {}),
      };
      r.current = body.restriction;
      r.history = [record, ...r.history];
      return { status: 200, body: record };
    });
  }),
  // ---- rider 0.4.0 직원용 찾기·상세·원문 열람(BOD-3) — OPERATOR_ADMIN·RIDER_OPS·CS_AGENT. 이름·전화는 가린 값, 원문은 사유 + pii-reveals ----
  // (경로 순서: 위의 /riders/restriction-reviews 가 먼저 맞도록 여기 둔다)
  http.get(`${API_BASE}/riders`, ({ request }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const q = new URL(request.url).searchParams;
    const phone = q.get('phone')?.replace(/\D/g, '');
    if (phone !== undefined && phone !== '' && (phone.length < 10 || phone.length > 11)) return problem(400, 'VALIDATION_FAILED', [{ field: 'phone', reason: 'INVALID_FORMAT' }]);
    const items = RIDER_PROFILES.filter(
      (r) =>
        (!q.get('riderId') || r.riderId === q.get('riderId')) &&
        // rider 0.12.0: 번호 일치(0.21.0 — R4785·r4785·4785 같게), 여러 ID(쉼표 50개까지)
        (!q.get('riderNumber') || r.riderNumber === `R${(q.get('riderNumber') ?? '').replace(/^[Rr]/, '')}`) &&
        (!q.get('riderIds') || (q.get('riderIds') ?? '').split(',').includes(r.riderId)) &&
        (!phone || r.phone === phone) &&
        (!q.get('restriction') || (ops.riders.get(r.riderId)?.current ?? 'NORMAL') === q.get('restriction')) &&
        (!q.get('operatingStatus') || r.operatingStatus === q.get('operatingStatus')) &&
        (!q.get('vehicleType') || r.vehicleType === q.get('vehicleType')),
    ).map((r) => riderSummary(r));
    return HttpResponse.json({ items, page: Number(q.get('page') ?? 0), size: items.length, hasNext: false });
  }),
  http.get(`${API_BASE}/riders/:riderId`, ({ request, params }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const r = RIDER_PROFILES.find((x) => x.riderId === params['riderId']);
    if (!r) return problem(404, 'NOT_FOUND');
    const s = riderSummary(r);
    return HttpResponse.json({
      riderId: r.riderId,
      riderNumber: s.riderNumber,
      version: s.version,
      nameMasked: s.nameMasked,
      phoneMasked: s.phoneMasked,
      vehicleType: r.vehicleType,
      joinedAt: r.joinedAt,
      lastHeartbeatAt: r.lastHeartbeatAt,
      // rider 0.26.0 — zoneName(지금 발효 권역의 구역 이름, 못 읽으면 null)
      deliveryAreas: r.operatingMfcId ? [{ mfcId: r.operatingMfcId, zoneId: 'ZONE-MOCK-1', zoneName: '서면 구역' }] : [],
      operating: { status: r.operatingStatus, newDispatchEnabled: r.newDispatchEnabled, activeDeliveryCount: r.operatingStatus === 'ON_DUTY' ? 1 : 0, ...(r.operatingMfcId ? { mfcId: r.operatingMfcId } : {}) },
      settings: { dispatchMode: 'AI_RECOMMENDED', oneAtATime: false },
      restriction: { state: s.restriction, until: null, reason: null },
    });
  }),
  http.post(`${API_BASE}/riders/:riderId/pii-reveals`, async ({ request, params }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const body = (await request.clone().json()) as { reason?: string; fields?: Array<'NAME' | 'PHONE'> };
    return idempotent(request, () => {
      const reason = (body.reason ?? '').trim();
      if (reason.length < 2 || reason.length > 200) return problem(400, 'VALIDATION_FAILED', [{ field: 'reason', reason: 'INVALID_FORMAT' }]);
      const r = RIDER_PROFILES.find((x) => x.riderId === params['riderId']);
      if (!r) return problem(404, 'NOT_FOUND');
      const fields = body.fields && body.fields.length > 0 ? body.fields : (['NAME', 'PHONE'] as const);
      return {
        status: 200,
        body: {
          riderId: r.riderId,
          piiAccessLogId: `PAL-MOCK-R-${keyOf(request).slice(0, 8)}`,
          recordedAt: new Date().toISOString(),
          fields,
          name: fields.includes('NAME') ? r.name : null,
          phone: fields.includes('PHONE') ? r.phone : null,
        },
      };
    });
  }),

  // ---- execution 0.4.0 직원용 배송 찾기(BOD-5) — 개인정보 없이 ID·상태·시각만 ----
  http.get(`${API_BASE}/deliveries`, ({ request }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    const q = new URL(request.url).searchParams;
    const items = [...ops.executions.values()]
      .filter(
        (e) =>
          (!q.get('orderId') || e.orderId === q.get('orderId')) &&
          // execution 0.11.0: 화면 주문번호 8자리 완전 일치
          (!q.get('orderNumber') || e.orderNumber === q.get('orderNumber')) &&
          (!q.get('riderId') || e.riderId === q.get('riderId')) &&
          (!q.get('state') || e.state === q.get('state')) &&
          (!q.get('mfcId') || e.mfcId === q.get('mfcId')),
      )
      .map((e, i) => ({
        deliveryId: e.deliveryId,
        deliveryNumber: e.deliveryNumber ?? null,
        orderId: e.orderId ?? null,
        orderNumber: e.orderNumber ?? null,
        mfcId: e.mfcId ?? null,
        riderId: e.riderId ?? null,
        state: e.state,
        type: e.type,
        createdAt: DEMO_CREATED[e.deliveryId ?? ''] ?? ago(10 - i),
        assignedAt: e.assignedAt ?? null,
        version: e.version,
      }))
      .sort((a, b) => (q.get('sort') === 'OLDEST' ? a.createdAt.localeCompare(b.createdAt) : b.createdAt.localeCompare(a.createdAt)));
    return HttpResponse.json({ items, page: { nextCursor: null, size: items.length } });
  }),
  // execution 0.4.0 도움요청 단건(라이더가 쓴 내용·사진 참조) — 사건함의 RIDER_HELP 가 refs.incidentId 로 연다
  http.get(`${API_BASE}/deliveries/:deliveryId/help-requests/:requestId`, ({ request, params }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    if (params['deliveryId'] !== 'DLV-MOCK-1' || params['requestId'] !== 'HLP-MOCK-1') return problem(404, 'NOT_FOUND');
    return HttpResponse.json({
      requestId: 'HLP-MOCK-1',
      deliveryId: 'DLV-MOCK-1',
      incidentId: 'DLV-MOCK-1:HLP-MOCK-1',
      category: 'ADDRESS',
      stage: 'PICKED_UP',
      state: ops.helpState,
      lastRiderMessageAt: ops.helpMessages.filter((x) => x.senderType === 'RIDER').at(-1)?.createdAt ?? null,
      lastSupportMessageAt: ops.helpMessages.filter((x) => x.senderType === 'SUPPORT').at(-1)?.createdAt ?? null,
      detail: '공동현관이 잠겨 있고 호출해도 응답이 없어요.',
      evidenceRefs: ['PHOTO-MOCK-1'],
      createdAt: ago(1),
      caseId: 'CASE-MOCK-1',
    });
  }),
  // execution 0.6.0 도움요청 대화 — after 뒤만, 한 번에 200개. 답장은 처리 끝난 건 409 HELP_REQUEST_CLOSED, 같은 키 = 같은 메시지
  http.get(`${API_BASE}/deliveries/:deliveryId/help-requests/:requestId/messages`, ({ request, params }) => {
    const { denied } = allow(request, ...LOOKUP);
    if (denied) return denied;
    if (params['deliveryId'] !== 'DLV-MOCK-1' || params['requestId'] !== 'HLP-MOCK-1') return problem(404, 'NOT_FOUND');
    const after = Number(new URL(request.url).searchParams.get('after') ?? '0');
    return HttpResponse.json({ items: ops.helpMessages.filter((x) => x.seq > after).slice(0, 200), helpState: ops.helpState });
  }),
  http.post(`${API_BASE}/deliveries/:deliveryId/help-requests/:requestId/messages`, async ({ request, params }) => {
    // 0.8.0 DE-2: 지원센터·관리자만(상담원 403)
    const { denied, who } = allow(request, 'RIDER_OPS', 'OPERATOR_ADMIN');
    if (denied) return denied;
    if (params['deliveryId'] !== 'DLV-MOCK-1' || params['requestId'] !== 'HLP-MOCK-1') return problem(404, 'NOT_FOUND');
    const body = ((await request.clone().json()) as { body?: string }).body ?? '';
    return idempotent(request, () => {
      if (body.trim().length < 1 || body.length > 1000) return problem(400, 'VALIDATION_FAILED', [{ field: 'body', reason: 'INVALID_FORMAT' }]);
      if (ops.helpState === 'RESOLVED') return problem(409, 'HELP_REQUEST_CLOSED');
      const seq = (ops.helpMessages.at(-1)?.seq ?? 0) + 1;
      const msg: HelpMessageMock = { messageId: `HMSG-MOCK-${seq}`, seq, senderType: 'SUPPORT', senderId: who?.subject ?? null, body, photoRefs: [], createdAt: new Date().toISOString() };
      ops.helpMessages.push(msg);
      return { status: 201, body: msg };
    });
  }),
  // 0.8.0 DE-2 관리자 가림 — body null·masked, 이미 가렸으면 그대로 200
  http.post(`${API_BASE}/deliveries/:deliveryId/help-requests/:requestId/messages/:messageId/maskings`, async ({ request, params }) => {
    const { denied, who } = allow(request, 'OPERATOR_ADMIN');
    if (denied) return denied;
    const reason = ((await request.clone().json()) as { reason?: string }).reason ?? '';
    return idempotent(request, () => {
      const msg = ops.helpMessages.find((x) => x.messageId === params['messageId']);
      if (params['requestId'] !== 'HLP-MOCK-1' || !msg) return problem(404, 'NOT_FOUND');
      if (reason.trim().length < 2 || reason.length > 500) return problem(400, 'VALIDATION_FAILED', [{ field: 'reason', reason: 'INVALID_FORMAT' }]);
      if (!msg.masked) Object.assign(msg, { body: null, masked: true, maskedAt: new Date().toISOString(), maskedBy: who?.subject ?? null, maskReason: reason.trim() });
      return { status: 200, body: msg };
    });
  }),
];
