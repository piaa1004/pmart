import 'package:dio/dio.dart';
import 'package:pmart_api_mfc_fulfillment/pmart_api_mfc_fulfillment.dart'
    as api;
import 'package:pmart_core/pmart_core.dart';

import '../../../shared/codes.dart';
import '../domain/task_list.dart';
import 'task_repository.dart';

/// 목 구현. 계약(`mfc-fulfillment-service.yaml`) 모양 JSON 을 생성 모델로 읽는다.
///
/// - task-mock-1: 배정된 피킹(4행, 출하 shp-1). 피킹이 끝나면 같은 주문의 패킹 shp-1-PACK 이
///   같은 작업자에게 배정된다(피킹·패킹 동일 인원 — 업무 문서 §7-6, 서버 보장 capacity 0.19.0).
///   PACK 실행은 422(밀봉이 PACK 실적) — 다 밀봉되면 [shipmentReady] 로 PACK 이 COMPLETED.
/// - task-mock-2: 진행 중 패킹(출하 shp-2) — [packDemo] 일 때만(패킹 화면 단독 시험).
/// - task-mock-3: 막힌 피킹(결품 보고).
/// - task-mock-4: 다른 작업자가 이미 시작한 피킹(ALREADY_STARTED 시연).
base class MockTaskRepository implements TaskRepository {
  MockTaskRepository({
    this.latency = const Duration(milliseconds: 300),
    bool packDemo = false,
  }) {
    _tasks
      ..['task-mock-1'] = _pickTask()
      ..['shp-1-PACK'] = _packOf(_pickTask(), 'shp-1-PACK')
      ..['shp-9-RETURN'] = returnTask();
    if (packDemo) {
      _tasks['task-mock-2'] = {
        'taskId': 'task-mock-2',
        'taskType': 'PACK',
        'state': 'IN_PROGRESS',
        'version': 3,
        'mfcId': 'MFC-MOCK-01',
        'shipmentId': 'shp-2',
        'assignment': {'workerId': workerId, 'assignmentVersion': 1},
        'activeStart': {
          'requestId': 'start-mock-2',
          'workerId': workerId,
          'startedAt': '2026-10-24T06:20:00Z',
        },
        'lineCount': 3,
        'plannedQty': 4,
        'headline': {'productName': '그릭요거트 플레인 400g', 'otherLineCount': 2},
        'remainingQty': 4,
        'lines': [
          {
            'taskLineId': 'task-mock-2-l1',
            'orderLineId': 'ol-1',
            'sku': 'E-00000002',
            'productName': '그릭요거트 플레인 400g',
            'barcode': yogurtBarcode,
            'plannedQty': 1,
            'completedQty': 0,
            'cancelledQty': 0,
            'remainingQty': 1,
            'pendingQty': 0,
          },
          {
            'taskLineId': 'task-mock-2-l2',
            'orderLineId': 'ol-2',
            'sku': 'E-00000001',
            'productName': '서울우유 1L',
            'barcode': milkBarcode,
            'plannedQty': 2,
            'completedQty': 0,
            'cancelledQty': 0,
            'remainingQty': 2,
            'pendingQty': 0,
          },
          // 냉동 — 냉장과 같은 봉투에 담을 수 없다(온도별 포장).
          {
            'taskLineId': 'task-mock-2-l3',
            'orderLineId': 'ol-4',
            'sku': 'E-00000031',
            'productName': '냉동 왕만두 1kg',
            'barcode': dumplingBarcode,
            'plannedQty': 1,
            'completedQty': 0,
            'cancelledQty': 0,
            'remainingQty': 1,
            'pendingQty': 0,
          },
        ],
      };
    }
    _tasks
      ..['task-mock-3'] = {
        ..._pickTask(id: 'task-mock-3'),
        'state': 'BLOCKED',
        'blockReason': '결품 보고(고객 확인 대기)',
      }
      ..['task-mock-4'] = {
        ..._pickTask(id: 'task-mock-4'),
        'assignment': {'workerId': workerId, 'assignmentVersion': 1},
      };
  }

  final Duration latency;
  static const workerId = 'OP-mock-1';

  /// 취소품 복귀 작업(집품 뒤 취소된 주문의 요거트 2개 — 포장 위치 PAK-C-03 → 선반).
  static Map<String, Object?> returnTask() => {
    'taskId': 'shp-9-RETURN',
    'taskType': 'RETURN',
    'state': 'ASSIGNED',
    'version': 1,
    'mfcId': 'MFC-MOCK-01',
    'shipmentId': 'shp-9',
    'assignment': {'workerId': workerId, 'assignmentVersion': 1},
    'lineCount': 1,
    'plannedQty': 2,
    'remainingQty': 2,
    'lines': [
      {
        'taskLineId': 'shp-9-RETURN:ol-91',
        'orderLineId': 'ol-91',
        'sku': 'E-00000002',
        'productName': '그릭요거트 플레인 400g',
        'barcode': yogurtBarcode,
        'lotId': 'LOT-Y-1024',
        'plannedQty': 2,
        'completedQty': 0,
        'cancelledQty': 0,
        'remainingQty': 2,
        'pendingQty': 0,
        'picks': [
          {
            'lotId': 'LOT-Y-1024',
            'remainingQty': 2,
            'locations': [
              {'locationCode': 'PAK-C-03', 'qty': 2},
            ],
            'suggestedToLocations': ['C-S1-01-1-01'],
          },
        ],
      },
    ],
  };
  static const milkBarcode = '8801115114154';
  static const yogurtBarcode = '8801115220015';

  /// 요거트 지시 LOT 번호(GS1 (10), inventory 0.21.0).
  static const yogurtLotNo = 'L261105001';

  /// 요거트 점포 바코드(299…) — 같은 상품의 두 번째 활성 바코드.
  static const yogurtStoreBarcode = '2990000000024';
  static const chipsBarcode = '8801019606557';
  static const dumplingBarcode = '8801007310014';

  final _tasks = <String, Map<String, Object?>>{};
  final _startsByKey = <String, Map<String, Object?>>{};
  final _executions =
      <
        String,
        ({String taskId, Map<String, Object?> payload, int polls, String state})
      >{};
  final _executionByKey = <String, String>{};
  int _exeSeq = 0;

  /// 작업 → 집품한 장바구니(한 출고 = 한 장바구니, 409 CART_MISMATCH).
  final _pickCart = <String, String>{};

  /// 다음 시작 n회를 503 DEPENDENCY_UNAVAILABLE(시작 안 됨)로 만든다.
  int startUnavailable = 0;

  /// 다음 시작을 "점유는 됐지만 응답 잃음"으로 만든다.
  bool loseNextStartResponse = false;

  /// 연결이 끊긴 상태(실행 전송이 서버에 닿지 않는다).
  bool offline = false;

  /// 다음 실행 응답을 1회 잃는다(서버는 접수함).
  bool loseNextExecutionResponse = false;

  /// 피킹이 끝나 열린 패킹을 READY 로 둔다 — 실서버에서 배정 사건이 fulfillment 에 닿기 전(배정은 capacity 에 있다).
  bool packReadyBeforeAssignmentEvent = false;

  /// capacity 쪽 배정 버전(작업 ID → 버전). 있으면 시작 판정은 이 값과 비교한다 — 작업 상세의 배정 버전은
  /// 배정 사건이 닿기 전이라 옛 값이다(실서버 TaskRules.startRejection 은 capacity 배정과 비교).
  final Map<String, int> capacityAssignmentVersions = {};

  /// 실행이 재고 반영까지 몇 번 조회해야 하는지.
  int confirmPolls = 1;

  final sentExecutionKeys = <String>[];

  /// 처음 보낸 실행 본문(같은 키 재전송은 한 번만).
  final sentPayloads = <Map<String, Object?>>[];

  Future<void> _wait() => Future<void>.delayed(latency);

  /// 피킹 작업의 같은 주문 패킹 — 피킹이 끝나기 전에는 대기(WAITING).
  static Map<String, Object?> _packOf(Map<String, Object?> pick, String id) => {
    'taskId': id,
    'taskType': 'PACK',
    'state': 'WAITING',
    'version': 1,
    'mfcId': pick['mfcId'],
    'shipmentId': pick['shipmentId'],
    'assignment': {'workerId': workerId, 'assignmentVersion': 1},
    'lineCount': (pick['lines']! as List).length,
    'plannedQty': pick['plannedQty'],
    'remainingQty': pick['plannedQty'],
    'lines': [
      for (final l in (pick['lines']! as List).cast<Map<String, Object?>>())
        {
          'taskLineId': '$id:${l['orderLineId']}',
          'orderLineId': l['orderLineId'],
          'sku': l['sku'],
          'productName': l['productName'],
          'barcode': l['barcode'],
          'plannedQty': l['plannedQty'],
          'completedQty': 0,
          'cancelledQty': 0,
          'remainingQty': l['plannedQty'],
          'pendingQty': 0,
        },
    ],
  };

  static Map<String, Object?> _pickTask({String id = 'task-mock-1'}) => {
    'taskId': id,
    'taskType': 'PICK',
    'state': 'ASSIGNED',
    'version': 1,
    'mfcId': 'MFC-MOCK-01',
    'fulfillmentId': 'ful-1',
    'shipmentId': 'shp-1',
    'assignment': {'workerId': workerId, 'assignmentVersion': 2},
    'lineCount': 4,
    'plannedQty': 5,
    'headline': {'productName': '그릭요거트 플레인 400g', 'otherLineCount': 3},
    'completedQty': 0,
    'remainingQty': 5,
    'promisedReadyAt': '2026-10-24T06:20:00Z',
    'createdAt': '2026-10-24T06:00:00Z',
    'lines': [
      {
        'taskLineId': '$id-l1',
        'orderLineId': 'ol-1',
        'sku': 'E-00000002',
        'productName': '그릭요거트 플레인 400g',
        'barcode': yogurtBarcode,
        'barcodes': [yogurtBarcode, yogurtStoreBarcode],
        'locationId': 'C-S1-01-1-01',
        'lotId': 'LOT-Y-1024',
        'expiresOn': '2026-11-05',
        'picks': [
          {
            'lotId': 'LOT-Y-1024',
            'lotNo': yogurtLotNo,
            'expiresOn': '2026-11-05',
            'remainingQty': 1,
            'visitSeq': 1,
            'pickStatus': 'OK',
            'locations': [
              {'locationCode': 'C-S1-01-1-01', 'qty': 6, 'allocatedQty': 1},
            ],
          },
        ],
        'plannedQty': 1,
        'completedQty': 0,
        'cancelledQty': 0,
        'remainingQty': 1,
        'pendingQty': 0,
      },
      {
        'taskLineId': '$id-l2',
        'orderLineId': 'ol-2',
        'sku': 'E-00000001',
        'productName': '서울우유 1L',
        'barcode': milkBarcode,
        'locationId': 'C-S1-02-2-05',
        'lotId': 'LOT-M-1022',
        'expiresOn': '2026-10-30',
        'picks': [
          {
            'lotId': 'LOT-M-1022',
            'expiresOn': '2026-10-30',
            'remainingQty': 2,
            'visitSeq': 2,
            // 2개가 두 칸에 나뉘어 있으면 서버는 두 칸 모두에 배정한다.
            'pickStatus': 'OK',
            'unallocatedQty': 0,
            'locations': [
              {'locationCode': 'C-S1-02-2-05', 'qty': 1, 'allocatedQty': 1},
              {'locationCode': 'C-S2-04-1-10', 'qty': 3, 'allocatedQty': 1},
            ],
          },
        ],
        'plannedQty': 2,
        'completedQty': 0,
        'cancelledQty': 0,
        'remainingQty': 2,
        'pendingQty': 0,
      },
      // 방문 순서: 냉장 → 냉동 → 상온(서버 계산).
      {
        'taskLineId': '$id-l4',
        'orderLineId': 'ol-4',
        'sku': 'E-00000031',
        'productName': '냉동 왕만두 1kg',
        'barcode': dumplingBarcode,
        'locationId': 'F-S1-01-1-03',
        'lotId': 'LOT-D-1101',
        'expiresOn': '2027-05-01',
        'picks': [
          {
            'lotId': 'LOT-D-1101',
            'expiresOn': '2027-05-01',
            'remainingQty': 1,
            'visitSeq': 3,
            'pickStatus': 'OK',
            'locations': [
              {'locationCode': 'F-S1-01-1-03', 'qty': 5, 'allocatedQty': 1},
            ],
          },
        ],
        'plannedQty': 1,
        'completedQty': 0,
        'cancelledQty': 0,
        'remainingQty': 1,
        'pendingQty': 0,
      },
      {
        'taskLineId': '$id-l3',
        'orderLineId': 'ol-3',
        'sku': 'E-00000005',
        'productName': '감자칩 오리지널 110g',
        'barcode': chipsBarcode,
        'locationId': 'A-S3-01-1-10',
        'picks': [
          {
            'lotId': 'LOT-C-0901',
            'remainingQty': 1,
            'visitSeq': 4,
            'pickStatus': 'OK',
            'locations': [
              {'locationCode': 'A-S3-01-1-10', 'qty': 12, 'allocatedQty': 1},
            ],
          },
        ],
        'plannedQty': 1,
        'completedQty': 0,
        'cancelledQty': 0,
        'remainingQty': 1,
        'pendingQty': 0,
      },
    ],
  };

  @override
  Future<TaskList> myTasks(String mfcId, {bool blocked = false}) async {
    await _wait();
    final items = [
      for (final t in _tasks.values)
        if ((t['state'] == 'BLOCKED') == blocked &&
            (blocked ||
                t['state'] == 'ASSIGNED' ||
                t['state'] == 'IN_PROGRESS'))
          {
            for (final e in t.entries)
              if (e.key != 'lines') e.key: e.value,
          },
    ];
    return taskListFromContract(
      api.ListTasks200Response.fromJson({
        'items': items,
        'page': {'nextCursor': null, 'size': 50},
        'asOf': {'asOf': '2026-10-24T06:05:00Z', 'freshness': 'CURRENT'},
      }),
    );
  }

  @override
  Future<TaskList> centerTasks(
    String mfcId, {
    required List<TaskState> states,
  }) async {
    await _wait();
    final items = [
      for (final t in _tasks.values)
        if (states.contains(TaskState.fromWire(t['state'] as String?)))
          {
            for (final e in t.entries)
              if (e.key != 'lines') e.key: e.value,
          },
    ];
    return taskListFromContract(
      api.ListTasks200Response.fromJson({
        'items': items,
        'page': {'nextCursor': null, 'size': 50},
        'asOf': {'asOf': '2026-10-24T06:05:00Z', 'freshness': 'CURRENT'},
      }),
    );
  }

  /// 목 작업 JSON(테스트에서 상태를 바꿀 때 쓴다).
  Map<String, Object?> taskJson(String taskId) => _tasks[taskId]!;

  /// 목 작업 ID(다음 작업 받기 목이 고른다).
  Iterable<String> get taskIds => _tasks.keys;

  @override
  Future<TaskDetailView> task(String taskId) async {
    await _wait();
    final t = _tasks[taskId];
    if (t == null) {
      throw const ProblemFailure(
        Problem(status: 404, code: ProblemCode.notFound),
      );
    }
    return taskDetailFromContract(api.TaskDetail.fromJson(t));
  }

  @override
  Future<StartOutcome> start(
    String taskId, {
    required String workerId,
    required int assignmentVersion,
    String? deviceId,
    required IdempotencyKey key,
  }) async {
    await _wait();
    final recorded = _startsByKey[key.value];
    if (recorded != null) return _startOutcome(recorded);
    if (startUnavailable > 0) {
      startUnavailable--;
      // 판정 기록 없음 → 같은 키로 다시 보내면 처음부터 판정한다.
      return startFailureToOutcome(
        const UnknownResultFailure(
          httpStatus: 503,
          problem: Problem(
            status: 503,
            code: TaskProblemCode.dependencyUnavailable,
          ),
        ),
      );
    }
    final t = _tasks[taskId]!;
    final assignment = t['assignment']! as Map<String, Object?>;
    final String? reject;
    if (taskId == 'task-mock-4') {
      reject = TaskProblemCode.alreadyStarted;
    } else if (t['state'] != 'ASSIGNED' && t['state'] != 'READY') {
      // 서버와 같게 READY·ASSIGNED 만 시작(TaskRules.startRejection)
      reject = TaskProblemCode.invalidState;
    } else if (assignment['workerId'] != workerId) {
      reject = TaskProblemCode.notAssignee;
    } else if ((capacityAssignmentVersions[taskId] ??
            assignment['assignmentVersion']) !=
        assignmentVersion) {
      reject = TaskProblemCode.versionConflict;
    } else {
      reject = null;
    }
    final decision = {
      'outcome': reject == null ? 'STARTED' : 'REJECTED',
      'rejectCode': reject,
    };
    _startsByKey[key.value] = decision;
    if (reject == null) {
      t
        ..['state'] = 'IN_PROGRESS'
        ..['version'] = (t['version']! as int) + 1
        ..['activeStart'] = {
          'requestId': key.value,
          'workerId': workerId,
          'deviceId': deviceId,
          'startedAt': '2026-10-24T06:06:00Z',
        };
    }
    if (loseNextStartResponse) {
      loseNextStartResponse = false;
      return startFailureToOutcome(
        UnknownResultFailure(
          requestId: key.value,
          transport: DioExceptionType.receiveTimeout,
        ),
      );
    }
    return _startOutcome(decision);
  }

  StartOutcome _startOutcome(Map<String, Object?> d) =>
      d['outcome'] == 'STARTED'
      ? const StartApplied()
      : StartRejected(d['rejectCode']! as String);

  @override
  Future<SendResult> sendExecution(QueueItem item) async {
    await _wait();
    if (!sentExecutionKeys.contains(item.id)) sentPayloads.add(item.payload);
    sentExecutionKeys.add(item.id);
    if (offline) {
      return executionFailureToSend(
        const UnknownResultFailure(transport: DioExceptionType.connectionError),
      );
    }
    final existing = _executionByKey[item.id];
    if (existing != null) return SendAccepted(resultId: existing);
    // PACK 실행은 받지 않는다 — 포장 밀봉이 PACK 실적(fulfillment 계약 executionType "PACK 은 422").
    if (item.payload['executionType'] == 'PACK') {
      return executionFailureToSend(
        const ProblemFailure(
          Problem(status: 422, code: 'UNSUPPORTED_EXECUTION'),
        ),
      );
    }
    final t = _tasks[item.targetId]!;
    final assignment = t['assignment']! as Map<String, Object?>;
    if (t['state'] != 'IN_PROGRESS') {
      return executionFailureToSend(
        const ProblemFailure(
          Problem(status: 409, code: TaskProblemCode.invalidState),
        ),
      );
    }
    // 재배정 뒤 전임의 늦은 실적은 버전 충돌로 거절된다.
    if (item.payload['assignmentVersion'] != assignment['assignmentVersion']) {
      return executionFailureToSend(
        const ProblemFailure(
          Problem(status: 409, code: TaskProblemCode.versionConflict),
        ),
      );
    }
    // 집품 도착지 = 장바구니(fulfillment 0.8.0 — 실서버와 같게 판정).
    if (item.kind == FieldCommandKind.pickExecution &&
        item.payload['executionType'] != 'RETURN') {
      final lines = (item.payload['lines']! as List)
          .cast<Map<String, Object?>>();
      // 결품 보고는 집품과 섞지 않은 한 줄(pickedQty 0 + shortage)만 — 실서버 TaskService.record 와 같게 400.
      if (lines.any((l) => l['shortage'] != null) &&
          (lines.length != 1 ||
              ((lines.single['pickedQty'] as int?) ?? 0) != 0)) {
        return executionFailureToSend(
          const ProblemFailure(
            Problem(status: 400, code: ProblemCode.validationFailed),
          ),
        );
      }
      final picked = lines.any((l) => ((l['pickedQty'] as int?) ?? 0) > 0);
      final to = item.payload['toLocation'] as String?;
      if (picked && (to == null || to.isEmpty)) {
        return executionFailureToSend(
          const ProblemFailure(
            Problem(status: 400, code: TaskProblemCode.toLocationRequired),
          ),
        );
      }
      if (picked && to != null) {
        if (!isCartLocation(to) && !to.startsWith('PAK-')) {
          return const SendRejected(TaskProblemCode.locationZoneMismatch);
        }
        final used = _pickCart[item.targetId];
        if (used != null && used != to) {
          return executionFailureToSend(
            const ProblemFailure(
              Problem(status: 409, code: TaskProblemCode.cartMismatch),
            ),
          );
        }
        _pickCart[item.targetId] = to;
      }
    }
    final id = 'exe-${++_exeSeq}';
    _executionByKey[item.id] = id;
    _executions[id] = (
      taskId: item.targetId,
      payload: item.payload,
      polls: 0,
      state: 'INVENTORY_PENDING',
    );
    _applyPending(t, item.payload, pending: true);
    if (loseNextExecutionResponse) {
      loseNextExecutionResponse = false;
      return executionFailureToSend(
        UnknownResultFailure(
          requestId: item.id,
          transport: DioExceptionType.receiveTimeout,
        ),
      );
    }
    return SendAccepted(resultId: id);
  }

  /// 출고의 집은 수량이 다 밀봉됨(목 패킹 저장소가 알린다) → 그 출고의 PACK 을 서버처럼 COMPLETED 로.
  void shipmentReady(String shipmentId) {
    for (final t in _tasks.values) {
      if (t['taskType'] == 'PACK' &&
          t['shipmentId'] == shipmentId &&
          t['state'] == 'IN_PROGRESS') {
        t
          ..['state'] = 'COMPLETED'
          ..['version'] = (t['version']! as int) + 1;
      }
    }
  }

  /// 접수분은 pendingQty, 반영분은 completedQty·remainingQty 로 옮긴다.
  void _applyPending(
    Map<String, Object?> t,
    Map<String, Object?> payload, {
    required bool pending,
  }) {
    final lines = (t['lines']! as List).cast<Map<String, Object?>>();
    for (final l in (payload['lines']! as List).cast<Map<String, Object?>>()) {
      final line = lines.firstWhere(
        (x) => x['orderLineId'] == l['orderLineId'],
      );
      final qty = l['pickedQty']! as int;
      final shortage = (l['shortage'] as Map?)?['qty'] as int? ?? 0;
      if (pending) {
        line['pendingQty'] = (line['pendingQty'] as int? ?? 0) + qty;
      } else {
        line
          ..['pendingQty'] = (line['pendingQty'] as int? ?? 0) - qty
          ..['completedQty'] = (line['completedQty']! as int) + qty
          ..['remainingQty'] = (line['remainingQty']! as int) - qty - shortage;
        if (shortage > 0) t['state'] = 'BLOCKED';
        _consumePick(line, l, payload['fromLocation'] as String?, qty);
      }
    }
    final allDone = lines.every(
      (l) => l['remainingQty'] == 0 && (l['pendingQty'] as int? ?? 0) == 0,
    );
    if (!pending && allDone && t['state'] == 'IN_PROGRESS') {
      t['state'] = 'COMPLETED';
      // 피킹이 끝나면 같은 주문의 패킹이 같은 작업자에게 열린다.
      if (t['taskType'] == 'PICK') {
        for (final x in _tasks.values) {
          if (x['taskType'] == 'PACK' &&
              x['shipmentId'] == t['shipmentId'] &&
              x['state'] == 'WAITING') {
            x['state'] = packReadyBeforeAssignmentEvent ? 'READY' : 'ASSIGNED';
            if (packReadyBeforeAssignmentEvent) {
              // capacity 는 피커에게 새 배정(버전 +1) — 상세는 아직 옛 버전.
              final a = x['assignment'] as Map?;
              capacityAssignmentVersions[x['taskId']! as String] =
                  ((a?['assignmentVersion'] as int?) ?? 0) + 1;
            }
          }
        }
      }
    }
    t['version'] = (t['version']! as int) + 1;
  }

  /// 반영된 집품만큼 LOT 조각·칸 잔량을 줄인다(다음 칸 지시가 바뀐다).
  void _consumePick(
    Map<String, Object?> line,
    Map<String, Object?> exe,
    String? from,
    int qty,
  ) {
    if (qty <= 0) return;
    final picks = (line['picks'] as List?)?.cast<Map<String, Object?>>();
    final p = picks?.where((p) => p['lotId'] == exe['lotId']).firstOrNull;
    if (p == null) return;
    final left = (p['remainingQty'] as int? ?? 0) - qty;
    p['remainingQty'] = left < 0 ? 0 : left;
    if (left <= 0) p['pickStatus'] = 'DONE';
    final locs = (p['locations'] as List?)?.cast<Map<String, Object?>>();
    final c = locs?.where((c) => c['locationCode'] == from).firstOrNull;
    if (c == null) return;
    c['qty'] = (c['qty'] as int? ?? 0) - qty;
    final a = (c['allocatedQty'] as int? ?? 0) - qty;
    c['allocatedQty'] = a < 0 ? 0 : a;
  }

  /// 목 거절 사유(executionId → 사유). 시험이 넣는다.
  final Map<String, ExecutionReject> rejects = {};

  @override
  Future<ExecutionReject?> executionReject(
    String taskId,
    String executionId,
  ) async {
    await _wait();
    return rejects[executionId];
  }

  @override
  Future<ConfirmResult> execution(String taskId, String executionId) async {
    await _wait();
    final e = _executions[executionId];
    if (e == null) return ConfirmResult.unknown;
    if (e.state == 'APPLIED') return ConfirmResult.applied;
    final polls = e.polls + 1;
    if (polls < confirmPolls) {
      _executions[executionId] = (
        taskId: e.taskId,
        payload: e.payload,
        polls: polls,
        state: e.state,
      );
      return ConfirmResult.pending;
    }
    _executions[executionId] = (
      taskId: e.taskId,
      payload: e.payload,
      polls: polls,
      state: 'APPLIED',
    );
    _applyPending(_tasks[e.taskId]!, e.payload, pending: false);
    return executionStateToConfirm(
      api.TaskExecution.fromJson({
        'executionId': executionId,
        'state': 'APPLIED',
      }).state?.value,
    );
  }
}
