import 'package:flutter/foundation.dart';
// 플러그인이 공개하지 않은 "이미 연결된 계정 자동 선택" 한 단계만 부르려고 안쪽 파일을 쓴다(아래 설명).
// google_sign_in_android 를 올릴 때 이 파일을 다시 확인한다(7.2.18 기준).
// ignore: implementation_imports
import 'package:google_sign_in_android/src/messages.g.dart' as android;
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

/// 창 없이 받은 구글 재인증 결과. 토큰 값은 로그·오류 문구에 남기지 않는다.
typedef GoogleQuietCredential = ({
  String idToken,
  String email,
  String? accessToken,
});

/// 탈퇴 재인증 때 계정 선택 창 없이 구글 ID 토큰을 받는다(사용자 2026-12-01 "탈퇴만, 구글만 조용히").
/// 못 받으면 null — 호출자가 계정 선택 창을 띄운다. 고객이 닫으면 [GoogleSignInException] canceled.
typedef GoogleQuietReauth = Future<GoogleQuietCredential?> Function(
  String serverClientId,
);

/// Android 구현. google_sign_in 의 `attemptLightweightAuthentication` 은 쓰지 않는다 — 7.2(android 7.2.18)는
/// ① 이 앱에 연결된 계정 자동 선택(filterToAuthorized·autoSelect)이 안 되면 ② **스스로 계정 시트를 띄운다**
/// (filterToAuthorized=false). 그 뒤 우리가 계정 선택 창(`authenticate`)을 또 띄워 2026-12-01 폰에서 계정 선택이 2번 떴다.
/// 그래서 ① 만 직접 부른다(플러그인과 같은 Credential Manager 요청).
/// - 연결된 계정이 하나면 창 없이 고른다(아래쪽에 "…로 로그인 중" 알림만 잠깐 보일 수 있다).
/// - 연결된 계정이 여럿이면 Credential Manager 가 **그 계정들만** 고르는 시트를 띄운다 — 그래도 창은 한 번.
/// - 연결된 계정이 없거나 자동 선택이 꺼져 있으면(로그아웃 뒤 등) null.
/// 접근 토큰(BR-105)은 묻지 않고 받을 수 있을 때만 — 받으면 플러그인이 그 계정을 기억해 `disconnect` 가 끊는다.
Future<GoogleQuietCredential?> androidGoogleQuietReauth(
  String serverClientId,
) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  final result = await android.GoogleSignInApi().getCredential(
    android.GetCredentialRequestParams(
      useButtonFlow: false,
      googleIdOptionParams: android.GetCredentialRequestGoogleIdOptionParams(
        filterToAuthorized: true,
        autoSelectEnabled: true,
      ),
      serverClientId: serverClientId,
    ),
  );
  switch (result) {
    case android.GetCredentialSuccess(:final credential):
      final idToken = credential.idToken;
      if (idToken.isEmpty) return null;
      String? accessToken;
      try {
        accessToken =
            (await GoogleSignInPlatform.instance
                    .clientAuthorizationTokensForScopes(
                      ClientAuthorizationTokensForScopesParameters(
                        request: AuthorizationRequestDetails(
                          scopes: const ['email'],
                          userId: credential.uniqueId,
                          email: credential.email,
                          promptIfUnauthorized: false,
                        ),
                      ),
                    ))
                ?.accessToken;
      } on Object {
        accessToken = null;
      }
      return (
        idToken: idToken,
        email: credential.email,
        accessToken: accessToken,
      );
    case android.GetCredentialFailure(:final type):
      if (type == android.GetCredentialFailureType.canceled) {
        throw const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
        );
      }
      // 연결된 계정 없음·자동 선택 불가·그 밖 — 계정 선택 창으로.
      return null;
  }
}
