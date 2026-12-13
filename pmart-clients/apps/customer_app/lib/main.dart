import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kakao_flutter_sdk_user/kakao_flutter_sdk_user.dart'
    show KakaoSdk;
import 'package:kakao_map_sdk/kakao_map_sdk.dart';
import 'package:pmart_core/pmart_core.dart' show PmartEnv, trustPmartLanRootCa;
import 'package:pmart_ui/pmart_ui.dart';

import 'app.dart';
import 'features/address/presentation/map_pick_screen.dart'
    show kakaoNativeAppKey;
import 'features/auth/presentation/auth_controller.dart'
    show sessionExpiryHandlerProvider;
import 'features/catalog/data/mock_display_banners.dart';
import 'features/catalog/presentation/catalog_providers.dart'
    show catalogRepositoryProvider;
import 'features/payment/domain/payment.dart'
    show PaymentWidgetConfig, PgProvider;
import 'features/payment/presentation/payment_controller.dart'
    show pgLauncherProvider, pgWidgetSessionFactoryProvider;
import 'features/payment/presentation/pg_widget_session.dart'
    show TossPgWidgetSession;
import 'features/payment/presentation/toss_payment_page.dart'
    show TossPgLauncher;
import 'features/push/presentation/push_controller.dart'
    show pushRegistrationProvider;
import 'features/start/presentation/start_controller.dart'
    show splashBannerSourceProvider, splashPromoStoreProvider;
import 'router.dart' show rootNavigatorKey;
import 'shared/network_image.dart' show pmartImageDiskCache;
import 'shared/providers.dart'
    show beforeSignOutProvider, onSessionExpiredProvider;

/// 목 앱에서 진짜 토스 결제위젯을 띄울 테스트 키(`test_` 로 시작 — 돈이 나가지 않는다). 빌드 때만 준다:
/// `--dart-define=PMART_MOCK_TOSS_CLIENT_KEY=...`(토스 SDK README 의 공개 문서용 키). 없으면 결제창 없이 넘어간다.
/// 실서버 앱은 이 값을 쓰지 않는다(키는 서버 응답으로만).
const _mockTossClientKey = String.fromEnvironment('PMART_MOCK_TOSS_CLIENT_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initPmartFormatting();
  // LAN HTTPS 게이트웨이(사설 CA, ADR-0057)를 믿는다 — 운영(release) 빌드에는 넣지 않는다(T6).
  if (!kReleaseMode) trustPmartLanRootCa();
  // 서버 사진을 기기 디스크에도 둔다(이미지 ID 마다 불변 — 다시 켜도 다시 받지 않는다, 로딩 S3).
  pmartImageDiskCache = true;
  // 카카오 지도는 키가 있을 때만 켠다(빌드 때 --dart-define-from-file=.secrets/customer.env). 키는 로그에 남기지 않는다.
  if (kakaoNativeAppKey.isNotEmpty) {
    await KakaoMapSdk.instance.initialize(kakaoNativeAppKey);
    // 카카오 로그인도 같은 네이티브 앱 키(BR-65).
    await KakaoSdk.init(nativeAppKey: kakaoNativeAppKey);
  }
  const mockToss = PaymentWidgetConfig(
    provider: PgProvider.tossPayments,
    clientKey: _mockTossClientKey,
    customerKey: 'CU-mock-account-toss-test',
  );
  final mockTossOn =
      PmartEnv.fromDefine() == PmartEnv.mock &&
      _mockTossClientKey.startsWith('test_');
  // 목 앱: 실서버 편성과 같은 배너(그림이 앱에 들어 있을 때만 — assets/mock/banners/README.md).
  final mockBanners = PmartEnv.fromDefine() == PmartEnv.mock
      ? await MockDisplayBanners.load()
      : null;
  runApp(
    // Riverpod 3 의 자동 재시도를 끈다. 재시도 규칙은 pmart_core(429·retryable)만 따른다.
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        if (mockBanners != null) ...[
          catalogRepositoryProvider.overrideWith((_) => mockBanners.catalog()),
          splashBannerSourceProvider.overrideWith(
            (_) => mockBanners.splashSource(),
          ),
          splashPromoStoreProvider.overrideWith(
            (_) => mockBanners.splashStore(),
          ),
        ],
        if (mockTossOn) ...[
          pgLauncherProvider.overrideWith(
            (_) => TossPgLauncher(rootNavigatorKey, () => mockToss),
          ),
          pgWidgetSessionFactoryProvider.overrideWith(
            (_) =>
                (_) => TossPgWidgetSession(mockToss),
          ),
        ],
        // 세션 종료(갱신 거절) → 조용한 재로그인 → 안 되면 비회원 + 안내
        onSessionExpiredProvider.overrideWith(
          (ref) => ref.read(sessionExpiryHandlerProvider),
        ),
        // 로그아웃 직전 서버에서 이 단말의 푸시 토큰을 지운다
        beforeSignOutProvider.overrideWith(
          (ref) =>
              () => ref
                  .read(pushRegistrationProvider.notifier)
                  .unregisterBeforeSignOut(),
        ),
      ],
      child: const CustomerApp(),
    ),
  );
}
