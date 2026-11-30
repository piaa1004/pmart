import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_ui/pmart_ui.dart'
    show PmartBrand, PmartLineIcon, PmartLineIcons, formatKrw, keepWords;

import '../../../l10n/gen/app_localizations.dart';
import '../data/auth_repository.dart' show consentTypeOf;
import '../domain/auth.dart';
import '../../../shared/account_restriction.dart' show suspendedText;
import 'signup_steps.dart';

import 'package:pmart_core/pmart_core.dart' show PmartEnv, ProblemCode;

import '../../../shared/providers.dart' show envProvider;
import '../../start/presentation/start_controller.dart'
    show
        StartRoutes,
        StartStep,
        signupInfoPendingProvider,
        startStepProvider,
        lastLoginProviderNameProvider,
        leaveApp,
        startFlagsProvider,
        startStoreProvider;
import 'auth_controller.dart';
import '../../coupons/domain/coupon.dart'
    show CouponCampaign, CouponDiscountType;
import '../../coupons/presentation/coupon_controller.dart'
    show couponCampaignsProvider;
import 'identity_view.dart';

/// SCR-AUTH-001·CONSENT-001. 로그인되면 `true` 로 돌아간다. 취소·실패는 원래 화면을 그대로 둔다.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({
    super.key,
    this.purpose = LoginPurpose.general,
    this.entry = false,
  });

  final LoginPurpose purpose;

  /// 처음 실행 단계(레퍼런스 2-3 "로그인 필요(둘러보기 = 비회원)"). 뒤로 가기 대신 아래 "둘러보기".
  final bool entry;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _agreed = <String>{};

  String _providerLabel(AppLocalizations l10n, SocialProvider p) => switch (p) {
    SocialProvider.kakao => l10n.loginKakao,
    SocialProvider.naver => l10n.loginNaver,
    SocialProvider.apple => l10n.loginApple,
    SocialProvider.google => l10n.loginGoogle,
  };

  String _providerShort(AppLocalizations l10n, SocialProvider p) => switch (p) {
    SocialProvider.kakao => l10n.loginKakaoShort,
    SocialProvider.naver => l10n.loginNaverShort,
    SocialProvider.apple => l10n.loginAppleShort,
    SocialProvider.google => l10n.loginGoogleShort,
  };

  String _consentLabel(AppLocalizations l10n, String item) =>
      switch (consentTypeOf(item)) {
        'TERMS_OF_SERVICE' => l10n.consentTerms,
        'PRIVACY_POLICY' => l10n.consentPrivacy,
        'AGE_OVER_14' => l10n.consentAge14,
        'MARKETING' => l10n.consentMarketing,
        // 모르는 항목은 서버 코드 그대로(지어내지 않는다)
        _ => consentTypeOf(item),
      };

  /// 이 동의 대기에 대해 고객이 고른 선택 항목(기본 해제). 동의 대기가 바뀌면 비운다.
  String? _consentFor;

  /// 처음 단계(startStep)가 ready 가 될 때까지(최대 5초) 기다린 뒤 한 프레임 더.
  Future<void> _waitStartSettled() async {
    final done = Completer<void>();
    void check(StartStep s) {
      if ((s == StartStep.ready || s == StartStep.signupInfo) &&
          !done.isCompleted) {
        done.complete();
      }
    }

    final sub = ref.listenManual(
      startStepProvider,
      (_, s) => check(s),
      fireImmediately: true,
    );
    await done.future.timeout(const Duration(seconds: 5), onTimeout: () {});
    sub.close();
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
  }

  /// 새로 가입한 계정은 내 정보(이름·휴대폰 번호)부터 받는다(소셜 로그인이 번호를 주지 않음). 끝나면 원래 화면으로.
  Future<void> _afterLogin({required bool newAccount}) async {
    if (widget.entry) {
      await ref.read(startFlagsProvider.notifier).completeEntry();
      if (!mounted) return;
    }
    if (newAccount) {
      // 회원이 되면 주소록·처음 단계가 잠깐 다시 정해지고 그때 라우터가 화면 목록을 다시 맞춘다 — 그 사이에 넣은
      // 화면은 빠질 수 있다(실기기 2026-11-26: "내 정보 등록"이 안 떠 로그인 버튼을 한 번 더 누르게 됨).
      // 처음 단계가 자리 잡아(내 정보 단계 — 주소가 없어도 주소 입력으로 옮기지 않음) 한 프레임 지난 뒤에 연다.
      final pending = ref.read(signupInfoPendingProvider.notifier);
      try {
        await _waitStartSettled();
        if (!mounted) return;
        await context.push<bool>('/me/info?from=signup');
      } finally {
        // 내 정보 단계 끝 — 이제 라우터가 다음(주소 입력 또는 홈)을 정한다.
        pending.set(false);
      }
    }
    if (!mounted) return;
    if (widget.entry) {
      // 처음 실행 단계: 다음 단계(주소 또는 홈)는 라우터가 정한다.
      context.go('/');
      return;
    }
    if (context.canPop()) context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final provider = loginFlowProvider(widget.purpose);
    final flow = ref.watch(provider);
    final controller = ref.read(provider.notifier);

    ref.listen(provider, (_, next) {
      if (next case LoginSettled(outcome: LoginMember(:final newAccount))) {
        // "최근 로그인" 표시용으로 이 기기에 남긴다(토큰 아님 — 소셜 이름만).
        if (controller.provider case final p?) {
          ref.read(startStoreProvider).saveLastLogin(p.name).then((_) {
            ref.invalidate(lastLoginProviderNameProvider);
          });
        }
        _afterLogin(newAccount: newAccount);
      }
      if (next case LoginSettled(outcome: LoginCancelled())) {
        // 고객 취소는 오류가 아니다. 원래 화면으로 돌아간다(처음 실행 단계는 이 화면에 남는다).
        if (!widget.entry && context.canPop()) context.pop(false);
      }
    });

    // 동의·휴대폰 확인 단계를 그만둔다. 처음 실행(entry)은 이 화면이 맨 아래 단계라 화면을 닫으면 시작 그림만 남는다
    // (사용자 2026-11-20 "뒤로 → 로딩 화면에서 못 벗어남") — 로그인 버튼 화면으로 되돌린다. 그 밖에는 로그인 화면을 닫는다.
    void leaveStep() {
      if (!widget.entry && context.canPop()) {
        context.pop(false);
      } else {
        ref.invalidate(provider);
      }
    }

    // 처음 실행에서는 뒤로(폰 버튼)도 같은 일을 한다 — 라우트를 빼면 시작 그림만 남는다.
    Widget guard(Widget child) => widget.entry
        ? PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) leaveStep();
            },
            child: child,
          )
        : child;

    final busy = flow is LoginWorking;
    final workingProvider = flow is LoginWorking ? flow.provider : null;
    final outcome = switch (flow) {
      LoginSettled(:final outcome) => outcome,
      _ => null,
    };

    // 휴대폰 확인(AUTH_IDENTITY — auth 0.6.0, BR-64 회신): 동의 다음, 회원 전 단계.
    if (outcome case final LoginNeedsIdentity waiting) {
      return guard(
        IdentityView(
          waiting: waiting,
          purpose: widget.purpose,
          providerLabel: (p) => _providerShort(l10n, p),
          onClose: leaveStep,
        ),
      );
    }

    if (outcome case final LoginNeedsConsent waiting) {
      if (_consentFor != waiting.authRequestId) {
        _consentFor = waiting.authRequestId;
        _agreed.clear();
      }
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final error = switch (waiting.lastError) {
        null => null,
        AuthProblemCode.requiredConsentMissing => l10n.consentMissing,
        ProblemCode.unknownResult => l10n.consentUnknown,
        _ => l10n.loginRejected,
      };
      // 약관 동의 E안(사용자 2026-11-21, 초안 `../고객앱 ui/03_약관동의/consent_mix.html` — 색은 앱 팔레트):
      // 위 ‹ · "1 / 3" + 진행 막대(새 가입만), "약관 동의 · 다음: 휴대폰 확인", 제목, "○○ 계정으로 가입하고 있어요",
      // 동그란 체크 목록(필수·선택 하나씩 — › 는 그 버전 본문), 목록 아래 [약관 전체 동의], 맨 아래 [동의하고 계속하기]
      // (필수를 모두 체크해야 켜진다 — 버튼 위 "필수 N개 남았어요" 안내는 뺌, 사용자). 2026-11-20 의 "버튼 한 번으로 필수
      // 동의" 방식을 이 화면에서는 바꾼 것(재동의 시트 consents_screens 는 그대로). 항목·버전은 서버 값(`TYPE:version`).
      final all = [...waiting.requiredConsents, ...waiting.optionalConsents];
      final requiredDone = waiting.requiredConsents.every(_agreed.contains);
      final allOn = all.isNotEmpty && all.every(_agreed.contains);
      void toggle(String c) => setState(
        () => _agreed.contains(c) ? _agreed.remove(c) : _agreed.add(c),
      );

      // [onKey]: 켜졌을 때만 붙는 키(시험에서 체크 상태를 본다).
      Widget check(bool on, {String? onKey}) => AnimatedContainer(
        key: on && onKey != null ? ValueKey(onKey) : null,
        duration: const Duration(milliseconds: 120),
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? scheme.primary : null,
          border: Border.all(
            color: on ? scheme.primary : scheme.outlineVariant,
            width: 1.6,
          ),
        ),
        child: PmartLineIcon(
          PmartLineIcons.check,
          size: 15,
          strokeWidth: 2.4,
          color: on ? scheme.onPrimary : scheme.outlineVariant,
        ),
      );

      Widget row(String c, {required bool required}) {
        final d = ConsentDecision(c, agreed: true);
        final on = _agreed.contains(c);
        return Semantics(
          checked: on,
          child: InkWell(
            key: ValueKey('consent-$c'),
            onTap: busy ? null : () => toggle(c),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
              child: Row(
                children: [
                  check(on, onKey: 'consent-on-$c'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: required
                                ? l10n.consentTagRequired
                                : l10n.consentTagOptional,
                            style: TextStyle(
                              color: required
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              fontWeight: required
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                            ),
                          ),
                          TextSpan(text: ' ${_consentLabel(l10n, c)}'),
                        ],
                      ),
                      style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15),
                    ),
                  ),
                  // 그 버전 본문(`/consent-terms/{항목}/{버전}`). 버전이 없으면(만 14세 확인 등) 화살표 없음.
                  if (d.version.isNotEmpty)
                    IconButton(
                      key: ValueKey('consent-view-${d.type}'),
                      tooltip: l10n.consentView,
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          context.push(StartRoutes.terms(d.type, d.version)),
                      icon: PmartLineIcon(
                        PmartLineIcons.chevronRight,
                        size: 17,
                        color: scheme.outline,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      }

      final provider = controller.provider;
      return guard(
        Scaffold(
          appBar: AppBar(
            leading: IconButton(
              key: const ValueKey('consent-close'),
              tooltip: l10n.actionClose,
              icon: const PmartLineIcon(PmartLineIcons.back, size: 23),
              onPressed: busy ? null : leaveStep,
            ),
            actions: [if (waiting.newAccount) const SignupStepCount(step: 1)],
          ),
          body: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    children: [
                      // 가입 단계: 약관 동의 → 휴대폰 확인 → 내 정보. 재동의(기존 회원)는 단계 없이.
                      if (waiting.newAccount) const SignupSteps(step: 1),
                      Text(
                        // 기존 회원(newAccount=false)은 약관이 바뀌어 다시 묻는 것이다.
                        waiting.newAccount
                            ? l10n.consentSignupTitle
                            : l10n.consentReconsentTitle,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: 20,
                          height: 1.35,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        switch ((waiting.newAccount, provider)) {
                          (true, final p?) => l10n.consentSignupWith(
                            _providerShort(l10n, p),
                          ),
                          (true, null) => l10n.consentBody,
                          (false, _) => l10n.consentReconsentBody,
                        },
                        key: const ValueKey('consent-body'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 18),
                      for (final c in waiting.requiredConsents)
                        row(c, required: true),
                      for (final c in waiting.optionalConsents)
                        row(c, required: false),
                      Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 14),
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: scheme.outlineVariant,
                        ),
                      ),
                      // 약관 전체 동의 — 누르면 위 목록 모두 체크, 다시 누르면 모두 해제. 항목 하나를 끄면 함께 꺼진다.
                      Semantics(
                        checked: allOn,
                        child: Material(
                          color: PmartBrand.lavenderMist,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: allOn
                                  ? scheme.primary
                                  : PmartBrand.lavender,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const ValueKey('consent-all'),
                            onTap: busy
                                ? null
                                : () => setState(() {
                                    if (allOn) {
                                      _agreed.removeAll(all);
                                    } else {
                                      _agreed.addAll(all);
                                    }
                                  }),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Row(
                                children: [
                                  check(allOn, onKey: 'consent-all-on'),
                                  const SizedBox(width: 12),
                                  Text(
                                    l10n.consentAllAgree,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          fontSize: 16.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (waiting.optionalConsents.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                          child: Text(
                            l10n.consentAllAgreeNote,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12.5,
                              height: 1.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      if (error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          error,
                          key: const ValueKey('consent-error'),
                          style: TextStyle(color: scheme.error),
                        ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: FilledButton(
                    key: const ValueKey('consent-submit'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      disabledBackgroundColor: scheme.surfaceContainerHighest,
                      disabledForegroundColor: scheme.outline,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    // 필수를 모두 체크해야 켜진다. 선택 항목은 끈 것도 false 로 보낸다(거부로 기록돼 다시 묻지 않는다).
                    onPressed: busy || !requiredDone
                        ? null
                        : () => controller.submitConsents(waiting, [
                            for (final c in waiting.requiredConsents)
                              ConsentDecision(c, agreed: true),
                            for (final c in waiting.optionalConsents)
                              ConsentDecision(c, agreed: _agreed.contains(c)),
                          ]),
                    child: Text(
                      l10n.consentContinue,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final message = switch (outcome) {
      LoginRestricted(:final retryAfterSeconds) => switch (retryAfterSeconds) {
        final int s => l10n.loginRestrictedFor((s / 60).ceil()),
        null => l10n.loginRestricted,
      },
      LoginProviderUnavailable() => l10n.loginProviderDown,
      LoginSuspended(:final until) => suspendedText(l10n, until),
      LoginRejected(:final code) => switch (code) {
        AuthProblemCode.providerRejected => l10n.loginProviderRejected,
        // 동의 완료가 막혔다(다른 기기·계정, 이미 끝남, 그 사이 약관 버전이 바뀜) — 처음부터
        AuthProblemCode.forbidden ||
        AuthProblemCode.invalidState ||
        AuthProblemCode.consentVersionOutdated => l10n.loginConsentRestart,
        AuthProblemCode.accountNotAvailable ||
        AuthProblemCode.accountNotPurchasable => l10n.loginAccountUnavailable,
        AuthProblemCode.configRequired ||
        AuthProblemCode.providerConfiguration => l10n.loginConfigRequired,
        AuthProblemCode.unsupported => l10n.loginUnsupported,
        _ => l10n.loginRejected,
      },
      LoginUnknown() => l10n.loginUnknown,
      _ => null,
    };
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final last = ref.watch(lastLoginProviderNameProvider).value;
    // 사용자 폰 캡처(2026-11-25, 1080px = 411dp): 동그라미 47.6, 가운데 사이 67.8, 이름 13.6(동그라미 아래 9),
    // 마지막 로그인 위에 "최근 로그인" 알약(55.5×15.6).
    Widget round(SocialProvider p) {
      final (bg, fg, glyph, border) = switch (p) {
        SocialProvider.kakao => (
          const Color(0xFFFEE500),
          const Color(0xFF191600),
          null,
          false,
        ),
        SocialProvider.naver => (
          const Color(0xFF03C75A),
          Colors.white,
          'N',
          false,
        ),
        SocialProvider.apple => (Colors.black, Colors.white, '', false),
        SocialProvider.google => (
          Colors.white,
          const Color(0xFF4285F4),
          'G',
          true,
        ),
      };
      final working = workingProvider == p;
      return SizedBox(
        width: 67.8,
        child: Semantics(
          button: true,
          label: _providerLabel(l10n, p),
          excludeSemantics: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  Material(
                    color: bg,
                    shape: CircleBorder(
                      side: border
                          ? const BorderSide(color: Color(0xFFE1E2E4))
                          : BorderSide.none,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: ValueKey('login-${p.name}'),
                      // 제한 중에는 다시 누를 수 없다(남은 시간은 서버 값).
                      onTap: (busy || outcome is LoginRestricted)
                          ? null
                          : () => controller.start(p),
                      child: SizedBox.square(
                        dimension: 47.6,
                        child: Center(
                          child: working
                              ? SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: fg,
                                  ),
                                )
                              : p == SocialProvider.google
                              // 구글: 네 색 G(사용자 폰 캡처에서 자른 그림, 약 20dp)
                              ? Image.asset(
                                  'assets/images/login_google.png',
                                  width: 19.8,
                                  height: 20.5,
                                )
                              : glyph == null
                              // 카카오: 말풍선
                              ? CustomPaint(
                                  size: const Size(22, 20),
                                  painter: _BubblePainter(fg),
                                )
                              : Text(
                                  glyph,
                                  style: TextStyle(
                                    color: fg,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                  if (last == p.name)
                    Positioned(
                      top: -16.6,
                      child: Container(
                        key: const ValueKey('login-recent'),
                        width: 55.5,
                        height: 15.6,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          l10n.loginRecent,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            height: 1,
                            fontWeight: FontWeight.w700,
                            color: scheme.onPrimary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5.4),
              Text(
                _providerShort(l10n, p),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 13.6,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF1B1D1E),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 위 머리(사용자 폰 캡처): 브랜드 18 굵게 → 큰 제목 두 줄 26 굵게(두 번째 줄은 서버 쿠폰 이름, 금액만 보라) →
    // 쿠폰 그림 73×49.5, 뒤에 연보라 둥근 빛(지름 약 230). 쿠폰 행사를 못 읽거나 없으면 제목·그림 없이 브랜드만.
    final campaigns = ref.watch(couponCampaignsProvider).value;
    final CouponCampaign? promo = (campaigns == null || campaigns.isEmpty)
        ? null
        : campaigns.first;
    final headStyle = theme.textTheme.headlineSmall?.copyWith(
      fontSize: 26,
      height: 1.29,
      fontWeight: FontWeight.w800,
      color: const Color(0xFF1B1D1E),
    );
    TextSpan promoLine(CouponCampaign c) {
      final amount = c.discount.type == CouponDiscountType.amount
          ? formatKrw(c.discount.value)
          : null;
      final i = amount == null ? -1 : c.name.indexOf(amount);
      if (i < 0) return TextSpan(text: c.name);
      return TextSpan(
        children: [
          TextSpan(text: c.name.substring(0, i)),
          TextSpan(
            text: amount,
            style: const TextStyle(color: Color(0xFF5B2EF0)),
          ),
          TextSpan(text: c.name.substring(i + amount!.length)),
        ],
      );
    }

    final body = LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: c.maxHeight,
            minWidth: c.maxWidth,
          ),
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              if (promo != null)
                Positioned(
                  top: 79,
                  child: IgnorePointer(
                    child: Container(
                      width: 230,
                      height: 230,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [Color(0xFFE4DAFF), Color(0x00FFFFFF)],
                          stops: [0.0, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 137, 24, 24),
                child: Column(
                  children: [
                    Text(
                      l10n.appTitle,
                      key: const ValueKey('login-brand'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontSize: 18,
                        height: 1.2,
                        fontWeight: FontWeight.w900,
                        color: const Color(0xFF1B1D1E),
                      ),
                    ),
                    if (promo != null) ...[
                      const SizedBox(height: 9),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: '${l10n.loginPromoLead}\n'),
                            promoLine(promo),
                          ],
                        ),
                        key: const ValueKey('login-promo'),
                        textAlign: TextAlign.center,
                        style: headStyle,
                      ),
                      const SizedBox(height: 24.5),
                      Image.asset(
                        'assets/images/login_coupon.png',
                        key: const ValueKey('login-promo-art'),
                        width: 73,
                        height: 49.5,
                      ),
                    ] else
                      const SizedBox(height: 120),
                    if (widget.purpose == LoginPurpose.checkout) ...[
                      const SizedBox(height: 12),
                      Text(
                        keepWords(l10n.loginForCheckout),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 43.6),
                    if (message != null) ...[
                      Text(
                        message,
                        key: const ValueKey('login-message'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.error),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (outcome is LoginUnknown)
                      OutlinedButton(
                        key: const ValueKey('login-check-again'),
                        onPressed: busy ? null : controller.checkAgain,
                        child: Text(l10n.loginCheckAgain),
                      )
                    else
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (final p in ref.watch(loginProvidersProvider))
                            round(p),
                        ],
                      ),
                    if (widget.entry) ...[
                      const SizedBox(height: 38),
                      TextButton(
                        key: const ValueKey('login-browse'),
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF7C8081),
                          textStyle: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13.6,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: busy
                            ? null
                            : () => ref
                                  .read(startFlagsProvider.notifier)
                                  .completeEntry(),
                        child: Text(l10n.loginBrowse),
                      ),
                    ],
                    if (ref.watch(envProvider) == PmartEnv.mock) ...[
                      const SizedBox(height: 24),
                      Text(
                        keepWords(l10n.loginMockNotice),
                        key: const ValueKey('login-mock-notice'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.outline,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (widget.entry) {
      return PopScope(
        canPop: false,
        // 처음 실행의 로그인/둘러보기 — 돌아갈 곳이 없어 뒤로는 앱을 나간다.
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) leaveApp();
        },
        child: Scaffold(
          key: const ValueKey('start-entry'),
          body: SafeArea(child: body),
        ),
      );
    }
    // 레퍼런스 2-2(우리집 추가 → 로그인): 제목 없이 왼쪽 위 ✕
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          key: const ValueKey('login-close'),
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          icon: const PmartLineIcon(PmartLineIcons.close, size: 24),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: body,
    );
  }
}

/// 카카오 말풍선(둥근 말풍선 + 아래 꼬리).
class _BubblePainter extends CustomPainter {
  const _BubblePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    final w = size.width;
    final h = size.height;
    canvas.drawOval(Rect.fromLTWH(0, 0, w, h * 0.8), p);
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.28, h * 0.6)
        ..lineTo(w * 0.22, h)
        ..lineTo(w * 0.5, h * 0.72)
        ..close(),
      p,
    );
  }

  @override
  bool shouldRepaint(_BubblePainter old) => old.color != color;
}
