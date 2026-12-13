// 회수품 반입 — 반납 도착 대기에서 골라 반품 칸에 반입(mfc-inbound 0.13.0). 목(Mock) 기준.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:mfc_app/app.dart';
import 'package:mfc_app/features/stock_move/data/mock_stock_move_repository.dart';
import 'package:mfc_app/features/tasks/data/mock_task_repository.dart';
import 'package:mfc_app/features/tasks/presentation/task_controllers.dart';
import 'package:mfc_app/shared/field_outcome.dart';
import 'package:mfc_app/shared/field_repositories.dart';
import 'package:mfc_app/shared/providers.dart';

import 'support.dart';

void main() {
  setUpAll(initPmartFormatting);

  late MockStockMoveRepository repo;
  setUp(() => repo = MockStockMoveRepository(latency: Duration.zero));

  Future<void> open(WidgetTester t, String route) async {
    t.view
      ..physicalSize = const Size(412, 915)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          envProvider.overrideWithValue(PmartEnv.mock),
          taskRepositoryProvider.overrideWithValue(
            MockTaskRepository(latency: Duration.zero),
          ),
          stockMoveRepositoryProvider.overrideWithValue(repo),
          secureStoreProvider.overrideWithValue(MemoryKeyValueStore()),
        ],
        child: const MfcApp(),
      ),
    );
    await t.pumpAndSettle();
    await openRoute(t, route);
  }

  Future<void> scanTo(WidgetTester t, String id, String code) async {
    await t.enterText(find.byKey(ValueKey(id)), code);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(ValueKey(key)));
    await t.tap(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
  }

  testWidgets('대기 목록은 종류·도착 시각·상품 × 수량. 시스템 ID 는 보이지 않는다', (t) async {
    await open(t, '/return-arrivals');
    expect(find.text('고객 반품 회수'), findsOneWidget);
    expect(find.text('오배송 회수'), findsOneWidget);
    expect(find.text('서울우유 1L × 2'), findsOneWidget);
    expect(find.textContaining('ARR-mock'), findsNothing);
  });

  testWidgets('반품 칸 → 반납 수량 그대로 → 반입: 줄을 보내지 않고 대기 건으로, 목록에서 빠진다', (t) async {
    await open(t, '/return-arrivals');
    await tap(t, 'ri-ARR-mock-2');
    await t.enterText(find.byKey(const ValueKey('ri-scan')), 'C-S1-01-1-01');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(find.byKey(const ValueKey('ri-scan-error')), findsOneWidget);
    await t.pumpAndSettle();
    await scanTo(t, 'ri-scan', 'RTN-C-01');
    expect(
      find.byKey(const ValueKey('ri-location-confirmed-C')),
      findsOneWidget,
    );

    await tap(t, 'ri-all');
    await tap(t, 'ri-submit');
    expect(find.byKey(const ValueKey('ri-done')), findsOneWidget);
    final body = repo.receivedBodies.values.single;
    expect(body.arrivalId, 'ARR-mock-2');
    expect(body.to, 'RTN-C-01');
    expect(body.lines, isNull, reason: '한 칸에 대기 수량 그대로면 줄 생략. 서버가 채운다');
    expect(repo.arrivals.map((a) => a.arrivalId), ['ARR-mock-1']);
  });

  testWidgets('냉장·상온이 섞이면 칸을 온도대마다 찍고, 상품마다 놓은 칸을 보낸다', (t) async {
    await open(t, '/return-arrivals/ARR-mock-1');
    expect(find.byKey(const ValueKey('ri-location-needed-A')), findsOneWidget);
    expect(find.byKey(const ValueKey('ri-location-needed-C')), findsOneWidget);
    expect(find.byKey(const ValueKey('ri-location-needed-F')), findsNothing);
    // 냉동 상품이 없는 반납에 냉동 칸은 받지 않는다.
    await t.enterText(find.byKey(const ValueKey('ri-scan')), 'RTN-F-01');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(find.text('냉동 상품이 없어요'), findsWidgets);
    await t.pumpAndSettle();

    await scanTo(t, 'ri-scan', 'RTN-A-01');
    await tap(t, 'ri-all');
    expect(find.text('반품 칸을 먼저 찍어요'), findsOneWidget, reason: '냉장 칸을 아직 안 찍었다');
    await scanTo(t, 'ri-scan', 'RTN-C-01');
    // 칸과 상품을 다 찍으면 스캔은 잠긴다.
    expect(find.text('상품을 다 찍었어요'), findsOneWidget);
    await tap(t, 'ri-submit');
    final body = repo.receivedBodies.values.single;
    expect(
      [for (final l in body.lines!) (l.sku, l.qty, l.toLocationCode)],
      [('E-00000001', 2, 'RTN-C-01'), ('E-00000005', 1, 'RTN-A-01')],
    );
  });

  testWidgets('받은 수량이 다르면 스캔한 줄만 보낸다(SKU·수량)', (t) async {
    await open(t, '/return-arrivals/ARR-mock-1');
    await scanTo(t, 'ri-scan', 'RTN-C-01');
    await scanTo(t, 'ri-scan', '8801115114154'); // 서울우유 1개만
    expect(find.text('1개 반입'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('ri-scan')), '0000000000000');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(find.byKey(const ValueKey('ri-scan-error')), findsOneWidget);
    await t.pumpAndSettle();
    expect(find.text('1개 반입'), findsOneWidget, reason: '다른 상품은 세지 않는다');
    await tap(t, 'ri-submit');
    final lines = repo.receivedBodies.values.single.lines!;
    expect([for (final l in lines) (l.sku, l.qty)], [('E-00000001', 1)]);
    expect(repo.receivedBodies.values.single.to, 'RTN-C-01');
    expect(
      lines.single.toLocationCode,
      isNull,
      reason: '오지 않은 상온 상품의 칸은 필요 없다',
    );
  });

  testWidgets('클레임 없는 반납(오배송 회수)은 환불로 이어지지 않는다는 안내', (t) async {
    await open(t, '/return-arrivals/ARR-mock-2');
    expect(find.byKey(const ValueKey('ri-no-claim')), findsOneWidget);
  });

  testWidgets('이미 반입된 반납이면(409 ARRIVAL_ALREADY_RECEIVED) 끝 화면처럼 "이미 반입됐어요"', (
    t,
  ) async {
    repo.takenArrivals.add('ARR-mock-1');
    await open(t, '/return-arrivals/ARR-mock-1');
    await scanTo(t, 'ri-scan', 'RTN-A-01');
    await scanTo(t, 'ri-scan', 'RTN-C-01');
    await tap(t, 'ri-all');
    await tap(t, 'ri-submit');
    expect(find.byKey(const ValueKey('ri-done')), findsOneWidget);
    expect(find.text('이미 반입됐어요'), findsOneWidget);
    expect(
      find.textContaining('격리 보관'),
      findsNothing,
      reason: '찍은 칸이 놓인 칸이라는 보장이 없다',
    );
  });

  testWidgets('결과를 모르면 다시 확인. 같은 키로 한 번만 반입된다', (t) async {
    repo.loseNextReturnResponse = true;
    await open(t, '/return-arrivals/ARR-mock-1');
    await scanTo(t, 'ri-scan', 'RTN-A-01');
    await scanTo(t, 'ri-scan', 'RTN-C-01');
    await tap(t, 'ri-all');
    await tap(t, 'ri-submit');
    expect(find.byKey(const ValueKey('ri-unknown')), findsOneWidget);
    expect(find.text('다시 확인'), findsOneWidget);
    await tap(t, 'ri-submit');
    expect(find.byKey(const ValueKey('ri-done')), findsOneWidget);
    expect(repo.receivedBodies, hasLength(1), reason: '같은 키. 반입 한 번');
    // 다시 확인은 같은 키·같은 수령 시각(본문이 다르면 서버가 409 IDEMPOTENCY_CONFLICT)
    final [first, again] = repo.returnCalls;
    expect(again.key, first.key);
    expect(again.receivedAt, first.receivedAt);
  });

  testWidgets('결과를 모른 채 나갔다 다시 들어와 보내면 이미 반입됨으로 끝나고 목록에서 빠진다', (t) async {
    repo.loseNextReturnResponse = true;
    await open(t, '/return-arrivals');
    await tap(t, 'ri-ARR-mock-1');
    await scanTo(t, 'ri-scan', 'RTN-A-01');
    await scanTo(t, 'ri-scan', 'RTN-C-01');
    await tap(t, 'ri-all');
    await tap(t, 'ri-submit');
    expect(find.byKey(const ValueKey('ri-unknown')), findsOneWidget);
    // 화면을 나간다 — 키·본문은 사라진다(목록은 아직 예전 것)
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await tap(t, 'ri-ARR-mock-1');
    await scanTo(t, 'ri-scan', 'RTN-A-01');
    await scanTo(t, 'ri-scan', 'RTN-C-01');
    await tap(t, 'ri-all');
    await tap(t, 'ri-submit');
    expect(find.text('이미 반입됐어요'), findsOneWidget);
    expect(repo.receivedBodies, hasLength(1), reason: '반입은 처음 한 번');
    await tap(t, 'result-action');
    expect(find.byKey(const ValueKey('ri-ARR-mock-1')), findsNothing);
  });

  testWidgets('재고가 거절하면(202 REJECTED) 반입 기록의 거절 사유로 안내. 온도대가 다른 칸', (t) async {
    repo.rejectNextReturnWith =
        'INVENTORY_REJECTED:TEMPERATURE_ZONE_MISMATCH (HTTP 409)';
    await open(t, '/return-arrivals/ARR-mock-2');
    await scanTo(t, 'ri-scan', 'RTN-C-01');
    await tap(t, 'ri-all');
    await tap(t, 'ri-submit');
    expect(find.text('온도대가 다른 반품 칸이에요'), findsOneWidget);
    expect(repo.arrivals.map((a) => a.arrivalId), contains('ARR-mock-2'));
  });

  test('거절 사유에서 코드만', () {
    expect(
      rejectCodeOf('INVENTORY_REJECTED:TEMPERATURE_ZONE_MISMATCH (HTTP 409)'),
      'TEMPERATURE_ZONE_MISMATCH',
    );
    expect(rejectCodeOf('LOT_EXPIRED: 기한 지남'), 'LOT_EXPIRED');
    expect(rejectCodeOf('http 500'), isNull);
    expect(rejectCodeOf(null), isNull);
  });

  testWidgets('한 화면. 상품을 먼저 찍어도 되고, 반입은 반품 칸을 찍어야 켜진다', (t) async {
    await open(t, '/return-arrivals/ARR-mock-1');
    // 반품 칸과 상품 목록이 같은 화면에 있다(단계를 넘기지 않는다).
    expect(find.byKey(const ValueKey('ri-location-needed-C')), findsOneWidget);
    expect(find.byKey(const ValueKey('ri-count-E-00000001')), findsOneWidget);
    await scanTo(t, 'ri-scan', '8801115114154'); // 상품 먼저
    await scanTo(t, 'ri-scan', '8801115114154');
    expect(
      find.text('반품 칸을 먼저 찍어요'),
      findsOneWidget,
      reason: '칸 전에는 반입 단추가 안내만',
    );
    await scanTo(t, 'ri-scan', 'RTN-C-01'); // 그다음 칸
    expect(
      find.byKey(const ValueKey('ri-location-confirmed-C')),
      findsOneWidget,
    );
    expect(find.text('2개 반입'), findsOneWidget);
  });
}
