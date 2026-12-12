import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:customer_app/features/catalog/presentation/category_browse_screen.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:customer_app/features/catalog/data/mock_catalog_repository.dart';
import 'package:customer_app/features/catalog/presentation/product_detail_screen.dart';

import 'package:customer_app/shared/tab_chrome.dart';

import 'support/app_harness.dart';

/// 카테고리 화면 밀어 넣기, 홈 검색창·머리줄의 스크롤 동작, 읽는 중 자리 표시.
void main() {
  setUpAll(initPmartFormatting);

  void tall(WidgetTester t) {
    t.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('홈 카테고리: 오른쪽에서 밀려 들어오고, 뒤로 가면 오른쪽으로 빠진다', (t) async {
    tall(t);
    await t.pumpWidget(testApp(const []));
    await t.pumpAndSettle();
    final category = find
        .byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('home-category-'),
        )
        .first;
    await t.ensureVisible(category);
    await t.pumpAndSettle();
    await t.tap(category);
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    // 들어오는 중: 새 화면 왼쪽 끝이 화면 오른쪽 쪽에 있다.
    final entering = t.getTopLeft(find.byType(CategoryBrowseScreen)).dx;
    expect(entering, greaterThan(0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.byType(CategoryBrowseScreen)).dx, 0);
    // 초안 15 B·레퍼런스 3-3: 카테고리 화면은 아래 탭 막대를 둔 채 연다.
    expect(find.byType(NavigationBar), findsOneWidget);

    await t.tap(find.byType(BackButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(t.getTopLeft(find.byType(CategoryBrowseScreen)).dx, greaterThan(0));
    await t.pumpAndSettle();
    expect(find.byType(CategoryBrowseScreen), findsNothing);
  });

  testWidgets('상품 상세: 상품을 누르면 오른쪽에서 밀려 들어오고, 뒤로 가면 오른쪽으로 빠진다', (t) async {
    tall(t);
    await t.pumpWidget(testApp(const []));
    await t.pumpAndSettle();
    await openSearchScreen(t);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('search-field')), '우유');
    await t.tap(find.byKey(const ValueKey('search-submit')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('tile-P-0001')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(t.getTopLeft(find.byType(ProductDetailScreen)).dx, greaterThan(0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.byType(ProductDetailScreen)).dx, 0);

    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(t.getTopLeft(find.byType(ProductDetailScreen)).dx, greaterThan(0));
    await t.pumpAndSettle();
    expect(find.byType(ProductDetailScreen), findsNothing);
  });

  testWidgets('홈을 아래로 내리면 검색창은 따라오지 않고 머리줄도 접힌다 — 조금 올리면 머리줄 돋보기가 다시 보인다', (
    t,
  ) async {
    // 2026-11-26 결정: 검색창은 고정하지 않는다 — 다시 찾을 때는 위 머리줄의 돋보기를 쓴다(shared/tab_chrome.dart).
    tall(t);
    await t.pumpWidget(testApp(const []));
    await t.pumpAndSettle();
    final search = find.byKey(const ValueKey('home-search'));
    final header = find.ancestor(
      of: find.byKey(const ValueKey('home-top-search')),
      matching: find.byType(CollapseOnScroll),
    );
    expect(search, findsOneWidget);
    final opened = t.getSize(header).height;
    expect(opened, greaterThan(40));
    await t.drag(
      find.byKey(const ValueKey('home-scroll')),
      const Offset(0, -1500),
    );
    await t.pumpAndSettle();
    bool searchGone() =>
        search.evaluate().isEmpty ||
        t.getRect(search).bottom <= t.getRect(header).bottom;
    expect(searchGone(), isTrue, reason: '검색창은 스크롤과 함께 올라가 사라진다');
    expect(t.getSize(header).height, 0, reason: '내리는 동안 머리줄은 접힌다');

    // 조금만 올려도(맨 위가 아니어도) 머리줄이 원래 높이로 펴지고 돋보기를 누를 수 있다.
    await t.drag(
      find.byKey(const ValueKey('home-scroll')),
      const Offset(0, 120),
    );
    await t.pumpAndSettle();
    expect(searchGone(), isTrue, reason: '검색창은 아직 화면 밖이다');
    expect(t.getSize(header).height, opened);
    expect(
      find.byKey(const ValueKey('home-top-search')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('검색 결과를 읽는 중에는 상품 격자 자리 표시', (t) async {
    tall(t);
    await t.pumpWidget(
      testApp(
        const [],
        catalog: MockCatalogRepository(
          latency: const Duration(milliseconds: 500),
        ),
      ),
    );
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    await openSearchScreen(t);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('search-field')), '우유');
    await t.tap(find.byKey(const ValueKey('search-submit')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byType(PmartGridSkeleton), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.byType(PmartGridSkeleton), findsNothing);
    expect(find.byKey(const ValueKey('tile-P-0001')), findsOneWidget);
    // 결과 뒤에 읽는 "찾으시는 키워드의 할인 상품" 줄(초안 16 B)도 마저 받는다.
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
  });
}
