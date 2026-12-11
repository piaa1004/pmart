// 교환 재발송(ADR-0087 결정 2·6, 배차 0.19.0 `exchange`): 라이더가 새 상품을 건네며 기존 상품을 회수한다 —
// "교환 — 기존 상품 회수" 꼬리표 + 회수할 상품 + 고객 회수·재배달 요청사항.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_api_delivery_dispatch/pmart_api_delivery_dispatch.dart'
    as dp;
import 'package:pmart_api_delivery_execution/pmart_api_delivery_execution.dart'
    as ex;
import 'package:pmart_ui/pmart_ui.dart';

import 'package:rider_app/features/delivery/data/delivery_repository.dart';
import 'package:rider_app/features/delivery/data/mock_delivery_repository.dart';
import 'package:rider_app/features/delivery/domain/delivery.dart';
import 'package:rider_app/features/delivery/presentation/exchange_notice.dart';
import 'package:rider_app/features/offers/data/offer_repository.dart';
import 'package:rider_app/l10n/gen/app_localizations.dart';

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: const [
    ...AppLocalizations.localizationsDelegates,
    PmartUiLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  test('계약 → 화면 모델: 상품명·옵션, 빈 요청사항은 없음, 이름 없으면 null', () {
    final e = exchangeFromContract(
      dp.ExchangeInfo.fromJson({
        'claimId': 'CLM-1',
        'recoverItems': [
          {
            'orderLineId': 'L-1',
            'sku': 'SKU-1',
            'name': '우유',
            'optionLabel': '1L',
            'qty': 2,
          },
          {'orderLineId': 'L-2', 'sku': 'SKU-2', 'qty': 1},
        ],
        'pickupNote': '문 앞에 내놓을게요',
        'redeliveryNote': '  ',
      }),
    )!;
    expect(e.claimId, 'CLM-1');
    expect(e.recoverItems.map((i) => (i.name, i.qty)), [
      ('우유 1L', 2),
      (null, 1),
    ]);
    expect(e.pickupNote, '문 앞에 내놓을게요');
    expect(e.redeliveryNote, isNull);
    expect(exchangeFromContract(null), isNull);
  });

  test('재발송 배송은 reshipment, 일반 배송은 아님 · 제안 요약 exchange 를 싣는다', () {
    DeliveryView d(String type) => deliveryFromContract(
      ex.DeliveryExecution.fromJson({
        'deliveryId': 'dlv-$type',
        'type': type,
        'purpose': type == 'RESHIPMENT' ? 'MISDELIVERY_RESHIPMENT' : 'DELIVERY',
        'state': 'ASSIGNED',
      }),
    );
    expect(d('RESHIPMENT').reshipment, isTrue);
    expect(d('RESHIPMENT').isRecovery, isFalse);
    expect(d('FORWARD').reshipment, isFalse);

    final offers = offerListFromContract(
      dp.ListMyOffers200Response.fromJson({
        'items': [
          {
            'offerId': 'of-ex',
            'deliveryId': 'dlv-ex',
            'deliveryType': 'RESHIPMENT',
            'purpose': 'MISDELIVERY_RESHIPMENT',
            'summary': {
              'exchange': {
                'claimId': 'CLM-9',
                'recoverItems': [
                  {'name': '요거트', 'qty': 3},
                ],
                'redeliveryNote': '벨 누르지 말아 주세요',
              },
            },
          },
          {'offerId': 'of-plain', 'deliveryId': 'dlv-plain'},
        ],
      }),
    );
    expect(offers.offers.first.exchange?.claimId, 'CLM-9');
    expect(offers.offers.first.exchange?.redeliveryNote, '벨 누르지 말아 주세요');
    expect(offers.offers.first.recovery, isNull); // 회수 배송이 아니다(전달 단계 그대로)
    expect(offers.offers.last.exchange, isNull);
  });

  test('목 저장소: 채운 배송만 교환', () async {
    final repo = MockDeliveryRepository(latency: Duration.zero);
    repo.exchanges['dlv-1'] = const ExchangeView(claimId: 'CLM-1');
    expect((await repo.exchange('dlv-1'))?.claimId, 'CLM-1');
    expect(await repo.exchange('dlv-2'), isNull);
  });

  testWidgets('교환 안내: 꼬리표·회수할 상품·회수/재배달 요청사항', (tester) async {
    await tester.pumpWidget(
      _app(
        const ExchangeNotice(
          exchange: ExchangeView(
            claimId: 'CLM-1',
            recoverItems: [(name: '우유 1L', qty: 2), (name: null, qty: 1)],
            pickupNote: '문 앞에 내놓을게요',
            redeliveryNote: '벨 누르지 말아 주세요',
          ),
        ),
      ),
    );
    expect(find.text('교환 — 기존 상품 회수'), findsOneWidget);
    expect(find.text('회수할 기존 상품'), findsOneWidget);
    expect(find.text('우유 1L × 2'), findsOneWidget);
    expect(find.text('상품 2 × 1'), findsOneWidget);
    expect(find.text('회수 요청사항'), findsOneWidget);
    expect(find.text('문 앞에 내놓을게요'), findsOneWidget);
    expect(find.text('재배달 요청사항'), findsOneWidget);
    expect(find.text('벨 누르지 말아 주세요'), findsOneWidget);
  });

  testWidgets('교환 사건을 아직 못 받았으면 줄 대신 안내, 요청사항 칸은 없음', (tester) async {
    await tester.pumpWidget(
      _app(const ExchangeNotice(exchange: ExchangeView(claimId: 'CLM-2'))),
    );
    expect(find.text('교환 — 기존 상품 회수'), findsOneWidget);
    expect(
      find.text('회수할 상품 정보를 아직 받지 못했어요. 건넨 상품과 같은 상품을 회수해 주세요'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('exchange-pickup-note')), findsNothing);
    expect(
      find.byKey(const ValueKey('exchange-redelivery-note')),
      findsNothing,
    );
  });
}
