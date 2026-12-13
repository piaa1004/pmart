// 목 서버 상태(메모리). 테스트마다 resetDb() 로 되돌린다.
import type { components as CapacitySchemas } from '../api/generated/mfc-capacity';
import { addToArray, addToMap, enableDemoCenters } from './demoCenters';
import { mockFloorPlans } from './floorPlans';
import type { components as FulfillmentSchemas } from '../api/generated/mfc-fulfillment';
import type { components as InboundSchemas } from '../api/generated/mfc-inbound';
import type { components as InventorySchemas } from '../api/generated/mfc-inventory';
import type { components as LocationSchemas } from '../api/generated/mfc-location';
import type { components as QualitySchemas } from '../api/generated/mfc-quality';

type Location = LocationSchemas['schemas']['Location'];

type Qual = QualitySchemas['schemas'];
export type MockDecision = Qual['QualityDecision'] & { readonly qualityDecisionId: string; readonly state: NonNullable<Qual['QualityDecision']['state']>; readonly decidedBy: string };
export type MockDisposal = Qual['DisposalApproval'] & { readonly disposalApprovalId: string; readonly mfcId: string; readonly version: number; readonly state: NonNullable<Qual['DisposalApproval']['state']> };
export type MockInspection = Qual['ReturnInspection'] & { readonly returnInspectionId: string };

function seedDecisions(): Array<[string, MockDecision]> {
  return [
    [
      'QD-1',
      {
        qualityDecisionId: 'QD-1',
        mfcId: 'MFC-BJG-01',
        decisionType: 'RELEASE',
        decidedBy: 'OP-wkr-1',
        reason: 'INSPECTION_PASS',
        note: '재검사 통과',
        lines: [{ sku: 'SKU-MILK-1', lotId: 'LOT-MILK-A', locationCode: 'QRT-A-01', qty: 2, workState: 'STORED' }],
        version: 1,
        state: 'REQUESTED',
        rejectReason: null,
        approvedAt: null,
        inventoryApplyStatus: 'NOT_REQUESTED',
        inventoryCommitId: null,
        appliedQty: 0,
        affectedOrderIds: [],
        decidedAt: '2026-11-16T00:40:00.000Z',
      },
    ],
  ];
}

function seedDisposals(): Array<[string, MockDisposal]> {
  const line = (requested: number, approved: number, executed: number) => ({
    sku: 'SKU-MILK-1',
    lotId: 'LOT-MILK-A',
    locationCode: 'QRT-A-01',
    requestedQty: requested,
    approvedQty: approved,
    executedQty: executed,
    remainingQty: approved - executed,
  });
  return [
    ['DSP-1', { disposalApprovalId: 'DSP-1', mfcId: 'MFC-BJG-01', version: 1, state: 'REQUESTED', requesterId: 'OP-wkr-1', approverId: null, approvalRef: null, sourceRef: 'QD-0', lines: [line(2, 0, 0)], executions: [], reason: '파손', requestedAt: '2026-11-16T00:50:00.000Z', decidedAt: null }],
    ['DSP-2', { disposalApprovalId: 'DSP-2', mfcId: 'MFC-BJG-01', version: 2, state: 'APPROVED', requesterId: 'OP-wkr-1', approverId: 'OP-sup-2', approvalRef: 'AP-LOSS-1', sourceRef: 'QD-0', lines: [line(3, 3, 0)], executions: [], reason: '유통기한 경과', requestedAt: '2026-11-15T23:00:00.000Z', decidedAt: '2026-11-15T23:30:00.000Z' }],
  ];
}

type Cap = CapacitySchemas['schemas'];
export type TaskType = Cap['TaskType'];
export type MockRestriction = Cap['OperationRestriction'] & { readonly restrictionId: string; readonly mfcId: string; readonly version: number; readonly state: 'ACTIVE' | 'LIFTED' };

function seedRestrictions(): Array<[string, MockRestriction]> {
  return [
    [
      'RST-1',
      {
        restrictionId: 'RST-1',
        mfcId: 'MFC-BJG-01',
        restrictionType: 'CAPACITY_REDUCE',
        state: 'ACTIVE',
        version: 1,
        approvalRef: 'AP-OPS-1',
        liftApprovalRef: null,
        reason: '냉장 설비 점검',
        effectiveFrom: '2026-11-16T05:00:00.000Z',
        effectiveTo: '2026-11-16T09:00:00.000Z',
        reducedCapacityUnits: 20,
        affectedOrderIds: ['ORD-7'],
      },
    ],
    [
      'RST-0',
      {
        restrictionId: 'RST-0',
        mfcId: 'MFC-BJG-01',
        restrictionType: 'INTAKE_STOP',
        state: 'LIFTED',
        version: 2,
        approvalRef: 'AP-OPS-0',
        liftApprovalRef: 'AP-OPS-0L',
        reason: '정전',
        effectiveFrom: '2026-11-14T01:00:00.000Z',
        effectiveTo: null,
        reducedCapacityUnits: null,
        affectedOrderIds: [],
      },
    ],
  ];
}

/** 작업자 — 계정(workerId)·업무 이력·자격·상태 이력(목은 정본 값만 들고, 유효 업무·업무 묶음은 핸들러가 계산) */
export interface MockWorker {
  readonly mfcId: string;
  readonly workerId: string;
  readonly displayName: string;
  readonly employmentType: Cap['EmploymentType'];
  readonly state: Cap['WorkerState'];
  /** 새 버전부터 */
  readonly duties: ReadonlyArray<Required<Pick<Cap['WorkerDuty'], 'dutyVersion' | 'taskTypes' | 'changedBy' | 'changedAt'>> & { readonly reason: string | null }>;
  readonly qualification: { readonly qualificationVersion: number; readonly taskTypes: readonly TaskType[]; readonly expiresAt: string | null; readonly changedBy: string; readonly changedAt: string };
  readonly stateHistory: ReadonlyArray<{ fromState: string | null; toState: string; reason: string | null; changedBy: string; changedAt: string }>;
  readonly speedFactor: number;
  readonly onBreak: boolean;
  /** 일일크루 오늘 출근 등록(목은 날짜 하나만 본다) */
  readonly enrolledToday: boolean;
  readonly registeredBy: string;
  readonly registeredAt: string;
}

export type MockShift = Required<Cap['WorkerShift']>;
export type MockAssignment = Pick<Required<Cap['Assignment']>, 'assignmentId' | 'mfcId' | 'taskId' | 'taskType' | 'workerId' | 'assignmentVersion' | 'state' | 'assignedAt'> &
  Partial<Pick<Cap['Assignment'], 'planId' | 'assignedBy' | 'source' | 'warnings'>>;
export type MockPlan = Cap['AssignmentPlan'] & { readonly planId: string; readonly mfcId: string; readonly state: NonNullable<Cap['AssignmentPlan']['state']> };

function worker(workerId: string, displayName: string, extra: Partial<MockWorker> & { taskTypes?: readonly TaskType[] } = {}): [string, MockWorker] {
  const taskTypes = extra.taskTypes ?? ['PICK', 'PACK'];
  const at = '2026-11-10T00:00:00.000Z';
  return [
    `${extra.mfcId ?? 'MFC-BJG-01'}/${workerId}`,
    {
      mfcId: 'MFC-BJG-01',
      workerId,
      displayName,
      employmentType: 'REGULAR',
      state: 'ACTIVE',
      duties: [{ dutyVersion: 1, taskTypes: [...taskTypes], changedBy: 'OP-sup-1', changedAt: at, reason: null }],
      qualification: { qualificationVersion: 1, taskTypes, expiresAt: null, changedBy: 'OP-sup-1', changedAt: at },
      stateHistory: [{ fromState: null, toState: 'ACTIVE', reason: null, changedBy: 'OP-sup-1', changedAt: at }],
      speedFactor: 1,
      onBreak: false,
      enrolledToday: false,
      registeredBy: 'OP-sup-1',
      registeredAt: at,
      ...extra,
    },
  ];
}

/** 목 작업자: MFC-BJG-01 에 정규직(자격이 업무보다 넓음)·알바(휴게 중)·일일크루(출근 전)·정지·퇴사, MFC-MOKPO-01 에 1명 */
function seedWorkers(): Array<[string, MockWorker]> {
  return [
    worker('OP-wkr-1', '김현장', {
      qualification: { qualificationVersion: 2, taskTypes: ['PICK', 'PACK', 'MOVE', 'PUTAWAY'], expiresAt: null, changedBy: 'OP-sup-1', changedAt: '2026-11-12T00:00:00.000Z' },
    }),
    worker('OP-wkr-2', '이알바', { employmentType: 'PART_TIME', taskTypes: ['PICK'], onBreak: true, speedFactor: 0.8 }),
    worker('OP-day-1', '박일일', { employmentType: 'DAILY' }),
    worker('OP-wkr-3', '최정지', {
      state: 'SUSPENDED',
      stateHistory: [
        { fromState: 'ACTIVE', toState: 'SUSPENDED', reason: '교육 기간', changedBy: 'OP-sup-1', changedAt: '2026-11-14T00:00:00.000Z' },
        { fromState: null, toState: 'ACTIVE', reason: null, changedBy: 'OP-sup-1', changedAt: '2026-11-10T00:00:00.000Z' },
      ],
    }),
    worker('OP-wkr-9', '정퇴사', { state: 'LEFT' }),
    worker('OP-wkr-5', '목포작업자', { mfcId: 'MFC-MOKPO-01' }),
  ];
}

function seedShifts(): Array<[string, MockShift]> {
  return [
    ['SHIFT-1', { shiftId: 'SHIFT-1', mfcId: 'MFC-BJG-01', workerId: 'OP-wkr-1', startAt: '2026-11-17T00:00:00.000Z', endAt: '2026-11-17T09:00:00.000Z', state: 'PLANNED', note: '오전 근무', createdBy: 'OP-sup-1', cancelReason: null, breakStartAt: null, breakEndAt: null }],
  ];
}

function seedAssignments(): MockAssignment[] {
  return [
    { assignmentId: 'ASG-1', mfcId: 'MFC-BJG-01', taskId: 'TASK-PICK-1', taskType: 'PICK', workerId: 'OP-wkr-1', assignmentVersion: 1, state: 'ACTIVE', assignedAt: '2026-11-16T00:30:00.000Z', source: 'MANUAL', assignedBy: 'OP-sup-1', warnings: [] },
    { assignmentId: 'ASG-2', mfcId: 'MFC-BJG-01', taskId: 'TASK-PACK-1', taskType: 'PACK', workerId: 'OP-wkr-2', assignmentVersion: 1, state: 'ACTIVE', assignedAt: '2026-11-16T00:42:00.000Z', source: 'SYSTEM', assignedBy: null, warnings: ['OFF_SHIFT'] },
    { assignmentId: 'ASG-3', mfcId: 'MFC-BJG-01', taskId: 'TASK-PICK-3', taskType: 'PICK', workerId: 'OP-wkr-3', assignmentVersion: 2, state: 'ACTIVE', assignedAt: '2026-11-16T00:31:00.000Z', source: 'MANUAL', assignedBy: 'OP-sup-1', warnings: [] },
    { assignmentId: 'ASG-0', mfcId: 'MFC-BJG-01', taskId: 'TASK-PICK-3', taskType: 'PICK', workerId: 'OP-wkr-1', assignmentVersion: 1, state: 'SUPERSEDED', assignedAt: '2026-11-16T00:30:30.000Z', source: 'MANUAL', assignedBy: 'OP-sup-1', warnings: [] },
  ];
}

type Ful = FulfillmentSchemas['schemas'];
/** 센터 작업 — 계약 TaskDetail(목은 상세 값을 모두 들고 목록은 요약만 돌려준다) */
export type MockTask = Ful['TaskDetail'] & Required<Pick<Ful['TaskSummary'], 'taskId' | 'taskType' | 'state' | 'mfcId' | 'createdAt' | 'version'>>;
export type MockShipment = Ful['Shipment'] & { readonly shipmentId: string; readonly mfcId: string };

function task(taskId: string, extra: Partial<MockTask>): [string, MockTask] {
  const line = (n: number, productName: string, sku: string, planned: number, completed: number): Ful['TaskLine'] => ({
    taskLineId: `${taskId}-L${n}`,
    orderLineId: `OL-${taskId}-${n}`,
    sku,
    productName,
    barcode: null,
    locationId: 'A-P1-01-1-01',
    lotId: 'LOT-MILK-A',
    expiresOn: '2026-11-25',
    picks: [],
    plannedQty: planned,
    completedQty: completed,
    cancelledQty: 0,
    remainingQty: planned - completed,
    pendingQty: 0,
  });
  const lines = extra.lines ?? [line(1, '서울우유 1L', 'SKU-MILK-1', 2, 1), line(2, '신라면 5입', 'SKU-RAMEN-5', 1, 0)];
  const planned = lines.reduce((n, l) => n + l.plannedQty, 0);
  const completed = lines.reduce((n, l) => n + l.completedQty, 0);
  return [
    taskId,
    {
      taskId,
      taskType: 'PICK',
      state: 'ASSIGNED',
      version: 1,
      mfcId: 'MFC-BJG-01',
      fulfillmentId: `FUL-${taskId}`,
      shipmentId: 'SHP-1',
      assignment: { workerId: 'OP-wkr-1', assignmentVersion: 1, asOf: { asOf: '2026-11-16T01:00:00.000Z', freshness: 'CURRENT' } },
      lineCount: lines.length,
      plannedQty: planned,
      completedQty: completed,
      remainingQty: planned - completed,
      promisedReadyAt: '2026-11-16T02:00:00.000Z',
      createdAt: '2026-11-16T00:40:00.000Z',
      late: false,
      idle: false,
      lastActivityAt: null,
      headline: { productName: lines[0]?.productName ?? null, otherLineCount: lines.length - 1 },
      lines,
      pendingExecutions: [],
      blockReason: null,
      packingLocations: [],
      routeMethod: null,
      ...extra,
    },
  ];
}

/** 목 작업: 진행 중(늦음·멈춤)·담당 대기·미배정·막힘·끝남·복귀(실적 확정 대기), 다른 센터 1 */
function seedTasks(): Array<[string, MockTask]> {
  return [
    task('TASK-PICK-1', { state: 'IN_PROGRESS', idle: true, lastActivityAt: '2026-11-16T00:45:00.000Z', routeMethod: 'ROUTING' }),
    task('TASK-PACK-1', { taskType: 'PACK', pickedBy: 'OP-wkr-1', assignment: { workerId: 'OP-wkr-2', assignmentVersion: 1 }, createdAt: '2026-11-16T00:41:00.000Z', packingLocations: ['PAK-C-01'] }),
    task('TASK-PICK-2', { state: 'READY', assignment: { workerId: null, assignmentVersion: 0 }, createdAt: '2026-11-16T00:50:00.000Z', shipmentId: 'SHP-2' }),
    task('TASK-PICK-3', { state: 'BLOCKED', blockReason: '결품 보고 — 신라면 5입', createdAt: '2026-11-16T00:30:00.000Z', shipmentId: 'SHP-3' }),
    task('TASK-PICK-4', { state: 'COMPLETED', createdAt: '2026-11-15T23:00:00.000Z', shipmentId: 'SHP-4' }),
    task('TASK-RET-1', {
      taskType: 'RETURN',
      state: 'IN_PROGRESS',
      late: true,
      createdAt: '2026-11-16T00:35:00.000Z',
      shipmentId: null,
      pendingExecutions: [{ executionId: 'EXE-1', state: 'INVENTORY_PENDING', recordedAt: '2026-11-16T00:55:00.000Z' }],
    }),
    task('TASK-SEL-1', { mfcId: 'MFC-MOKPO-01', state: 'IN_PROGRESS' }),
  ];
}

function seedShipments(): Array<[string, MockShipment]> {
  return [
    [
      'SHP-1',
      {
        shipmentId: 'SHP-1',
        mfcId: 'MFC-BJG-01',
        fulfillmentId: 'FUL-1',
        orderId: 'ORD-1',
        orderNumber: '20000001',
        deliveryId: 'DLV-1',
        version: 3,
        state: 'PREPARING',
        holdReason: null,
        bagCount: 2,
        containsAlcohol: false,
        weightG: 2400,
        readyAt: null,
        // 출하 약속 = 배차 요청 예상 준비 시각(fulfillment 0.35.0) — 홈 "출하 약속 초과"의 원천
        dispatchRequest: { shipmentId: 'SHP-1', trigger: 'MANUAL', estimatedPackMinutes: 10, estimatedReadyAt: '2026-11-16T02:00:00.000Z', requestedAt: '2026-11-16T01:50:00.000Z', requestedBy: 'OP-wkr-1' },
        packages: [
          {
            packageId: 'PKG-1',
            packageVersion: 1,
            shipmentId: 'SHP-1',
            orderId: 'ORD-1',
            version: 2,
            state: 'SEALED',
            qrCode: 'PKG:PKG-1:1',
            handoverCode: '3817', // 0.23.0 — 새 포장 4자리(예전 포장 6자리)
            contents: [{ orderLineId: 'OL-1', sku: 'SKU-MILK-1', qty: 2, lotId: 'LOT-MILK-A' }],
            bagCount: 1,
            containsAlcohol: false,
            temperatureZone: 'CHILLED',
            weightG: 2100,
            fence: { state: 'EXPIRED', handoverAuthorizationId: 'HA-1', fenceVersion: 1, riderId: 'RDR-1', expiresAt: '2026-11-16T01:10:00.000Z' },
            sealedAt: '2026-11-16T01:00:00.000Z',
            handedOverAt: null,
            invalidatedReason: null,
          },
        ],
      },
    ],
    // 피킹 대기(SHP-2, 배차 요청 전 — 약속 없음)·결품으로 막힘(SHP-3, 배차 요청됨 — 약속 초과) 출고 — 작업 상세 "출하·포장"이 비지 않게(2026-11-26 홈 평가)
    ...(['SHP-2', 'SHP-3'] as const).map((shipmentId, i): [string, MockShipment] => [
      shipmentId,
      {
        shipmentId,
        mfcId: 'MFC-BJG-01',
        fulfillmentId: `FUL-${i + 2}`,
        orderId: `ORD-${i + 2}`,
        orderNumber: `2000000${i + 2}`,
        deliveryId: null,
        version: 1,
        state: 'PREPARING',
        holdReason: null,
        bagCount: 0,
        containsAlcohol: false,
        weightG: 0,
        readyAt: null,
        dispatchRequest:
          shipmentId === 'SHP-3'
            ? { shipmentId, trigger: 'MANUAL', estimatedPackMinutes: 10, estimatedReadyAt: '2026-11-16T01:40:00.000Z', requestedAt: '2026-11-16T01:30:00.000Z', requestedBy: 'OP-wkr-1' }
            : null,
        packages: [],
      },
    ]),
  ];
}

type Inb = InboundSchemas['schemas'];
export type MockInboundTask = Inb['InboundTask'];
export type MockInitialLoad = Inb['InitialStockLoad'];
export type MockSupplyRequest = Inb['SupplyRequest'] & { readonly supplyRequestId: string; readonly version: number; readonly state: Inb['SupplyRequestState'] };
export interface MockReturnReceipt {
  readonly returnReceiptId: string;
  /** (0.13.0) 오배송 회수·전달 실패 반납은 null */
  readonly claimId: string | null;
  readonly returnPickupId: string;
  readonly mfcId: string;
  readonly purpose?: 'CLAIM_RETURN' | 'MISDELIVERY_RECOVERY' | 'FAILED_DELIVERY_RETURN';
  readonly inventoryApplyStatus: 'SUBMITTED' | 'APPLIED' | 'REJECTED' | 'UNKNOWN_RESULT';
  readonly inventoryCommitId: string | null;
  readonly inspectionState: 'PENDING' | 'INSPECTED';
  readonly receivedAt: string;
  readonly orderId: string | null;
  readonly toLocationCode: string;
  readonly receivedBy: string;
  readonly rejectReason: string | null;
  /** locationCode — (0.28.0) 이 줄을 둔 반품 칸 */
  readonly lines: ReadonlyArray<{ orderLineId: string | null; sku: string; qty: number; lotId: string | null; locationCode?: string; conditionNote: string | null }>;
  readonly putawayTaskIds: readonly string[];
}

function inboundTask(taskId: string, extra: Partial<MockInboundTask>): [string, MockInboundTask] {
  return [
    taskId,
    {
      taskId,
      taskType: 'INSPECT',
      mfcId: 'MFC-BJG-01',
      receiptId: 'RCPT-1',
      parentTaskId: null,
      sku: 'SKU-MILK-1',
      productName: '서울우유 1L',
      barcodes: ['8801115114154'],
      lotId: 'LOT-RCV-1',
      locationCode: 'RCV-C-01',
      plannedQty: 6,
      doneQty: 0,
      state: 'READY',
      version: 1,
      assigneeId: null,
      createdAt: '2026-11-16T00:20:00.000Z',
      ...extra,
    },
  ];
}

/** 목 입고 작업: 품질검사 대기 2(하나는 담당 있음), 적치 대기 1, 끝난 검사 1 */
function seedInboundTasks(): Array<[string, MockInboundTask]> {
  return [
    inboundTask('ITK-1', {}),
    inboundTask('ITK-2', { sku: 'SKU-RAMEN-5', productName: '신라면 5입', plannedQty: 10, assigneeId: 'OP-wkr-1', createdAt: '2026-11-16T00:21:00.000Z' }),
    inboundTask('ITK-3', { taskType: 'PUTAWAY', parentTaskId: 'ITK-0', lotId: 'LOT-MILK-A', plannedQty: 4, doneQty: 1, version: 2, createdAt: '2026-11-16T00:25:00.000Z' }),
    inboundTask('ITK-0', { state: 'COMPLETED', plannedQty: 4, doneQty: 4, version: 3, createdAt: '2026-11-15T23:00:00.000Z' }),
  ];
}

function seedInitialLoads(): MockInitialLoad[] {
  return [
    {
      receiptId: 'RCPT-9',
      approvalId: 'AP-INIT-1',
      mfcId: 'MFC-BJG-01',
      state: 'EXPECTED',
      receivingLocation: null,
      receivedAt: null,
      rejectReason: null,
      inventoryCommitId: null,
      attempts: 0,
      lastError: null,
      lines: [
        { sku: 'SKU-MILK-1', productName: '서울우유 1L', barcodes: [], qty: 10, receivedQty: null },
        { sku: 'SKU-RAMEN-5', productName: '신라면 5입', barcodes: [], qty: 5, receivedQty: null },
      ],
      createdAt: '2026-11-16T00:00:00.000Z',
      appliedAt: null,
    },
    {
      receiptId: 'RCPT-8',
      approvalId: 'AP-INIT-1',
      mfcId: 'MFC-MOKPO-01',
      state: 'EXPECTED',
      receivingLocation: null,
      receivedAt: null,
      rejectReason: null,
      inventoryCommitId: null,
      attempts: 0,
      lastError: null,
      lines: [{ sku: 'SKU-MILK-1', productName: '서울우유 1L', barcodes: [], qty: 3, receivedQty: null }],
      createdAt: '2026-11-16T00:00:00.000Z',
      appliedAt: null,
    },
  ];
}

/** 재고 이동 지시 — 계약 MoveOrder(목은 모든 칸을 채운다) */
export type MockMove = Required<InboundSchemas['schemas']['MoveOrder']>;

/** 위치·LOT 별 재고 단위 행(mfc-inventory CenterStock.units + 센터·상품) */
export type MockStockUnit = Required<InventorySchemas['schemas']['CenterStock']['units'][number]> & {
  readonly mfcId: string;
  readonly sku: string;
  readonly productName?: string;
  /** LOT 번호(GS1 10)·유통기한 — 목 시연 칸에만 */
  readonly lotNo?: string;
  readonly expiryDate?: string;
};

function move(moveId: string, extra: Partial<MockMove>): [string, MockMove] {
  return [
    moveId,
    {
      moveId,
      kind: 'MOVE',
      mfcId: 'MFC-BJG-01',
      sku: 'SKU-MILK-1',
      productName: '서울우유 1L',
      barcodes: ['8801115114154'],
      lotId: 'LOT-MILK-A',
      fromLocation: 'A-P1-01-1-01',
      toLocation: 'C-S1-03-2-04',
      cartLocation: null,
      qty: 6,
      pickedQty: 0,
      droppedQty: 0,
      onCartQty: 0,
      state: 'ACTIVE',
      reason: null,
      createdBy: 'OP-sup-1',
      createdAt: '2026-11-16T00:10:00.000Z',
      updatedAt: '2026-11-16T00:10:00.000Z',
      urgent: false,
      assigneeId: null,
      pickedBy: null,
      ...extra,
    },
  ];
}

/** 목 이동: 진행 중 2(관리자 긴급·시스템 보충), 카트 정리 대기 1, 끝남 1, 다른 센터 1 */
function seedMoves(): Array<[string, MockMove]> {
  return [
    move('MOVE-1', { urgent: true, reason: '진열 위치 변경', assigneeId: 'OP-wkr-1' }),
    move('MOVE-2', { kind: 'REPLENISH', sku: 'SKU-RAMEN-5', productName: '신라면 5입', lotId: 'LOT-RAMEN-1', fromLocation: 'F-S2-02-1-03', toLocation: 'A-P1-01-1-01', qty: 10, createdBy: 'SYSTEM', createdAt: '2026-11-16T00:20:00.000Z' }),
    move('MOVE-3', { state: 'CANCEL_PENDING', qty: 4, pickedQty: 2, onCartQty: 2, cartLocation: 'CRT-C-01', pickedBy: 'OP-wkr-1', reason: '잘못 지시', createdAt: '2026-11-16T00:05:00.000Z' }),
    move('MOVE-4', { state: 'COMPLETED', qty: 3, pickedQty: 3, droppedQty: 3, createdAt: '2026-11-15T23:00:00.000Z' }),
    move('MOVE-5', { mfcId: 'MFC-MOKPO-01', fromLocation: 'A-S1-01-1-01' }),
  ];
}

type Inv = InventorySchemas['schemas'];
export type MockCountSession = Inv['CountSession'] & { readonly sessionId: string; readonly mfcId: string; readonly state: NonNullable<Inv['CountSession']['state']> };
export type MockPolicy = Required<Inv['ReplenishmentPolicy']>;
export interface MockHandling {
  readonly sku: string;
  readonly handlingEnabled: boolean;
  readonly version: number;
  readonly skuState: 'ACTIVE' | 'INACTIVE';
  /** (0.27.0) 본사 판매 상태 사본·꺼진 까닭·상품이 생긴 시각(예전 상품 null) */
  readonly saleState?: 'ON_SALE' | 'TEMP_OUT' | 'DISCONTINUED' | null;
  readonly offReason?: 'CENTER' | 'DISCONTINUED' | null;
  readonly introducedAt?: string | null;
}
export interface MockUnshippable {
  readonly mfcId: string;
  readonly sku: string;
  readonly lotId: string;
  readonly expiryDate: string | null;
  readonly manufactureDate: string | null;
  readonly locationCode: string;
  readonly locationCategoryId: string | null;
  readonly onMiscShelf: boolean;
  readonly qty: number;
}

function seedCountSessions(): Array<[string, MockCountSession]> {
  const base = { mfcId: 'MFC-BJG-01', reason: '순환 실사', baselineAt: '2026-11-16T00:00:00.000Z', approverId: null, approvalRef: null, commitId: null, updatedAt: '2026-11-16T00:30:00.000Z' };
  const sheet = [{ locationCode: 'A-P1-01-1-01', sku: 'SKU-MILK-1', productName: '서울우유 1L', barcodes: [], lotId: 'LOT-MILK-A', expiryDate: '2026-11-25' }];
  return [
    [
      'CNT-1',
      {
        ...base,
        sessionId: 'CNT-1',
        state: 'PENDING_APPROVAL',
        locationCodes: ['A-P1-01-1-01'],
        createdBy: 'OP-wkr-1',
        firstCounter: 'OP-wkr-1',
        recounter: 'OP-wkr-2',
        sheet,
        differences: [{ locationCode: 'A-P1-01-1-01', sku: 'SKU-MILK-1', lotId: 'LOT-MILK-A', bookQty: 12, heldQty: 0, countedQty: 10, deltaQty: -2 }],
        version: 3,
      },
    ],
    ['CNT-2', { ...base, sessionId: 'CNT-2', state: 'COUNTING', locationCodes: ['C-S1-03-2-04'], createdBy: 'OP-sup-1', firstCounter: null, recounter: null, sheet, differences: null, version: 1 }],
  ];
}

function seedPolicies(): MockPolicy[] {
  return [{ mfcId: 'MFC-BJG-01', locationCode: 'A-P1-01-1-01', sku: 'SKU-MILK-1', minQty: 3, targetQty: 10, unitQty: 2, updatedBy: 'OP-sup-1', updatedAt: '2026-11-15T00:00:00.000Z' }];
}

function seedHandlings(): MockHandling[] {
  return [
    { sku: 'SKU-MILK-1', handlingEnabled: true, version: 2, skuState: 'ACTIVE' },
    { sku: 'SKU-OLD-9', handlingEnabled: false, version: 0, skuState: 'INACTIVE' },
    { sku: 'SKU-RAMEN-5', handlingEnabled: false, version: 0, skuState: 'ACTIVE' },
    // 본사 단종(0.27.0 R7) — 모든 센터 OFF, 켜기 409 SKU_DISCONTINUED
    { sku: 'SKU-DISC-3', handlingEnabled: false, version: 3, skuState: 'ACTIVE', saleState: 'DISCONTINUED', offReason: 'DISCONTINUED', introducedAt: '2026-11-01T00:00:00.000Z' },
    // 신상품(R8) — 이 센터가 아직 정하지 않음
    { sku: 'SKU-NEW-1', handlingEnabled: false, version: 0, skuState: 'ACTIVE', saleState: 'ON_SALE', introducedAt: '2026-11-19T00:00:00.000Z' },
    { sku: 'SKU-NEW-2', handlingEnabled: false, version: 0, skuState: 'ACTIVE', saleState: 'ON_SALE', introducedAt: '2026-11-18T03:00:00.000Z' },
    // 본사 상품 목(mocks/catalog.ts)의 나머지 SKU — 재고가 있는 것은 켜 둠, 생수·콜라는 아직 정한 적 없음
    ...['SKU-TOFU', 'SKU-ICE', 'SKU-CHICKEN', 'SKU-DUMPLING', 'SKU-PIZZA'].map((sku) => ({ sku, handlingEnabled: true, version: 1, skuState: 'ACTIVE' as const, saleState: 'ON_SALE' as const })),
    ...['SKU-WATER-2L', 'SKU-WATER-6'].map((sku) => ({ sku, handlingEnabled: false, version: 0, skuState: 'ACTIVE' as const, saleState: 'ON_SALE' as const })),
    { sku: 'SKU-COLA-1', handlingEnabled: false, version: 0, skuState: 'ACTIVE', saleState: 'TEMP_OUT' },
  ];
}

function seedUnshippable(): MockUnshippable[] {
  return [
    { mfcId: 'MFC-BJG-01', sku: 'SKU-MILK-1', lotId: 'LOT-MILK-OLD', expiryDate: '2026-11-17', manufactureDate: null, locationCode: 'C-S1-03-2-04', locationCategoryId: 'CAT-DAIRY', onMiscShelf: false, qty: 3 },
    { mfcId: 'MFC-BJG-01', sku: 'SKU-RAMEN-5', lotId: 'LOT-RAMEN-OLD', expiryDate: '2026-11-20', manufactureDate: null, locationCode: 'A-P1-01-1-01', locationCategoryId: null, onMiscShelf: true, qty: 1 },
  ];
}

function seedStock(): MockStockUnit[] {
  const unit = (locationCode: string, lotId: string, qty: number, qualityState: MockStockUnit['qualityState'] = 'NORMAL'): MockStockUnit => ({
    mfcId: 'MFC-BJG-01',
    sku: 'SKU-MILK-1',
    locationCode,
    lotId,
    qualityState,
    workState: 'STORED',
    qty,
  });
  return [unit('A-P1-01-1-01', 'LOT-MILK-A', 12), unit('RCV-C-01', 'LOT-MILK-B', 5), unit('QRT-A-01', 'LOT-MILK-A', 2, 'QUARANTINED')];
}

/** 위치(칸) — 계약 Location + 목 전용 재고 단위(폐지 판정용, 실서버는 mfc-inventory 스냅샷) */
export type MockLocation = Location & Required<Pick<Location, 'locationId' | 'version' | 'state' | 'updatedAt'>> & { readonly stockUnits: number };

export interface MockLocationStateChange {
  readonly requestId: string;
  readonly status: 'APPLIED';
  readonly fromState: MockLocation['state'];
  readonly toState: MockLocation['state'];
  readonly newVersion: number;
}

const seededAt = '2026-11-15T09:00:00.000Z';

function location(
  locationId: string,
  mfcId: string,
  locationCode: string,
  zone: MockLocation['zone'],
  temperatureZone: MockLocation['temperatureZone'],
  extra: Partial<MockLocation> = {},
): [string, MockLocation] {
  const area = /^[ACF]-([A-Z][0-9])-/.exec(locationCode)?.[1];
  return [
    locationId,
    {
      locationId,
      mfcId,
      locationCode,
      zone,
      temperatureZone,
      ...(area ? { areaCode: area } : {}),
      dimensions: { widthMm: 900, depthMm: 600, heightMm: 400, slotCount: 4, maxWeightG: 30000 },
      categoryId: null,
      position: null,
      highTurnover: false,
      reserveStock: false,
      version: 1,
      state: 'ACTIVE',
      stateReason: null,
      updatedAt: seededAt,
      stockUnits: 0,
      ...extra,
    },
  ];
}

/** 목 위치: MFC-BJG-01 에 상태별로 하나씩(닫힘 + 재고 있음 = 폐지 거절), MFC-MOKPO-01 에 하나 */
function seedLocations(): Array<[string, MockLocation]> {
  return [
    location('LOC-1', 'MFC-BJG-01', 'C-S1-03-2-04', 'STORAGE', 'CHILLED', { pickSequence: 12, position: { xM: 4.5, zM: 12 }, categoryId: 'CAT-DAIRY', stockUnits: 8 }),
    location('LOC-2', 'MFC-BJG-01', 'A-P1-01-1-01', 'PICKING', 'AMBIENT', { pickSequence: 1, highTurnover: true, stockUnits: 30 }),
    location('LOC-3', 'MFC-BJG-01', 'RCV-C-01', 'RECEIVING', 'CHILLED'),
    location('LOC-4', 'MFC-BJG-01', 'F-S2-02-1-03', 'STORAGE', 'FROZEN', { state: 'CLOSED', stateReason: '냉동고 점검' }),
    location('LOC-5', 'MFC-BJG-01', 'QRT-A-01', 'QUARANTINE', 'AMBIENT', { state: 'CLOSED', stateReason: '구역 정리', stockUnits: 2 }),
    location('LOC-6', 'MFC-BJG-01', 'OLD-SHELF-7', 'STORAGE', 'AMBIENT', { state: 'RETIRED', stateReason: '폐지' }),
    location('LOC-7', 'MFC-MOKPO-01', 'A-S1-01-1-01', 'STORAGE', 'AMBIENT'),
  ];
}

export interface MockSession {
  readonly sessionId: string;
  readonly operatorId: string;
  readonly deviceId: string;
  refreshToken: string;
  readonly used: Set<string>;
  revoked: boolean;
  readonly issuedAt: string;
}

/** 직원 권한의 효력은 employee-auth-service 가 정본이다 — 목 로그인이 토큰에 싣는 값 */
export interface MockGrant {
  readonly roles: readonly string[];
  readonly centers: readonly string[];
}

/** 목 로그인 계정(로그인 화면의 버튼) */
export const mockLogins = [
  { operatorId: 'OP-sup-1', label: '센터 관리자(MFC 1곳)' },
  { operatorId: 'OP-sup-2', label: '센터 관리자(MFC 2곳)' },
  { operatorId: 'OP-sup-all', label: '센터 관리자 — 전 센터(claude-mfc-sup)' },
  { operatorId: 'OP-sup-mk', label: '센터 관리자 — 목포' },
  { operatorId: 'OP-sup-sj', label: '센터 관리자 — 세종' },
  { operatorId: 'OP-sup-cc', label: '센터 관리자 — 춘천' },
  { operatorId: 'OP-sup-bn', label: '센터 관리자 — 부산남구' },
  { operatorId: 'OP-wkr-1', label: '현장 작업자(MFC_WORKER)' },
  { operatorId: 'OP-admin-1', label: '운영 관리자(센터 없음)' },
] as const;

function seedGrants(): Array<[string, MockGrant]> {
  return [
    ['OP-sup-1', { roles: ['MFC_SUPERVISOR'], centers: ['MFC-BJG-01'] }],
    ['OP-sup-2', { roles: ['MFC_SUPERVISOR'], centers: ['MFC-BJG-01', 'MFC-MOKPO-01'] }],
    // 다섯 센터 모두(LAN claude-mfc-sup 을 전 센터로 — 요청 handoff mfc-backoffice/2026-11-24-backend-mfc-sup-all-centers)
    ['OP-sup-all', { roles: ['MFC_SUPERVISOR'], centers: ['MFC-BJG-01', 'MFC-MOKPO-01', 'MFC-SEJ-01', 'MFC-CHC-01', 'MFC-BNG-01'] }],
    // 센터마다 관리자 한 명 — 실서버 claude-mfc-sup-mk·sj·cc·bn 처럼 자기 센터만(lan-test-accounts.md)
    ['OP-sup-mk', { roles: ['MFC_SUPERVISOR'], centers: ['MFC-MOKPO-01'] }],
    ['OP-sup-sj', { roles: ['MFC_SUPERVISOR'], centers: ['MFC-SEJ-01'] }],
    ['OP-sup-cc', { roles: ['MFC_SUPERVISOR'], centers: ['MFC-CHC-01'] }],
    ['OP-sup-bn', { roles: ['MFC_SUPERVISOR'], centers: ['MFC-BNG-01'] }],
    ['OP-wkr-1', { roles: ['MFC_WORKER'], centers: ['MFC-BJG-01'] }],
    ['OP-admin-1', { roles: ['OPERATOR_ADMIN'], centers: [] }],
  ];
}

/** 반납 인증번호(delivery-execution 0.28.0) — 센터별. 번호는 목 값 */
export interface MockReturnHandover {
  readonly mfcId: string;
  readonly deliveryId: string;
  readonly deliveryNumber: string | null;
  readonly purpose: string | null;
  readonly state: string;
  readonly riderId: string | null;
  readonly code: string;
  readonly failedAttempts: number;
  readonly locked: boolean;
  readonly issuedAt: string;
}

const seedReturnHandovers = (): MockReturnHandover[] => [
  { mfcId: 'MFC-BJG-01', deliveryId: 'DLV-RET-1', deliveryNumber: 'D30000001-2', purpose: 'CLAIM_RETURN', state: 'RETURN_PICKED_UP', riderId: 'RD-31', code: '4821', failedAttempts: 2, locked: false, issuedAt: '2026-11-19T01:00:00.000Z' },
  { mfcId: 'MFC-BJG-01', deliveryId: 'DLV-RET-2', deliveryNumber: null, purpose: 'FAILED_DELIVERY_RETURN', state: 'ASSIGNED', riderId: 'RD-32', code: '1357', failedAttempts: 5, locked: true, issuedAt: '2026-11-19T00:20:00.000Z' },
  { mfcId: 'MFC-MOKPO-01', deliveryId: 'DLV-RET-9', deliveryNumber: 'D30000009-2', purpose: 'MISDELIVERY_RECOVERY', state: 'RETURN_PICKED_UP', riderId: 'RD-39', code: '9999', failedAttempts: 0, locked: false, issuedAt: '2026-11-19T00:00:00.000Z' },
];

/** 품질 사고(quality 0.6.0) — 처리 여부는 조회 때 판정·폐기로 다시 맞춘다(qualityHandlers). seedResolved = 시드에서 이미 처리된 LOT → 처리한 ID */
export interface MockIncident {
  readonly incidentId: string;
  readonly mfcId: string;
  readonly kind: Qual['IncidentKind'];
  readonly origin: 'AUTO' | 'MANUAL';
  readonly description: string | null;
  readonly openedBy: string | null;
  readonly openedAt: string;
  readonly sourceEvent: string | null;
  readonly sourceRef: string | null;
  readonly affectedLots: ReadonlyArray<{ readonly sku: string | null; readonly lotId: string; readonly qty: number }>;
  readonly seedResolved: Readonly<Record<string, string>>;
  readonly closed: { readonly by: string; readonly at: string; readonly reason: string } | null;
  readonly version: number;
}

const seedIncidents = (): Array<[string, MockIncident]> => [
  [
    'QI-1',
    { incidentId: 'QI-1', mfcId: 'MFC-BJG-01', kind: 'DAMAGE', origin: 'AUTO', description: null, openedBy: null, openedAt: '2026-11-19T00:10:00.000Z', sourceEvent: 'LineShortageReported', sourceRef: 'EVT-SHORT-1', affectedLots: [{ sku: 'SKU-MILK-1', lotId: 'LOT-MILK-A', qty: 2 }], seedResolved: {}, closed: null, version: 1 },
  ],
  [
    'QI-2',
    { incidentId: 'QI-2', mfcId: 'MFC-BJG-01', kind: 'CONTAMINATION', origin: 'MANUAL', description: '포장 겉면 오염', openedBy: 'OP-sup-2', openedAt: '2026-11-18T23:00:00.000Z', sourceEvent: null, sourceRef: null, affectedLots: [{ sku: 'SKU-MILK-1', lotId: 'LOT-MILK-B', qty: 5 }], seedResolved: { 'LOT-MILK-B': 'DSP-9' }, closed: null, version: 1 },
  ],
  [
    'QI-9',
    { incidentId: 'QI-9', mfcId: 'MFC-MOKPO-01', kind: 'DAMAGE', origin: 'AUTO', description: null, openedBy: null, openedAt: '2026-11-19T00:00:00.000Z', sourceEvent: 'LineShortageReported', sourceRef: 'EVT-SHORT-9', affectedLots: [{ sku: 'SKU-X', lotId: 'LOT-X', qty: 1 }], seedResolved: {}, closed: null, version: 1 },
  ],
];

export interface MockStaffContact {
  readonly mfcId: string;
  readonly operatorId: string;
  readonly name: string | null;
  readonly phone: string | null;
  readonly email: string | null;
  readonly version: number;
  readonly updatedAt: string | null;
}

/** 센터 직원 연락처(mfc-capacity 0.21.0) — 목 값 */
const seedStaffContacts = (): Array<[string, MockStaffContact]> => [
  ['MFC-BJG-01/OP-wkr-1', { mfcId: 'MFC-BJG-01', operatorId: 'OP-wkr-1', name: null, phone: '010-0000-0201', email: null, version: 1, updatedAt: '2026-11-18T01:00:00.000Z' }],
  ['MFC-MOKPO-01/OP-sup-2', { mfcId: 'MFC-MOKPO-01', operatorId: 'OP-sup-2', name: '센터장 한관리', phone: null, email: 'sel-desk@pmart.test', version: 2, updatedAt: '2026-11-18T02:00:00.000Z' }],
];

export const db = {
  /** 키 = `${mfcId}/${operatorId}` */
  staffContacts: new Map<string, MockStaffContact>(),
  incidents: new Map<string, MockIncident>(),
  returnHandovers: [] as MockReturnHandover[],
  restrictions: new Map<string, MockRestriction>(),
  decisions: new Map<string, MockDecision>(),
  disposals: new Map<string, MockDisposal>(),
  inspections: new Map<string, MockInspection>(),
  countSessions: new Map<string, MockCountSession>(),
  policies: [] as MockPolicy[],
  handlings: [] as MockHandling[],
  unshippable: [] as MockUnshippable[],
  inboundTasks: new Map<string, MockInboundTask>(),
  initialLoads: [] as MockInitialLoad[],
  returnReceipts: new Map<string, MockReturnReceipt>(),
  supplyRequests: new Map<string, MockSupplyRequest>(),
  tasks: new Map<string, MockTask>(),
  shipments: new Map<string, MockShipment>(),
  /** 키 = `${mfcId}/${workerId}` */
  workers: new Map<string, MockWorker>(),
  shifts: new Map<string, MockShift>(),
  /** 센터 휴게 번호(목 — 실서버는 해시만 저장). 키 = mfcId */
  breakPins: new Map<string, { pin: string; updatedAt: string; updatedBy: string }>(),
  /** (capacity 0.33.0) 센터 실사 시간대 — 없으면 기본값(07–08·20–21, version 0) */
  countWindows: new Map<string, { windows: { startTime: string; endTime: string }[]; version: number; updatedBy: string; updatedAt: string }>(),
  assignments: [] as MockAssignment[],
  plans: new Map<string, MockPlan>(),
  moves: new Map<string, MockMove>(),
  stockUnits: [] as MockStockUnit[],
  locations: new Map<string, MockLocation>(),
  locationStateChanges: new Map<string, MockLocationStateChange>(),
  grants: new Map<string, MockGrant>(),
  /** 정지·퇴사(로그인 불가) 운영자 */
  suspended: new Set<string>(),
  sessions: new Map<string, MockSession>(),
  idempotent: new Map<string, { status: number; body: unknown }>(),
  /** 목 본사 승인(approval-service) — 변경 요청·승인. 승인 상태는 조회 두 번째부터 APPROVED(본사가 승인했다고 흉내). */
  changeRequests: new Map<string, { changeRequestId: string; version: number; body: Record<string, unknown>; approvalId: string | null }>(),
  approvals: new Map<string, { approvalId: string; targetRef: string; checks: number; used: boolean }>(),
  seq: 100,
};

export function resetDb(): void {
  db.staffContacts = new Map(seedStaffContacts());
  db.incidents = new Map(seedIncidents());
  db.returnHandovers = seedReturnHandovers();
  db.grants = new Map(seedGrants());
  db.suspended = new Set();
  db.sessions = new Map();
  db.idempotent = new Map();
  db.changeRequests = new Map();
  db.approvals = new Map();
  db.seq = 100;
  db.locations = new Map(seedLocations());
  db.locationStateChanges = new Map();
  db.moves = new Map(seedMoves());
  db.stockUnits = seedStock();
  db.workers = new Map(seedWorkers());
  db.shifts = new Map(seedShifts());
  db.breakPins = new Map();
  db.countWindows = new Map();
  db.assignments = seedAssignments();
  db.plans = new Map();
  db.tasks = new Map(seedTasks());
  db.shipments = new Map(seedShipments());
  db.inboundTasks = new Map(seedInboundTasks());
  db.initialLoads = seedInitialLoads();
  db.returnReceipts = new Map();
  db.supplyRequests = new Map();
  db.countSessions = new Map(seedCountSessions());
  db.policies = seedPolicies();
  db.handlings = seedHandlings();
  db.unshippable = seedUnshippable();
  db.restrictions = new Map(seedRestrictions());
  db.decisions = new Map(seedDecisions());
  db.disposals = new Map(seedDisposals());
  db.inspections = new Map();
  // 검수할 회수품 반입(작업자가 반입 — 관리자가 검수)
  db.returnReceipts.set('RR-1', {
    returnReceiptId: 'RR-1',
    claimId: 'CLM-1',
    returnPickupId: 'RPU-1',
    mfcId: 'MFC-BJG-01',
    purpose: 'CLAIM_RETURN',
    inventoryApplyStatus: 'APPLIED',
    inventoryCommitId: 'CMT-RR-1',
    inspectionState: 'PENDING',
    receivedAt: '2026-11-16T00:10:00.000Z',
    orderId: 'ORD-1',
    toLocationCode: 'RTN-A-01',
    receivedBy: 'OP-wkr-1',
    rejectReason: null,
    lines: [
      { orderLineId: 'OL-1', sku: 'SKU-RAMEN-5', qty: 2, lotId: 'RET-CLM-1', conditionNote: null },
      { orderLineId: 'OL-2', sku: 'SKU-MILK-1', qty: 1, lotId: 'RET-CLM-1', conditionNote: '냉장' },
    ],
    putawayTaskIds: [],
  });
}

resetDb();

export const nextSeq = () => (db.seq += 1);
export const timestamp = () => new Date().toISOString();

/**
 * 브라우저 목 시연용 칸·작업자 — 시험(test/setup)에서는 부르지 않는다(시험 데이터는 위 6칸 그대로).
 * 2026-11-24: 센터 다섯 곳의 도면(features/floor/layouts — 시뮬레이터 평면)의 랙마다 3단 × 2칸을 그 랙의 실제 코드로 만들고
 * 서는 자리(position)를 붙인다 — 실서버처럼 칸 코드·좌표가 도면과 맞는다. 상태(실사 잠김·닫힘·고회전)를 조금 섞는다.
 */
export function seedDemoFloor() {
  const have = new Set([...db.locations.values()].map((l) => `${l.mfcId}/${l.locationCode}`));
  const add = (mfcId: string, code: string, zone: MockLocation['zone'], temp: MockLocation['temperatureZone'], extra: Partial<MockLocation> = {}) => {
    if (have.has(`${mfcId}/${code}`)) return;
    have.add(`${mfcId}/${code}`);
    const [k, v] = location(`LOC-D-${mfcId}-${code}`, mfcId, code, zone, temp, extra);
    db.locations.set(k, v);
  };
  const SEED = 'MFC-BJG-01';
  ['RCV-A-01', 'RCV-C-02'].forEach((c) => add(SEED, c, 'RECEIVING', c.includes('-C-') ? 'CHILLED' : 'AMBIENT'));
  ['PAK-A-01', 'PAK-A-02', 'PAK-A-03', 'PAK-C-04'].forEach((c, i) => add(SEED, c, 'PACKING', c.includes('-C-') ? 'CHILLED' : 'AMBIENT', i === 2 ? { state: 'CLOSED', stateReason: '포장대 수리' } : {}));
  ['DSP-A-01', 'DSP-A-02', 'DSP-C-03'].forEach((c) => add(SEED, c, 'DISPATCH_STAGING', c.includes('-C-') ? 'CHILLED' : 'AMBIENT'));
  add(SEED, 'RTN-A-01', 'RETURN', 'AMBIENT');
  add(SEED, 'DSL-A-01', 'DISPOSAL', 'AMBIENT');
  for (const plan of mockFloorPlans()) {
    let seq = 0;
    plan.racks.forEach((r, i) => {
      const stand = r.stand ?? { x: r.cx, z: r.cz };
      for (let lv = 1; lv <= 3; lv++)
        for (let s = 1; s <= 2; s++) {
          seq += 1;
          // 칸마다 서는 자리 — 랙 긴 변을 따라 조금씩(실서버 칸 position 처럼 칸마다 다름)
          const off = (s - 1.5) * 0.4;
          const tweak: Partial<MockLocation> =
            i % 41 === 7 && lv === 2 ? { state: 'COUNT_LOCKED', stateReason: '순환 실사' } : i % 67 === 13 && lv === 3 && s === 2 ? { state: 'CLOSED', stateReason: '선반 점검' } : i % 9 === 0 && lv === 1 ? { highTurnover: true } : {};
          add(plan.centerId, `${r.code}-${lv}-${String(s).padStart(2, '0')}`, r.reserve ? 'STORAGE' : 'PICKING', r.temp, {
            ...(r.reserve ? { reserveStock: true } : { pickSequence: seq }),
            position: { xM: Math.round((stand.x + (r.along === 'x' ? off : 0)) * 100) / 100, zM: Math.round((stand.z + (r.along === 'z' ? off : 0)) * 100) / 100 },
            ...tweak,
          });
        }
    });
  }
  // 도면 위 작업자 점(작업자 위치 목 — workerPositionSim)이 비어 보이지 않게 시연 작업자 — 업무만 다르게
  const demo: Array<[string, string, Partial<MockWorker> & { taskTypes?: readonly TaskType[] }]> = [
    ['OP-demo-1', '강피커', { taskTypes: ['PICK', 'PACK'] }],
    ['OP-demo-2', '윤피커', { taskTypes: ['PICK'] }],
    ['OP-demo-3', '임피커', { taskTypes: ['PICK', 'PACK'] }],
    ['OP-demo-4', '한피커', { taskTypes: ['PICK'] }],
    ['OP-demo-5', '오피커', { taskTypes: ['PICK', 'PACK'] }],
    ['OP-demo-6', '서포장', { taskTypes: ['PACK'] }],
    ['OP-demo-7', '권포장', { taskTypes: ['PACK'] }],
    ['OP-demo-8', '황입고', { taskTypes: ['PUTAWAY'] }],
    ['OP-demo-9', '안입고', { taskTypes: ['PUTAWAY'] }],
    ['OP-demo-10', '조휴게', { taskTypes: ['PICK'], onBreak: true }],
    ['OP-demo-11', '문이동', { taskTypes: ['MOVE', 'REPLENISH'] }],
    ['OP-demo-12', '배보충', { taskTypes: ['REPLENISH'] }],
  ];
  for (const [id, name, extra] of demo) if (!db.workers.has(`${SEED}/${id}`)) db.workers.set(...worker(id, name, extra));
  // 다른 네 센터 — 센터마다 8명(피킹 4·포장 1·이동 2·입고 1), 이름은 센터 글자로
  const others: ReadonlyArray<readonly [string, string, string]> = [
    ['MFC-MOKPO-01', 'mk', '목'],
    ['MFC-SEJ-01', 'sj', '세'],
    ['MFC-CHC-01', 'cc', '춘'],
    ['MFC-BNG-01', 'bn', '남'],
  ];
  const kinds: ReadonlyArray<readonly [string, readonly TaskType[]]> = [
    ['피커1', ['PICK', 'PACK']],
    ['피커2', ['PICK']],
    ['피커3', ['PICK', 'PACK']],
    ['피커4', ['PICK']],
    ['포장', ['PACK']],
    ['이동1', ['MOVE', 'REPLENISH']],
    ['이동2', ['REPLENISH']],
    ['입고', ['PUTAWAY']],
  ];
  for (const [mfcId, key, ch] of others)
    kinds.forEach(([label, taskTypes], i) => {
      const id = `OP-demo-${key}-${i + 1}`;
      if (!db.workers.has(`${mfcId}/${id}`)) db.workers.set(...worker(id, `${ch}${label}`, { mfcId, taskTypes }));
    });
  // 시연 칸마다 상품 — 온도대에 맞는 상품, 여섯 칸 중 하나는 비움, 다섯 칸 중 하나는 LOT 둘(먼저 들어온 것 + 새로 들어온 것)
  const goods: Readonly<Record<string, ReadonlyArray<readonly [string, string, number]>>> = {
    A: [['SKU-RAMEN-5', '신라면 5입', 240], ['SKU-WATER-2L', '생수 2L', 365], ['SKU-RICE-3', '즉석밥 3입', 270], ['SKU-SNACK-1', '새우깡', 180], ['SKU-TISSUE', '각티슈 3입', 0], ['SKU-COFFEE', '캔커피 6입', 300]],
    C: [['SKU-MILK-1', '서울우유 1L', 9], ['SKU-TOFU', '국산콩 두부 300g', 7], ['SKU-EGG-30', '특란 30구', 18], ['SKU-YOGURT', '플레인 요거트', 14], ['SKU-KIMCHI', '포기김치 1kg', 30]],
    F: [['SKU-DUMPLING', '왕만두 1kg', 270], ['SKU-ICE', '바닐라 아이스크림', 365], ['SKU-PIZZA', '냉동 피자', 180], ['SKU-CHICKEN', '냉동 닭가슴살', 240]],
  };
  const day0 = Date.parse(`${new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(new Date())}T00:00:00Z`);
  const ymd = (offset: number) => new Date(day0 + offset * 86_400_000).toISOString().slice(0, 10);
  let n = 0;
  for (const l of db.locations.values()) {
    if (!l.locationId.startsWith('LOC-D-') || l.state === 'RETIRED' || !/^[ACF]-/.test(l.locationCode)) continue;
    const list = goods[l.locationCode.charAt(0)];
    n += 1;
    if (!list || n % 6 === 0) continue;
    // 같은 랙의 칸은 같은 상품군이 이어지게(랙 번호로 고름)
    const rackNo = Number(l.locationCode.split('-')[2] ?? n);
    const [sku, productName, shelfLife] = list[(rackNo + Math.floor(n / 7)) % list.length]!;
    const lots = n % 5 === 0 ? 2 : 1;
    for (let k = 0; k < lots; k++) {
      const age = k === 0 && lots === 2 ? 6 : (n * 3) % 5; // 먼저 들어온 LOT 는 며칠 더 묵음
      const exp = shelfLife > 0 ? ymd(Math.max(1, shelfLife - age - ((n * 11) % Math.max(2, Math.floor(shelfLife / 3))))) : undefined;
      db.stockUnits.push({
        mfcId: l.mfcId,
        sku,
        productName,
        locationCode: l.locationCode,
        lotId: `LOT-${sku.slice(4)}-${n}-${k + 1}`,
        lotNo: `L${ymd(-age).slice(2).replace(/-/g, '')}-${String((n * 7 + k) % 100).padStart(2, '0')}`,
        ...(exp ? { expiryDate: exp } : {}),
        qualityState: n % 47 === 0 ? 'QUARANTINED' : 'NORMAL',
        workState: 'STORED',
        qty: k === 0 && lots === 2 ? 1 + (n % 4) : 4 + ((n * 7) % 20),
      });
    }
  }
  seedDemoTasks();
}

/** 시연 작업자마다 진행 중·예정 작업(센터 도면 작업자 패널) — 약속은 지금부터 20~110분 뒤라 "약속 초과" 알림은 안 만든다 */
function seedDemoTasks() {
  const now = Date.now();
  const at = (min: number) => new Date(now + min * 60_000).toISOString();
  const base = db.shipments.get('SHP-1');
  const goods = [
    ['서울우유 1L', 'SKU-MILK-1', 'C-P2-03-1-01'],
    ['신라면 5입', 'SKU-RAMEN-5', 'A-P1-05-2-02'],
    ['특란 30구', 'SKU-EGG-30', 'C-P2-11-1-02'],
    ['왕만두 1kg', 'SKU-DUMPLING', 'F-P3-07-2-01'],
    ['생수 2L', 'SKU-WATER-2L', 'A-P1-12-1-01'],
    ['국산콩 두부 300g', 'SKU-TOFU', 'C-P2-08-3-02'],
    ['바닐라 아이스크림', 'SKU-ICE', 'F-P3-15-1-02'],
    ['즉석밥 3입', 'SKU-RICE-3', 'A-P1-21-2-01'],
  ] as const;
  const plan: ReadonlyArray<readonly [string, 'PICK' | 'PACK', 'IN_PROGRESS' | 'ASSIGNED', number]> = [
    ['OP-demo-1', 'PICK', 'IN_PROGRESS', 0], ['OP-demo-1', 'PACK', 'ASSIGNED', 1],
    ['OP-demo-2', 'PICK', 'IN_PROGRESS', 2], ['OP-demo-2', 'PICK', 'ASSIGNED', 3], ['OP-demo-2', 'PICK', 'ASSIGNED', 4],
    ['OP-demo-3', 'PICK', 'IN_PROGRESS', 5],
    ['OP-demo-4', 'PICK', 'IN_PROGRESS', 6], ['OP-demo-4', 'PICK', 'ASSIGNED', 7],
    ['OP-demo-5', 'PACK', 'IN_PROGRESS', 1],
    ['OP-demo-6', 'PACK', 'IN_PROGRESS', 3], ['OP-demo-6', 'PACK', 'ASSIGNED', 6],
    ['OP-demo-7', 'PACK', 'ASSIGNED', 0],
    ['OP-demo-10', 'PICK', 'ASSIGNED', 2],
  ];
  plan.forEach(([workerId, taskType, state, g], i) => {
    const taskId = `TASK-DEMO-${i + 1}`;
    if (db.tasks.has(taskId)) return;
    const shipmentId = `SHP-DEMO-${i + 1}`;
    // 포장 단계는 배차 요청됨(약속 = 지금 + 25~95분 — 초과·임박 알림은 안 만든다), 피킹 단계는 요청 전
    const dispatchRequest = taskType === 'PACK' ? { shipmentId, trigger: 'MANUAL' as const, estimatedPackMinutes: 10, estimatedReadyAt: at(25 + i * 5), requestedAt: at(-5), requestedBy: workerId } : null;
    if (base && !db.shipments.has(shipmentId)) db.shipments.set(shipmentId, { ...base, shipmentId, orderId: `ORD-DEMO-${i + 1}`, orderNumber: String(20001100 + i), dispatchRequest, packages: [] });
    const lineN = 2 + (i % 4);
    const lines = Array.from({ length: lineN }, (_, k) => {
      const [productName, sku, locationId] = goods[(g + k) % goods.length]!;
      const planned = 1 + ((i + k) % 3);
      const done = state === 'IN_PROGRESS' && k < Math.ceil(lineN / 2) ? planned : 0;
      return {
        taskLineId: `${taskId}-L${k + 1}`,
        orderLineId: `OL-${taskId}-${k + 1}`,
        sku,
        productName,
        barcode: null,
        locationId,
        lotId: null,
        expiresOn: null,
        picks: [],
        plannedQty: planned,
        completedQty: done,
        cancelledQty: 0,
        remainingQty: planned - done,
        pendingQty: 0,
      };
    });
    const [id, t] = task(taskId, {
      taskType,
      state,
      shipmentId,
      fulfillmentId: `FUL-DEMO-${i + 1}`,
      assignment: { workerId, assignmentVersion: 1, asOf: { asOf: at(-5), freshness: 'CURRENT' } },
      lines,
      createdAt: at(-15 - i),
      promisedReadyAt: at(20 + i * 7),
      lastActivityAt: state === 'IN_PROGRESS' ? at(-2) : null,
      ...(taskType === 'PACK' ? { packingLocations: [`PAK-A-0${1 + (i % 2)}`] } : {}),
    });
    db.tasks.set(id, t);
  });
}

/**
 * 브라우저 목 — 다른 네 센터(목포·세종·춘천·부산남구)에도 시연 기록(2026-11-24 사용자 "목 웹 다른 센터들에도 목 데이터 넣어줘").
 * 부산진구 기록을 센터마다 옮긴다(demoCenters.cloneForCenter — 센터·기록 ID·화면 번호·작업자·선반 칸을 그 센터 것으로).
 * 칸·재고·작업자는 seedDemoFloor 가 센터마다 따로 만든다. seedDemoFloor 뒤에 부른다. 시험에서는 부르지 않는다.
 */
export function seedDemoCenters() {
  enableDemoCenters();
  addToMap(db.staffContacts);
  addToMap(db.incidents);
  addToArray(db.returnHandovers);
  addToMap(db.restrictions);
  addToMap(db.decisions);
  addToMap(db.disposals);
  addToMap(db.countSessions);
  addToArray(db.policies);
  addToArray(db.handlings);
  addToArray(db.unshippable);
  addToMap(db.inboundTasks);
  addToArray(db.initialLoads);
  addToMap(db.returnReceipts);
  addToMap(db.supplyRequests);
  addToMap(db.tasks);
  addToMap(db.shipments);
  addToMap(db.shifts);
  addToArray(db.assignments);
  addToMap(db.moves);
}
