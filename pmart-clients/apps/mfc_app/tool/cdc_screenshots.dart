// DC(물류센터) PDA 화면 캡처(2026-12-10 — 사용자 "PDA 앱 글자 작고 PPT 같다" 전후 비교용). screenshots.dart 와 같은 방식.
//   flutter test tool/cdc_screenshots.dart --update-goldens --dart-define=SHOT_DIR=<절대 경로>
// 목 저장소로 피킹 → 분배·패킹 → 검품 → 상차를 차례로 눌러 단계마다 PNG 를 남긴다(360 x 720 @3x).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:mfc_app/app.dart';
import 'package:mfc_app/features/auth/data/auth_repository.dart';
import 'package:mfc_app/features/auth/domain/employee_auth.dart';
import 'package:mfc_app/features/auth/presentation/auth_controller.dart';
import 'package:mfc_app/features/cdc/data/cdc_flow_repository.dart';
import 'package:mfc_app/features/cdc/data/cdc_task_repository.dart';
import 'package:mfc_app/features/cdc/presentation/cdc_flow_screens.dart';
import 'package:mfc_app/features/cdc/presentation/cdc_pick_screen.dart';
import 'package:mfc_app/shared/providers.dart';

const _dir = String.fromEnvironment('SHOT_DIR');

const _worker = EmployeeSession(
  operatorId: 'OP-cdcw-fc-01',
  roles: [EmployeeSession.cdcWorkerRole],
  centers: ['CDC01'],
);

Future<void> _font(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    any = true;
  }
  if (any) await loader.load();
}

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '';
  await _font('MaterialIcons', [
    '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
  ]);
  const win = 'C:/Windows/Fonts';
  await _font('Roboto', ['$win/malgun.ttf', '$win/malgunbd.ttf']);
  await _font('Pretendard', [
    for (final w in const ['Regular', 'SemiBold', 'Bold', 'ExtraBold'])
      'assets/fonts/Pretendard-$w.otf',
  ]);
}

void main() {
  setUpAll(initPmartFormatting);

  late int n;
  late String prefix;

  Future<void> start(WidgetTester t, String p) async {
    if (_dir.isEmpty) fail('--dart-define=SHOT_DIR=<절대 경로> 가 필요하다');
    Directory(_dir).createSync(recursive: true);
    await t.runAsync(_loadFonts);
    t.view
      ..physicalSize =
          const Size(
            780,
            1688,
          ) // 기준 화면과 같은 390x844 @2x(2026-12-11 — 360 폭에서는 비율이 달라 보였다)
      ..devicePixelRatio = 2;
    addTearDown(t.view.reset);
    n = 0;
    prefix = p;
    await t.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          envProvider.overrideWithValue(PmartEnv.mock),
          authRepositoryProvider.overrideWithValue(
            MockAuthRepository(session: _worker),
          ),
          cdcTaskRepositoryProvider.overrideWithValue(
            MockCdcTaskRepository(latency: Duration.zero),
          ),
          cdcFlowRepositoryProvider.overrideWithValue(
            MockCdcFlowRepository(latency: Duration.zero),
          ),
          secureStoreProvider.overrideWithValue(MemoryKeyValueStore()),
        ],
        child: const MfcApp(),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> shot(WidgetTester t, String name) async {
    await t.pumpAndSettle();
    n += 1;
    final file = File(
      '$_dir/$prefix-${n.toString().padLeft(2, '0')}-$name.png',
    );
    await expectLater(find.byType(MfcApp), matchesGoldenFile(file.uri));
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(ValueKey(key)));
    await t.tap(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
  }

  Future<void> scan(WidgetTester t, String id, String code) async {
    await t.enterText(find.byKey(ValueKey(id)), code);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
  }

  testWidgets('dc-pick', (t) async {
    await start(t, 'a-pick');
    await shot(t, 'home');
    await tap(t, 'cdc-area-pick');
    await shot(t, 'guide');
    await tap(t, 'cdc-guide-ok');
    await shot(t, 'location');
    await scan(t, 'cdc-loc-scan', 'CDC01-C-5-61-03-2-1');
    await shot(t, 'item');
    await scan(t, 'cdc-item-scan', 'SKU-1001');
    await shot(t, 'item-scanned');
    await t.enterText(find.byKey(const ValueKey('cdc-pick-qty')), '24');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await scan(t, 'cdc-loc-scan', 'CDC01-C-5-61-04-1-2');
    await scan(t, 'cdc-item-scan', 'SKU-1002');
    await t.enterText(find.byKey(const ValueKey('cdc-pick-qty')), '12');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await shot(t, 'done');
    await t.pump(const Duration(seconds: 11));
    await t.pumpAndSettle();
  });

  testWidgets('dc-pack', (t) async {
    await start(t, 'b-pack');
    await tap(t, 'cdc-area-distribute');
    await shot(t, 'guide');
    await tap(t, 'cdc-guide-ok');
    await shot(t, 'waves');
    await tap(t, 'cdc-wave-WAV-mock-2');
    await shot(t, 'box');
    await scan(t, 'cdc-box-scan', 'BOX-A1');
    await shot(t, 'items');
    await scan(t, 'cdc-sort-item-scan', 'SKU-1001');
    await shot(t, 'item-scanned');
    await t.enterText(find.byKey(const ValueKey('cdc-sort-qty')), '24');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await shot(t, 'full');
    await tap(t, 'cdc-sort-go');
    await shot(t, 'sealed');
  });

  testWidgets('dc-dist', (t) async {
    await start(t, 'c-dist');
    await tap(t, 'cdc-area-distribute');
    await tap(t, 'cdc-guide-ok');
    await tap(t, 'cdc-wave-WAV-mock-1');
    await shot(t, 'start');
    await scan(t, 'cdc-dist-item-scan', 'SKU-1001');
    await shot(t, 'cells');
    await tap(t, 'cdc-put-TRF-mock-1');
    await scan(t, 'cdc-dist-item-scan', 'SKU-1002');
    await tap(t, 'cdc-put-TRF-mock-1');
    await shot(t, 'close-box');
  });

  testWidgets('dc-inspect', (t) async {
    await start(t, 'd-insp');
    await tap(t, 'cdc-area-inspect');
    await tap(t, 'cdc-guide-ok');
    await shot(t, 'trfs');
    await tap(t, 'cdc-trf-TRF-mock-2');
    await shot(t, 'staging');
    await scan(t, 'cdc-staging-scan', 'CDC01-A-6-91-01-0-1');
    await shot(t, 'box');
    await scan(t, 'cdc-insp-scan', 'BOX-26112600001');
    await shot(t, 'judge');
  });

  testWidgets('dc-load', (t) async {
    await start(t, 'e-load');
    await tap(t, 'cdc-area-load');
    await tap(t, 'cdc-guide-ok');
    await shot(t, 'dock');
    await scan(t, 'cdc-dock-scan', 'CDC01-A-6-90-01-0-1');
    await shot(t, 'trip');
    await scan(t, 'cdc-vehicle-scan', '경북12가3456');
    await shot(t, 'boxes');
    await scan(t, 'cdc-load-scan', 'BOX-26112600001');
    await tap(t, 'cdc-load-go');
    await scan(t, 'cdc-load-scan', 'RT-26112600001');
    await tap(t, 'cdc-load-go');
    await shot(t, 'all-loaded');
    await tap(t, 'cdc-load-complete');
    await shot(t, 'confirm');
  });
}
