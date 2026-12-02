import 'dart:convert';

import 'package:dio/dio.dart' show Dio, RequestOptions;
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_api_hybrid_query/pmart_api_hybrid_query.dart' as api;
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_core/testing.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:customer_app/features/claims/presentation/claims_screens.dart'
    show ClaimScreen;
import 'package:customer_app/features/orders/presentation/orders_screens.dart'
    show OrderDetailScreen, OrderListScreen;
import 'package:customer_app/features/support/data/chat_repository.dart';
import 'package:customer_app/features/support/data/mock_chat_repository.dart';
import 'package:customer_app/features/support/data/mock_inquiries_repository.dart';
import 'package:customer_app/features/support/domain/chat.dart';
import 'package:customer_app/features/support/presentation/chat_controller.dart';
import 'package:customer_app/features/support/presentation/chat_screen.dart'
    show markdownPreview;
import 'package:customer_app/features/support/presentation/faq_screens.dart'
    show FaqDetailScreen, FaqListScreen;
import 'package:customer_app/features/support/presentation/inquiry_controller.dart';
import 'package:customer_app/shared/providers.dart' show sourceSystem;

import 'support/app_harness.dart';

/// 고객센터 AI 상담 — 새 RAG(rag-query `POST /rag-searches`, 2026-11-30 · 0.10.0 주문 건 문의 2026-12-01) — 목 저장소 기준. 실서버 확인은 아니다.
void main() {
  setUpAll(initPmartFormatting);

  MockChatRepository mock([MockChatScenario? scenario]) => MockChatRepository(
    latency: Duration.zero,
    script: scenario == null ? null : (_) => scenario,
  );

  group('계약 → 화면 모델', () {
    ChatAnswer from(Map<String, dynamic> extra) => chatAnswerFromContract(
      api.RagSearchResult.fromJson({
        'exit': 'ES',
        'answer': null,
        'evidence': <Map<String, dynamic>>[],
        'decision': <String, dynamic>{},
        'embeddingCalls': 0,
        'millis': <String, dynamic>{},
        ...extra,
      }),
    );

    test(
      '근거 FAQ(0.18.0 BR-117): faqId 가 있으면 FAQ(문서 종류가 비어도), 없거나 빈 값이면 null',
      () {
        Map<String, dynamic> hit(String id, {String? type, String? faqId}) => {
          'chunkId': id,
          'documentId': 'd-$id',
          'sectionPath': 's-$id',
          'heading': 'q-$id',
          'documentType': type,
          'faqId': faqId,
          'raw': 1,
          'score': 1,
        };
        final a = from({
          'exit': 'ES',
          'evidence': [
            hit('1', type: 'FAQ', faqId: 'cancel-f8daeb0a58'),
            hit('2', faqId: 'refund-0123456789'), // 벡터 결과 — 종류 없음
            hit('3', type: 'FAQ'), // 옛 응답 — 질문으로 찾기
            hit('4', type: 'POLICY', faqId: ''),
          ],
        });
        expect(
          [for (final e in a.evidence) e.faqId],
          ['cancel-f8daeb0a58', 'refund-0123456789', null, null],
        );
        expect(
          [for (final e in a.evidence) e.isFaq],
          [true, true, true, false],
        );
        expect(a.evidence[0].heading, 'q-1');
      },
    );

    test('근거 appScreen(0.19.0 BR-118): 안내 문서의 앱 화면, 없으면 null', () {
      final a = from({
        'exit': 'ES',
        'evidence': [
          for (final (id, screen) in [('1', 'WITHDRAWAL'), ('2', null)])
            {
              'chunkId': id,
              'documentId': 'customer/customer_app/$id.md',
              'sectionPath': 's-$id',
              'documentType': 'APP_GUIDE',
              'appScreen': screen,
              'raw': 1,
              'score': 1,
            },
        ],
      });
      expect(
        [for (final e in a.evidence) e.appScreen],
        [ChatAppScreen.withdrawal, null],
      );
      expect([for (final e in a.evidence) e.isFaq], [false, false]);
    });

    test('문서 질문: 답 없이 근거(sectionPath·content)를 옮긴다', () {
      final a = from({
        'exit': 'HYBRID',
        'evidence': [
          {
            'chunkId': 'c1',
            'documentId': 'd1',
            'sectionPath': '포인트 > 적립',
            'content': '본문',
            'raw': 1,
            'score': 1,
          },
          {
            'chunkId': 'c2',
            'documentId': 'd2',
            'sectionPath': '포인트 > 사용',
            'raw': 1,
            'score': 1,
          },
        ],
      });
      expect(a.state, ChatAnswerState.evidence);
      expect(a.answer, isNull);
      expect([for (final e in a.evidence) e.title], ['포인트 > 적립', '포인트 > 사용']);
      expect(a.evidence[0].content, '본문');
      expect(a.evidence[1].content, isNull);
      expect(a.ordersStatus, isNull);
    });

    test('주문 질문: 정해진 문장·주문 상태·주문 칸을 옮긴다(없는 값은 비워 둔다)', () {
      final a = from({
        'exit': 'ORDER',
        'answer': '주문번호 11112222(라면): 배송 중.',
        'orders': {
          'status': 'READY',
          'asOf': null,
          'items': [
            {
              'orderId': 'o-1',
              'orderNumber': '11112222',
              'status': 'IN_DELIVERY',
              'statusLabel': '배송 중',
              'productSummary': '라면 외 1건',
              'arrivalStart': '2026-11-30T04:00:00Z',
              'arrivalEnd': '2026-11-30T05:00:00Z',
              'totalAmount': 18900,
              'confirmedAt': null,
            },
            {'orderId': 'o-2', 'status': 'DELIVERED', 'statusLabel': '배송 완료'},
          ],
        },
      });
      expect(a.state, ChatAnswerState.order);
      expect(a.answer, '주문번호 11112222(라면): 배송 중.');
      expect(a.ordersStatus, ChatOrdersStatus.ready);
      expect(a.orders[0].orderNumber, '11112222');
      expect(a.orders[0].arrivalStart, DateTime.utc(2026, 11, 30, 4));
      expect(a.orders[0].totalAmount, 18900);
      expect(a.orders[1].orderNumber, isNull);
      expect(a.orders[1].productSummary, isNull);
    });

    test('클레임 진행(0.17): exit ORDER·orders 없음 — claims 상태·칸을 옮긴다', () {
      final a = from({
        'exit': 'ORDER',
        'answer': '반품 1건 — 회수 중.',
        'claims': {
          'status': 'READY',
          'asOf': '2026-12-01T07:00:00Z',
          'items': [
            {
              'claimId': 'c-1',
              'claimSeq': 1,
              'orderNumber': '33334444',
              'type': 'RETURN',
              'typeLabel': '반품',
              'state': 'COLLECTING',
              'stateLabel': '회수 중',
              'openedAt': '2026-12-01T05:10:00Z',
              'returnDeadlineAt': '2026-12-08T05:10:00Z',
              'refundState': null,
              'refundLabel': null,
              'productSummary': '우유 외 1건',
            },
          ],
        },
      });
      expect(a.state, ChatAnswerState.order);
      expect(a.ordersStatus, isNull);
      expect(a.claimsStatus, ChatOrdersStatus.ready);
      expect(a.claims.single.typeLabel, '반품');
      expect(a.claims.single.stateLabel, '회수 중');
      expect(
        a.claims.single.returnDeadlineAt,
        DateTime.utc(2026, 12, 8, 5, 10),
      );
      expect(a.claims.single.refundLabel, isNull);
      expect(
        from({
          'exit': 'ORDER',
          'claims': {'status': 'UNAVAILABLE', 'items': <Object>[]},
        }).claimsStatus,
        ChatOrdersStatus.unavailable,
      );
    });

    test(
      '고른 주문 정책 답(0.15·0.17): orderPolicy.note·claims 를 옮긴다(빈 note 는 null)',
      () {
        Map<String, dynamic> policy(String note, Object? claims) => {
          'exit': 'ES',
          'orderPolicy': {
            'claimType': 'CANCEL',
            'facts': {
              'orderId': 'o-1',
              'status': 'CONFIRMED',
              'statusLabel': '주문 확인',
            },
            'questions': <String>[],
            'note': note,
            'claims': claims,
          },
        };
        final a = from(
          policy(' 취소할 수 있는지는 취소 신청에서 확정돼요. ', [
            {
              'claimId': 'c-9',
              'type': 'CANCEL',
              'typeLabel': '취소',
              'state': 'REQUESTED',
              'stateLabel': '접수',
            },
          ]),
        );
        expect(a.policyNote, '취소할 수 있는지는 취소 신청에서 확정돼요.');
        expect(a.policyClaims.single.claimId, 'c-9');
        expect(a.policyClaims.single.stateLabel, '접수');
        final b = from(policy('  ', null));
        expect(b.policyNote, isNull);
        expect(b.policyClaims, isEmpty);
        expect(from({}).policyNote, isNull);
      },
    );

    test('NO_ANSWER·NO_MATCH·UNAVAILABLE', () {
      expect(from({'exit': 'NO_ANSWER'}).state, ChatAnswerState.noAnswer);
      expect(
        from({
          'exit': 'ORDER',
          'orders': {'status': 'NO_MATCH', 'items': <Object>[]},
        }).ordersStatus,
        ChatOrdersStatus.noMatch,
      );
      expect(
        from({
          'exit': 'ORDER',
          'orders': {'status': 'UNAVAILABLE', 'items': <Object>[]},
        }).ordersStatus,
        ChatOrdersStatus.unavailable,
      );
    });

    test('모르는 exit·orders.status 값은 null(저장소가 계약 위반으로 던진다)', () {
      expect(ChatAnswerState.fromWire('WHAT'), isNull);
      expect(ChatOrdersStatus.fromWire('WHAT'), isNull);
    });
  });

  group('대화', () {
    ProviderContainer container(MockChatRepository repo) {
      final c = ProviderContainer(
        overrides: [chatRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('질문마다 새 키, 답이 붙는다', () async {
      final repo = mock();
      final c = container(repo);
      await c.read(chatProvider.notifier).ask('포인트 적립 돼요?');
      await c.read(chatProvider.notifier).ask('내 주문 언제 와요? #주문');
      final turns = c.read(chatProvider);
      expect(
        [for (final t in turns) t.status],
        [ChatTurnStatus.answered, ChatTurnStatus.answered],
      );
      expect(turns[0].answer!.state, ChatAnswerState.evidence);
      expect(turns[1].answer!.state, ChatAnswerState.order);
      expect(repo.sentKeys.toSet(), hasLength(2));
    });

    test('응답을 잃으면 결과 불명 — 다시 확인은 같은 키', () async {
      final repo = mock(MockChatScenario.lostOnce);
      final c = container(repo);
      await c.read(chatProvider.notifier).ask('유실');
      final turn = c.read(chatProvider).single;
      expect(turn.status, ChatTurnStatus.unknown);
      await c.read(chatProvider.notifier).recheck(turn.id);
      expect(c.read(chatProvider).single.status, ChatTurnStatus.answered);
      expect(repo.sentKeys.toSet(), hasLength(1));
      expect(repo.answered, 1);
    });

    test('429 요청 제한은 거절 — 서버 안내 문장을 들고 있다', () async {
      final c = container(mock(MockChatScenario.rateLimited));
      await c.read(chatProvider.notifier).ask('또 질문');
      final t = c.read(chatProvider).single;
      expect(t.status, ChatTurnStatus.rejected);
      expect(t.rejectCode, ChatProblemCode.rateLimited);
      expect(t.serverDetail, contains('질문이 너무 빨라요'));
    });
  });

  group('화면', () {
    Future<void> open(
      WidgetTester t,
      MockChatRepository repo, {
      MockInquiriesRepository? inquiries,
      bool login = true,
      bool general = true,
      // 주문내역 목록까지 그리는 시험은 넓게(시험 글꼴이 실제보다 넓어 400 이면 목록 줄이 넘친다 — 주문 시험들과 같은 800)
      double width = 400,
    }) async {
      t.view
        ..physicalSize = Size(width, 1600)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        testApp([
          chatRepositoryProvider.overrideWithValue(repo),
          if (inquiries != null)
            inquiriesRepositoryProvider.overrideWithValue(inquiries),
        ]),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('마이페이지').last);
      await t.pumpAndSettle();
      if (login) {
        await t.tap(find.byKey(const ValueKey('my-login')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('login-kakao')));
        await t.pumpAndSettle();
      }
      await t.tap(find.byKey(const ValueKey('my-support')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('support-chat')));
      await t.pumpAndSettle();
      if (login && general) {
        await t.tap(find.byKey(const ValueKey('chat-topic-general')));
        await t.pumpAndSettle();
      }
    }

    Future<void> ask(WidgetTester t, String q) async {
      await t.enterText(find.byKey(const ValueKey('chat-input')), q);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('chat-send')));
      await t.pumpAndSettle();
    }

    testWidgets('비회원은 쓸 수 없다 — 로그인 안내', (t) async {
      await open(t, mock(), login: false);
      expect(find.text('AI 채팅 상담은 로그인한 뒤에 쓸 수 있어요'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-input')), findsNothing);
    });

    testWidgets(
      '상담 종류를 고르기 전에는 입력할 수 없다(레퍼런스 2-1) — 일반 문의를 고르면 내 말풍선으로 남고 입력',
      (t) async {
        await open(t, mock(), general: false);
        expect(find.text('일반 문의'), findsOneWidget);
        expect(find.text('주문 건에 대한 문의'), findsOneWidget);
        TextField input() =>
            t.widget<TextField>(find.byKey(const ValueKey('chat-input')));
        expect(input().enabled, isFalse);
        expect(input().decoration!.hintText, '먼저 상담 종류를 골라 주세요');
        await t.tap(find.byKey(const ValueKey('chat-topic-general')));
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('chat-topic-general-chosen')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('chat-topic-order')), findsNothing);
        expect(input().enabled, isTrue);
      },
    );

    group('주문 건에 대한 문의(rag-query 0.10.0 — 최근 주문 고르기 되살림)', () {
      TextField input(WidgetTester t) =>
          t.widget<TextField>(find.byKey(const ValueKey('chat-input')));

      Future<void> chooseOrder(WidgetTester t) async {
        await t.tap(find.byKey(const ValueKey('chat-topic-order')));
        await t.pumpAndSettle();
      }

      testWidgets('최근 주문을 고르면 고른 주문 카드(주문번호) + 질문마다 그 주문 ID 를 붙인다', (t) async {
        final repo = mock(MockChatScenario.order);
        await open(t, repo, general: false);
        await chooseOrder(t);
        // 고르는 동안은 입력을 막는다.
        expect(input(t).enabled, isFalse);
        expect(find.text('최근 주문이에요. 어떤 주문에 대해 문의하시나요?'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('chat-recent-order-seed-4')),
          findsOneWidget,
        );
        await t.tap(find.byKey(const ValueKey('chat-recent-order-seed-4')));
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('chat-topic-order-picked')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('chat-recent-card-order-seed-4')),
          findsOneWidget,
        );
        expect(find.text('주문번호 11112222'), findsOneWidget);
        expect(find.byKey(const ValueKey('chat-topic-bar')), findsOneWidget);
        expect(input(t).enabled, isTrue);
        await ask(t, '언제 와요?');
        await ask(t, '취소하려면?');
        expect(repo.sentOrderIds, ['order-seed-4', 'order-seed-4']);
        expect(
          find.byKey(const ValueKey('chat-answer-order')),
          findsNWidgets(2),
        );
      });

      testWidgets('고른 주문으로 방법을 물으면 문서 답 + 그 주문의 지금 상태 카드', (t) async {
        final repo = mock();
        await open(t, repo, general: false);
        await chooseOrder(t);
        await t.tap(find.byKey(const ValueKey('chat-recent-order-seed-4')));
        await t.pumpAndSettle();
        await ask(t, '취소하려면 어떻게 하나요?');
        expect(
          find.byKey(const ValueKey('chat-answer-evidence')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('chat-order-order-seed-4')),
          findsOneWidget,
        );
      });

      testWidgets('"종류 바꾸기"면 처음 선택으로, 그 뒤 일반 문의는 주문 없이 보낸다', (t) async {
        final repo = mock();
        await open(t, repo, general: false);
        await chooseOrder(t);
        await t.tap(find.byKey(const ValueKey('chat-recent-order-seed-4')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('chat-topic-change')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('chat-topic-bar')), findsNothing);
        await t.tap(find.byKey(const ValueKey('chat-topic-general')));
        await t.pumpAndSettle();
        await ask(t, '포인트 적립 돼요?');
        expect(repo.sentOrderIds, [null]);
      });

      testWidgets('최근 2일 주문이 없으면 안내 뒤 바로 입력, 주문 없이 보낸다(레퍼런스 2-4-1)', (t) async {
        final repo = mock()..noRecentOrders = true;
        await open(t, repo, general: false);
        await chooseOrder(t);
        expect(find.byKey(const ValueKey('chat-recent-empty')), findsOneWidget);
        expect(input(t).enabled, isTrue);
        await ask(t, '배달 언제 와요?');
        expect(repo.sentOrderIds, [null]);
      });

      testWidgets('2일보다 오래된 주문만 있으면 없는 것과 같다', (t) async {
        final repo = mock()..onlyOldOrders = true;
        await open(t, repo, general: false);
        await chooseOrder(t);
        expect(find.byKey(const ValueKey('chat-recent-empty')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('chat-recent-order-old')),
          findsNothing,
        );
      });

      testWidgets('최근 주문 조회 실패는 "주문 없음"이 아니라 실패 안내 + 다시 시도', (t) async {
        final repo = mock()..failNextRecentOrders = true;
        await open(t, repo, general: false);
        await chooseOrder(t);
        expect(find.byKey(const ValueKey('chat-recent-error')), findsOneWidget);
        expect(find.byKey(const ValueKey('chat-recent-empty')), findsNothing);
        expect(input(t).enabled, isFalse);
        await t.tap(find.byKey(const ValueKey('chat-recent-retry')));
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('chat-recent-order-seed-4')),
          findsOneWidget,
        );
      });
    });

    testWidgets(
      '문서 질문: 안내 카드는 처음엔 모두 접힘 → "관련 안내 N개 보기"로 편다(FAQ 는 질문 제목·본문 3줄 미리보기)',
      (t) async {
        await open(t, mock());
        await ask(t, '반품 기한이 어떻게 돼요?');
        expect(
          find.byKey(const ValueKey('chat-answer-evidence')),
          findsOneWidget,
        );
        expect(find.text('관련 안내를 찾았어요'), findsOneWidget);
        expect(find.byKey(const ValueKey('chat-evidence')), findsNothing);
        expect(find.text('관련 안내 4개 보기'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('chat-evidence-more')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('chat-evidence')), findsNWidgets(4));
        expect(find.text('주문을 취소하고 싶어요'), findsOneWidget);
        final preview = t.widget<Text>(
          find.byKey(const ValueKey('chat-evidence-preview')).first,
        );
        expect(preview.maxLines, 3);
        expect(preview.overflow, TextOverflow.ellipsis);
        expect(preview.data, isNot(contains('|'))); // 표·강조 기호는 미리보기에서 뺀다
        expect(preview.data, isNot(contains('**')));
        expect(find.byType(MarkdownBody), findsNothing);
        expect(find.text('자주 묻는 질문에서 보기'), findsOneWidget);
        expect(find.text('[목] 포인트 > 적립'), findsOneWidget);
        expect(find.text('이 안내는 내용을 불러오지 못했어요'), findsOneWidget);
        // FAQ 가 아닌 안내는 눌러서 전문(마크다운 표)을 편다
        await t.tap(find.text('[목] 포인트 > 적립'));
        await t.pumpAndSettle();
        expect(find.byType(MarkdownBody), findsOneWidget);
        expect(find.byType(Table), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('chat-evidence-more')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('chat-evidence')), findsNothing);
        expect(find.byKey(const ValueKey('chat-handoff')), findsNothing);
      },
    );

    // 사용자 2026-12-02: 주문(ORDERS)으로 이어진 정책 안내는 정책 페이지가 아니라 주문 화면이라 — 이동하지 않고 펴고 접는다.
    for (final picked in [false, true]) {
      testWidgets(
        '주문으로 이어진 정책 안내는 이동하지 않고 펴기·접기(${picked ? '주문 고름' : '일반 문의'})',
        (t) async {
          final repo = mock();
          if (picked) {
            await open(t, repo, general: false);
            await t.tap(find.byKey(const ValueKey('chat-topic-order')));
            await t.pumpAndSettle();
            await t.tap(find.byKey(const ValueKey('chat-recent-order-seed-4')));
            await t.pumpAndSettle();
          } else {
            await open(t, repo, width: 800);
          }
          await ask(t, '이거 반품돼요?');
          await t.tap(find.byKey(const ValueKey('chat-evidence-more')));
          await t.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('chat-evidence-go-orders')),
            findsNothing,
          );
          final card = find.ancestor(
            of: find.text('[목] 반품·교환 정책 > 신청하기'),
            matching: find.byKey(const ValueKey('chat-evidence')),
          );
          expect(
            find.descendant(of: card, matching: find.text('전체 보기')),
            findsOneWidget,
          );
          await t.ensureVisible(find.text('[목] 반품·교환 정책 > 신청하기'));
          await t.tap(find.text('[목] 반품·교환 정책 > 신청하기'));
          await t.pumpAndSettle();
          expect(find.byType(OrderDetailScreen), findsNothing);
          expect(find.byType(OrderListScreen), findsNothing);
          expect(
            find.descendant(of: card, matching: find.byType(MarkdownBody)),
            findsOneWidget,
          );
          await t.tap(find.text('[목] 반품·교환 정책 > 신청하기'));
          await t.pumpAndSettle();
          expect(
            find.descendant(of: card, matching: find.byType(MarkdownBody)),
            findsNothing,
          );
        },
      );
    }

    test('appScreen → 앱 경로(모르는 값은 null)', () {
      expect(
        ChatAppScreen.fromWire('WITHDRAWAL')?.location(),
        '/me/withdrawal',
      );
      expect(
        ChatAppScreen.fromWire('NOTIFICATION_SETTINGS')?.location(),
        '/notifications/settings',
      );
      expect(ChatAppScreen.orders.location(), '/orders');
      expect(ChatAppScreen.orders.location(orderId: 'o 1'), '/orders/o%201');
      expect(ChatAppScreen.claims.location(orderId: 'o-1'), '/claims');
      expect(ChatAppScreen.fromWire('SOMETHING_NEW'), isNull);
      expect(ChatAppScreen.fromWire(null), isNull);
    });

    testWidgets('FAQ 안내 카드를 누르면 그 FAQ 상세(faqId, BR-117)', (t) async {
      final repo = mock();
      await open(t, repo);
      await ask(t, '주문 취소는 어떻게 하나요?');
      await t.tap(find.byKey(const ValueKey('chat-evidence-more')));
      await t.pumpAndSettle();
      await t.tap(find.text('주문을 취소하고 싶어요'));
      await t.pumpAndSettle();
      final faq = t.widget<FaqDetailScreen>(find.byType(FaqDetailScreen));
      expect(faq.faqId, 'faq-cancel-1');
      expect(find.byType(FaqListScreen), findsNothing);
      expect(repo.sentKeys, hasLength(1));
    });

    testWidgets(
      '고른 주문 + 정책 질문: 서버 안내 문장(orderPolicy.note)을 맨 위에, 그 주문 클레임 카드를 주문 카드 아래에',
      (t) async {
        final repo = mock();
        await open(t, repo, general: false);
        await t.tap(find.byKey(const ValueKey('chat-topic-order')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('chat-recent-order-seed-4')));
        await t.pumpAndSettle();
        await ask(t, '이 주문 취소할 수 있어요?');
        expect(repo.sentOrderIds, ['order-seed-4']);
        final note = find.byKey(const ValueKey('chat-policy-note'));
        expect(note, findsOneWidget);
        expect(
          t.widget<Text>(note).data,
          '[목] 취소할 수 있는지는 주문 상태에 따라 취소 신청에서 확정돼요.',
        );
        final answer = find.byKey(const ValueKey('chat-answer-evidence'));
        final order = find.descendant(
          of: answer,
          matching: find.byKey(const ValueKey('chat-order-order-seed-4')),
        );
        final claim = find.byKey(const ValueKey('chat-claim-claim-seed-2'));
        expect(order, findsOneWidget);
        expect(claim, findsOneWidget);
        expect(t.getTopLeft(note).dy, lessThan(t.getTopLeft(order).dy));
        expect(t.getTopLeft(order).dy, lessThan(t.getTopLeft(claim).dy));
        expect(
          find.descendant(of: claim, matching: find.text('취소 · 접수')),
          findsOneWidget,
        );
      },
    );

    testWidgets('주문 카드만 오고 서버 문장이 없으면 안내 한 줄(답을 지어내지 않음)', (t) async {
      await open(t, mock(MockChatScenario.orderNoText));
      await ask(t, '언제 도착해요?');
      expect(find.byKey(const ValueKey('chat-order-guide')), findsOneWidget);
      expect(find.textContaining('카드를 누르면 주문 상세'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chat-orders-unavailable')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('chat-order-order-seed-4')),
        findsOneWidget,
      );
    });

    test('마크다운 미리보기: 제목·목록·강조·링크·표 기호를 빼고 한 덩어리로', () {
      expect(
        markdownPreview(
          '# 제목\n- **굵게** 항목\n[링크](https://x)\n\n| a | b |\n| --- | --- |\n| 1 | 2 |',
        ),
        '제목 굵게 항목 링크 a b 1 2',
      );
    });

    testWidgets('안내를 찾지 못하면 → 문의 남기기: 질문이 본문 초안, origin 은 AI 상담', (t) async {
      final inquiries = MockInquiriesRepository(latency: Duration.zero);
      await open(t, mock(MockChatScenario.noAnswer), inquiries: inquiries);
      await ask(t, '포인트는 언제 생기나요?');
      expect(find.byKey(const ValueKey('chat-no-answer')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('chat-handoff')));
      await t.pumpAndSettle();
      expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('inq-body')))
            .controller!
            .text,
        '포인트는 언제 생기나요?',
      );
      await t.tap(find.byKey(const ValueKey('inq-kind')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('inq-cat-other')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('inq-submit')));
      await t.pumpAndSettle();
      expect(inquiries.created, 1);
      expect(inquiries.lastOrigin?.wire, 'ASSISTANT_HANDOFF');
    });

    testWidgets('주문 질문: 서버 문장 + 주문 카드(주문번호·상태·상품·도착·금액), 누르면 주문 상세', (t) async {
      final repo = mock(MockChatScenario.order);
      await open(t, repo);
      await ask(t, '내 주문 언제 와요?');
      expect(find.byKey(const ValueKey('chat-answer-order')), findsOneWidget);
      expect(find.textContaining('[목] 주문번호 11112222'), findsOneWidget);
      final card = find.byKey(const ValueKey('chat-order-order-seed-4'));
      expect(card, findsOneWidget);
      for (final s in ['배송 중', '주문번호 11112222', '[목] 라면 외 1건', '18,900원']) {
        expect(
          find.descendant(of: card, matching: find.text(s)),
          findsOneWidget,
          reason: s,
        );
      }
      expect(
        find.descendant(of: card, matching: find.textContaining('도착 예정')),
        findsOneWidget,
      );
      await t.tap(card);
      await t.pumpAndSettle();
      expect(find.byType(OrderDetailScreen), findsOneWidget);
      expect(repo.sentKeys, hasLength(1), reason: '카드를 눌러도 질문을 다시 보내지 않는다');
    });

    testWidgets('찾은 주문 없음: 서버 문장 그대로, 카드 없음', (t) async {
      await open(t, mock(MockChatScenario.orderNoMatch));
      await ask(t, '11119999 주문 어디예요?');
      expect(find.textContaining('찾은 주문이 없어요'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chat-orders-unavailable')),
        findsNothing,
      );
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('주문 조회 불가: 서버 문장 + 다시 묻기 안내(빈 결과로 보이지 않는다)', (t) async {
      await open(t, mock(MockChatScenario.orderUnavailable));
      await ask(t, '내 주문 언제 와요?');
      expect(find.textContaining('주문 정보를 지금 가져오지 못했어요'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chat-orders-unavailable')),
        findsOneWidget,
      );
    });

    testWidgets('클레임 진행(0.17): 서버 문장 + 클레임 카드, 조회 불가 안내 없음, 누르면 접수 상세', (
      t,
    ) async {
      final repo = mock(MockChatScenario.claim);
      await open(t, repo);
      await ask(t, '반품 어떻게 됐어?');
      expect(find.textContaining('[목] 반품 1건'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chat-orders-unavailable')),
        findsNothing,
      );
      final card = find.byKey(const ValueKey('chat-claim-claim-seed-1'));
      expect(card, findsOneWidget);
      for (final s in ['반품 · 회수 중', '주문번호 33334444', '[목] 우유 외 1건', '환불 대기']) {
        expect(
          find.descendant(of: card, matching: find.text(s)),
          findsOneWidget,
          reason: s,
        );
      }
      for (final s in ['접수 ', '회수 기한 ']) {
        expect(
          find.descendant(of: card, matching: find.textContaining(s)),
          findsOneWidget,
          reason: s,
        );
      }
      await t.tap(card);
      await t.pumpAndSettle();
      expect(find.byType(ClaimScreen), findsOneWidget);
      expect(repo.sentKeys, hasLength(1));
    });

    testWidgets('클레임 0건: 서버 문장만(카드·조회 불가 안내 없음)', (t) async {
      await open(t, mock(MockChatScenario.claimNone));
      await ask(t, '반품 어떻게 됐어?');
      expect(find.textContaining('접수된 취소·반품·교환이 없어요'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chat-orders-unavailable')),
        findsNothing,
      );
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('클레임 조회 불가: 서버 문장 + 다시 묻기 안내', (t) async {
      await open(t, mock(MockChatScenario.claimUnavailable));
      await ask(t, '반품 어떻게 됐어?');
      expect(
        find.byKey(const ValueKey('chat-orders-unavailable')),
        findsOneWidget,
      );
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('요청 제한: 서버 안내 문장 + 문의 남기기 버튼', (t) async {
      await open(t, mock(MockChatScenario.rateLimited));
      await ask(t, '또 질문');
      expect(find.byKey(const ValueKey('chat-rejected')), findsOneWidget);
      expect(find.textContaining('질문이 너무 빨라요'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-handoff')), findsOneWidget);
    });

    testWidgets('응답 유실: "다시 확인"으로 같은 질문의 답을 받는다', (t) async {
      final repo = mock(MockChatScenario.lostOnce);
      await open(t, repo);
      await ask(t, '유실');
      expect(find.byKey(const ValueKey('chat-unknown')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('chat-recheck')));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-answer-evidence')),
        findsOneWidget,
      );
      expect(repo.sentKeys.toSet(), hasLength(1));
    });

    testWidgets('상담종료: 대화와 고른 상담 종류 기록을 모두 비우고 처음 선택으로', (t) async {
      await open(t, mock());
      await ask(t, '포인트 적립 돼요?');
      expect(find.byKey(const ValueKey('chat-evidence-more')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('chat-end')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('chat-end-ok')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-evidence-more')), findsNothing);
      expect(
        find.byKey(const ValueKey('chat-topic-general-chosen')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('chat-topic-general')), findsOneWidget);
    });
  });

  group('API(rag-query 0.10.0)', () {
    (ApiChatRepository, FakeAdapter) repoWith(
      Future<FakeReply> Function(RequestOptions o) reply,
    ) {
      final adapter = FakeAdapter((o, _) => reply(o));
      final Dio dio = createPmartDio(
        baseUrl: 'http://test.invalid/api/v1',
        sourceSystem: sourceSystem,
        tokens: TokenStore(MemoryKeyValueStore()),
        refresher: (_) async => null,
        adapter: adapter,
        delay: (_) async {},
      );
      return (ApiChatRepository(dio), adapter);
    }

    test('POST /rag-searches 에 고른 주문 orderId(없으면 보내지 않음)', () async {
      final (repo, adapter) = repoWith(
        (_) async => const FakeReply(
          200,
          body: {
            'exit': 'ORDER',
            'answer': '배송 중',
            'orders': {'status': 'READY', 'items': <Object>[]},
            'evidence': <Object>[],
            'decision': <String, dynamic>{},
            'embeddingCalls': 0,
            'millis': <String, dynamic>{},
          },
        ),
      );
      await repo.ask('언제 와요?', orderId: 'o-1', key: IdempotencyKey('k-1'));
      await repo.ask('포인트?', key: IdempotencyKey('k-2'));
      final [withOrder, without] = adapter.requests;
      expect(withOrder.uri.path, '/api/v1/rag-searches');
      expect(withOrder.headers['Idempotency-Key'], 'k-1');
      final body1 = jsonDecode(withOrder.data as String) as Map;
      expect(body1['question'], '언제 와요?');
      expect(body1['orderId'], 'o-1');
      // 대화 이력·이어 묻기(0.9.0)는 보내지 않는다.
      expect(body1.containsKey('sessionId'), isFalse);
      expect(body1.containsKey('previousQuestions'), isFalse);
      final body2 = jsonDecode(without.data as String) as Map;
      expect(body2.containsKey('orderId'), isFalse);
    });

    test('GET /rag-recent-orders → 주문번호·주문 시각·도착 시간대', () async {
      final (repo, adapter) = repoWith(
        (_) async => const FakeReply(
          200,
          body: {
            'items': [
              {
                'orderId': 'o-1',
                'orderNumber': '11112222',
                'status': 'PICKING',
                'statusLabel': '상품 준비 중',
                'orderedAt': '2026-12-01T03:00:00Z',
                'itemCount': 3,
                'totalAmount': 18900,
                'arrivalWindow': {
                  'date': '2026-12-01',
                  'start': '14:00',
                  'end': '15:00',
                },
              },
              {'orderId': 'o-2', 'status': 'DELIVERED', 'statusLabel': '배송 완료'},
            ],
          },
        ),
      );
      final list = await repo.recentOrders();
      expect(adapter.requests.single.uri.path, '/api/v1/rag-recent-orders');
      expect(adapter.requests.single.uri.queryParameters, {'size': '5'});
      expect(list[0].orderNumber, '11112222');
      expect(list[0].orderedAt, DateTime.utc(2026, 12, 1, 3));
      expect(list[0].arrivalStart, '14:00');
      expect(list[1].orderNumber, isNull);
      expect(list[1].orderedAt, isNull);
    });
  });
}
