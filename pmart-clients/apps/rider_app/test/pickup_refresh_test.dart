// 픽업 전 포장 목록 다시 읽기·인계 판정 READY 복귀.
// - 서버(execution)는 밀봉 뒤에야 포장 목록을 채우고 재포장·나누기로 바꾼다. 처음 읽은 목록(비었거나 옛 목록)이 남으면
//   QR 이 "다른 배달 포장"으로 막히고 [픽업 완료]가 꺼진 채였다.
// - 인계 허가가 통신 실패로 끝난 뒤 판정이 READY(인계 전·허가 없음)인데도 "확인 중"에 남아, 다시 찍으면 "중복"으로 막혔다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:rider_app/features/delivery/data/mock_delivery_repository.dart';
import 'package:rider_app/features/delivery/domain/delivery.dart';
import 'package:rider_app/features/delivery/presentation/delivery_controller.dart';
import 'package:rider_app/features/delivery/presentation/delivery_screen.dart';
import 'package:rider_app/features/delivery/presentation/qr_pickup_screen.dart';
import 'package:rider_app/l10n/gen/app_localizations.dart';
import 'package:rider_app/shared/providers.dart';
import 'package:rider_app/shared/qr_camera.dart';
import 'package:rider_app/shared/rider_widgets.dart';

/// 배송 조회 횟수를 센다(주기 읽기가 멈췄는지 본다).
final class _CountingRepo extends MockDeliveryRepository {
  _CountingRepo() : super(latency: Duration.zero);

  int gets = 0;

  @override
  Future<DeliveryView> get(String deliveryId) {
    gets++;
    return super.get(deliveryId);
  }
}

void main() {
  setUpAll(initPmartFormatting);

  late MockDeliveryRepository repo;
  late MemoryKeyValueStore store;

  List<Override> overrides() => [
    envProvider.overrideWithValue(PmartEnv.mock),
    deliveryRepositoryProvider.overrideWithValue(repo),
    handoverRepositoryProvider.overrideWithValue(repo),
    evidenceUploaderProvider.overrideWithValue(repo),
    secureStoreProvider.overrideWithValue(store),
    fieldQueueStoreProvider.overrideWithValue(store),
  ];

  setUp(() {
    repo = MockDeliveryRepository(latency: Duration.zero);
    store = MemoryKeyValueStore();
  });

  String qr(String p) => MockDeliveryRepository.qrFor(p);

  group('인계 판정 READY', () {
    late ProviderContainer c;
    late DeliveryFlowController flow;

    setUp(() {
      c = ProviderContainer(retry: (_, _) => null, overrides: overrides());
      addTearDown(c.dispose);
      c.listen(deliveryFlowProvider('dlv-1'), (_, _) {});
      flow = c.read(deliveryFlowProvider('dlv-1').notifier);
    });

    HandoverPhase phase(String pkg) =>
        c.read(deliveryFlowProvider('dlv-1')).phaseOf(pkg).phase;

    test('허가가 통신 실패로 끝나고 판정이 READY 면 대기로 돌아가 다시 찍을 수 있다 — 같은 허가 키로', () async {
      await flow.arriveAtStore();
      final d = await repo.get('dlv-1');
      repo
        ..authorizeUnknownNext = 3
        ..resolutionFailsNext = 1;

      await flow.scan(d, qr('pkg-1'));
      // 판정 조회도 통신 실패 — 아직 모른다.
      expect(phase('pkg-1'), HandoverPhase.checking);

      await flow.checkAgain('pkg-1');
      expect(phase('pkg-1'), HandoverPhase.waiting);

      expect(await flow.scan(d, qr('pkg-1')), ScanVerdict.accepted);
      expect(phase('pkg-1'), HandoverPhase.handedOver);
      expect(
        repo.authorizeKeys.toSet(),
        hasLength(1),
        reason: '결과를 모르던 허가는 같은 키로 다시 보낸다',
      );
    });

    test('확정 결과를 모르던 허가가 만료돼 READY 면 대기로 — 다시 찍으면 새 허가·새 키로 한 번 인계', () async {
      await flow.arriveAtStore();
      final d = await repo.get('dlv-1');
      repo.commitMode = MockCommit.unknownStillInProgress;
      await flow.scan(d, qr('pkg-1'));
      expect(phase('pkg-1'), HandoverPhase.checking);
      final firstAuthKeys = repo.authorizeKeys.toSet();
      final firstCommitKeys = repo.commitKeys.toSet();

      // 확정 요청이 닿지 않은 채 허가가 만료됐다 → 판정 READY.
      repo
        ..expireFences()
        ..commitMode = MockCommit.applied;
      await flow.checkAgain('pkg-1');
      expect(phase('pkg-1'), HandoverPhase.waiting);
      expect(
        repo.commitKeys.toSet(),
        firstCommitKeys,
        reason: 'READY 면 만료된 허가로 확정을 다시 보내지 않는다',
      );

      expect(await flow.scan(d, qr('pkg-1')), ScanVerdict.accepted);
      expect(phase('pkg-1'), HandoverPhase.handedOver);
      expect(repo.authorizeKeys.toSet().difference(firstAuthKeys), hasLength(1));
      expect(c.read(deliveryFlowProvider('dlv-1')).handoverIds, ['hof-pkg-1']);
    });

    test('허가가 살아 있으면(HANDOVER_IN_PROGRESS) 확인 중 그대로 — 다시 찍어도 새 인계를 만들지 않는다', () async {
      await flow.arriveAtStore();
      final d = await repo.get('dlv-1');
      repo.commitMode = MockCommit.unknownStillInProgress;
      await flow.scan(d, qr('pkg-1'));
      await flow.resolve('pkg-1');

      expect(phase('pkg-1'), HandoverPhase.checking);
      expect(await flow.scan(d, qr('pkg-1')), ScanVerdict.duplicate);
    });
  });

  // ------------------------------------------------------------ 화면

  ValueChanged<String>? scanner;

  Future<GoRouter> open(
    WidgetTester t,
    String initial, {
    Duration? every,
    bool camera = true,
  }) async {
    t.view
      ..physicalSize = const Size(800, 2000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    scanner = null;
    final router = GoRouter(
      initialLocation: initial,
      routes: [
        GoRoute(
          path: '/d',
          builder: (_, _) => const DeliveryScreen(deliveryId: 'dlv-1'),
          routes: [
            GoRoute(
              path: 'qr',
              builder: (_, _) => const QrPickupScreen(deliveryId: 'dlv-1'),
            ),
          ],
        ),
        GoRoute(
          path: '/q',
          builder: (_, _) => const QrPickupScreen(deliveryId: 'dlv-1'),
        ),
        GoRoute(
          path: '/out',
          builder: (_, _) => const Scaffold(body: Text('out')),
        ),
      ],
    );
    await t.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          ...overrides(),
          if (every != null) pickupRefreshEveryProvider.overrideWithValue(every),
          if (camera)
            qrCameraProvider.overrideWithValue((onCode) {
              scanner = onCode;
              return const SizedBox(key: ValueKey('fake-camera'));
            }),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            PmartUiLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await settle(t);
    return router;
  }

  Future<void> scan(WidgetTester t, String pkg) async {
    scanner!(qr(pkg));
    await settle(t);
  }

  void atStore({List<String>? packages}) {
    final d = repo.deliveryJson('dlv-1')..['state'] = 'ARRIVED_AT_STORE';
    if (packages != null) d['packageIds'] = packages;
  }

  RiderButton pickupButton(WidgetTester t) =>
      t.widget<RiderButton>(find.byKey(const ValueKey('pickup')));

  testWidgets('밀봉 전 빈 목록으로 연 QR 화면 — 목록에 없는 포장을 찍으면 한 번 새로 읽고 인계한다', (t) async {
    atStore(packages: <String>[]);
    // 주기 읽기는 이 시험에서 일어나지 않게(찍을 때 다시 읽는지만 본다).
    await open(t, '/q', every: const Duration(hours: 1));
    expect(find.text('포장 인계 0 / 0'), findsOneWidget);

    // 밀봉 — 서버 목록이 채워졌다(화면은 아직 모른다).
    repo.deliveryJson('dlv-1')['packageIds'] = ['pkg-1', 'pkg-2'];
    await scan(t, 'pkg-1');

    expect(find.byKey(const ValueKey('scan-error')), findsNothing);
    expect(find.text('포장 인계 1 / 2'), findsOneWidget);
    await scan(t, 'pkg-2');
    expect(find.text('포장 인계 2 / 2'), findsOneWidget);
    expect(pickupButton(t).onPressed, isNotNull);
  });

  testWidgets('QR 화면이 떠 있는 동안 몇 초마다 조용히 다시 읽어 밀봉된 포장 목록을 받는다', (t) async {
    atStore(packages: <String>[]);
    await open(t, '/q', every: const Duration(seconds: 5));
    expect(find.text('포장 인계 0 / 0'), findsOneWidget);

    repo.deliveryJson('dlv-1')['packageIds'] = ['pkg-1', 'pkg-2'];
    await t.pump(const Duration(seconds: 5));
    await settle(t);

    expect(find.text('포장 인계 0 / 2'), findsOneWidget);
  });

  testWidgets('라벨 숫자로 인계한 뒤 화면 목록이 비어 있어도 0/0 으로 남지 않는다', (t) async {
    atStore(packages: <String>[]);
    await open(t, '/q', every: const Duration(hours: 1), camera: false);
    repo.deliveryJson('dlv-1')['packageIds'] = ['pkg-1', 'pkg-2'];

    await t.enterText(
      find.byKey(const ValueKey('qr-number')),
      MockDeliveryRepository.labelNumbers['pkg-1']!,
    );
    await t.tap(find.byKey(const ValueKey('qr-number-submit')));
    await settle(t);

    expect(find.text('포장 인계 1 / 2'), findsOneWidget);
  });

  testWidgets('재포장으로 바뀐 새 포장을 찍으면 새 목록을 받아 인계하고, 사라진 옛 포장은 픽업 완료를 막지 않는다', (t) async {
    atStore();
    await open(t, '/q', every: const Duration(hours: 1));
    await scan(t, 'pkg-1');
    expect(find.text('포장 인계 1 / 2'), findsOneWidget);

    // MFC 가 pkg-2 를 다시 포장했다(화면은 아직 옛 목록 pkg-1·pkg-2).
    repo.repack('dlv-1', 'pkg-2', 'pkg-2b');
    await scan(t, 'pkg-2b');

    expect(find.byKey(const ValueKey('scan-error')), findsNothing);
    expect(find.text('포장 인계 2 / 2'), findsOneWidget);
    expect(pickupButton(t).onPressed, isNotNull);
  });

  testWidgets('배송·QR 화면의 주기 읽기는 실패해도 화면을 바꾸지 않고, 앱이 뒤로 가거나 화면을 나가면 멈춘다', (t) async {
    final counting = _CountingRepo();
    repo = counting;
    atStore();
    final router = await open(t, '/d');
    expect(find.byKey(const ValueKey('delivery-sheet')), findsWidgets);

    // 기본 간격(5초)마다 다시 읽는다.
    var before = counting.gets;
    await t.pump(const Duration(seconds: 5));
    await settle(t);
    expect(counting.gets, greaterThan(before));

    // 못 읽어도 불러오는 중·오류로 바뀌지 않는다.
    counting.notFoundNextGets = 1;
    await t.pump(const Duration(seconds: 5));
    await settle(t);
    expect(counting.notFoundNextGets, 0);
    expect(find.text('다시 시도'), findsNothing);
    expect(find.byKey(const ValueKey('delivery-sheet')), findsWidgets);

    // QR 화면에서도.
    unawaited(router.push('/d/qr'));
    await settle(t);
    before = counting.gets;
    await t.pump(const Duration(seconds: 5));
    await settle(t);
    expect(counting.gets, greaterThan(before));

    // 앱이 뒤로 가면 멈춘다.
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(t);
    before = counting.gets;
    await t.pump(const Duration(seconds: 20));
    await settle(t);
    expect(counting.gets, before);

    // 돌아오면 바로 한 번 읽는다.
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(t);
    expect(counting.gets, greaterThan(before));

    // 화면을 나가면 멈춘다.
    router.go('/out');
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    before = counting.gets;
    await t.pump(const Duration(seconds: 30));
    await settle(t);
    expect(counting.gets, before);
  });
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 20));
  }
}
