import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show VelocityTracker;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart';

import '../../my/data/records.dart' show settlementsProvider;
import 'pickup_group.dart';
import '../../../shared/blocked_words.dart';
import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/kakao_navi.dart';
import '../../../shared/location.dart';
import '../../../shared/mfc_directory.dart';
import '../../../shared/providers.dart';
import '../../../shared/rider_map.dart';
import '../../../shared/rider_style.dart';
import '../../../shared/rider_widgets.dart';
import '../../../shared/ui_state_of.dart';
import '../../offers/presentation/offer_controllers.dart';
import '../data/trip_repository.dart';
import '../domain/delivery.dart';
import 'delivery_controller.dart';
import 'delivery_texts.dart';
import 'exchange_notice.dart';
import 'phone_caller.dart';
import 'photo_box.dart';
import 'support_screen.dart';
import 'support_thread_screen.dart' show helpStateLook;
import 'trip_widgets.dart';
import '../../../shared/keyboard.dart';

/// 배송 수행: 가게 도착 → QR 인계 → 픽업 완료 → 전달완료. 화면 상태는 서버 확정으로만 바꾼다.
///
/// 지도(픽업·전달 핀과 직선) 위에 시트를 둔다. 접힌 시트에는 단계·장소·예정 시각과
/// [도움요청][길찾기], 위로 끌어 올리면 픽업지·가게 전화·주문정보(전달 단계는 전달지·요청사항)가 보인다.
class DeliveryScreen extends ConsumerStatefulWidget {
  const DeliveryScreen({
    super.key,
    required this.deliveryId,
    this.embedded = false,
  });

  final String deliveryId;

  /// 홈 지도 위에 시트만 얹는다(레퍼런스 image 14 — 배차 수락 뒤 홈에서 바로 이 시트가 보인다).
  /// 지도·위쪽 버튼은 홈 것을 쓴다.
  final bool embedded;

  @override
  ConsumerState<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends ConsumerState<DeliveryScreen> {
  bool _hydrated = false;

  /// 아래 시트(레퍼런스 image 14·15): 기본은 예정·장소·도움요청|길찾기까지(그 높이를 재서 맞춘다),
  /// 회색바·헤더를 누르거나 위로 올리면 배달 정보와 진행 버튼.
  static const _sheetFullMax = 0.92;

  /// 끝까지 펼친 높이. 위 단추줄(홈: 알림·내 정보·목록, 따로 연 화면: 뒤로)은 가리지 않게
  /// 화면 위에서 그 줄 높이만큼 남긴다(2026-11-24 사용자 "알림 버튼이 안눌러져" — 펼친 시트가 종을 덮었다).
  double _sheetFull = _sheetFullMax;

  /// 위에 남길 높이 — 레퍼런스(사용자 2026-11-25)처럼 단추줄(위 16 + 44) 아래로 지도가 한 뼘 보이게 105.
  static const _topRowReserve = 105.0;

  final _sheet = DraggableScrollableController();
  final _peekKey = GlobalKey();
  double _peekPx = 190;
  double _bodyHeight = 0;

  /// 반 넘게 펼침(안내 문구 "눌러서 지도 보기").
  /// 끄는 동안 화면 전체(지도 포함)를 다시 그리지 않게 값만 알린다(사용자 2026-11-23 "매끄럽지 않아").
  final _sheetOpen = ValueNotifier(false);

  /// 기본 높이보다 올라감(진행 버튼을 띄운다).
  final _sheetRaised = ValueNotifier(false);

  /// 시트 펼치기·접기·높이 맞추기와 진행 버튼이 함께 쓰는 움직임 시간.
  static const _sheetAnim = Duration(milliseconds: 260);

  double get _peekSize => _bodyHeight <= 0
      ? 0.3
      : (_peekPx / _bodyHeight).clamp(0.05, 0.6).toDouble();

  @override
  void initState() {
    super.initState();
    _etaPoll = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) ref.invalidate(tripInfoProvider(_id));
    });
    // 보내지 못했거나 확인 중인 명령을 다시 보낸다(같은 키) — 전에는 누를 때만 보내서, 오프라인에서 누른 뒤
    // 버튼이 꺼진 채 다시 보낼 길이 없었다. 앱이 앞으로 돌아올 때도.
    _queuePoll = Timer.periodic(_queuePollEvery, (_) => _resendOpen());
    _lifecycle = AppLifecycleListener(onResume: _resendOpen);
    _sheet.addListener(() {
      final size = _sheet.size;
      final open = size > (_peekSize + _sheetFull) / 2;
      final raised = size > _peekSize + 0.03;
      if (!mounted) return;
      void apply() {
        if (!mounted) return;
        _sheetOpen.value = open;
        _sheetRaised.value = raised;
      }

      // 화면을 그리는 도중(시트 높이가 다시 정해질 때 — 예: 완료로 기본 높이가 바뀜)에는 다음 프레임에 알린다.
      // 그리는 중에 알리면 "setState() called during build" 오류가 났다(시험에서 확인).
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => apply());
      } else {
        apply();
      }
    });
  }

  /// 기본 화면 내용의 실제 높이를 재서 접힌 높이로 쓴다(전달 단계·글자 크기마다 다르다).
  void _measurePeek() {
    if (!mounted) return;
    final box = _peekKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final h = box.size.height;
    if ((h - _peekPx).abs() < 0.5) return;
    setState(() => _peekPx = h);
    // 다음 단계로 넘어가 기본 내용 높이가 바뀌면 접힌 시트를 끊기지 않게 새 높이로 옮긴다(전에는 jumpTo 로 툭 튀었다).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_sheetRaised.value && _sheet.isAttached) {
        unawaited(
          _sheet.animateTo(
            _peekSize,
            duration: _sheetAnim,
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });
  }

  Timer? _queuePoll;
  AppLifecycleListener? _lifecycle;
  static const _queuePollEvery = Duration(seconds: 10);

  void _resendOpen() {
    if (!mounted) return;
    final open =
        ref.read(deliveryQueueProvider(_id)).value?.any((q) => q.isOpen) ??
        false;
    if (open) unawaited(ref.read(deliveryFlowProvider(_id).notifier).sync());
  }

  /// 전달 불가 대기(FAILURE_REPORTED) 동안 운영자 결정(확정·반려)을 확인한다.
  Timer? _failurePoll;
  static const _failurePollEvery = Duration(seconds: 8);
  bool _resuming = false;

  void _watchFailure(bool waiting) {
    if (waiting && _failurePoll == null) {
      _failurePoll = Timer.periodic(_failurePollEvery, (_) {
        if (mounted) ref.invalidate(deliveryProvider(_id));
      });
    } else if (!waiting && _failurePoll != null) {
      _failurePoll!.cancel();
      _failurePoll = null;
    }
  }

  /// 고객과 다시 연락돼 전달할 수 있다 → 지원센터 대화에 알리고 그 대화로 간다.
  /// 전달 불가는 라이더가 직접 취소할 수 없다 — 운영자가 반려하면 원래 단계로 돌아온다(계약
  /// failure-decisions REJECT). 반려되면 이 화면이 확인해 전달 단계로 바꾼다.
  /// 전달 재개 요청 키(같은 누름의 재시도는 같은 키).
  IdempotencyKey? _resumeKey;

  Future<void> _askResume(DeliveryView d) async {
    final l10n = AppLocalizations.of(context);
    // 서버가 실패 등록과 함께 대화를 열었으면(execution 0.14.0) 재개 요청 API 로 알린다 —
    // 대화에 "[전달 재개 요청]"이 남고 운영자 대기 목록에 뜬다. 되돌리는 것은 지원센터 반려.
    final threadId = d.failureHelpRequestId;
    if (threadId != null) {
      setState(() => _resuming = true);
      var sent = false;
      try {
        await ref
            .read(deliveryRepositoryProvider)
            .requestFailureResume(
              _id,
              note: l10n.failureResumeMessage,
              key: _resumeKey ??= IdempotencyKey.generate(),
            );
        sent = true;
        _resumeKey = null;
      } on ProblemFailure catch (f) {
        // 409 = 이미 전달 불가 상태가 아니다(반려됨 등) — 화면이 상태를 다시 읽는다.
        // 422 BLOCKED_WORDS(note) = 접수되지 않음(확정) — 같은 키로 다시 보내지 않는다.
        if (f.problem.status == 409 || isBlockedWords(f)) _resumeKey = null;
      } on PmartFailure {
        // 결과 불명 — 같은 키로 다시 누르면 된다.
      }
      if (!mounted) return;
      setState(() => _resuming = false);
      ref.invalidate(deliveryProvider(_id));
      if (!sent) showRiderToast(context, l10n.failureResumeNotSent);
      unawaited(context.push('/deliveries/$_id/support/$threadId'));
      return;
    }
    final last = ref.read(helpFlowProvider(_id)).last;
    if (last == null) {
      // 대화가 아직 없으면 같은 내용으로 도움요청을 먼저 연다.
      setState(() => _resuming = true);
      await ref
          .read(helpFlowProvider(_id).notifier)
          .send(
            HelpCategory.customerUnreachable,
            detail: l10n.failureResumeMessage,
          );
      if (!mounted) return;
      setState(() => _resuming = false);
      final opened = ref.read(helpFlowProvider(_id)).last;
      if (opened != null &&
          opened.state != null &&
          opened.state != HelpState.unknown) {
        unawaited(context.push('/deliveries/$_id/support/${opened.key.value}'));
      } else {
        showRiderToast(context, l10n.helpUnknown);
      }
      return;
    }
    setState(() => _resuming = true);
    var sent = false;
    try {
      await ref
          .read(supportThreadRepositoryProvider)
          .sendMessage(
            _id,
            last.key.value,
            l10n.failureResumeMessage,
            key: IdempotencyKey.generate(),
          );
      sent = true;
    } on SupportThreadUnavailable {
      // 실서버 대화 준비 전 — 대화 화면이 안내한다.
    } on PmartFailure {
      // 대화 화면에서 다시 보낼 수 있다.
    }
    if (!mounted) return;
    setState(() => _resuming = false);
    if (!sent) showRiderToast(context, l10n.failureResumeNotSent);
    unawaited(context.push('/deliveries/$_id/support/${last.key.value}'));
  }

  /// 서버 예정 시각은 1분마다 다시 계산된다 — 화면도 1분마다 다시 읽는다.
  Timer? _etaPoll;

  /// 배송을 못 읽으면 바로 오류 화면을 띄우지 않고 몇 초마다 다시 읽는다(그동안은 불러오는 중).
  /// 전달 불가 결정 뒤 새로 생기는 반납 배송처럼, 막 만들어져 아직 읽히지 않는 배송이 있다
  /// (사용자 2026-11-19 "이 화면 뜨게 하지 말고 자동으로 새로고침"). 그래도 안 되면 오류와 다시 시도.
  Timer? _loadRetry;
  int _loadRetries = 0;
  static const _loadRetryEvery = Duration(seconds: 3);
  static const _loadRetryMax = 10;

  /// 반납 배송이 내 배송이 아니다(운영자가 "다른 라이더가 반납"으로 확정 — 그 배송은 내게 404).
  String? _returnElsewhere;
  bool _openingReturn = false;

  /// 반납 배송으로 넘어가기 전에 내가 읽을 수 있는지 본다(막 만들어져 잠깐 404 인 것은 기다린다).
  /// 끝까지 404 면 다른 라이더 반납 — 넘어가지 않고 이 화면에서 안내한다(넘어가면 "다시 시도"만 반복됐다,
  /// 사용자 2026-11-19). 네트워크 등 다른 실패면 넘어간다(그 화면이 저절로 다시 읽는다).
  Future<void> _openReturn(String rid) async {
    if (_openingReturn || _returnElsewhere == rid) return;
    // 서버가 "다른 라이더가 반납"이라고 알려 주면(failure.returnBy OTHER_RIDER — execution 0.31.1) 읽어 보지 않고 바로 안내.
    if (ref.read(deliveryProvider(_id)).value?.returnByOtherRider ?? false) {
      setState(() => _returnElsewhere = rid);
      showRiderToast(context, AppLocalizations.of(context).returnByOtherRider);
      return;
    }
    _openingReturn = true;
    final assigned = ref.read(assignedDeliveriesProvider.notifier)..add(rid);
    try {
      await ref.read(deliveryProvider(rid).future);
    } on ProblemFailure catch (f) {
      if (f.problem.status == 404) {
        assigned.remove(rid);
        _openingReturn = false;
        if (!mounted) return;
        setState(() => _returnElsewhere = rid);
        showRiderToast(
          context,
          AppLocalizations.of(context).returnByOtherRider,
        );
        return;
      }
    } on Object {
      // 아래에서 넘어간다
    }
    _openingReturn = false;
    if (!mounted) return;
    showRiderToast(context, AppLocalizations.of(context).goReturnToast);
    context.go('/deliveries/$rid');
  }

  AsyncValue<DeliveryView> _autoRetry(AsyncValue<DeliveryView> v) {
    if (v is AsyncData<DeliveryView>) {
      _loadRetries = 0;
      return v;
    }
    if (v is! AsyncError<DeliveryView> || _loadRetries >= _loadRetryMax) {
      return v;
    }
    if (_loadRetry?.isActive != true) {
      _loadRetry = Timer(_loadRetryEvery, () {
        if (!mounted) return;
        _loadRetries++;
        ref.invalidate(deliveryProvider(_id));
      });
    }
    return const AsyncLoading<DeliveryView>();
  }

  @override
  void dispose() {
    _loadRetry?.cancel();
    _etaPoll?.cancel();
    _failurePoll?.cancel();
    _queuePoll?.cancel();
    _lifecycle?.dispose();
    _sheet.dispose();
    _sheetOpen.dispose();
    _sheetRaised.dispose();
    super.dispose();
  }

  /// 회색바·헤더를 누르면 펼치고, 펼친 상태에서 누르면 접는다.
  ///
  /// 시트를 끌다 손을 떼면, 손을 뗀 속도 그대로 이어 움직이다가 부드럽게 느려지며 멈춘다(사용자 2026-11-23
  /// "자연스럽게 속도에 따라 멈추게" — 전에는 손을 떼는 순간 그 자리에 딱 멈춰 뚝뚝 끊겼고, 그 전에는 기본 관성이
  /// 너무 멀리 미끄러졌다). 천천히 놓으면 거의 바로, 빠르게 튕기면 조금 더 가서 멈춘다(관성 거리 = 속도 × [_glide]).
  /// 끝까지 펼쳐 안쪽 내용을 넘기는 중(시트 높이가 그대로)이면 건드리지 않는다.
  static const _glide = 0.2;
  double? _downSize;
  VelocityTracker? _fingerSpeed;

  void _sheetPointerDown(PointerDownEvent e) {
    _downSize = _sheet.isAttached ? _sheet.size : null;
    _fingerSpeed = VelocityTracker.withKind(e.kind)
      ..addPosition(e.timeStamp, e.position);
  }

  void _sheetPointerMove(PointerMoveEvent e) =>
      _fingerSpeed?.addPosition(e.timeStamp, e.position);

  void _sheetPointerUp(PointerUpEvent e) {
    final down = _downSize;
    final tracker = _fingerSpeed;
    _downSize = null;
    _fingerSpeed = null;
    if (down == null || tracker == null || !_sheet.isAttached) return;
    // 시트 자체가 움직인 끌기만(누르기·안쪽 스크롤은 그대로).
    if ((_sheet.size - down).abs() < 0.004 || _bodyHeight <= 0) return;
    final dy = tracker.getVelocity().pixelsPerSecond.dy;
    // 손을 떼는 순간 시트가 기본 관성 움직임을 시작한다 — 그 다음 차례(microtask)에 우리 움직임으로 바꾼다.
    unawaited(
      Future.microtask(() {
        if (!mounted || !_sheet.isAttached) return;
        final from = _sheet.size;
        // 손가락 아래로 = 시트 작아짐. 시트 높이는 화면 대비 비율.
        final speed = -dy / _bodyHeight;
        if (speed.abs() < 0.08) {
          _sheet.jumpTo(from);
          return;
        }
        final to = (from + speed * _glide)
            .clamp(_peekSize, _sheetFull)
            .toDouble();
        // 새 움직임은 첫 프레임에 제자리다(시작 시각 0) — 그 한 프레임 멈춤이 "뚝" 끊기는 느낌이었다
        // (시험으로 프레임마다 재 보니 놓은 직후 0px). 손가락 속도로 한 프레임만큼 먼저 옮겨 두고 거기서 이어 간다.
        final start = (from + speed / 60)
            .clamp(math.min(from, to), math.max(from, to))
            .toDouble();
        final distance = (to - start).abs();
        _sheet.jumpTo(start);
        if (distance < 0.002) return;
        // easeOutCubic 의 첫 속도(거리×3/시간)를 손가락 속도와 맞춘다 — 놓는 순간 속도가 튀지 않는다.
        final ms = (3 * distance / speed.abs() * 1000).clamp(80, 700).round();
        unawaited(
          _sheet.animateTo(
            to,
            duration: Duration(milliseconds: ms),
            curve: Curves.easeOutCubic,
          ),
        );
      }),
    );
  }

  void _toggleSheet() {
    if (!_sheet.isAttached) return;
    unawaited(
      _sheet.animateTo(
        _sheetRaised.value ? _peekSize : _sheetFull,
        duration: _sheetAnim,
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// 배차취소 키. 결과를 모르면 같은 키로만 다시 보낸다.
  IdempotencyKey? _cancelKey;
  bool _cancelling = false;

  String get _id => widget.deliveryId;

  /// 도움요청 → 지원센터 화면. 그 화면에서 배차취소(픽업 전)·전달할 수 없어요(전달 단계)를 고르면
  /// 여기서 처리한다.
  Future<void> _openHelp(DeliveryView d) async {
    final action = await context.push<SupportAction>(
      '/deliveries/$_id/support',
    );
    if (!mounted) return;
    switch (action) {
      case SupportAction.cancelAssignment:
        if (!_cancelling) await _cancelAssignment();
      case SupportAction.reportFailure:
        unawaited(context.push('/deliveries/$_id/failure'));
      // 지원센터 갈림길에서 고른 문제에 맞춰 사유를 미리 고른다.
      case SupportAction.reportFailureUnreachable:
        unawaited(context.push('/deliveries/$_id/failure?reason=unreachable'));
      case SupportAction.reportFailureAddress:
        unawaited(context.push('/deliveries/$_id/failure?reason=addressError'));
      case null:
        break;
    }
  }

  /// 배차취소(픽업 전). 접수되면 상품은 점포에 남고 다른 라이더에게 재배차된다.
  Future<void> _cancelAssignment() async {
    final l10n = AppLocalizations.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => RiderAlertDialog(
        title: Text(l10n.cancelAssignment),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.cancelAssignmentAsk),
            const SizedBox(height: 12),
            // 반복 배차취소 안내(사용자 결정 2026-11-16, 백엔드 안내 2026-11-13 — 제재 없음).
            Text(
              l10n.cancelPenaltyNotice,
              key: const ValueKey('cancel-penalty-notice'),
              style: const TextStyle(color: RiderColors.danger, fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.keepDelivery),
          ),
          TextButton(
            key: const ValueKey('cancel-assignment-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.cancelAssignment),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final key = _cancelKey ??= IdempotencyKey.generate();
    setState(() => _cancelling = true);
    final outcome = await ref
        .read(assignmentCancelRepositoryProvider)
        .cancel(_id, key: key);
    if (!mounted) return;
    setState(() => _cancelling = false);
    if (outcome != CancelOutcome.unknown) _cancelKey = null;
    switch (outcome) {
      case CancelOutcome.accepted:
        // dispatch 가 배정 해제를 확정(APPLIED). 수행 서비스 목록이 늦게 따라와도 진행 중에 남기지 않는다.
        ref.read(releasedDeliveriesProvider.notifier).add(_id);
        showRiderToast(context, l10n.cancelAccepted);
        _finish();
      case CancelOutcome.pickedUpCaseRequired:
        showRiderToast(context, l10n.cancelPickedUp);
      case CancelOutcome.rejected:
        showRiderToast(context, l10n.cancelRejected);
      case CancelOutcome.unknown:
        showRiderToast(context, l10n.cancelUnknown);
    }
  }

  /// 카카오내비 길안내. 픽업 단계는 마트, 전달 단계는 전달지.
  Future<void> _navigate({required String name, required GeoPoint? to}) async {
    final l10n = AppLocalizations.of(context);
    if (to == null) {
      showRiderToast(context, l10n.naviNoDestination);
      return;
    }
    final out = await ref.read(naviLauncherProvider)(name: name, to: to);
    if (!mounted) return;
    switch (out.result) {
      case NaviResult.inApp:
        break;
      case NaviResult.started:
        // 앱 안 길안내를 못 써서 카카오내비 앱으로 넘겼으면 이유를 알린다.
        if (out.inAppError case final code?) {
          showRiderToast(
            context,
            l10n.naviInAppFallback(naviErrorText(l10n, code)),
          );
        }
      case NaviResult.installPageOpened:
        showRiderToast(context, l10n.naviInstall);
      case NaviResult.unavailable:
        showRiderToast(context, l10n.naviUnavailable);
    }
  }

  Future<void> _call(String? phone, String unavailable) async {
    if (phone == null) {
      showRiderToast(context, unavailable);
      return;
    }
    await ref.read(phoneCallerProvider)(phone);
  }

  void _finish() {
    ref.read(assignedDeliveriesProvider.notifier).remove(_id);
    ref.read(finishingDeliveriesProvider.notifier).remove(_id);
    // 함께 픽업한 다음 고객이 있으면 그 배송으로 바로 간다(없으면 홈).
    final next = nextCustomerStop(
      ref.read(myActiveDeliveriesProvider).value,
      ref.read(bundleStopsProvider),
      exceptId: _id,
    );
    ref.invalidate(myActiveDeliveriesProvider);
    context.go(next == null ? '/' : '/deliveries/${next.deliveryId}');
  }

  /// 픽업 직후: 들고 있는 배송 가운데 방문 순서가 가장 앞인 고객으로(이 배송이면 그대로).
  Future<void> _goFirstStop() async {
    ref.invalidate(myActiveDeliveriesProvider);
    final List<DeliveryView> active;
    try {
      active = await ref.read(myActiveDeliveriesProvider.future);
    } on Object {
      return; // 못 읽으면 지금 화면에 둔다.
    }
    if (!mounted) return;
    final first = nextCustomerStop(active, ref.read(bundleStopsProvider));
    if (first != null && first.deliveryId != _id) {
      context.go('/deliveries/${first.deliveryId}');
    }
  }

  /// 같은 가게 픽업 전 배송 모두 가게 도착(배송마다 따로 보낸다 — 같은 키 재시도·결과 확인은 배송마다).
  /// 차례로 보낸다 — 동시에 넣으면 기기에 저장하는 명령 큐를 두 곳이 함께 고쳐 한 건이 덮였다(시험에서 확인).
  Future<void> _arriveAll(List<DeliveryView> group) async {
    for (final g in group) {
      if (g.state != ExecutionState.assigned) continue;
      await ref
          .read(deliveryFlowProvider(g.deliveryId).notifier)
          .arriveAtStore();
      if (!mounted) return;
    }
    ref.invalidate(myActiveDeliveriesProvider);
  }

  void _back() => context.canPop() ? context.pop() : context.go('/');

  /// 전달완료: "고객님께 어떻게 전달하셨나요?"(요청하신 곳에 두었어요 / 고객에게 직접 전달) → 다음.
  /// 서버는 고객 도착 뒤에만 완료를 받으므로, 아직 픽업 상태면 고객 도착을 먼저 보낸다.
  Future<void> _complete() async {
    final ctl = ref.read(deliveryFlowProvider(_id).notifier);
    final method = await showDialog<CompletionMethod>(
      context: context,
      builder: (_) => const _CompleteDialog(),
    );
    if (method == null || !mounted) return;
    final d = await ref.read(deliveryProvider(_id).future);
    if (d.state == ExecutionState.pickedUp) await ctl.arriveAtCustomer();
    await ctl.complete(
      method,
      method == CompletionMethod.face
          ? Placement.handedToCustomer
          : Placement.frontDoor,
    );
  }

  /// 회수지 제목: 주소(반품 회수) · 주소 없음(오배송 — 원래 놓은 곳) · 못 읽음 · 읽는 중.
  String _recoveryPlaceTitle(
    AppLocalizations l10n,
    AsyncValue<RecoveryContactView>? a,
  ) => switch (a) {
    AsyncData(:final value) => value.addressLine ?? l10n.recoveryNoAddress,
    AsyncError() => l10n.recoveryContactUnavailable,
    _ => l10n.statLoading,
  };

  /// 회수 배송 펼친 시트: 회수지(받는 곳) · 받을 품목 · 사진(받기 전) · 반납할 곳(MFC).
  List<Widget> _recoveryDetails(
    AppLocalizations l10n,
    DeliveryView d,
    AsyncValue<RecoveryContactView>? contactAsync, {
    required bool collect,
    required String storeName,
    required MfcBranch? store,
    required VoidCallback onRouteRecovery,
  }) {
    final contact = contactAsync?.value;
    final origin = d.recoveryOrigin;
    final calls = ref.watch(deliveryFlowProvider(_id)).contacts.length;
    return [
      if (!d.directReturn) ...[
        PlaceSection(
          key: const ValueKey('recovery-place'),
          label: l10n.recoveryPlaceLabel,
          title: _recoveryPlaceTitle(l10n, contactAsync),
          lines: [
            if (contact?.receiverName case final n?) l10n.recoveryReceiver(n),
            ?contact?.entranceNote,
            if (origin != null)
              l10n.recoveryOrigin(
                [
                  placementText(l10n, origin.placement),
                  ?origin.detail,
                ].join(' · '),
              ),
            if (calls > 0) l10n.recoveryCalls(calls),
          ],
          // 회수지 전화(고객 또는 받는 분). 걸면 연락 기록이 남는다(받기 전 실패 등록에 쓴다).
          linkKey: const ValueKey('call-recovery'),
          linkText: l10n.recoveryCall,
          onLink: contact == null
              ? null
              : () => callCustomerAndRecord(
                  context,
                  ref,
                  _id,
                  contact.receiverPhone,
                ),
          routeKey: const ValueKey('route-recovery'),
          onRoute: collect ? onRouteRecovery : null,
        ),
        const Divider(indent: 16, endIndent: 16, height: 1),
      ],
      TripSection(
        icon: Icons.inventory_2_outlined,
        title: l10n.recoveryItems,
        children: [
          if (d.returnLines.isEmpty)
            Text(
              l10n.recoveryItemsUnknown,
              style: const TextStyle(fontSize: 15, color: RiderColors.sub),
            )
          else
            for (final (i, line) in d.returnLines.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  l10n.recoveryItemLine(
                    line.name ?? l10n.recoveryItemUnnamed(i + 1),
                    line.qty,
                  ),
                  key: ValueKey('recovery-item-$i'),
                  style: const TextStyle(fontSize: 15),
                ),
              ),
        ],
      ),
      // 받기 전: 받은 상품 사진을 올려야 "회수했어요"를 누를 수 있다(QR 없음 — 사진이 증빙).
      if (d.state == ExecutionState.assigned && !d.directReturn)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.recoveryPhotoTitle,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              EvidencePhotoBox(deliveryId: _id),
            ],
          ),
        ),
      const SectionGap(),
      PlaceSection(
        key: const ValueKey('return-place'),
        label: l10n.returnPlaceLabel,
        title: storeName,
        lines: [?store?.address],
        linkKey: const ValueKey('call-store'),
        // 지점 전화가 등록 안 됐으면 버튼을 숨긴다(백엔드 회신 2026-11-17).
        linkText: (d.mfcPhone ?? store?.phone) == null ? null : l10n.callStore,
        onLink: () =>
            _call(d.mfcPhone ?? store?.phone, l10n.storePhoneUnavailable),
        routeKey: const ValueKey('route-store'),
        onRoute: store == null
            ? null
            : () => _navigate(name: storeName, to: store.point),
      ),
    ];
  }

  /// MFC 반납: 직원 화면의 인증번호 4자리를 받아 보낸다(execution 0.27.0 — 맞는지는 서버가 판정, 배송 끝 — 수행료).
  Future<void> _returnToStore() async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const _ReturnCodeDialog(),
    );
    if (code == null || !mounted) return;
    await ref
        .read(deliveryFlowProvider(_id).notifier)
        .returnToStore(code: code);
  }

  @override
  Widget build(BuildContext context) {
    final provider = deliveryProvider(_id);
    // 전달 불가 대기 중에는 운영자 결정을 확인하고, 반려되면(원래 단계로) 알린다.
    ref.listen(provider.select((a) => a.value?.state), (prev, next) {
      if (prev == ExecutionState.failureReported &&
          next == ExecutionState.failed) {
        showRiderToast(
          context,
          AppLocalizations.of(context).failureConfirmedTitle,
        );
      }
      if (prev == ExecutionState.failureReported &&
          (next == ExecutionState.pickedUp ||
              next == ExecutionState.arrivedAtCustomer ||
              // 반품 회수는 받기 전으로 돌아간다.
              next == ExecutionState.assigned)) {
        showRiderToast(context, AppLocalizations.of(context).failureRejected);
      }
    });
    // 같은 가게에서 함께 픽업했으면 방문 순서가 앞인 고객부터(사용자 2026-11-23 "1번째 고객 - 2번째 고객").
    // 이 배송이 픽업으로 넘어갔는데 먼저 갈 고객이 다른 배송이면 그 화면으로 옮긴다.
    // 완료 카드는 라이더가 닫을 때까지 둔다(목록을 다시 읽어도 사라지지 않게).
    ref.listen(provider.select((a) => a.value?.state), (prev, next) {
      if (next == ExecutionState.completed ||
          next == ExecutionState.returnedToStore) {
        ref.read(finishingDeliveriesProvider.notifier).add(_id);
      }
    });
    ref.listen(provider.select((a) => a.value?.state), (prev, next) {
      if (prev == ExecutionState.arrivedAtStore &&
          next == ExecutionState.pickedUp) {
        unawaited(_goFirstStop());
      }
    });
    // 확정 뒤 반납 배송이 생기면(같은 라이더, 몇 초 뒤) 그 회수 화면으로 넘어간다.
    ref.listen(provider.select((a) => a.value?.returnDeliveryId), (prev, next) {
      if (prev == null && next != null) unawaited(_openReturn(next));
    });
    // 결정 대기·반납 배송 준비 중에는 몇 초마다 다시 읽는다.
    _watchFailure(switch (ref.watch(provider).value) {
      final v? =>
        v.state == ExecutionState.failureReported ||
            (v.state == ExecutionState.failed &&
                v.failureConfirmed &&
                v.goodsWithRider == true &&
                v.returnDeliveryId == null),
      null => false,
    });
    // 서버가 거절한 수행 명령은 코드 대신 알기 쉬운 말로 한 번 알리고 목록에서 지운다.
    ref.listen(deliveryQueueProvider(_id), (_, next) {
      final rejected = (next.value ?? const <QueueItem>[]).where(
        (q) => q.state == QueueItemState.rejected,
      );
      if (rejected.isEmpty) return;
      final l10n = AppLocalizations.of(context);
      final code = rejected.last.rejectCode;
      // 반납 인증번호가 틀렸으면 서버가 알려 준 남은 횟수와 함께.
      final left = code == ReturnHandoverCode.mismatch
          ? ref.read(returnAttemptsProvider).left(_id)
          : null;
      showRiderToast(
        context,
        left == null
            ? commandRejectText(l10n, code)
            : l10n.rejReturnCodeLeft(left),
        aboveActions: true,
      );
      unawaited(
        ref.read(riderQueueProvider).clearSettled().then((_) {
          if (mounted) ref.invalidate(deliveryQueueProvider(_id));
        }),
      );
    });
    if (widget.embedded) {
      // 홈 안: 준비되면 시트, 그 전·실패는 아래 작은 판에(지도를 가리지 않게).
      final state = ref.watch(provider);
      if (state case AsyncData(:final value)) return _ready(context, value);
      final l10n = AppLocalizations.of(context);
      return Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          color: Colors.white,
          elevation: 8,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              // 조회 실패를 빈 화면으로 두지 않는다.
              child: state is AsyncError
                  ? RiderLoadError(
                      key: const ValueKey('delivery-load-failed'),
                      compact: true,
                      title: l10n.deliveryLoadFailed,
                      onRetry: () => ref.invalidate(provider),
                    )
                  : const LinearProgressIndicator(),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.white,
      body: UiStateView<DeliveryView>(
        state: uiStateOf(_autoRetry(ref.watch(provider))),
        onRetry: () {
          _loadRetries = 0;
          ref.invalidate(provider);
        },
        ready: _ready,
      ),
    );
  }

  Widget _ready(BuildContext context, DeliveryView d) {
    final l10n = AppLocalizations.of(context);
    // 이미 끝난 배송으로 열렸어도(다시 그려짐) 완료 카드를 닫을 때까지 둔다.
    if ((d.state == ExecutionState.completed ||
            d.state == ExecutionState.returnedToStore) &&
        !ref.read(finishingDeliveriesProvider).contains(_id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(finishingDeliveriesProvider.notifier).add(_id);
      });
    }
    // 같은 가게에서 함께 픽업할 내 배송(자기 포함, 방문 순서대로).
    final group = pickupGroup(
      d,
      ref.watch(myActiveDeliveriesProvider).value,
      ref.watch(bundleStopsProvider),
    );
    // 함께 보내는 배송의 명령·상태를 이 화면이 떠 있는 동안 살려 둔다.
    for (final g in group) {
      if (g.deliveryId == _id) continue;
      ref
        ..watch(deliveryProvider(g.deliveryId))
        ..watch(deliveryFlowProvider(g.deliveryId))
        ..watch(deliveryQueueProvider(g.deliveryId));
    }
    final flow = ref.watch(deliveryFlowProvider(_id));
    final ctl = ref.read(deliveryFlowProvider(_id).notifier);
    final queue = ref.watch(deliveryQueueProvider(_id)).value ?? const [];
    final help = ref.watch(helpFlowProvider(_id));
    final trip = ref.watch(tripInfoProvider(_id)).value;
    // 교환(ADR-0087, 배차 0.20.0): 재발송 = 새 상품만 건넴, 교환 회수 배송 = 기존 상품 회수 — 재발송·반품 회수 배송만 배차 조회로
    // 묻는다. 못 읽으면 표시만 빠진다.
    final notes = d.mayBeExchange
        ? ref.watch(dispatchNotesProvider(_id)).value
        : null;
    final exchange = notes?.exchange;
    // 회수 배송(반품·오배송 회수 한 벌): 회수지에서 받음(사진) → MFC 반납. 일반 단계는 쓰지 않는다.
    final rec = d.recovery;
    final isRec = rec != null;
    // 전달 실패 반납은 받음이 없다 — 배정부터 MFC 로(회수지·연락처도 없다).
    final recCollect =
        isRec &&
        !d.directReturn &&
        (d.state == ExecutionState.assigned ||
            d.state == ExecutionState.failureReported);
    final recReturning =
        isRec &&
        (d.state == ExecutionState.returnPickedUp ||
            (d.directReturn && d.state == ExecutionState.assigned));
    final contactAsync = isRec && !d.directReturn
        ? ref.watch(recoveryContactProvider(_id))
        : null;
    final contact = contactAsync?.value;
    final GeoPoint? recoveryPoint = switch (contact) {
      RecoveryContactView(:final lat?, :final lng?) => (lat: lat, lng: lng),
      _ => null,
    };
    final dropStage =
        !isRec &&
        (d.state == ExecutionState.pickedUp ||
            d.state == ExecutionState.arrivedAtCustomer ||
            d.state == ExecutionState.failureReported);
    // 전달지는 픽업 뒤에만 열린다(그 전에는 부르지 않는다).
    final dropAsync = dropStage ? ref.watch(dropInfoProvider(_id)) : null;
    final drop = dropAsync?.value;
    if (!_hydrated) {
      _hydrated = true;
      Future.microtask(() => ctl.hydrate(d));
    }
    final busy = queue.any((q) => q.isOpen);
    final pickupStage = !isRec && isPickupStage(d.state);
    final store = trip?.store ?? mfcById(d.mfcId);
    final storeName = store == null
        ? storeText(l10n, d.mfcId)
        : l10n.storeLabel(shortStoreName(store.name));
    final dropPoint = switch (drop) {
      DropInfo(:final lat?, :final lng?) => (lat: lat, lng: lng),
      _ => trip?.drop,
    };
    // 핀 위 예정시간: 픽업 전에는 픽업·전달 예정, 픽업 뒤에는 전달 예정만(레퍼런스 image 11).
    final route = store == null
        ? null
        : isRec
        // 회수: 회수지(받기 전) → MFC(받은 뒤). 회수지 좌표가 없으면 MFC 만.
        ? (recoveryPoint == null
              ? MapRoute(pickup: store.point)
              : MapRoute(
                  pickup: recoveryPoint,
                  drop: store.point,
                  toDrop: recReturning,
                ))
        : MapRoute(
            pickup: store.point,
            drop: dropPoint,
            pickupTime: switch (trip?.pickupDueAt) {
              final at? when pickupStage => clockText(at),
              _ => null,
            },
            dropTime: switch (trip?.dropDueAt) {
              final at? when pickupStage || dropStage => clockText(at),
              _ => null,
            },
            // 직선: 내 위치 → 픽업지(픽업 전), 내 위치 → 전달지(픽업 뒤).
            toDrop: dropStage,
          );
    final address =
        drop?.roadAddress ??
        switch (dropAsync) {
          AsyncError(:final error)
              when error is DropInfoUnavailableFailure &&
                  error.reason == DropInfoUnavailable.notFound =>
            l10n.dropInfoNotFound,
          AsyncError() => l10n.dropInfoUnavailable,
          // 전달 단계가 아니면(완료·취소 등) 전달지를 부르지 않는다 — 읽는 중이 아니니 "확인 중"으로 두지 않고
          // 도착 지역(제안 때 받은 값)이나 "상세 주소는 전달 중에만 보여요"(2026-11-21 S23: 완료 뒤 주소가 "확인 중"으로 남음).
          null => trip?.dropLabel ?? l10n.dropAddressClosed,
          _ => l10n.statLoading,
        };
    final gone =
        d.state == ExecutionState.unassigned ||
        d.state == ExecutionState.cancelled;
    final tint = stageColor(d.state);

    // 기본 화면(접힌 시트) — 사용자 2026-11-25 레퍼런스 캡처와 같게: 회색바 · [상태 표시 ··· 가게/고객 전화] ·
    // 큰 굵은 장소 · (픽업이면 가게 주소) · 테두리 버튼 두 개(도움요청 | 길찾기). 남은 시간은 지도 핀 위에 있다.
    final packed = pickupStage && d.packageIds.isNotEmpty;
    final String? callPhone = isRec
        ? null
        : pickupStage
        ? (d.mfcPhone ?? store?.phone)
        : drop?.receiverPhone;
    final peek = Column(
      key: _peekKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 회색바: 누르면 펼치기/접기, 끌어 올리면 펼치기(끌기는 시트가 받는다).
        GestureDetector(
          key: const ValueKey('sheet-handle'),
          behavior: HitTestBehavior.opaque,
          onTap: _toggleSheet,
          child: Padding(
            padding: const EdgeInsets.only(top: 9, bottom: 17.4),
            child: Center(
              child: Container(
                width: 38.4,
                height: 3.3,
                decoration: BoxDecoration(
                  color: RiderColors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
        // 헤더의 빈 곳을 눌러도 펼치기/접기.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleSheet,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15.5, 0, 15.5, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 31.4,
                  child: Row(
                    children: [
                      if (packed) ...[
                        _StateTag(
                          key: const ValueKey('packed-tag'),
                          text: l10n.packedTag,
                        ),
                        const Spacer(),
                      ] else
                        Expanded(
                          child: Text(
                            isRec
                                ? (recReturning
                                      ? l10n.recGoReturn
                                      : recoveryStageText(l10n, d.state))
                                : executionText(l10n, d.state),
                            key: const ValueKey('execution-state'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.9,
                              fontWeight: FontWeight.w700,
                              // 전달 단계 파랑은 레퍼런스에서 잰 글자색(지도 핀 파랑보다 짙다).
                              color: tint == RiderColors.drop
                                  ? sheetBlue
                                  : tint,
                            ),
                          ),
                        ),
                      if (rec != null) ...[
                        const SizedBox(width: 6),
                        // 교환 회수 배송이면 "반품 회수" 대신 "교환 — 기존 상품 회수"
                        _StateTag(
                          key: ValueKey(
                            exchange != null
                                ? 'exchange-tag'
                                : 'recovery-purpose',
                          ),
                          text: exchange != null
                              ? exchangeTagText(l10n, exchange)
                              : recoveryPurposeText(l10n, rec),
                          color: RiderColors.danger,
                        ),
                      ] else if (exchange != null) ...[
                        const SizedBox(width: 6),
                        _StateTag(
                          key: const ValueKey('exchange-tag'),
                          text: exchangeTagText(l10n, exchange),
                          color: RiderColors.danger,
                        ),
                      ],
                      if (callPhone != null || (pickupStage && !isRec))
                        _CallPill(
                          key: ValueKey(
                            pickupStage ? 'call-store' : 'call-customer',
                          ),
                          label: pickupStage
                              ? l10n.callStoreShort
                              : l10n.callCustomerShort,
                          onTap: () => pickupStage
                              ? _call(callPhone, l10n.storePhoneUnavailable)
                              : callCustomerAndRecord(
                                  context,
                                  ref,
                                  _id,
                                  callPhone!,
                                ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10.4),
                Text(
                  isRec
                      ? (recReturning ||
                                d.state == ExecutionState.returnedToStore
                            ? storeName
                            : _recoveryPlaceTitle(l10n, contactAsync))
                      : pickupStage
                      ? storeName
                      : [
                          address,
                          if (drop != null && drop.detailAddress.isNotEmpty)
                            drop.detailAddress,
                        ].join(' '),
                  key: const ValueKey('place-title'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    // 가게 이름·전달 주소 모두 22.5(레퍼런스 잉크 높이·폭 비율로 잰 값, 2026-11-25)
                    fontSize: 22.5,
                    height: 1.34,
                    fontWeight: FontWeight.w700,
                    color: RiderColors.ink,
                  ),
                ),
                if (pickupStage && store != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 11.4),
                    child: Text(
                      store.address,
                      key: const ValueKey('store-address'),
                      style: const TextStyle(
                        fontSize: 16.5,
                        height: 1.31,
                        fontWeight: FontWeight.w700,
                        color: RiderColors.ink,
                      ),
                    ),
                  ),
                if (busy)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      queue.any((q) => q.state == QueueItemState.checking)
                          ? l10n.doNotRepeat
                          : l10n.sendingNow,
                      key: const ValueKey('sending'),
                      style: const TextStyle(
                        fontSize: 13,
                        color: RiderColors.sub,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        _SplitActions(
          onHelp: help.sending || gone ? null : () => _openHelp(d),
          onNavigate: () => isRec
              ? (recReturning
                    ? _navigate(name: storeName, to: store?.point)
                    : _navigate(name: l10n.recoveryNaviName, to: recoveryPoint))
              : pickupStage
              ? _navigate(name: storeName, to: store?.point)
              : _navigate(name: l10n.naviDropName, to: dropPoint),
        ),
      ],
    );

    // 펼친 시트(레퍼런스 image 15·17): 회색 띠 아래 배달 정보.
    final details = <Widget>[
      Container(height: 10, color: sheetBandColor),
      // 보낸 도움요청 진행상황 — 누르면 지원센터(보낸 요청·상담원 대화)로 다시 들어간다.
      if (help.last case final last?)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          // 회색이면 묻혀서 연보라 바탕 + 보라 테두리(사용자 2026-11-19 "연보라색이나 연주황색으로").
          child: Material(
            key: const ValueKey('help-status-box'),
            color: RiderColors.primaryMist,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(
                color: RiderColors.primary.withValues(alpha: 0.35),
              ),
            ),
            child: InkWell(
              key: const ValueKey('help-status'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => _openHelp(d),
              // 상태 한 줄만 크게("지원센터에 접수했어요"), 종류·건수는 대화 화면에서 —
              // 두 줄로 내려가지 않게(사용자 2026-11-19). 대화 보기는 큰 버튼 모양.
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.support_agent,
                      size: 24,
                      color: RiderColors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          helpStateLook(l10n, last.state).$1,
                          key: const ValueKey('help-status-text'),
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      key: const ValueKey('help-status-open'),
                      padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
                      decoration: BoxDecoration(
                        color: RiderColors.primary,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            l10n.supportOpenThread,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right,
                            size: 22,
                            color: Colors.white,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      // 전달 단계: "'여기에 두었어요' 알리기" → 촬영하기 창 → 올리면 닫힘 → 전달완료(image 17).
      if (d.state == ExecutionState.pickedUp ||
          d.state == ExecutionState.arrivedAtCustomer)
        Padding(
          padding: const EdgeInsets.fromLTRB(15.5, 18.8, 15.5, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RiderOutlineButton(
                key: const ValueKey('photo'),
                accent: true,
                large: true,
                height: 50.1,
                icon: Icons.photo_camera_outlined,
                label: flow.photoRef == null
                    ? l10n.takePhoto
                    : l10n.photoUploaded,
                onPressed: () => context.push('/deliveries/$_id/photo'),
              ),
              if (flow.uploadFailed)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    l10n.uploadFailed,
                    key: const ValueKey('upload-failed'),
                    style: const TextStyle(
                      fontSize: 13,
                      color: RiderColors.danger,
                    ),
                  ),
                ),
            ],
          ),
        ),
      if (isRec)
        ..._recoveryDetails(
          l10n,
          d,
          contactAsync,
          collect: recCollect,
          storeName: storeName,
          store: store,
          onRouteRecovery: () =>
              _navigate(name: l10n.recoveryNaviName, to: recoveryPoint),
        ),
      // 전달 단계: 고객 요청사항(파란 굵은 글씨) + 공동현관 칸(회색) — 사용자 2026-11-25 레퍼런스.
      if (dropStage)
        RequestBlock(
          key: const ValueKey('customer-request'),
          icon: Icons.person_outline,
          label: l10n.customerRequestLabel,
          text: drop?.deliveryNote ?? trip?.deliveryRequest,
          boxLabel: switch (drop?.entranceMethod) {
            EntranceMethod.free => l10n.entranceFree,
            EntranceMethod.password => l10n.entrancePassword,
            EntranceMethod.call => l10n.entranceCall,
            EntranceMethod.other => l10n.entranceOther,
            null => null,
          },
          boxValue: drop?.entranceNote,
          footer: flow.contacts.isEmpty
              ? null
              : l10n.contactCount(flow.contacts.length),
        ),
      // 교환(단계와 상관없이 — 픽업 전에도 미리 본다): 재발송은 건넬 새 상품·재배달 요청사항, 교환 회수 배송은 회수 요청사항
      // (받을 품목은 위 회수 칸이 이미 보인다).
      if (exchange != null)
        ExchangeNotice(exchange: exchange, showItems: !exchange.pickup)
      // 반품 회수: 고객이 쓴 회수 요청사항(배차 0.21.0). 교환이면 위 안내에 이미 있다.
      else if (notes?.pickupNote case final note?)
        PickupNoteNotice(note: note),
      if (!isRec) ...[
        // 위 회색 띠 바로 밑이면(픽업 단계) 띠를 겹쳐 두껍게 하지 않는다.
        if (dropStage || help.last != null)
          Container(height: 10, color: sheetBandColor),
        OrderInfoSection(
          trip: trip,
          orderId: d.orderId,
          mfcId: d.mfcId,
          packageCount: d.packageIds.length,
        ),
      ],
      // 픽업 단계: 가게 요청사항(주문정보 아래).
      if (pickupStage)
        RequestBlock(
          key: const ValueKey('store-request'),
          icon: Icons.storefront_outlined,
          label: l10n.storeRequestLabel,
          text: trip?.storeRequest,
        ),
      if (dropStage)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Text(
            l10n.locationShared,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: RiderColors.hint),
          ),
        ),
    ];

    // 진행 버튼(가게 도착·픽업·전달 완료). 레퍼런스처럼 시트를 펼쳤을 때 아래에 뜬다.
    final Widget? action = switch (d.state) {
      // 회수: 사진을 올린 뒤 "회수했어요" → MFC 에서 "반납했어요".
      // 전달 실패 반납: 받음 없이 바로 MFC 반납.
      ExecutionState.assigned when isRec && d.directReturn => RiderButton(
        key: const ValueKey('return-store'),
        label: l10n.returnStoreButton,
        onPressed: busy ? null : _returnToStore,
      ),
      ExecutionState.assigned when isRec => RiderButton(
        key: const ValueKey('return-pickup'),
        label: l10n.returnPickupButton,
        onPressed: flow.photoRef != null && !busy ? ctl.returnPickup : null,
      ),
      ExecutionState.returnPickedUp => RiderButton(
        key: const ValueKey('return-store'),
        label: l10n.returnStoreButton,
        onPressed: busy ? null : _returnToStore,
      ),
      // 같은 가게 배송이 여럿이면 한 번에 가게 도착·픽업.
      ExecutionState.assigned => RiderButton(
        key: const ValueKey('arrive-store'),
        label: group.length > 1
            ? l10n.arriveStoreGroup(group.length)
            : l10n.arriveStore,
        onPressed: busy
            ? null
            : group.length > 1
            ? () => _arriveAll(group)
            : ctl.arriveAtStore,
      ),
      ExecutionState.arrivedAtStore => RiderButton(
        key: const ValueKey('qr-pickup'),
        icon: Icons.qr_code_scanner,
        label: group.length > 1
            ? l10n.qrPickupGroup(group.length)
            : l10n.qrPickup,
        onPressed: () {
          // 가게 도착이 아직 안 간 같은 가게 배송이 있으면 먼저 보낸다(픽업을 함께 하려면 도착이 먼저다).
          if (group.any((g) => g.state == ExecutionState.assigned)) {
            unawaited(_arriveAll(group));
          }
          final others = [
            for (final g in group)
              if (g.deliveryId != _id) g.deliveryId,
          ];
          context.push(
            others.isEmpty
                ? '/deliveries/$_id/qr'
                : '/deliveries/$_id/qr?with=${others.join(',')}',
          );
        },
      ),
      // 고객 도착은 따로 누르지 않는다(촬영 창이 대신 보낸다).
      // 사진 올리기에 성공한 뒤에만 전달완료 → "어떻게 전달하셨나요?" 창.
      ExecutionState.pickedUp ||
      ExecutionState.arrivedAtCustomer => RiderButton(
        key: const ValueKey('complete'),
        label: l10n.completeDelivery,
        onPressed: flow.photoRef != null && !busy ? _complete : null,
      ),
      // 전달 불가를 알린 뒤: 운영자 확인 대기 + 지원센터 대화(보낸 요청이 있으면 그 대화로).
      ExecutionState.failureReported => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 접수됐다는 것을 분명히(배송이 FAILURE_REPORTED = 서버가 신고를 받았다, 사용자 지적 2026-11-17).
          Row(
            key: const ValueKey('failure-waiting'),
            children: [
              const Icon(
                Icons.check_circle,
                color: RiderColors.danger,
                size: 22,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.failureReceived,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      l10n.failureWaiting,
                      style: const TextStyle(
                        fontSize: 13,
                        color: RiderColors.sub,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // 이 칸이 아래 도움요청·길찾기 줄을 덮으므로 여기에 같은 길을 둔다.
          Row(
            children: [
              Expanded(
                child: RiderOutlineButton(
                  key: const ValueKey('failure-talk'),
                  height: 48,
                  icon: Icons.support_agent,
                  label: l10n.failureTalk,
                  onPressed: () {
                    final thread =
                        d.failureHelpRequestId ?? help.last?.key.value;
                    if (thread == null) {
                      _openHelp(d);
                    } else {
                      context.push('/deliveries/$_id/support/$thread');
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: RiderOutlineButton(
                  key: const ValueKey('failure-help'),
                  height: 48,
                  icon: Icons.notifications_active_outlined,
                  label: l10n.helpRequest,
                  onPressed: () => _openHelp(d),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 고객에게 연락이 와서 전달할 수 있게 됐을 때.
          RiderButton(
            key: const ValueKey('failure-resume'),
            icon: Icons.phone_callback_outlined,
            label: l10n.failureResume,
            onPressed: _resuming ? null : () => _askResume(d),
          ),
        ],
      ),
      ExecutionState.completed => null,
      // 지원센터가 전달 불가를 확정했다: 상품이 라이더에게 있으면 반납 배송(같은 라이더, 몇 초 뒤),
      // 매장에 있으면 할 일 없이 끝.
      ExecutionState.failed when d.failureConfirmed => Column(
        key: const ValueKey('failure-confirmed'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.failureConfirmedTitle,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(switch ((d.goodsWithRider, d.returnDeliveryId)) {
            (_, final rid?)
                when rid == _returnElsewhere || d.returnByOtherRider =>
              l10n.returnByOtherRider,
            (_, _?) => l10n.failureConfirmedReturn,
            (true, null) => l10n.failureConfirmedPreparing,
            _ => l10n.failureConfirmedStore,
          }, style: const TextStyle(fontSize: 14, color: RiderColors.sub)),
          const SizedBox(height: 10),
          if (d.returnDeliveryId case final rid?
              when rid != _returnElsewhere && !d.returnByOtherRider)
            RiderButton(
              key: const ValueKey('go-return'),
              label: l10n.goReturn,
              onPressed: _openingReturn
                  ? null
                  : () => unawaited(_openReturn(rid)),
            )
          else if (d.returnDeliveryId != null)
            // 다른 라이더 반납 — 지원센터 대화로 확인할 수 있게
            RiderButton(
              key: const ValueKey('return-elsewhere-help'),
              label: l10n.supportOpenThread,
              onPressed: () => _openHelp(d),
            )
          else if (d.goodsWithRider == true)
            const LinearProgressIndicator()
          else
            RiderButton(
              key: const ValueKey('gone-ok'),
              label: l10n.ok,
              onPressed: _finish,
            ),
        ],
      ),
      _ when gone => RiderButton(
        key: const ValueKey('gone-ok'),
        label: l10n.ok,
        onPressed: _finish,
      ),
      _ => Text(l10n.contactSupport),
    };
    // 취소·전달 불가처럼 할 일이 정해진 상태는 접혀 있어도 보인다.
    final actionAlways =
        gone ||
        d.state == ExecutionState.failureReported ||
        d.state == ExecutionState.failed;

    // 접힌 높이는 기본 화면 내용(_peekKey)을 잰 값으로 맞춘다.
    WidgetsBinding.instance.addPostFrameCallback((_) => _measurePeek());

    final stack = Stack(
      fit: StackFit.expand,
      children: [
        if (!widget.embedded) ...[
          // 시트를 끄는 동안 지도를 다시 그리지 않게 따로 둔다.
          Positioned.fill(
            child: RepaintBoundary(child: RiderMap(route: route)),
          ),
          Positioned(
            top: 0,
            left: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: MapCircleButton(
                  key: const ValueKey('back'),
                  icon: Icons.arrow_back,
                  onTap: _back,
                ),
              ),
            ),
          ),
        ],
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, box) {
              _bodyHeight = box.maxHeight;
              final peekSize = _peekSize;
              final top = MediaQuery.paddingOf(context).top + _topRowReserve;
              _sheetFull = box.maxHeight <= 0
                  ? _sheetFullMax
                  : ((box.maxHeight - top) / box.maxHeight)
                        .clamp(
                          math.min(peekSize + 0.05, _sheetFullMax),
                          _sheetFullMax,
                        )
                        .toDouble();
              return DraggableScrollableSheet(
                key: const ValueKey('delivery-sheet'),
                controller: _sheet,
                initialChildSize: peekSize,
                minChildSize: peekSize,
                maxChildSize: _sheetFull,
                // 끌어 올린 만큼 머문다(되돌아가지 않게 — 사용자 요청 2026-11-17).
                snap: false,
                builder: (context, scroll) => Material(
                  color: Colors.white,
                  elevation: 10,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(14),
                  ),
                  clipBehavior: Clip.antiAlias,
                  // 손을 떼면 그 속도에 따라 조금 더 가다 부드럽게 멈춘다(_sheetPointerUp).
                  child: Listener(
                    onPointerDown: _sheetPointerDown,
                    onPointerMove: _sheetPointerMove,
                    onPointerUp: _sheetPointerUp,
                    onPointerCancel: (_) {
                      _downSize = null;
                      _fingerSpeed = null;
                    },
                    // 2026-11-24 사용자 "여기가 고정되게 해줘"(손잡이·예정·장소·도움요청|길찾기) — 기본 화면은 시트 맨 위에
                    // 고정하고, 그 아래 배달 정보만 넘어간다. 고정 칸은 위에 겹쳐 두고 배달 정보는 그 높이만큼 띄워 시작한다
                    // (세로로 쌓으면 높이를 다시 맞추는 사이 넘쳤다). 고정 칸을 끌어도 시트가 움직인다(놓을 때는 위 Listener 가 이어 감).
                    child: Stack(
                      children: [
                        Positioned.fill(
                          // 안쪽 목록 끝에서 늘어나는(stretch) 효과가 시트 끌기와 겹쳐 덜컹거리지 않게 끈다.
                          child: SingleChildScrollView(
                            controller: scroll,
                            physics: const ClampingScrollPhysics(),
                            padding: EdgeInsets.only(top: _peekPx),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ...details,
                                // 아래에 뜨는 진행 버튼이 마지막 내용을 가리지 않게.
                                const SizedBox(height: 110),
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: GestureDetector(
                            key: const ValueKey('sheet-fixed-top'),
                            behavior: HitTestBehavior.translucent,
                            onVerticalDragUpdate: (e) {
                              if (!_sheet.isAttached || _bodyHeight <= 0) {
                                return;
                              }
                              _sheet.jumpTo(
                                (_sheet.size - e.delta.dy / _bodyHeight)
                                    .clamp(_peekSize, _sheetFull)
                                    .toDouble(),
                              );
                            },
                            // 흰 바탕(아래 내용이 비치지 않게). 레퍼런스처럼 경계선은 없다.
                            child: ColoredBox(color: Colors.white, child: peek),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (action != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            // 진행 버튼은 시트를 올리면 아래에서 미끄러져 올라온다(전에는 툭 나타났다 사라졌다).
            child: ValueListenableBuilder<bool>(
              valueListenable: _sheetRaised,
              builder: (context, raised, child) {
                final show = raised || actionAlways;
                // 숨은 동안은 누를 수도, 화면 읽기에 잡히지도 않는다.
                return IgnorePointer(
                  ignoring: !show,
                  child: ExcludeSemantics(
                    excluding: !show,
                    child: AnimatedSlide(
                      offset: show ? Offset.zero : const Offset(0, 1),
                      duration: _sheetAnim,
                      curve: Curves.easeOutCubic,
                      child: child,
                    ),
                  ),
                );
              },
              // 레퍼런스처럼 흰 판 없이 내용 위에 떠 있는 큰 버튼(높이 62.3, 글자 24, 좌우 15,
              // 화면 아래에서 32.5 — 아래 시스템 막대가 더 높으면 그 위).
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.only(bottom: 32.5),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                  child: RiderButtonSize(
                    height: 62.3,
                    fontSize: 24,
                    child: action,
                  ),
                ),
              ),
            ),
          ),
        if (d.state == ExecutionState.completed ||
            d.state == ExecutionState.returnedToStore)
          Positioned.fill(
            child: _DoneOverlay(
              deliveryId: _id,
              onClose: _finish,
              label: isRec ? l10n.returnDoneBanner : null,
            ),
          ),
      ],
    );
    if (widget.embedded) return stack;
    return Scaffold(backgroundColor: Colors.white, body: stack);
  }
}

/// 사용자 2026-11-25 레퍼런스: 시트 위 두 칸 테두리 버튼 — 도움요청 | 길찾기(높이 45, 사이 10).
class _SplitActions extends StatelessWidget {
  const _SplitActions({required this.onHelp, required this.onNavigate});

  final VoidCallback? onHelp;
  final VoidCallback? onNavigate;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(15.5, 15, 15.5, 18.7),
      child: Row(
        children: [
          Expanded(
            child: _BoxAction(
              key: const ValueKey('help'),
              icon: Icons.sms_outlined,
              iconSize: 21,
              label: l10n.helpRequest,
              onTap: onHelp,
            ),
          ),
          const SizedBox(width: 8.4),
          Expanded(
            child: _BoxAction(
              key: const ValueKey('navigate'),
              icon: Icons.map_outlined,
              iconSize: 22,
              label: l10n.navigate,
              onTap: onNavigate,
            ),
          ),
        ],
      ),
    );
  }
}

class _BoxAction extends StatelessWidget {
  const _BoxAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconSize = 21,
  });

  final IconData icon;
  final double iconSize;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null ? RiderColors.disabled : RiderColors.ink;
    const radius = BorderRadius.all(Radius.circular(4));
    return Material(
      color: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: Color(0xFFDDDDDD)),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: SizedBox(
          height: 46.4,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon == Icons.sms_outlined)
                _ChatDotsIcon(size: iconSize, color: color)
              else if (icon == Icons.map_outlined)
                _MapPinIcon(size: iconSize, color: color)
              else
                Icon(icon, size: iconSize, color: color),
              const SizedBox(width: 4.5),
              Text(label, style: TextStyle(fontSize: 14, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 도움요청 그림 — 레퍼런스처럼 둥근 말풍선 안 점 세 개.
class _ChatDotsIcon extends StatelessWidget {
  const _ChatDotsIcon({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        CustomPaint(
          size: Size.square(size),
          painter: _RoundBubblePainter(color),
        ),
        Padding(
          padding: EdgeInsets.only(bottom: size * 0.06, left: size * 0.04),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++)
                Container(
                  width: size * 0.13,
                  height: size * 0.13,
                  margin: EdgeInsets.symmetric(horizontal: size * 0.04),
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// 둥근 말풍선(왼쪽 아래 꼬리) 테두리.
class _RoundBubblePainter extends CustomPainter {
  _RoundBubblePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.085
      ..strokeJoin = StrokeJoin.round;
    final c = Offset(w * 0.52, w * 0.47);
    final r = w * 0.4;
    final path = Path()
      ..addArc(Rect.fromCircle(center: c, radius: r), 2.25, 5.6)
      ..lineTo(w * 0.12, w * 0.9)
      ..close();
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(covariant _RoundBubblePainter old) => old.color != color;
}

/// 길찾기 그림 — 레퍼런스처럼 접힌 지도 오른쪽 위에 작은 핀.
class _MapPinIcon extends StatelessWidget {
  const _MapPinIcon({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size * 1.1,
    height: size,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(Icons.map_outlined, size: size, color: color),
        Positioned(
          right: -size * 0.12,
          top: -size * 0.08,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.location_on_outlined,
              size: size * 0.55,
              color: color,
            ),
          ),
        ),
      ],
    ),
  );
}

/// 상태 꼬리표(포장완료 — 연주황 바탕 주황 굵은 글자, 회수 목적은 빨강).
class _StateTag extends StatelessWidget {
  const _StateTag({
    super.key,
    required this.text,
    this.color = const Color(0xFFE67C0C),
  });

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3.5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12.4,
        fontWeight: FontWeight.w700,
        color: color,
      ),
    ),
  );
}

/// 오른쪽 위 둥근 전화 단추(가게 전화·고객 전화).
class _CallPill extends StatelessWidget {
  const _CallPill({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: const StadiumBorder(side: BorderSide(color: Color(0xFFDDDDDD))),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6.2, 10.5, 6.2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.call_outlined, size: 16.5, color: RiderColors.ink),
            const SizedBox(width: 3.8),
            Text(
              label,
              style: const TextStyle(fontSize: 14.3, color: RiderColors.ink),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 배달완료 알림(서버가 전달 완료를 확정한 뒤) — 사용자 2026-11-23 레퍼런스 모양: 보라 판(은은한 빛 방울) 위 큰 "배달완료",
/// 판 아래에 걸친 캐릭터 자리(그림 파일을 받기 전까지 흰 원 안 스쿠터 표시), 흰 칸에 배달료와 감사 문구.
/// 배달료는 서버가 산정한 수행료(정산 내역의 이 배송 — 산정 가능한 것)만 보인다. 아직 없으면 줄을 비운다(어림값을 지어내지 않는다).
/// 띄울 때 살짝 튀어 오르며 나타나고, 아무 데나 누르면 닫힌다.
class _DoneOverlay extends ConsumerWidget {
  const _DoneOverlay({
    required this.deliveryId,
    required this.onClose,
    this.label,
  });

  final String deliveryId;
  final VoidCallback onClose;

  /// 회수 배송은 "반납완료".
  final String? label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final fee = switch (ref.watch(settlementsProvider)) {
      AsyncData(:final value) =>
        value.items
            .where((x) => !x.compensation && x.deliveryId == deliveryId)
            .map((x) => x.amount)
            .whereType<int>()
            .firstOrNull,
      _ => null,
    };
    return GestureDetector(
      key: const ValueKey('done-close'),
      behavior: HitTestBehavior.opaque,
      onTap: onClose,
      child: ColoredBox(
        color: Colors.black45,
        child: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutBack,
            builder: (context, v, child) => Opacity(
              opacity: v.clamp(0, 1).toDouble(),
              child: Transform.scale(scale: 0.86 + 0.14 * v, child: child),
            ),
            child: Container(
              key: const ValueKey('delivery-done'),
              margin: const EdgeInsets.symmetric(horizontal: 32),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 24,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 배달완료: 사용자가 만든 캐릭터 그림(보라 판 · "배달완료" · 엄지 든 라이더, assets/images/done_banner.png —
                  // 2026-11-23 사용자가 보낸 화면에서 잘라 넣음). 반납은 글자가 달라 그린 판("반납완료")을 쓴다.
                  if (label == null)
                    Image.asset(
                      'assets/images/done_banner.png',
                      key: const ValueKey('done-banner'),
                      width: double.infinity,
                      fit: BoxFit.fitWidth,
                      filterQuality: FilterQuality.high,
                    )
                  else ...[
                    SizedBox(
                      height: 250,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // 보라 판 — 위는 조금 밝고 아래로 진해지는 빛
                          const Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFF9B6BFF),
                                    RiderColors.primary,
                                    Color(0xFF5A2BD8),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // 은은한 빛 방울(레퍼런스 왼쪽 위 빛 번짐)
                          const _Glow(
                            left: -30,
                            top: -40,
                            size: 150,
                            alpha: 0.28,
                          ),
                          const _Glow(left: 70, top: 30, size: 70, alpha: 0.22),
                          const _Glow(
                            left: 170,
                            top: -20,
                            size: 110,
                            alpha: 0.12,
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            top: 56,
                            child: Text(
                              label ?? l10n.doneBanner,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 58,
                                height: 1,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -1,
                                shadows: [
                                  Shadow(
                                    color: Color(0x33000000),
                                    blurRadius: 12,
                                    offset: Offset(0, 4),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // 캐릭터 자리 — 판 아래 흰 칸에 걸친다
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: -34,
                            child: Center(
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(begin: 0, end: 1),
                                duration: const Duration(milliseconds: 620),
                                curve: Curves.elasticOut,
                                builder: (context, v, child) => Transform.scale(
                                  scale: 0.6 + 0.4 * v,
                                  child: child,
                                ),
                                child: Container(
                                  width: 108,
                                  height: 108,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: const Color(0xFFEDE6FF),
                                      width: 4,
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x33000000),
                                        blurRadius: 14,
                                        offset: Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.delivery_dining_rounded,
                                    size: 64,
                                    color: RiderColors.primary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 48),
                  ],
                  const SizedBox(height: 18),
                  if (fee != null)
                    Text(
                      l10n.doneFee(formatKrw(fee)),
                      key: const ValueKey('done-fee'),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: RiderColors.ink,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 6, 24, 30),
                    child: Text(
                      l10n.deliveryDone,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 17,
                        height: 1.5,
                        color: RiderColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 보라 판 위 흰 빛 방울(가운데가 밝고 바깥으로 사라지는 원).
class _Glow extends StatelessWidget {
  const _Glow({
    required this.left,
    required this.top,
    required this.size,
    required this.alpha,
  });

  final double left;
  final double top;
  final double size;
  final double alpha;

  @override
  Widget build(BuildContext context) => Positioned(
    left: left,
    top: top,
    child: IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              Colors.white.withValues(alpha: alpha),
              Colors.white.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 전달 완료 확인 팝업(레퍼런스): 요청하신 곳에 두었어요 / 고객에게 직접 전달 → 다음.
class _CompleteDialog extends StatefulWidget {
  const _CompleteDialog();

  @override
  State<_CompleteDialog> createState() => _CompleteDialogState();
}

class _CompleteDialogState extends State<_CompleteDialog> {
  CompletionMethod _method = CompletionMethod.contactless;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              icon: const Icon(Icons.close, color: RiderColors.sub),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              l10n.completeAsk,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 19,
                height: 1.4,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: [
                PillOption(
                  key: const ValueKey('method-contactless'),
                  label: l10n.methodContactless,
                  height: 50,
                  showCheck: true,
                  selected: _method == CompletionMethod.contactless,
                  onTap: () =>
                      setState(() => _method = CompletionMethod.contactless),
                ),
                const SizedBox(height: 8),
                PillOption(
                  key: const ValueKey('method-face'),
                  label: l10n.methodFace,
                  height: 50,
                  showCheck: true,
                  selected: _method == CompletionMethod.face,
                  onTap: () => setState(() => _method = CompletionMethod.face),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            height: 60,
            child: FilledButton(
              key: const ValueKey('complete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: RiderColors.primary,
                shape: const RoundedRectangleBorder(),
              ),
              onPressed: () => Navigator.of(context).pop(_method),
              child: Text(
                l10n.next,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// MFC 반납 인증번호 입력(사용자 2026-11-18). 직원 화면에 뜬 번호를 받아 넣는다 — 맞는지는 서버가 판정한다.
/// 틀리면 서버가 남은 횟수를 알려 준다([returnAttemptsProvider]), 5번 틀리면 잠겨 직원이 새 번호를 내야 한다.
class _ReturnCodeDialog extends ConsumerStatefulWidget {
  const _ReturnCodeDialog();

  @override
  ConsumerState<_ReturnCodeDialog> createState() => _ReturnCodeDialogState();
}

class _ReturnCodeDialogState extends ConsumerState<_ReturnCodeDialog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  bool get _complete => _code.text.length == ReturnHandoverCode.length;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final mock = ref.watch(envProvider) == PmartEnv.mock;
    return RiderAlertDialog(
      title: Text(l10n.returnStoreButton),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.returnCodeBody(ReturnHandoverCode.length)),
          const SizedBox(height: 16),
          TextField(
            onTapOutside: dismissKeyboard,
            key: const ValueKey('return-code'),
            controller: _code,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: ReturnHandoverCode.length,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: 12,
            ),
            decoration: InputDecoration(
              labelText: l10n.returnCodeLabel,
              counterText: '',
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (mock) ...[
            const SizedBox(height: 8),
            Text(
              l10n.returnCodeMockHint(ReturnHandoverCode.mockCode),
              style: const TextStyle(fontSize: 13, color: RiderColors.sub),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.wdCancel),
        ),
        TextButton(
          key: const ValueKey('return-store-confirm'),
          onPressed: _complete
              ? () => Navigator.of(context).pop(_code.text)
              : null,
          child: Text(l10n.returnStoreConfirm),
        ),
      ],
    );
  }
}
