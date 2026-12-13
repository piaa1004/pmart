// 반품 회수 시트 — 받을 상품 칸(주문정보와 같은 모양)·"회수 완료 사진찍기"·촬영 창·사진 올린 뒤 캡처.
//   flutter test tool/shots_recovery.dart --update-goldens --dart-define=SHOT_DIR=<절대 경로>
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:rider_app/app.dart';
import 'package:rider_app/features/auth/data/session.dart';
import 'package:rider_app/features/delivery/data/mock_delivery_repository.dart';
import 'package:rider_app/features/delivery/presentation/delivery_controller.dart';
import 'package:rider_app/features/offers/data/mock_offer_repository.dart';
import 'package:rider_app/features/offers/presentation/offer_controllers.dart';
import 'package:rider_app/shared/providers.dart';

const _dir = String.fromEnvironment('SHOT_DIR');

Future<void> _font(String family, List<String> paths) async {
  final loader = FontLoader(family);
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
  }
  await loader.load();
}

void main() {
  setUpAll(initPmartFormatting);

  testWidgets('recovery sheet', (t) async {
    if (_dir.isEmpty) fail('SHOT_DIR 필요');
    Directory(_dir).createSync(recursive: true);
    await t.runAsync(() async {
      final root = Platform.environment['FLUTTER_ROOT'] ?? '';
      await _font('MaterialIcons', [
        '$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
      ]);
      await _font('Roboto', ['C:/Windows/Fonts/malgun.ttf']);
      await _font('Pretendard', [
        'assets/fonts/Pretendard-Regular.otf',
        'assets/fonts/Pretendard-SemiBold.otf',
        'assets/fonts/Pretendard-Bold.otf',
      ]);
    });
    debugDisableShadows = false;
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final deliveries = MockDeliveryRepository(
      latency: Duration.zero,
      demoBundle: true,
      visible: (id) => id == 'dlv-r1',
    );
    final offers = MockOfferRepository(
      latency: Duration.zero,
      startOnDuty: false,
    );
    await t.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          envProvider.overrideWithValue(PmartEnv.mock),
          secureStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          initialSessionProvider.overrideWithValue(
            const RiderSession(riderId: 'rider-mock-1'),
          ),
          offerRepositoryProvider.overrideWithValue(offers),
          dutyRepositoryProvider.overrideWithValue(offers),
          deliveryRepositoryProvider.overrideWithValue(deliveries),
          evidenceUploaderProvider.overrideWithValue(deliveries),
        ],
        child: const RiderApp(),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    await t.tap(find.byKey(const ValueKey('sheet-handle')));
    await settle();
    Future<void> shot(String n) => expectLater(
      find.byType(RiderApp),
      matchesGoldenFile(File('$_dir/$n.png').uri),
    );
    await shot('rec-open');
    await t.dragFrom(const Offset(180, 450), const Offset(0, -300));
    await settle();
    await shot('rec-scroll');
    await t.dragFrom(const Offset(180, 450), const Offset(0, 300));
    await settle();
    await t.tap(find.byKey(const ValueKey('photo')));
    await settle();
    await shot('rec-camera');
    await t.tap(find.byKey(const ValueKey('upload-photo')));
    await settle();
    await settle();
    await shot('rec-photo');
    deliveries.deliveryJson('dlv-r1')['state'] = 'RETURNED_TO_STORE';
    ProviderScope.containerOf(t.element(find.byType(RiderApp)))
        .invalidate(deliveryProvider('dlv-r1'));
    await settle();
    await settle();
    await shot('rec-done');
    // 그림자 끄기 값을 시험 전으로 돌려 둔다(안 그러면 시험 틀이 실패로 본다)
    debugDisableShadows = true;
  });
}
