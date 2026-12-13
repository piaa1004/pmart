import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_api_mfc_inbound/pmart_api_mfc_inbound.dart' as ib;
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_core/testing.dart';

import 'package:mfc_app/features/quality/data/mock_quality_repository.dart';
import 'package:mfc_app/features/quality/data/quality_repository.dart';
import 'package:mfc_app/features/quality/domain/quality.dart';
import 'package:mfc_app/features/stock_count/data/mock_stock_count_repository.dart';
import 'package:mfc_app/features/stock_count/data/stock_count_repository.dart';
import 'package:mfc_app/features/stock_count/domain/stock_count.dart';
import 'package:mfc_app/features/stock_move/data/mock_stock_move_repository.dart';
import 'package:mfc_app/features/stock_move/data/stock_move_repository.dart';
import 'package:mfc_app/features/stock_move/domain/stock_move.dart';
import 'package:mfc_app/shared/field_outcome.dart';
import 'package:mfc_app/shared/providers.dart';

Dio _dio(FakeAdapter a) => createPmartDio(
  baseUrl: 'http://test.invalid/api/v1',
  sourceSystem: sourceSystem,
  tokens: TokenStore(MemoryKeyValueStore()),
  refresher: (_) async => null,
  adapter: a,
  delay: (_) async {},
);

Map<String, dynamic> _body(RequestOptions o) =>
    jsonDecode(o.data as String) as Map<String, dynamic>;

const _task = {
  'taskId': 'TSK-INS-mock-1',
  'taskType': 'INSPECT',
  'mfcId': 'MFC-1',
  'receiptId': 'rcp-1',
  'sku': 'S-1',
  'lotId': 'L-1',
  'locationCode': 'RCV-C-01',
  'plannedQty': 12,
  'doneQty': 0,
  'state': 'READY',
  'version': 1,
};

const _move = {
  'moveId': 'MV-mock-1',
  'kind': 'REPLENISH',
  'state': 'ACTIVE',
  'sku': 'S-1',
  'lotId': 'L-1',
  'fromLocation': 'C-R1-01-1-01',
  'toLocation': 'C-S1-02-2-05',
  'qty': 6,
  'pickedQty': 6,
  'droppedQty': 0,
  'onCartQty': 6,
  'cartLocation': 'CRT-C-01',
};

void main() {
  group(
    '품질검사 연결(mfc-inbound inbound-tasks · mfc-quality return-inspections)',
    () {
      test(
        '입고 품질검사: 경로·멱등키·본문(판정·LOT·소비기한·제조일), APPLIED 만 확정, CAPTURED·503 은 불명',
        () async {
          var i = 0;
          final a = FakeAdapter((_, _) async {
            i++;
            return switch (i) {
              1 => const FakeReply(
                200,
                body: {
                  'executionId': 'exe-1',
                  'taskId': 'TSK-INS-mock-1',
                  'applyStatus': 'APPLIED',
                  'inventoryCommitId': 'c-1',
                  'createdTaskIds': ['TSK-PUT-mock-1'],
                  'task': _task,
                },
              ),
              2 => const FakeReply(
                200,
                body: {
                  'executionId': 'exe-2',
                  'taskId': 'TSK-INS-mock-1',
                  'applyStatus': 'CAPTURED',
                },
              ),
              3 => const FakeReply(
                200,
                body: {
                  'executionId': 'exe-3',
                  'taskId': 'TSK-INS-mock-1',
                  'applyStatus': 'REJECTED',
                  'rejectReason': 'LOT_EXPIRED',
                },
              ),
              _ => FakeReply.problem(503, problemBody('UNKNOWN_RESULT')),
            };
          });
          final r = ApiQualityRepository(_dio(a));
          Future<FieldOutcome<InboundTaskExecutionView>> send() =>
              r.inspect('TSK-INS-mock-1', const [
                InspectionResult(
                  qty: 10,
                  quarantined: false,
                  sourceLotRef: 'A123',
                  expiryDate: '2026-11-30',
                  manufactureDate: '2026-11-01',
                ),
                InspectionResult(qty: 2, quarantined: true),
              ], key: IdempotencyKey('k-1'));

          final first = await send();
          expect(first, isA<FieldDone<InboundTaskExecutionView>>());
          expect(
            (first as FieldDone<InboundTaskExecutionView>).value.createdTaskIds,
            ['TSK-PUT-mock-1'],
          );
          expect(await send(), isA<FieldUnknown<InboundTaskExecutionView>>());
          expect(
            await send(),
            isA<FieldRejected<InboundTaskExecutionView>>().having(
              (x) => x.code,
              'code',
              'LOT_EXPIRED',
            ),
          );
          expect(await send(), isA<FieldUnknown<InboundTaskExecutionView>>());

          final req = a.requests.first;
          expect(
            req.uri.path,
            '/api/v1/inbound-tasks/TSK-INS-mock-1/inspections',
          );
          expect(req.headers['Idempotency-Key'], 'k-1');
          final results = _body(req)['results'] as List;
          expect(results[0], {
            'qty': 10,
            'resultQuality': 'NORMAL',
            'sourceLotRef': 'A123',
            'expiryDate': '2026-11-30',
            'manufactureDate': '2026-11-01',
          });
          expect((results[1] as Map)['resultQuality'], 'QUARANTINED');
        },
      );

      test('입고 작업 목록: READY·유형 거르기, 적치 경로', () async {
        final a = FakeAdapter(
          (o, _) async => o.method == 'GET'
              ? const FakeReply(
                  200,
                  body: {
                    'items': [_task],
                  },
                )
              : const FakeReply(
                  200,
                  body: {
                    'executionId': 'exe-9',
                    'taskId': 'TSK-PUT-mock-1',
                    'applyStatus': 'APPLIED',
                  },
                ),
        );
        final r = ApiQualityRepository(_dio(a));
        final list = await r.inboundTasks(
          'MFC-1',
          kind: InboundTaskKind.inspect,
        );
        expect(list.single.remainingQty, 12);
        expect(a.requests.first.uri.queryParameters, {
          'mfcId': 'MFC-1',
          'state': 'READY',
          'taskType': 'INSPECT',
          // mfc-inbound 0.9.0: 기본값 true 를 생성 클라이언트가 그대로 보낸다 — 앱은 상품명·바코드가 필요하다.
          'withLabels': 'true',
        });
        await r.putaway(
          'TSK-PUT-mock-1',
          toLocationCode: 'C-S1-01-1-01',
          qty: 10,
          key: IdempotencyKey('k-2'),
        );
        expect(
          a.requests.last.uri.path,
          '/api/v1/inbound-tasks/TSK-PUT-mock-1/putaways',
        );
        expect(_body(a.requests.last), {
          'toLocationCode': 'C-S1-01-1-01',
          'qty': 10,
        });
        await r.quarantineMove(
          'TSK-QRT-mock-1',
          toLocationCode: 'QRT-C-01',
          qty: 2,
          key: IdempotencyKey('k-2q'),
        );
        expect(
          a.requests.last.uri.path,
          '/api/v1/inbound-tasks/TSK-QRT-mock-1/quarantine-moves',
        );
        expect(_body(a.requests.last), {
          'toLocationCode': 'QRT-C-01',
          'qty': 2,
        });
      });

      test('격리 이동 작업 단건: 유형·추천 격리 칸·예외로 뺀 양을 읽는다', () {
        final t = inboundTaskFromContract(
          ib.InboundTask.fromJson(const {
            'taskId': 'TSK-1',
            'taskType': 'QUARANTINE_MOVE',
            'mfcId': 'MFC-1',
            'receiptId': 'RRC-1',
            'sku': 'E-00000005',
            'lotId': 'LOT-1',
            'locationCode': 'RTN-A-01',
            'plannedQty': 5,
            'doneQty': 1,
            'exceptedQty': 1,
            'state': 'READY',
            'version': 1,
            'storageType': 'CHILLED',
            'suggestedToLocations': ['QRT-C-01'],
          }),
        );
        expect(t.kind, InboundTaskKind.quarantineMove);
        expect(t.suggestedLocations, ['QRT-C-01']);
        expect(t.remainingQty, 3);
      });

      test(
        '회수품 검수: 본문 판정·온도대·개봉, 202 resultId, 422 RESALE_NOT_ALLOWED 는 거절',
        () async {
          var i = 0;
          final a = FakeAdapter((_, _) async {
            i++;
            return i == 1
                ? const FakeReply(
                    202,
                    body: {
                      'status': 'ACCEPTED',
                      'requestId': 'k-3',
                      'resultId': 'RIN-mock-1',
                    },
                  )
                : FakeReply.problem(422, problemBody('RESALE_NOT_ALLOWED'));
          });
          final r = ApiQualityRepository(_dio(a));
          Future<FieldOutcome<String?>> send() => r.inspectReturn(
            mfcId: 'MFC-1',
            claimId: 'clm-1',
            returnReceiptId: 'rr-1',
            inspectedBy: 'w-1',
            lines: const [
              ReturnInspectionLine(
                sku: 'S-1',
                qty: 1,
                verdict: ReturnVerdict.dispose,
                zone: TempZone.chilled,
                opened: true,
                disposeReason: DisposeReason.opened,
              ),
            ],
            key: IdempotencyKey('k-3'),
          );
          expect(
            await send(),
            isA<FieldDone<String?>>().having(
              (x) => x.value,
              'id',
              'RIN-mock-1',
            ),
          );
          expect(
            await send(),
            isA<FieldRejected<String?>>().having(
              (x) => x.code,
              'code',
              'RESALE_NOT_ALLOWED',
            ),
          );
          expect(a.requests.first.uri.path, '/api/v1/return-inspections');
          final line = (_body(a.requests.first)['lines'] as List).single as Map;
          expect(line['verdict'], 'DISPOSE');
          expect(line['temperatureZone'], 'CHILLED');
          expect(line['opened'], true);
          expect(line['disposeReason'], 'OPENED');
        },
      );

      test('목: 검사하면 정상은 적치, 격리는 격리 이동 작업, 같은 키는 한 번, 냉장 재판매는 거절', () async {
        final m = MockQualityRepository(latency: Duration.zero);
        final key = IdempotencyKey('k');
        Future<FieldOutcome<InboundTaskExecutionView>> send() =>
            m.inspect('TSK-INS-mock-1', const [
              InspectionResult(qty: 10, quarantined: false, sourceLotRef: 'A'),
              InspectionResult(qty: 2, quarantined: true),
            ], key: key);
        final o = await send() as FieldDone<InboundTaskExecutionView>;
        expect(
          [for (final id in o.value.createdTaskIds) m.task(id)!.kind],
          [InboundTaskKind.putaway, InboundTaskKind.quarantineMove],
        );
        await send();
        expect(m.task('TSK-INS-mock-1')!.doneQty, 12);
        expect(
          await m.inspectReturn(
            mfcId: 'M',
            claimId: 'c',
            returnReceiptId: 'r',
            inspectedBy: 'w',
            lines: const [
              ReturnInspectionLine(
                sku: 'S',
                qty: 1,
                verdict: ReturnVerdict.resale,
                zone: TempZone.chilled,
                opened: false,
              ),
            ],
            key: IdempotencyKey('k2'),
          ),
          isA<FieldRejected<String?>>(),
        );
      });
    },
  );

  group('재고 이동 연결(mfc-inbound move-orders · return-receipts)', () {
    test('집어 올리기·내려놓기: 경로·본문, 409 NOT_PICKER 는 거절, 타임아웃은 불명', () async {
      var i = 0;
      final a = FakeAdapter((o, _) async {
        i++;
        return switch (i) {
          1 => const FakeReply(200, body: _move),
          2 => FakeReply.problem(409, problemBody('NOT_PICKER')),
          _ => const FakeReply.transport(DioExceptionType.receiveTimeout),
        };
      });
      final r = ApiStockMoveRepository(_dio(a));
      final up = await r.pickUp(
        'MV-mock-1',
        cartLocation: 'CRT-C-01',
        qty: 6,
        key: IdempotencyKey('k-1'),
      );
      expect((up as FieldDone<MoveOrderView>).value.onCartQty, 6);
      expect(a.requests[0].uri.path, '/api/v1/move-orders/MV-mock-1/pickups');
      expect(_body(a.requests[0]), {'cartLocation': 'CRT-C-01', 'qty': 6});

      final drop = await r.drop(
        'MV-mock-1',
        toLocation: 'C-S1-02-2-05',
        qty: 6,
        key: IdempotencyKey('k-2'),
      );
      expect(
        drop,
        isA<FieldRejected<MoveOrderView>>().having(
          (x) => x.code,
          'code',
          'NOT_PICKER',
        ),
      );
      expect(a.requests[1].uri.path, '/api/v1/move-orders/MV-mock-1/drops');
      expect(
        await r.drop(
          'MV-mock-1',
          toLocation: 'C-S1-02-2-05',
          qty: 6,
          key: IdempotencyKey('k-2'),
        ),
        isA<FieldUnknown<MoveOrderView>>(),
      );
    });

    test('회수품 반입: 경로·본문, 202 resultId', () async {
      final a = FakeAdapter(
        (_, _) async => const FakeReply(
          202,
          body: {'status': 'ACCEPTED', 'requestId': 'k', 'resultId': 'rr-1'},
        ),
      );
      final r = ApiStockMoveRepository(_dio(a));
      final o = await r.receiveReturn(
        mfcId: 'MFC-1',
        claimId: 'clm-1',
        returnPickupId: 'rp-1',
        toLocationCode: 'RTN-A-01',
        receivedBy: 'w-1',
        receivedAt: DateTime.utc(2026, 11, 10, 7),
        lines: const [ReturnReceiptLine(sku: 'S-1', qty: 2)],
        key: IdempotencyKey('k'),
      );
      expect(o, isA<FieldDone<String?>>().having((x) => x.value, 'id', 'rr-1'));
      final b = _body(a.requests.single);
      expect(a.requests.single.uri.path, '/api/v1/return-receipts');
      expect(b['toLocationCode'], 'RTN-A-01');
      expect(b['claimId'], 'clm-1');
      expect(b['lines'], [
        {'sku': 'S-1', 'qty': 2},
      ]);
    });

    test('회수품 반입: 온도대마다 다른 반품 칸은 줄에 싣는다(mfc-inbound 0.28.0)', () async {
      final a = FakeAdapter(
        (_, _) async => const FakeReply(
          202,
          body: {'status': 'ACCEPTED', 'requestId': 'k', 'resultId': 'rr-2'},
        ),
      );
      await ApiStockMoveRepository(_dio(a)).receiveReturn(
        mfcId: 'MFC-1',
        arrivalId: 'ARR-1',
        toLocationCode: 'RTN-C-01',
        receivedBy: 'w-1',
        receivedAt: DateTime.utc(2026, 12, 13),
        lines: const [
          ReturnReceiptLine(sku: 'S-1', qty: 2, toLocationCode: 'RTN-C-01'),
          ReturnReceiptLine(sku: 'S-2', qty: 1, toLocationCode: 'RTN-A-01'),
        ],
        key: IdempotencyKey('k'),
      );
      expect(_body(a.requests.single)['lines'], [
        {'sku': 'S-1', 'qty': 2, 'toLocationCode': 'RTN-C-01'},
        {'sku': 'S-2', 'qty': 1, 'toLocationCode': 'RTN-A-01'},
      ]);
    });

    test('반납 도착 대기: 온도대를 옮기고, 같은 상품의 주문 줄 둘은 한 줄로 더한다', () async {
      final a = FakeAdapter(
        (_, _) async => const FakeReply(
          200,
          body: {
            'items': [
              {
                'arrivalId': 'ARR-1',
                'purpose': 'CLAIM_RETURN',
                'mfcId': 'MFC-1',
                'returnPickupId': 'DLV-1',
                'orderId': 'ORD-1',
                'state': 'WAITING',
                'arrivedAt': '2026-12-13T00:00:00Z',
                'lines': [
                  {
                    'orderLineId': 'OL-1',
                    'sku': 'S-1',
                    'qty': 1,
                    'temperatureZone': 'CHILLED',
                  },
                  {
                    'orderLineId': 'OL-2',
                    'sku': 'S-1',
                    'qty': 2,
                    'temperatureZone': 'CHILLED',
                  },
                ],
              },
            ],
            'page': {'nextCursor': null},
          },
        ),
      );
      final list = await ApiStockMoveRepository(_dio(a))
          .returnArrivals('MFC-1');
      final l = list.single.lines.single;
      expect((l.sku, l.qty, l.zone), ('S-1', 3, 'CHILLED'));
    });

    test('회수품 반입 조회: 줄의 상품명·온도대·신선 여부(서버 값)를 옮긴다. 빠지면 검수에 SKU 가 보이고 판정을 못 했다(2026-12-02)', () async {
      final a = FakeAdapter(
        (_, _) async => const FakeReply(
          200,
          body: {
            'returnReceiptId': 'rr-1',
            'claimId': 'clm-1',
            'inventoryApplyStatus': 'APPLIED',
            'inspectionState': 'PENDING',
            'lines': [
              {
                'sku': 'E-00000112',
                'qty': 1,
                'productName': ' [냉동]상하목장 아이스크림 밀크 474ml (파인트) ',
                'temperatureZone': 'FROZEN',
                'fresh': true,
              },
              {'sku': 'S-2', 'qty': 2, 'productName': '  '},
            ],
          },
        ),
      );
      final v = await ApiStockMoveRepository(_dio(a)).returnReceipt('rr-1');
      expect(a.requests.single.uri.path, '/api/v1/return-receipts/rr-1');
      final [first, second] = v.lines;
      expect(first.productName, '[냉동]상하목장 아이스크림 밀크 474ml (파인트)');
      expect(first.zone, 'FROZEN');
      expect(first.fresh, isTrue);
      expect(second.productName, isNull); // 빈 이름은 없음으로 → SKU 로 보인다
      expect(second.zone, isNull);
      expect(second.fresh, isNull);
    });

    test('목: 집은 만큼만 내려놓고, 다 내려놓으면 완료. 같은 키는 한 번', () async {
      final m = MockStockMoveRepository(latency: Duration.zero);
      final k = IdempotencyKey('up');
      await m.pickUp('MV-mock-1', cartLocation: 'CRT-C-01', qty: 6, key: k);
      await m.pickUp('MV-mock-1', cartLocation: 'CRT-C-01', qty: 6, key: k);
      expect((await m.move('MV-mock-1')).onCartQty, 6);
      expect(
        await m.drop(
          'MV-mock-1',
          toLocation: 'WRONG',
          qty: 6,
          key: IdempotencyKey('d0'),
        ),
        isA<FieldRejected<MoveOrderView>>(),
      );
      await m.drop(
        'MV-mock-1',
        toLocation: 'C-S1-02-2-05',
        qty: 6,
        key: IdempotencyKey('d1'),
      );
      expect((await m.move('MV-mock-1')).state, MoveState.completed);
    });
  });

  group('재고 실사 연결(mfc-inventory count-sessions)', () {
    test('실사 시작·계수 제출: 경로·본문, 계수 중에는 차이 없음, 409 SAME_COUNTER 는 거절', () async {
      var i = 0;
      final a = FakeAdapter((_, _) async {
        i++;
        return switch (i) {
          1 => const FakeReply(
            201,
            body: {
              'sessionId': 'CNT-mock-1',
              'state': 'COUNTING',
              'locationCodes': ['C-S1-01-1-01'],
              'sheet': [
                {'locationCode': 'C-S1-01-1-01', 'sku': 'S-1', 'lotId': 'L-1'},
              ],
              'differences': null,
            },
          ),
          _ => FakeReply.problem(409, problemBody('SAME_COUNTER')),
        };
      });
      final r = ApiStockCountRepository(_dio(a));
      final started = await r.start(
        'MFC-1',
        locationCodes: const ['C-S1-01-1-01'],
        key: IdempotencyKey('k-1'),
      ) as FieldDone<CountSessionView>;
      expect(started.value.differences, isNull);
      expect(started.value.sheet.single.sku, 'S-1');
      expect(a.requests[0].uri.path, '/api/v1/mfcs/MFC-1/count-sessions');

      final sub = await r.submit('MFC-1', 'CNT-mock-1', [
        CountedLine(line: started.value.sheet.single, countedQty: 7),
      ], key: IdempotencyKey('k-2'));
      expect(
        sub,
        isA<FieldRejected<CountSessionView>>().having(
          (x) => x.code,
          'code',
          'SAME_COUNTER',
        ),
      );
      expect(
        a.requests[1].uri.path,
        '/api/v1/mfcs/MFC-1/count-sessions/CNT-mock-1/counts',
      );
      expect(_body(a.requests[1])['lines'], [
        {
          'locationCode': 'C-S1-01-1-01',
          'sku': 'S-1',
          'lotId': 'L-1',
          'countedQty': 7,
        },
      ]);
    });

    test('목: 다르면 다른 작업자 재계수, 같은 사람은 SAME_COUNTER, 재계수도 다르면 승인 대기', () async {
      final m = MockStockCountRepository(latency: Duration.zero);
      final s = (await m.start(
        'M',
        locationCodes: const ['C-S1-01-1-01'],
        key: IdempotencyKey('s'),
      ) as FieldDone<CountSessionView>).value;
      List<CountedLine> all(int q) => [
        for (final l in s.sheet) CountedLine(line: l, countedQty: q),
      ];
      final first = (await m.submit(
        'M',
        s.sessionId,
        all(5),
        key: IdempotencyKey('a'),
      ) as FieldDone<CountSessionView>).value;
      expect(first.state, CountState.recountRequired);
      expect(first.differences, isNull); // 재계수 전에는 장부를 안 보인다
      expect(first.canCount('OP-mock-1'), isFalse);
      expect(
        await m.submit('M', s.sessionId, all(5), key: IdempotencyKey('b')),
        isA<FieldRejected<CountSessionView>>().having(
          (x) => x.code,
          'code',
          CountProblemCode.sameCounter,
        ),
      );
      m.counter = 'OP-mock-2';
      final second = (await m.submit(
        'M',
        s.sessionId,
        all(6),
        key: IdempotencyKey('c'),
      ) as FieldDone<CountSessionView>).value;
      expect(second.state, CountState.pendingApproval);
      expect(second.differences, isNotNull);
    });
  });

  group('클레임 없는 검수·반입 거절·실사 목록 밖 상품', () {
    test('회수품 검수: 클레임이 없으면 claimId 를 빼고 보낸다', () async {
      final a = FakeAdapter(
        (_, _) async => const FakeReply(
          202,
          body: {'status': 'ACCEPTED', 'requestId': 'k', 'resultId': 'RIN-1'},
        ),
      );
      final o = await ApiQualityRepository(_dio(a)).inspectReturn(
        mfcId: 'MFC-1',
        returnReceiptId: 'rr-1',
        inspectedBy: 'w-1',
        lines: const [
          ReturnInspectionLine(
            sku: 'S-1',
            qty: 1,
            verdict: ReturnVerdict.resale,
            zone: TempZone.ambient,
            opened: false,
          ),
        ],
        key: IdempotencyKey('k'),
      );
      expect(o, isA<FieldDone<String?>>());
      final b = _body(a.requests.single);
      expect(b.containsKey('claimId'), isFalse);
      expect(b['returnReceiptId'], 'rr-1');
    });

    test('회수품 반입: 202 REJECTED 는 결과 ID 를 같이(사유는 반입 조회 rejectReason)', () async {
      final a = FakeAdapter(
        (_, _) async => const FakeReply(
          202,
          body: {'status': 'REJECTED', 'requestId': 'k', 'resultId': 'rr-9'},
        ),
      );
      final o = await ApiStockMoveRepository(_dio(a)).receiveReturn(
        mfcId: 'MFC-1',
        arrivalId: 'ARR-1',
        toLocationCode: 'RTN-A-01',
        receivedBy: 'w-1',
        receivedAt: DateTime.utc(2026, 12, 13),
        key: IdempotencyKey('k'),
      );
      expect(
        o,
        isA<FieldRejected<String?>>()
            .having((x) => x.code, 'code', 'REJECTED')
            .having((x) => x.resultId, 'resultId', 'rr-9'),
      );
    });

    test(
      '실사 계수: 계수표 밖 상품은 unexpectedLines 로, 응답 unresolvedLines 는 확인할 상품 수로',
      () async {
        final a = FakeAdapter(
          (_, _) async => const FakeReply(
            200,
            body: {
              'sessionId': 'CNT-1',
              'state': 'PENDING_APPROVAL',
              'locationCodes': ['C-S1-01-1-01'],
              'sheet': [
                {'locationCode': 'C-S1-01-1-01', 'sku': 'S-1', 'lotId': 'L-1'},
              ],
              'differences': <Object>[],
              'unresolvedLines': [
                {
                  'locationCode': 'C-S1-01-1-01',
                  'barcode': '8801115220015',
                  'qty': 2,
                  'cause': 'LOT_UNKNOWN',
                },
              ],
            },
          ),
        );
        const sheet = CountSheetLine(
          locationCode: 'C-S1-01-1-01',
          sku: 'S-1',
          lotId: 'L-1',
        );
        final o = await ApiStockCountRepository(_dio(a)).submit(
          'MFC-1',
          'CNT-1',
          const [CountedLine(line: sheet, countedQty: 3)],
          key: IdempotencyKey('k'),
          extras: const [
            ExtraFind(
              locationCode: 'C-S1-01-1-01',
              barcode: '8801115220015',
              qty: 2,
            ),
            ExtraFind(
              locationCode: 'C-S1-01-1-01',
              barcode: '8801000000006',
              sku: 'B-00000006',
              lotId: 'B-00000006-A',
              expiryDate: '2027-01-31',
              qty: 1,
            ),
          ],
        );
        expect(_body(a.requests.single)['unexpectedLines'], [
          {
            'locationCode': 'C-S1-01-1-01',
            'barcode': '8801115220015',
            'qty': 2,
          },
          {
            'locationCode': 'C-S1-01-1-01',
            'sku': 'B-00000006',
            'barcode': '8801000000006',
            'lotId': 'B-00000006-A',
            'expiryDate': '2027-01-31',
            'qty': 1,
          },
        ]);
        expect((o as FieldDone<CountSessionView>).value.unresolvedCount, 1);
      },
    );

    test('실사 계수: 목록 밖 상품이 없으면 unexpectedLines 를 싣지 않는다', () async {
      final a = FakeAdapter(
        (_, _) async => const FakeReply(
          200,
          body: {
            'sessionId': 'CNT-1',
            'state': 'MATCHED',
            'locationCodes': ['C-S1-01-1-01'],
            'sheet': <Object>[],
          },
        ),
      );
      final o = await ApiStockCountRepository(_dio(a))
          .submit('MFC-1', 'CNT-1', const [], key: IdempotencyKey('k'));
      expect(_body(a.requests.single).containsKey('unexpectedLines'), isFalse);
      expect((o as FieldDone<CountSessionView>).value.unresolvedCount, 0);
    });

    test('목 실사: LOT·소비기한 없는 목록 밖 상품은 확인할 상품으로 남아 끝(MATCHED)이 아니다', () async {
      final m = MockStockCountRepository(latency: Duration.zero);
      final s = (await m.start(
        'M',
        locationCodes: const ['C-S1-01-1-01'],
        key: IdempotencyKey('s'),
      ) as FieldDone<CountSessionView>).value;
      // 장부대로 세는 값은 목이 알려 주지 않으므로 재계수 뒤(승인 대기) 결과로 본다
      final first = (await m.submit(
        'M',
        s.sessionId,
        const [],
        key: IdempotencyKey('a'),
        extras: const [
          ExtraFind(locationCode: 'C-S1-01-1-01', barcode: '880', qty: 1),
        ],
      ) as FieldDone<CountSessionView>).value;
      expect(first.state, isNot(CountState.matched));
      expect(m.lastExtras, hasLength(1));
      m.counter = 'OP-mock-2';
      final second = (await m.submit(
        'M',
        s.sessionId,
        const [],
        key: IdempotencyKey('b'),
        extras: const [
          ExtraFind(locationCode: 'C-S1-01-1-01', barcode: '880', qty: 1),
        ],
      ) as FieldDone<CountSessionView>).value;
      expect(second.state, CountState.pendingApproval);
      expect(second.unresolvedCount, 1);
    });
  });
}
