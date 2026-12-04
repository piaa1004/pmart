import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

import 'package:customer_app/features/auth/data/google_quiet_reauth.dart';
import 'package:customer_app/features/auth/data/google_token_source.dart';
import 'package:customer_app/features/auth/domain/auth.dart';

/// 구글 탈퇴 재인증 "창 없이 먼저"(사용자 2026-12-01 "탈퇴만, 구글만"). 계정 선택 창은 많아야 한 번.
void main() {
  late _FakeGooglePlatform platform;

  setUp(() {
    platform = _FakeGooglePlatform();
    GoogleSignInPlatform.instance = platform;
  });

  GoogleSocialTokenSource source(GoogleQuietReauth quiet) =>
      GoogleSocialTokenSource(serverClientId: 'server-id', quietReauth: quiet);

  test('창 없이 받으면 계정 선택 창(authenticate)을 열지 않는다', () async {
    String? askedFor;
    final c = await source((id) async {
      askedFor = id;
      return (idToken: 'id-quiet', email: 'a@x', accessToken: 'access-quiet');
    }).obtain(SocialProvider.google, withdrawal: true, silentFirst: true);
    expect(askedFor, 'server-id');
    expect(c!.token, 'id-quiet');
    expect(c.silent, isTrue);
    expect(c.accessToken, 'access-quiet');
    expect(platform.authenticates, 0);
    // 플러그인의 lightweight(실패하면 스스로 계정 시트) 는 쓰지 않는다.
    expect(platform.lightweights, 0);
  });

  test('창 없이 못 받으면 계정 선택 창 한 번', () async {
    final c = await source((_) async => null)
        .obtain(SocialProvider.google, withdrawal: true, silentFirst: true);
    expect(c!.token, 'id-picked');
    expect(c.silent, isFalse);
    expect(platform.authenticates, 1);
    expect(platform.lightweights, 0);
  });

  test('연결된 계정 시트를 고객이 닫으면 멈춘다 — 계정 선택 창을 또 열지 않는다', () async {
    final c = await source(
      (_) async => throw const GoogleSignInException(
        code: GoogleSignInExceptionCode.canceled,
      ),
    ).obtain(SocialProvider.google, withdrawal: true, silentFirst: true);
    expect(c, isNull);
    expect(platform.authenticates, 0);
  });

  test('창 없이 받다 오류면 계정 선택 창 한 번', () async {
    final c = await source((_) async => throw StateError('x'))
        .obtain(SocialProvider.google, withdrawal: true, silentFirst: true);
    expect(c!.silent, isFalse);
    expect(platform.authenticates, 1);
  });

  test('로그인(silentFirst 아님)은 늘 계정 선택 창 — 창 없이 시도하지 않는다', () async {
    var quietCalls = 0;
    final c = await source((_) async {
      quietCalls++;
      return null;
    }).obtain(SocialProvider.google);
    expect(c!.token, 'id-picked');
    expect(quietCalls, 0);
    expect(platform.authenticates, 1);
  });
}

final class _FakeGooglePlatform extends GoogleSignInPlatform {
  int authenticates = 0;
  int lightweights = 0;

  @override
  Future<void> init(InitParameters params) async {}

  @override
  Future<AuthenticationResults?> attemptLightweightAuthentication(
    AttemptLightweightAuthenticationParameters params,
  ) async {
    lightweights++;
    return null;
  }

  @override
  bool supportsAuthenticate() => true;

  @override
  Future<AuthenticationResults> authenticate(
    AuthenticateParameters params,
  ) async {
    authenticates++;
    return const AuthenticationResults(
      user: GoogleSignInUserData(email: 'a@x', id: 'g-1'),
      authenticationTokens: AuthenticationTokenData(idToken: 'id-picked'),
    );
  }

  @override
  bool authorizationRequiresUserInteraction() => false;

  @override
  Future<ClientAuthorizationTokenData?> clientAuthorizationTokensForScopes(
    ClientAuthorizationTokensForScopesParameters params,
  ) async => const ClientAuthorizationTokenData(accessToken: 'access-picked');

  @override
  Future<ServerAuthorizationTokenData?> serverAuthorizationTokensForScopes(
    ServerAuthorizationTokensForScopesParameters params,
  ) async => null;

  @override
  Future<void> signOut(SignOutParams params) async {}

  @override
  Future<void> disconnect(DisconnectParams params) async {}
}
