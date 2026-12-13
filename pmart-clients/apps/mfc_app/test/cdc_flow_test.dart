import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_core/testing.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:mfc_app/app.dart';
import 'package:mfc_app/features/auth/data/auth_repository.dart';
import 'package:mfc_app/features/auth/domain/employee_auth.dart';
import 'package:mfc_app/features/auth/presentation/auth_controller.dart';
import 'package:mfc_app/features/cdc/data/cdc_board_repository.dart';
import 'package:mfc_app/features/cdc/data/cdc_flow_repository.dart';
import 'package:mfc_app/features/cdc/domain/cdc_flow.dart';
import 'package:mfc_app/features/cdc/presentation/cdc_flow_screens.dart';
import 'package:mfc_app/features/inbound/data/inbound_repository.dart';
import 'package:mfc_app/features/inbound/domain/inbound.dart';
import 'package:mfc_app/shared/providers.dart';

const _worker = EmployeeSession(
  operatorId: 'OP-cdcw-dl-01',
  roles: [EmployeeSession.cdcWorkerRole],
  centers: ['CDC01'],
);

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

void main() {
  setUpAll(initPmartFormatting);

  Future<MockCdcFlowRepository> pump(
    WidgetTester t,
    String area, {
    CdcFlowRepository Function(MockCdcFlowRepository mock)? wrap,
  }) async {
    t.view
      ..physicalSize = const Size(412, 1400)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final mock = MockCdcFlowRepository(latency: Duration.zero);
    final repo = wrap?.call(mock) ?? mock;
    await t.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          envProvider.overrideWithValue(PmartEnv.mock),
          authRepositoryProvider.overrideWithValue(
            MockAuthRepository(session: _worker),
          ),
          cdcFlowRepositoryProvider.overrideWithValue(repo),
          secureStoreProvider.overrideWithValue(MemoryKeyValueStore()),
        ],
        child: const MfcApp(),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('cdc-area-$area')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('cdc-guide-ok')));
    await t.pumpAndSettle();
    return mock;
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

  FilledButton button(WidgetTester t, String key) =>
      t.widget<FilledButton>(find.byKey(ValueKey(key)));

  testWidgets(
    '패킹(박스 닫기): TRF → 빈 BOX 스캔 → 상품 스캔·수량 → 봉인 등록, 쓴 BOX는 거절, 다 담으면 끝',
    (t) async {
      // 분배·패킹 한 메뉴 — MFC 한 곳 몫 묶음은 칸 나누기 없이 바로 BOX에 담기
      await pump(t, 'distribute');
      // 나누는 방식은 알약, MFC는 아래 회색 줄(2026-12-10 기준 화면)
      expect(find.text('MFC 한 곳 · 바로 BOX에 담아요'), findsOneWidget);
      expect(find.text('MFC-SEJ-01'), findsOneWidget);
      await tap(t, 'cdc-wave-WAV-mock-2');
      expect(find.byKey(const ValueKey('step-1')), findsOneWidget);
      await scan(t, 'cdc-box-scan', 'BOX-A1');
      expect(find.byKey(const ValueKey('step-2')), findsOneWidget);
      expect(button(t, 'cdc-sort-go').onPressed, isNull);
      await scan(t, 'cdc-sort-item-scan', 'SKU-1001');
      await t.enterText(find.byKey(const ValueKey('cdc-sort-qty')), '24');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      await tap(t, 'cdc-sort-go');
      expect(find.text('BOX-A1 봉인을 보냈어요'), findsOneWidget);
      expect(find.text('분배 24 / 집음 36'), findsOneWidget);
      // 같은 BOX 번호는 다시 못 쓴다
      await scan(t, 'cdc-box-scan', 'BOX-A1');
      expect(find.text('이미 등록된 BOX 번호예요. 다른 BOX를 쓰세요.'), findsOneWidget);
      await scan(t, 'cdc-box-scan', 'BOX-A2');
      await scan(t, 'cdc-sort-item-scan', 'SKU-1001');
      expect(find.text('이 TRF에 남은 상품이 아니에요'), findsOneWidget);
      for (var i = 0; i < 12; i++) {
        await scan(t, 'cdc-sort-item-scan', 'SKU-1002');
      }
      await tap(t, 'cdc-sort-go');
      expect(find.byKey(const ValueKey('cdc-sort-done')), findsOneWidget);
      // 다른 묶음 → 분배·패킹 묶음 목록으로
      await tap(t, 'cdc-other-trf');
      expect(find.byKey(const ValueKey('cdc-wave-WAV-mock-1')), findsOneWidget);
    },
  );

  testWidgets('분배(DAS): 묶음 → 상품 스캔 → 칸마다 넣을 수량 → 넣기 → 칸 BOX 닫기(분류 결과)', (
    t,
  ) async {
    final repo = await pump(t, 'distribute');
    await tap(t, 'cdc-wave-WAV-mock-1');
    expect(find.text('나눔 10 / 집음 52'), findsOneWidget);
    // 이미 BOX에 다 담은 상품은 나눌 것이 없다
    await scan(t, 'cdc-dist-item-scan', 'SKU-1003');
    expect(find.text('이 묶음에 나눌 것이 남은 상품이 아니에요.'), findsOneWidget);
    await scan(t, 'cdc-dist-item-scan', 'SKU-1001');
    expect(find.text('칸 1'), findsWidgets); // 칸 번호 네모·MFC는 따로(2026-12-11 기준 화면)
    expect(find.text('MFC-BJG-01'), findsWidgets);
    await tap(t, 'cdc-put-TRF-mock-1');
    expect(find.text('나눔 34 / 집음 52'), findsOneWidget);
    // 칸이 덜 찼으면 다시 상품 스캔 — 칸마다 남은 수는 보기만
    expect(find.text('넣음 24개 · 남음 12개'), findsOneWidget);
    expect(find.byKey(const ValueKey('cdc-dist-box-scan')), findsNothing);
    await scan(t, 'cdc-dist-item-scan', 'SKU-1002');
    await tap(t, 'cdc-put-TRF-mock-1');
    // 다 찬 칸은 저절로 BOX 닫기
    expect(find.text('칸 1 BOX 바코드를 스캔하세요'), findsOneWidget);
    await scan(t, 'cdc-dist-box-scan', 'BOX-D1');
    expect(find.text('칸 1 BOX를 닫았어요.'), findsOneWidget);
    final box = (await repo.lpns('', 'TRF-mock-1')).single;
    expect([box.lpn, box.qty], ['BOX-D1', 36]);
    await scan(t, 'cdc-dist-item-scan', 'SKU-2001');
    await tap(t, 'cdc-put-TRF-mock-2');
    await scan(t, 'cdc-dist-box-scan', 'BOX-D2');
    // 다 나누면 스캔 칸 없이 끝 — 다음은 검품
    expect(find.byKey(const ValueKey('cdc-dist-done')), findsOneWidget);
    expect(find.byKey(const ValueKey('cdc-dist-item-scan')), findsNothing);
    await tap(t, 'cdc-go-inspect');
    // 분배가 끝난 TRF(SORTED)가 검품에 나온다
    expect(find.byKey(const ValueKey('cdc-trf-TRF-mock-1')), findsOneWidget);
  });

  testWidgets('검품: 출고대기 자리 → BOX 스캔 → 온도·불합격 사유 → 서버 판정, 재포장 안내', (t) async {
    await pump(t, 'inspect');
    await tap(t, 'cdc-trf-TRF-mock-2');
    await scan(t, 'cdc-staging-scan', 'CDC01-A-6-90-01-0-1');
    expect(find.text('출고대기 자리 바코드가 아니에요(통로 91).'), findsOneWidget);
    await scan(t, 'cdc-staging-scan', 'CDC01-A-6-91-01-0-1');
    // 다 합격한 TRF 는 상차 단추만 — 다시 검품하려면 눌러서 스캔을 연다.
    expect(find.byKey(const ValueKey('cdc-insp-scan')), findsNothing);
    await tap(t, 'cdc-insp-again');
    await scan(t, 'cdc-insp-scan', 'BOX-0000');
    expect(find.text('이 TRF의 BOX가 아니에요'), findsOneWidget);
    await scan(t, 'cdc-insp-scan', 'BOX-26112600001');
    expect(find.byKey(const ValueKey('step-3')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('cdc-temp')), '9.5');
    await tap(t, 'cdc-fail');
    await tap(t, 'cdc-fail-TEMPERATURE');
    expect(find.text('BOX-26112600001 불합격을 보냈어요'), findsOneWidget);
    expect(
      t
          .widget<Text>(find.byKey(const ValueKey('cdc-insp-BOX-26112600001')))
          .data,
      '불합격',
    );
    expect(find.byKey(const ValueKey('cdc-repack')), findsOneWidget);
  });

  testWidgets('상차: 도크 → 그 도크의 운행 → 차량 확인 → 합격 BOX 스캔·등록 → 상차완료(출발 아님)', (
    t,
  ) async {
    final repo = await pump(t, 'load');
    await scan(t, 'cdc-dock-scan', 'CDC01-A-6-91-01-0-1');
    expect(find.text('도크 바코드가 아니에요(통로 90).'), findsOneWidget);
    await scan(t, 'cdc-dock-scan', 'CDC01-A-6-90-04-0-1');
    expect(find.text('CDC01-A-6-90-04-0-1에 상차할 운행이 없어요'), findsOneWidget);
    await scan(t, 'cdc-dock-scan', 'CDC01-A-6-90-01-0-1');
    expect(find.byKey(const ValueKey('cdc-trip-card')), findsOneWidget);
    // 긴 운행 id 대신 실을 TRF 번호, 정차마다 TRF 번호
    expect(find.text('TRF T482913 · T482914'), findsOneWidget);
    // 들를 MFC는 번호 원 + MFC 굵게 + 번호 회색(2026-12-10 기준 화면)
    expect(
      find.textContaining('MFC-BJG-01  T482913', findRichText: true),
      findsOneWidget,
    );
    await scan(t, 'cdc-vehicle-scan', '대구99사9999');
    expect(find.text('이 운행의 차량이 아니에요.'), findsOneWidget);
    await scan(t, 'cdc-vehicle-scan', '경북12가3456');
    await scan(t, 'cdc-load-scan', 'BOX-0000');
    expect(find.text('이 운행에 실을 BOX가 아니에요.'), findsOneWidget);
    await scan(t, 'cdc-load-scan', 'BOX-26112600001');
    await scan(t, 'cdc-load-scan', 'BOX-26112600001');
    expect(find.text('이미 스캔한 BOX 예요'), findsOneWidget);
    await tap(t, 'cdc-load-go');
    final l = (await repo.lpns('', 'TRF-mock-2')).first;
    expect([l.loaded, l.tripId], [true, 'TRIP-mock-1']);
    // 덜 실었으면 상차완료 전에 확인 — 계속 싣기를 고르면 그대로
    await tap(t, 'cdc-load-complete');
    expect(find.text('안 실은 BOX 1개'), findsOneWidget);
    await tap(t, 'cdc-load-partial-cancel');
    expect((await repo.trip('TRIP-mock-1')).state, 'CHECKED_IN');
    await scan(t, 'cdc-load-scan', 'RT-26112600001');
    // 다 찍었으면 보내기 전이어도 스캔은 잠기고 보내기만 눌린다
    expect(find.text('다 찍었어요'), findsOneWidget);
    expect(
      t.widget<TextField>(find.byKey(const ValueKey('cdc-load-scan'))).enabled,
      isFalse,
    );
    await tap(t, 'cdc-load-go');
    await tap(t, 'cdc-load-complete');
    expect(find.byKey(const ValueKey('cdc-load-partial-dialog')), findsNothing);
    // 다 실었어도 한 번 더 확인 — 취소면 그대로, 상차완료를 눌러야 끝
    expect(
      find.byKey(const ValueKey('cdc-load-confirm-dialog')),
      findsOneWidget,
    );
    await tap(t, 'cdc-load-confirm-cancel');
    expect((await repo.trip('TRIP-mock-1')).state, 'CHECKED_IN');
    await tap(t, 'cdc-load-complete');
    await tap(t, 'cdc-load-confirm-ok');
    expect(find.byKey(const ValueKey('cdc-load-done')), findsOneWidget);
    expect(find.text('상차는 출발이 아니에요. 출발은 따로 확정돼요'), findsOneWidget);
    expect((await repo.trip('TRIP-mock-1')).state, 'LOADED');
    // 상차완료면 끝 — 다른 도크가 아니라 홈으로
    expect(find.byKey(const ValueKey('cdc-other-trip')), findsNothing);
    await tap(t, 'cdc-load-finish');
    expect(find.byKey(const ValueKey('cdc-home')), findsOneWidget);
  });

  testWidgets('패킹(박스 닫기): 봉인 결과 모름 → 다시 보내기 성공이면 담은 수량을 비우고 다음 BOX 로', (
    t,
  ) async {
    final repo = await pump(t, 'distribute');
    await tap(t, 'cdc-wave-WAV-mock-2');
    await scan(t, 'cdc-box-scan', 'BOX-A1');
    await scan(t, 'cdc-sort-item-scan', 'SKU-1001');
    await t.enterText(find.byKey(const ValueKey('cdc-sort-qty')), '24');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    repo.loseNextResponse = true;
    await tap(t, 'cdc-sort-go');
    expect(find.text('결과를 몰라요. 다시 보내도 한 번만 반영돼요'), findsOneWidget);

    await tap(t, 'cdc-retry');
    expect(find.text('BOX-A1 봉인을 보냈어요'), findsOneWidget);
    expect(find.text('분배 24 / 집음 36'), findsOneWidget);
    // 담은 수량·BOX 가 비워져 다음 BOX 스캔 — 같은 BOX 를 또 닫지 않는다
    expect(find.byKey(const ValueKey('step-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('cdc-sort-go')), findsNothing);
    expect((await repo.lpns('', 'TRF-mock-3')).map((l) => l.lpn), ['BOX-A1']);
  });

  testWidgets('검품: 판정 결과 모름 → 다시 보내기 성공이면 보냄 안내·BOX 스캔으로', (t) async {
    final repo = await pump(t, 'inspect');
    await tap(t, 'cdc-trf-TRF-mock-2');
    await scan(t, 'cdc-staging-scan', 'CDC01-A-6-91-01-0-1');
    await tap(t, 'cdc-insp-again');
    await scan(t, 'cdc-insp-scan', 'BOX-26112600001');
    repo.loseNextResponse = true;
    await t.enterText(find.byKey(const ValueKey('cdc-temp')), '9.5');
    await tap(t, 'cdc-fail');
    await tap(t, 'cdc-fail-TEMPERATURE');
    expect(find.byKey(const ValueKey('cdc-retry')), findsOneWidget);

    await tap(t, 'cdc-retry');
    expect(find.text('BOX-26112600001 불합격을 보냈어요'), findsOneWidget);
    expect(find.byKey(const ValueKey('step-3')), findsNothing);
  });

  testWidgets('상차: TRF 둘 — 첫 TRF 결과 모름 → 다시 보내기 성공이면 나머지 TRF 도 이어서 보낸다', (
    t,
  ) async {
    final repo = await pump(t, 'load');
    // TRF-mock-1 에도 합격 BOX 하나(운행의 첫 정차)
    await repo.reportSort(
      trf: MockCdcFlowRepository.trfs.first,
      workerId: 'OP-1',
      box: const CdcBoxDraft(
        lpn: 'BOX-L1',
        temperatureZone: null,
        contents: [CdcLpnContent(sku: 'SKU-1001', lot: 'L261120011', qty: 24)],
      ),
      key: IdempotencyKey.generate(),
    );
    await repo.reportInspection(
      trfId: 'TRF-mock-1',
      inspectorId: 'OP-1',
      items: const [CdcInspection(lpn: 'BOX-L1', passed: true)],
      key: IdempotencyKey.generate(),
    );
    await scan(t, 'cdc-dock-scan', 'CDC01-A-6-90-01-0-1');
    await scan(t, 'cdc-vehicle-scan', '경북12가3456');
    await scan(t, 'cdc-load-scan', 'BOX-L1');
    await scan(t, 'cdc-load-scan', 'BOX-26112600001');
    repo.loseNextResponse = true;
    await tap(t, 'cdc-load-go');
    expect(find.byKey(const ValueKey('cdc-retry')), findsOneWidget);
    expect((await repo.lpns('', 'TRF-mock-2')).first.loaded, isFalse);

    await tap(t, 'cdc-retry');
    expect((await repo.lpns('', 'TRF-mock-1')).single.loaded, isTrue);
    expect(
      (await repo.lpns('', 'TRF-mock-2')).first.loaded,
      isTrue,
      reason: '나머지 TRF 도 보냈다',
    );
    expect(find.text('2개 상차를 보냈어요.'), findsOneWidget);
    expect(find.byKey(const ValueKey('cdc-load-go')), findsNothing);
  });

  testWidgets('패킹(박스 닫기): 같은 상품이 LOT 둘이면 SKU 스캔이 첫 LOT 을 채운 뒤 다음 LOT 으로', (
    t,
  ) async {
    late _TwoLots flow;
    await pump(t, 'distribute', wrap: (m) => flow = _TwoLots(m));
    await tap(t, 'cdc-wave-WAV-mock-2');
    await scan(t, 'cdc-box-scan', 'BOX-A1');
    for (var i = 0; i < 3; i++) {
      await scan(t, 'cdc-sort-item-scan', 'SKU-1001');
      expect(find.byKey(const ValueKey('cdc-scan-error')), findsNothing);
    }
    // 둘 다 다 담았다 — 스캔 칸 없이 닫기만
    expect(find.byKey(const ValueKey('cdc-sort-all-in')), findsOneWidget);
    await tap(t, 'cdc-sort-go');
    expect(
      [for (final c in flow.sealed.single.contents) '${c.lot}x${c.qty}'],
      ['L-Ax2', 'L-Bx1'],
    );
  });

  group('실서버 요청', () {
    test('분배: /sorting-results. Wave·TRF·작업자·BOX(SEALED) 내용, 멱등 키', () async {
      final a = FakeAdapter(
        (_, _) async => const FakeReply(
          202,
          body: {'requestId': 'r', 'status': 'ACCEPTED'},
        ),
      );
      final key = IdempotencyKey.generate();
      await ApiCdcFlowRepository(_dio(a)).reportSort(
        trf: MockCdcFlowRepository.trfs.first,
        workerId: 'OP-1',
        box: const CdcBoxDraft(
          lpn: 'BOX-1',
          temperatureZone: 'CHILLED',
          contents: [CdcLpnContent(sku: 'SKU-1001', lot: 'L1', qty: 5)],
        ),
        key: key,
      );
      final o = a.requests.single;
      expect(o.path, endsWith('/sorting-results'));
      expect(o.headers['Idempotency-Key'], key.value);
      expect(_body(o), {
        'waveId': 'WAV-mock-1',
        'trfId': 'TRF-mock-1',
        'workerId': 'OP-1',
        'lpns': [
          {
            'lpn': 'BOX-1',
            'unitType': 'BOX',
            'state': 'SEALED',
            'temperatureZone': 'CHILLED',
            'contents': [
              {'sku': 'SKU-1001', 'lot': 'L1', 'qty': 5},
            ],
          },
        ],
      });
    });

    test('검품·상차 본문', () async {
      final a = FakeAdapter(
        (_, _) async => const FakeReply(
          202,
          body: {'requestId': 'r', 'status': 'ACCEPTED'},
        ),
      );
      final repo = ApiCdcFlowRepository(_dio(a));
      await repo.reportInspection(
        trfId: 'TRF-1',
        inspectorId: 'OP-1',
        items: const [
          CdcInspection(
            lpn: 'BOX-1',
            passed: false,
            failReason: 'TEMPERATURE',
            temperatureC: 9.5,
          ),
        ],
        key: IdempotencyKey.generate(),
      );
      await repo.reportLoading(
        trfId: 'TRF-1',
        tripId: 'TRIP-1',
        vehicleId: 'V-1',
        dockCode: 'CDC01-A-6-90-01-0-1',
        compartment: 'AMBIENT',
        workerId: 'OP-1',
        lpns: const ['BOX-1'],
        key: IdempotencyKey.generate(),
      );
      expect(a.requests[0].path, endsWith('/inspection-results'));
      expect(_body(a.requests[0]), {
        'trfId': 'TRF-1',
        'inspectorId': 'OP-1',
        'items': [
          {
            'lpn': 'BOX-1',
            'result': 'FAILED',
            'failReason': 'TEMPERATURE',
            'temperatureC': 9.5,
          },
        ],
      });
      expect(a.requests[1].path, endsWith('/loading-results'));
      expect(_body(a.requests[1]), {
        'trfId': 'TRF-1',
        'tripId': 'TRIP-1',
        'vehicleId': 'V-1',
        'dockCode': 'CDC01-A-6-90-01-0-1',
        'workerId': 'OP-1',
        'action': 'LOADED',
        'lpns': [
          {'lpn': 'BOX-1', 'compartment': 'AMBIENT'},
        ],
      });
    });

    Map<String, dynamic> trip(String state) => {
      'tripId': 'TRIP-1',
      'cdcId': 'CDC01',
      'shipDate': '2026-11-26',
      'routeId': 'RT-04',
      'tempClass': 'AMBIENT',
      'vehicleId': 'VH-5T-04A',
      'plateNo': '경북12가3456',
      'dockCode': 'CDC01-A-6-90-01-0-1',
      'state': state,
      'version': 1,
      'stops': [
        {
          'seq': 1,
          'mfcId': 'MFC-BJG-01',
          'trfIds': ['TRF-1'],
        },
      ],
    };

    test(
      '상차: 도크로 운행 찾기(입차·계획완료) → 상차완료 /trips/{id}/loading-completions',
      () async {
        final a = FakeAdapter((o, _) async {
          if (o.method == 'GET') {
            final state = o.uri.queryParameters['state'];
            return FakeReply(
              200,
              body: {
                'items': [if (state == 'SCHEDULED') trip('SCHEDULED')],
                'page': 0,
                'size': 200,
                'hasNext': false,
              },
            );
          }
          return FakeReply(200, body: trip('LOADED'));
        });
        final repo = ApiCdcFlowRepository(_dio(a));
        final t = await repo.tripAtDock('CDC01', 'cdc01-a-6-90-01-0-1');
        expect(
          [t?.tripId, t?.state, t?.trfIds],
          [
            'TRIP-1',
            'SCHEDULED',
            ['TRF-1'],
          ],
        );
        expect(a.requests.first.path, endsWith('/cdcs/CDC01/trips'));
        final key = IdempotencyKey.generate();
        final done = await repo.completeLoading(
          tripId: 'TRIP-1',
          transfers: {
            'TRF-1': ['BOX-1'],
          },
          rtCounts: const {'TRF-1': 1},
          key: key,
        );
        expect(done.state, 'LOADED');
        final o = a.requests.last;
        expect(o.path, endsWith('/trips/TRIP-1/loading-completions'));
        expect(o.headers['Idempotency-Key'], key.value);
        expect(_body(o), {
          'transfers': [
            {
              'trfId': 'TRF-1',
              'lpns': ['BOX-1'],
              'rtCount': 1,
            },
          ],
        });
      },
    );

    test(
      'DC 홈 현황: 피킹 대기 = 시작한 Wave의 담당 없는 CREATED 피킹만, 오늘 끝낸 내 작업만 내역',
      () async {
        Map<String, dynamic> task(
          String id,
          String wave, {
          String kind = 'PICK',
          String? who,
          String state = 'CREATED',
          String? done,
        }) => {
          'taskId': id,
          'taskNumber': 'K$id',
          'waveId': wave,
          'kind': kind,
          'state': state,
          'assigneeId': ?who,
          'completedAt': ?done,
          'trfNumbers': ['T1'],
          'lines': <Object>[],
        };
        final a = FakeAdapter((o, _) async {
          final q = o.uri.queryParameters;
          final path = o.uri.path;
          if (path.endsWith('/waves')) {
            return FakeReply(
              200,
              body: {
                'items': [
                  if (q['state'] == 'RELEASED')
                    {'waveId': 'W-ON', 'state': 'RELEASED'},
                ],
                'page': 0,
                'size': 200,
                'hasNext': false,
              },
            );
          }
          if (path.endsWith('/tasks')) {
            final items = switch ((q['state'], q['assigneeId'])) {
              ('CREATED', null) => [
                task('1', 'W-ON'),
                task('2', 'W-ON', who: 'OP-x'), // 담당 있음 — 빼기
                task('3', 'W-OFF'), // 시작 안 한 Wave — 빼기
                task('4', 'W-ON', kind: 'SORT'), // 피킹 아님 — 빼기
              ],
              ('DONE', 'OP-me') => [
                task(
                  '5',
                  'W-ON',
                  who: 'OP-me',
                  state: 'DONE',
                  done: '2026-11-27T01:00:00Z',
                ),
                task(
                  '6',
                  'W-ON',
                  who: 'OP-me',
                  state: 'DONE',
                  done: '2026-11-25T01:00:00Z',
                ), // 오늘 아님
              ],
              _ => <Object>[],
            };
            return FakeReply(
              200,
              body: {
                'items': items,
                'page': {'nextCursor': null},
              },
            );
          }
          if (path.endsWith('/transfers')) {
            return FakeReply(
              200,
              body: {
                'items': [
                  if (q['state'] == 'PICKED')
                    {
                      'trfId': 'T-a',
                      'trfVersion': 1,
                      'mfcId': 'M',
                      'state': 'PICKED',
                      'dueAt': '2026-11-27T05:00:00Z',
                      'lineCount': 1,
                      'approvedQty': 1,
                      'allocatedQty': 1,
                      'pickedQty': 1,
                      'shortQty': 0,
                    },
                ],
                'page': 0,
                'size': 200,
                'hasNext': false,
              },
            );
          }
          if (path.endsWith('/trips')) {
            return const FakeReply(
              200,
              body: {
                'items': <Object>[],
                'page': 0,
                'size': 200,
                'hasNext': false,
              },
            );
          }
          return const FakeReply(404, body: {});
        });
        final b = await ApiCdcBoardRepository(
          _dio(a),
          now: () => DateTime.utc(2026, 11, 27, 3),
        ).board(cdcId: 'CDC01', workerId: 'OP-me');
        expect([b.pick, b.distribute, b.inspect, b.load], [1, 1, 0, 0]);
        expect(b.done?.map((i) => i.taskNumber), ['K5']);
        expect(b.holding, isEmpty);
      },
    );

    test('분배 목록: 박스 하나 먼저 검품돼 INSPECTED 가 됐어도 덜 담았으면 남긴다', () async {
      final repo = MockCdcFlowRepository(latency: Duration.zero);
      final before = await repo.sortTransfers('CDC01');
      expect(before.map((t) => t.trfId), contains('TRF-mock-2'));
      // TRF-mock-2: 합격 BOX(생수 10) 외 양파 6 이 아직 안 담김 — 남은 BOX 도 검품해 INSPECTED 로
      await repo.reportInspection(
        trfId: 'TRF-mock-2',
        inspectorId: 'OP-1',
        items: const [CdcInspection(lpn: 'RT-26112600001', passed: true)],
        key: IdempotencyKey.generate(),
      );
      expect(
        (await repo.transfers('CDC01', const [
          'PICKED',
          'SORTED',
        ])).map((t) => t.trfId),
        isNot(contains('TRF-mock-2')),
      );
      expect(
        (await repo.sortTransfers('CDC01')).map((t) => t.trfId),
        contains('TRF-mock-2'),
      );
    });

    test('MFC 하차 인계: 그 MFC로 오는 운행에서 정차를 찾아 /stops/{seq}/handovers', () async {
      final a = FakeAdapter((o, _) async {
        if (o.method == 'GET') {
          return FakeReply(
            200,
            body: {
              'items': [trip('DEPARTED')],
              'page': 0,
              'size': 200,
              'hasNext': false,
            },
          );
        }
        return FakeReply(200, body: trip('DEPARTED'));
      });
      final r = await ApiInboundRepository(_dio(a)).recordHandover(
        trfId: 'TRF-1',
        mfcId: 'MFC-BJG-01',
        tripId: 'TRIP-1',
        received: const ['BOX-1', 'BOX-2'],
        damaged: const ['BOX-2'],
        key: IdempotencyKey.generate(),
      );
      expect(r, isA<InboundAccepted>());
      expect(a.requests.first.path, endsWith('/mfcs/MFC-BJG-01/inbound-trips'));
      expect(a.requests.last.path, endsWith('/trips/TRIP-1/stops/1/handovers'));
      expect(_body(a.requests.last), {
        'transfers': [
          {
            'trfId': 'TRF-1',
            'receivedLpns': ['BOX-1', 'BOX-2'],
            'damagedLpns': ['BOX-2'],
          },
        ],
      });
      // 이 TRF 정차가 없으면 보내지 않고 알린다
      final none = await ApiInboundRepository(_dio(a)).recordHandover(
        trfId: 'TRF-9',
        mfcId: 'MFC-BJG-01',
        tripId: 'TRIP-1',
        received: const ['BOX-1'],
        damaged: const [],
        key: IdempotencyKey.generate(),
      );
      expect(none, isA<InboundRejected>());
    });
  });
}

/// 같은 상품(SKU-1001)이 LOT 둘로 집힌 TRF-mock-3 — 목 예시 자료는 그대로 두고 이 시험만 바꾼다.
final class _TwoLots implements CdcFlowRepository {
  _TwoLots(this._m);

  final MockCdcFlowRepository _m;

  /// 봉인 등록한 BOX
  final sealed = <CdcBoxDraft>[];

  @override
  Future<List<CdcTrf>> transfers(String cdcId, List<String> states) =>
      _m.transfers(cdcId, states);

  @override
  Future<List<CdcTrf>> sortTransfers(String cdcId) => _m.sortTransfers(cdcId);

  @override
  Future<List<CdcSortItem>> sortItems(String cdcId, CdcTrf trf) async =>
      trf.trfId != 'TRF-mock-3'
      ? _m.sortItems(cdcId, trf)
      : [
          for (final (lot, qty) in const [('L-A', 2), ('L-B', 1)])
            CdcSortItem(
              sku: 'SKU-1001',
              productName: '서울우유 1L',
              lot: lot,
              pickedQty: qty,
              sortedQty: [
                for (final b in sealed)
                  for (final c in b.contents)
                    if (c.lot == lot) c.qty,
              ].fold(0, (a, b) => a + b),
            ),
        ];

  @override
  Future<List<CdcLpn>> lpns(String cdcId, String trfId) =>
      _m.lpns(cdcId, trfId);

  @override
  Future<void> reportSort({
    required CdcTrf trf,
    required String workerId,
    required CdcBoxDraft box,
    required IdempotencyKey key,
  }) async => sealed.add(box);

  @override
  Future<void> reportInspection({
    required String trfId,
    required String inspectorId,
    required List<CdcInspection> items,
    required IdempotencyKey key,
  }) => _m.reportInspection(
    trfId: trfId,
    inspectorId: inspectorId,
    items: items,
    key: key,
  );

  @override
  Future<void> reportLoading({
    required String trfId,
    required String tripId,
    required String vehicleId,
    required String? dockCode,
    required String? compartment,
    required String workerId,
    required List<String> lpns,
    required IdempotencyKey key,
  }) => _m.reportLoading(
    trfId: trfId,
    tripId: tripId,
    vehicleId: vehicleId,
    dockCode: dockCode,
    compartment: compartment,
    workerId: workerId,
    lpns: lpns,
    key: key,
  );

  @override
  Future<CdcTrip?> tripAtDock(String cdcId, String dockCode) =>
      _m.tripAtDock(cdcId, dockCode);

  @override
  Future<CdcTrip> trip(String tripId) => _m.trip(tripId);

  @override
  Future<CdcTrip> completeLoading({
    required String tripId,
    required Map<String, List<String>> transfers,
    Map<String, int> rtCounts = const {},
    required IdempotencyKey key,
  }) => _m.completeLoading(
    tripId: tripId,
    transfers: transfers,
    rtCounts: rtCounts,
    key: key,
  );
}
