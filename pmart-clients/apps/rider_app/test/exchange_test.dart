// 교환 배송(ADR-0087, 배차 0.20.0 `exchange`) — 교환 하나에 배송이 둘이다(2026-12-11):
// 재발송(role RESHIPMENT) "교환 상품 배달" + 건넬 새 상품 + 재배달 요청사항(회수하지 않는다),
// 교환 회수 배송(role PICKUP, 반품 회수와 같은 RETURN·CLAIM_RETURN) "교환 — 기존 상품 회수" + 회수할 상품 + 회수 요청사항.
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
  test('계약 → 화면 모델(재발송): 건넬 새 상품·재배달 요청사항만 — 회수 칸은 버린다', () {
    final e = exchangeFromContract(
      dp.ExchangeInfo.fromJson({
        'claimId': 'CLM-1',
        'role': 'RESHIPMENT',
        'recoverItems': [
          {'name': '버릴 줄', 'qty': 1},
        ],
        'deliverItems': [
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
        'redeliveryNote': '  벨 누르지 말아 주세요 ',
      }),
    )!;
    expect(e.claimId, 'CLM-1');
    expect(e.role, ExchangeRole.reshipment);
    expect(e.pickup, isFalse);
    expect(e.deliverItems.map((i) => (i.name, i.qty)), [
      ('우유 1L', 2),
      (null, 1),
    ]);
    expect(e.recoverItems, isEmpty);
    expect(e.pickupNote, isNull);
    expect(e.redeliveryNote, '벨 누르지 말아 주세요');
    expect(exchangeFromContract(null), isNull);
  });

  test('계약 → 화면 모델(교환 회수 배송): 회수할 상품·회수 요청사항만, 빈 요청사항은 없음', () {
    final e = exchangeFromContract(
      dp.ExchangeInfo.fromJson({
        'claimId': 'CLM-2',
        'role': 'PICKUP',
        'recoverItems': [
          {'orderLineId': 'L-1', 'name': '요거트', 'qty': 3},
        ],
        'deliverItems': <Object>[],
        'pickupNote': '문 앞에 내놓을게요',
        'redeliveryNote': '버릴 글',
      }),
    )!;
    expect(e.role, ExchangeRole.pickup);
    expect(e.pickup, isTrue);
    expect(e.recoverItems.map((i) => (i.name, i.qty)), [('요거트', 3)]);
    expect(e.deliverItems, isEmpty);
    expect(e.pickupNote, '문 앞에 내놓을게요');
    expect(e.redeliveryNote, isNull);

    final blank = exchangeFromContract(
      dp.ExchangeInfo.fromJson({
        'claimId': 'CLM-3',
        'role': 'PICKUP',
        'recoverItems': <Object>[],
        'pickupNote': ' ',
      }),
    )!;
    expect(blank.pickupNote, isNull);
  });

  test('교환 조회 대상: 재발송·반품 회수 배송만 · 제안 요약 exchange 를 싣는다', () {
    DeliveryView d(String type, String purpose) => deliveryFromContract(
      ex.DeliveryExecution.fromJson({
        'deliveryId': 'dlv-$type-$purpose',
        'type': type,
        'purpose': purpose,
        'state': 'ASSIGNED',
      }),
    );
    final reship = d('RESHIPMENT', 'MISDELIVERY_RESHIPMENT');
    expect(reship.reshipment, isTrue);
    expect(reship.isRecovery, isFalse);
    expect(reship.mayBeExchange, isTrue);
    final claimReturn = d('RETURN', 'CLAIM_RETURN');
    expect(claimReturn.recovery, RecoveryPurpose.claimReturn);
    expect(claimReturn.mayBeExchange, isTrue);
    expect(d('RETURN', 'MISDELIVERY_RECOVERY').mayBeExchange, isFalse);
    expect(d('FORWARD', 'DELIVERY').mayBeExchange, isFalse);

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
                'role': 'RESHIPMENT',
                'recoverItems': <Object>[],
                'deliverItems': [
                  {'name': '요거트', 'qty': 3},
                ],
                'redeliveryNote': '벨 누르지 말아 주세요',
              },
            },
          },
          {
            'offerId': 'of-pk',
            'deliveryId': 'dlv-pk',
            'deliveryType': 'RETURN',
            'purpose': 'CLAIM_RETURN',
            'summary': {
              'exchange': {
                'claimId': 'CLM-9',
                'role': 'PICKUP',
                'recoverItems': [
                  {'name': '요거트', 'qty': 3},
                ],
                'pickupNote': '문 앞에 내놓을게요',
              },
            },
          },
          {'offerId': 'of-plain', 'deliveryId': 'dlv-plain'},
        ],
      }),
    );
    final reshipOffer = offers.offers[0];
    expect(reshipOffer.exchange?.pickup, isFalse);
    expect(reshipOffer.exchange?.redeliveryNote, '벨 누르지 말아 주세요');
    expect(reshipOffer.recovery, isNull); // 재발송은 회수 배송이 아니다(전달 단계 그대로)
    final pickupOffer = offers.offers[1];
    expect(pickupOffer.exchange?.pickup, isTrue);
    expect(pickupOffer.exchange?.pickupNote, '문 앞에 내놓을게요');
    expect(pickupOffer.recovery, RecoveryPurpose.claimReturn); // 반품과 같은 회수 길
    expect(offers.offers[2].exchange, isNull);
  });

  test('목 저장소: 채운 배송만 교환', () async {
    final repo = MockDeliveryRepository(latency: Duration.zero);
    repo.exchanges['dlv-1'] = const ExchangeView(
      claimId: 'CLM-1',
      role: ExchangeRole.pickup,
    );
    expect((await repo.dispatchNotes('dlv-1')).exchange?.pickup, isTrue);
    expect((await repo.dispatchNotes('dlv-2')).exchange, isNull);
  });

  testWidgets('재발송 안내: "교환 상품 배달"·건넬 새 상품·재배달 요청사항 — 회수 문구 없음', (tester) async {
    await tester.pumpWidget(
      _app(
        const ExchangeNotice(
          exchange: ExchangeView(
            claimId: 'CLM-1',
            role: ExchangeRole.reshipment,
            deliverItems: [(name: '우유 1L', qty: 2), (name: null, qty: 1)],
            redeliveryNote: '벨 누르지 말아 주세요',
          ),
        ),
      ),
    );
    expect(find.text('교환 상품 배달'), findsOneWidget);
    expect(find.text('교환 — 기존 상품 회수'), findsNothing);
    expect(find.text('건넬 새 상품'), findsOneWidget);
    expect(find.text('회수할 기존 상품'), findsNothing);
    expect(find.text('우유 1L × 2'), findsOneWidget);
    expect(find.text('상품 2 × 1'), findsOneWidget);
    expect(find.text('재배달 요청사항'), findsOneWidget);
    expect(find.text('벨 누르지 말아 주세요'), findsOneWidget);
    expect(find.byKey(const ValueKey('exchange-pickup-note')), findsNothing);
  });

  testWidgets('교환 회수 배송 안내: "교환 — 기존 상품 회수"·회수할 상품·회수 요청사항', (tester) async {
    await tester.pumpWidget(
      _app(
        const ExchangeNotice(
          exchange: ExchangeView(
            claimId: 'CLM-2',
            role: ExchangeRole.pickup,
            recoverItems: [(name: '요거트', qty: 3)],
            pickupNote: '문 앞에 내놓을게요',
          ),
        ),
      ),
    );
    expect(find.text('교환 — 기존 상품 회수'), findsOneWidget);
    expect(find.text('교환 상품 배달'), findsNothing);
    expect(find.text('회수할 기존 상품'), findsOneWidget);
    expect(find.text('요거트 × 3'), findsOneWidget);
    expect(find.text('회수 요청사항'), findsOneWidget);
    expect(find.text('문 앞에 내놓을게요'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('exchange-redelivery-note')),
      findsNothing,
    );
  });

  testWidgets('배송 화면용(showItems false): 상품 줄 없이 요청사항만', (tester) async {
    await tester.pumpWidget(
      _app(
        const ExchangeNotice(
          showItems: false,
          exchange: ExchangeView(
            claimId: 'CLM-2',
            role: ExchangeRole.pickup,
            recoverItems: [(name: '요거트', qty: 3)],
            pickupNote: '문 앞에 내놓을게요',
          ),
        ),
      ),
    );
    expect(find.text('교환 — 기존 상품 회수'), findsOneWidget);
    expect(find.text('요거트 × 3'), findsNothing);
    expect(find.text('문 앞에 내놓을게요'), findsOneWidget);
  });

  testWidgets('교환 사건을 아직 못 받은 재발송: 줄 대신 안내, 요청사항 칸은 없음', (tester) async {
    await tester.pumpWidget(
      _app(
        const ExchangeNotice(
          exchange: ExchangeView(
            claimId: 'CLM-3',
            role: ExchangeRole.reshipment,
          ),
        ),
      ),
    );
    expect(find.text('교환 상품 배달'), findsOneWidget);
    expect(find.text('상품 정보를 아직 받지 못했어요. 주문 정보를 확인해 주세요'), findsOneWidget);
    expect(find.byKey(const ValueKey('exchange-pickup-note')), findsNothing);
    expect(
      find.byKey(const ValueKey('exchange-redelivery-note')),
      findsNothing,
    );
  });
}
