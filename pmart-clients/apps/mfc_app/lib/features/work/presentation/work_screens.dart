import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart';

import '../../auth/presentation/workplace.dart';
import '../../unload/presentation/unload_screen.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/field_widgets.dart' show NoticeBox, StepCaption;
import '../../../shared/pda_theme.dart';
import '../../../shared/ui_state_of.dart';
import '../../my_work/presentation/my_work.dart';
import '../../tasks/presentation/task_controllers.dart';
import '../../inbound/domain/inbound.dart';
import '../../inbound/presentation/inbound_controller.dart'
    show receivingPromisesProvider;
import '../domain/work.dart';
import 'work_controller.dart';
import '../../../shared/pda_decor.dart';
import '../../../shared/pda_motion.dart';

String workAreaText(AppLocalizations l10n, WorkArea a) => switch (a) {
  WorkArea.inbound => l10n.areaInbound,
  WorkArea.inspection => l10n.areaInspection,
  WorkArea.stockMove => l10n.areaStockMove,
  WorkArea.stockCount => l10n.areaStockCount,
  WorkArea.pickPack => l10n.areaPickPack,
};

String workAreaHint(AppLocalizations l10n, WorkArea a) => switch (a) {
  WorkArea.inbound => l10n.areaInboundHint,
  WorkArea.inspection => l10n.areaInspectionHint,
  WorkArea.stockMove => l10n.areaStockMoveHint,
  WorkArea.stockCount => l10n.areaStockCountHint,
  WorkArea.pickPack => l10n.areaPickPackHint,
};

IconData workAreaIcon(WorkArea a) => switch (a) {
  WorkArea.inbound => Icons.local_shipping_rounded,
  WorkArea.inspection => Icons.fact_check_rounded,
  WorkArea.stockMove => Icons.swap_horiz_rounded,
  WorkArea.stockCount => Icons.inventory_rounded,
  WorkArea.pickPack => Icons.shopping_basket_rounded,
};

String assignedTypeText(AppLocalizations l10n, String type) => switch (type) {
  'PICK' => l10n.typePick,
  'PACK' => l10n.typePack,
  'RETURN' => l10n.typeReturn,
  'REPLENISH' => l10n.typeReplenish,
  'MOVE' => l10n.typeMove,
  'RECEIVE' => l10n.typeReceive,
  'PUTAWAY' => l10n.typePutaway,
  'QUARANTINE_MOVE' => l10n.typeQuarantineMove,
  'INSPECT' => l10n.typeInspect,
  'RETURN_INSPECT' => l10n.typeReturnInspect,
  'RETURN_RECEIPT' => l10n.typeReturnReceipt,
  'CYCLE_COUNT' => l10n.typeCycleCount,
  _ => type,
};

/// 작업을 끝내고 근무 화면으로 돌아간다. 근무 상태를 새로 만들어 서버에 다음 작업을 다시 받는다.
/// (작업 화면 사이에 교체(pushReplacement)가 있으면 근무 화면의 push 완료를 믿을 수 없어서.)
void backToSession(BuildContext context, WorkArea area) {
  ProviderScope.containerOf(
    context,
    listen: false,
  ).invalidate(workSessionProvider(area));
  context.go('/work/${area.name}');
}

/// 권한이 없을 때 띄운다.
Future<void> showNoPermission(BuildContext context, String what) {
  final l10n = AppLocalizations.of(context);
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('no-permission'),
      icon: const Icon(Icons.lock_outline),
      title: Text(l10n.noPermissionTitle),
      content: Text(l10n.noPermissionBody(what)),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.confirmOk),
        ),
      ],
    ),
  );
}

/// 메인(모든 작업자 공통). 작업 목록은 없다 — 업무를 고르고 준비 완료를 누르면 서버가 작업을 준다.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _breakBusy = false;

  Future<void> _toggleBreak(WorkerProfile me) async {
    if (!me.onBreak) {
      // 휴게 시작은 센터 관리자 번호가 있어야 한다 — 번호 창이 서버 확인까지 맡는다.
      await showDialog<void>(
        context: context,
        builder: (_) => BreakPinDialog(onSubmit: (pin) => startBreak(ref, pin)),
      );
      return;
    }
    final l10n = AppLocalizations.of(context);
    setState(() => _breakBusy = true);
    try {
      await endBreak(ref);
    } on PmartFailure catch (f) {
      // 근무에 정해진 자동 휴게는 센터 관리자만 일찍 끝낸다(409 AUTO_BREAK_SUPERVISOR_ONLY).
      final auto =
          f is ProblemFailure &&
          f.problem.code == BreakProblemCode.autoBreakSupervisorOnly;
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                auto ? l10n.breakAutoSupervisorOnly : l10n.breakFailed,
              ),
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _breakBusy = false);
    }
  }

  /// 휴게 중에 업무를 누르면: 안내 + 바로 휴게 끝내기.
  Future<void> _onBreakDialog(WorkerProfile me) async {
    final l10n = AppLocalizations.of(context);
    final end = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('on-break-dialog'),
        icon: const Icon(Icons.coffee_outlined),
        content: Text(l10n.readyBlockedByBreak),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('end-break'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.breakEnd),
          ),
        ],
      ),
    );
    if (end ?? false) await _toggleBreak(me);
  }

  /// 교대·자리 비움. 확인한 뒤 서버 세션을 끝내고 로그인 화면으로 간다(라우터가 보낸다).
  Future<void> _logout() async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('logout-dialog'),
        content: Text(l10n.logoutConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('logout-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.logout),
          ),
        ],
      ),
    );
    if (ok ?? false) await ref.read(authControllerProvider.notifier).logout();
  }

  void _menu(WorkerProfile me, PdaMenu m, String label, VoidCallback go) {
    if (!me.canUse(m)) {
      unawaited(showNoPermission(context, label));
      return;
    }
    go();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // 상단바 이름·상태 — 근무 센터가 하나일 때만 읽는다(센터가 없으면 업무 API 를 부르지 않는다).
    final barMe = ref.watch(centerScopeProvider) is SingleCenter
        ? ref.watch(meProvider).value
        : null;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        // 상단바에 "픽PDA" + 직원 이름(사용자 2026-11-20 "직원 명은 픽PDA 문구가 있는 바로"). 이름을 읽기 전에는 픽PDA 만.
        title: _HomeTitle(me: barMe),
        // 오늘 업무 내역 칩 — 이름 바로 아래 줄(사용자 2026-11-17·2026-11-20). 근무 센터가 정해졌을 때만(내역 조회에 센터가 필요).
        // 업무 내역은 본문 "오늘 작업" 카드로(참고 화면 2026-11-27)
        actions: [
          // 목업 표시는 화면 맨 위 주황 띠가 한다 — 홈 상단바는 이름 자리를 남긴다.
          if (barMe case final me?) _StatusChip(onBreak: me.onBreak),
          const WorkplaceSwitchButton(),
          IconButton(
            key: const ValueKey('logout'),
            tooltip: l10n.logout,
            icon: const Icon(Icons.logout),
            onPressed: _logout,
          ),
        ],
      ),
      // 역할이 아직 없으면(권한 승인 대기) 업무 API 가 403 이다 — 조회 오류 대신 이유를 먼저 알린다.
      bottomNavigationBar:
          (ref.watch(employeeSessionProvider)?.awaitingGrant ?? false)
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  l10n.awaitingGrant,
                  key: const ValueKey('awaiting-grant'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            )
          : null,
      // 근무 센터가 하나가 아니면 업무 API 를 부르지 않는다(요청 경로의 센터를 정할 수 없다).
      body:
          switch (ref.watch(centerScopeProvider)) {
            SingleCenter() => null,
            // 권한 승인 대기면 아래 줄 안내가 이유다.
            NoCenter()
                when ref.watch(employeeSessionProvider)?.awaitingGrant ??
                    false =>
              const SizedBox.shrink(),
            NoCenter() => _CenterNotice(l10n.noCenter),
            MultipleCenters(:final centers) => CenterChoiceView(
              centers: centers,
            ),
          } ??
          _withManage(
            // 작업자 정보를 읽었으면 관리 메뉴는 업무와 같은 스크롤 안 맨 위(아래 ready) — 위에 고정하지 않는다
            // (2026-12-10 사용자 "센터 관리자는 위 바가 고정되고 내리면 피패킹·입고 단추가 나와 이상하다").
            // 작업자로 등록되지 않은 관리자(읽기 실패)만 관리 메뉴를 위에 따로 둔다.
            (ref.watch(employeeSessionProvider)?.isSupervisor ?? false) &&
                !ref.watch(meProvider).hasValue,
            UiStateView<WorkerProfile>(
              state: uiStateOf(ref.watch(meProvider)),
              onRetry: () => ref.invalidate(meProvider),
              // 첫 화면: 인사·상태 → 업무 같은 크기 2열 → 맨 아래 고정 도구 줄.
              ready: (context, me) {
                void openArea(WorkArea a) {
                  if (!me.can(a)) {
                    unawaited(showNoPermission(context, workAreaText(l10n, a)));
                    return;
                  }
                  if (me.onBreak) {
                    unawaited(_onBreakDialog(me));
                    return;
                  }
                  // 고르면 바로 그 업무의 작업 순서 안내로.
                  context.push('/guide/${a.name}');
                }

                // 피패킹이 주 업무라 맨 앞(크기는 같다).
                const areas = [
                  WorkArea.pickPack,
                  WorkArea.inbound,
                  WorkArea.inspection,
                  WorkArea.stockMove,
                  WorkArea.stockCount,
                ];
                final tools = Row(
                  children: [
                    _ToolButton(
                      key: const ValueKey('menu-handover'),
                      icon: Icons.inventory_2_outlined,
                      label: l10n.handoverChecksMenu,
                      allowed: me.canUse(PdaMenu.handoverCheck),
                      onTap: () => _menu(
                        me,
                        PdaMenu.handoverCheck,
                        l10n.handoverChecksMenu,
                        () => context.push('/handover-checks'),
                      ),
                    ),
                    // 반납 인증번호 — 라이더가 회수품을 가져오면 알려 줄 번호(rider-app 요청 2026-11-18).
                    _ToolButton(
                      key: const ValueKey('menu-return-handover'),
                      icon: Icons.assignment_return_outlined,
                      label: l10n.returnHandoverMenu,
                      allowed: me.canUse(PdaMenu.returnHandover),
                      onTap: () => _menu(
                        me,
                        PdaMenu.returnHandover,
                        l10n.returnHandoverMenu,
                        () => context.push('/return-handovers'),
                      ),
                    ),
                    _ToolButton(
                      key: const ValueKey('menu-printer'),
                      icon: Icons.print_outlined,
                      label: l10n.printerMenu,
                      allowed: me.canUse(PdaMenu.printerSettings),
                      onTap: () => _menu(
                        me,
                        PdaMenu.printerSettings,
                        l10n.printerSettingsTitle,
                        () => context.push('/settings/printer'),
                      ),
                    ),
                    // 재고 확인 — 시작 메뉴와 같은 화면(사용자 2026-11-17 "홈 아래 메뉴줄에도").
                    _ToolButton(
                      key: const ValueKey('menu-stock'),
                      icon: Icons.manage_search,
                      label: l10n.stockCheckMenu,
                      allowed: true,
                      onTap: () => context.push('/stock-check'),
                    ),
                    _ToolButton(
                      key: const ValueKey('menu-break'),
                      icon: me.onBreak
                          ? Icons.play_circle_outline
                          : Icons.coffee_outlined,
                      label: me.onBreak ? l10n.breakEnd : l10n.breakStart,
                      allowed: me.canUse(PdaMenu.rest),
                      onTap: _breakBusy ? null : () => _toggleBreak(me),
                    ),
                  ],
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      // 참고 화면(사용자 2026-11-27) — 인사·오늘 작업 → 띠 → 업무 2열, 넘치면 굴린다.
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (ref
                                    .watch(employeeSessionProvider)
                                    ?.isSupervisor ??
                                false) ...[
                              const _ManageMenu(),
                              const SizedBox(height: 4),
                            ],
                            EnterFade(child: _HomeHero(me: me)),
                            // 지금 재고 실사 시간대(서버 activeNow)이고 실사 업무가 있으면 안내 띠(백엔드 지침 2026-11-20 §4).
                            // 조회가 안 되면 띠만 안 보인다(다음 작업 받기가 순서를 정하므로 업무에는 영향 없음).
                            if (ref.watch(countTimeProvider).value == true &&
                                me.can(WorkArea.stockCount))
                              NoticeBox(
                                text: l10n.countTimeBand,
                                textKey: const ValueKey('count-time-band'),
                              ),
                            // DC 차량이 도착하면 맨 위에 하차 띠(사용자 2026-11-26 "PDA 에 하차 단계 없는 것 같은데").
                            // 센터 관리자는 관리 메뉴의 하차 단추가 같은 일 — 띠를 또 그리지 않는다(2026-12-10 "하차하기 단추가 왜 위아래로 2개")
                            if (!(ref
                                        .watch(employeeSessionProvider)
                                        ?.isSupervisor ??
                                    false) &&
                                me.canUse(PdaMenu.unload) &&
                                (ref.watch(arrivedTripsProvider).value ?? 0) >
                                    0)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: FilledButton.icon(
                                  key: const ValueKey('unload-band'),
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size.fromHeight(60),
                                  ),
                                  onPressed: () => context.push('/unload'),
                                  icon: const Icon(
                                    Icons.local_shipping_outlined,
                                  ),
                                  label: Text(
                                    l10n.unloadBand(
                                      ref.watch(arrivedTripsProvider).value ??
                                          0,
                                    ),
                                  ),
                                ),
                              ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(2, 16, 0, 8),
                              child: Text(
                                l10n.chooseWork,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            _AreaGrid(
                              areas: areas,
                              allowed: me.can,
                              onTap: openArea,
                            ),
                          ],
                        ),
                      ),
                    ),
                    // 도구 줄은 기종과 상관없이 화면 맨 아래(사용자 2026-11-19) — 아래 시스템 막대 위로 띄운다.
                    DecoratedBox(
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(top: BorderSide(color: PdaColors.line)),
                      ),
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                          child: tools,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
    );
  }

  /// 센터 관리자면 관리 메뉴를 위에 더한다(사용자 2026-11-16 "관리 메뉴 + 작업 업무").
  /// 작업자 정보 조회가 실패해도(작업자로 등록되지 않은 관리자) 관리 메뉴는 보인다.
  Widget _withManage(bool supervisor, Widget worker) {
    if (!supervisor) return worker;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: _ManageMenu(),
        ),
        Expanded(child: worker),
      ],
    );
  }
}

/// 근무 센터가 하나가 아닐 때 홈 안내(업무 화면으로 보내지 않는다).
class _CenterNotice extends StatelessWidget {
  const _CenterNotice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          key: const ValueKey('center-notice'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
    ),
  );
}

/// 관리 메뉴(센터 관리자만). 조회 화면 — 배정·설정은 MFC 백오피스.
class _ManageMenu extends StatelessWidget {
  const _ManageMenu();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('manage-menu'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.manageTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        // 2×2 — 작은 화면에서도 글자가 잘리지 않게.
        Row(
          children: [
            _MenuButton(
              key: const ValueKey('manage-tasks'),
              icon: Icons.assignment_outlined,
              label: l10n.manageTasks,
              allowed: true,
              onTap: () => context.push('/manage/tasks'),
            ),
            const SizedBox(width: 8),
            _MenuButton(
              key: const ValueKey('manage-workers'),
              icon: Icons.groups_outlined,
              label: l10n.manageWorkers,
              allowed: true,
              onTap: () => context.push('/manage/workers'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _MenuButton(
              key: const ValueKey('manage-moves'),
              icon: Icons.swap_horiz,
              label: l10n.manageMoves,
              allowed: true,
              onTap: () => context.push('/manage/moves'),
            ),
            const SizedBox(width: 8),
            _MenuButton(
              key: const ValueKey('manage-counts'),
              icon: Icons.fact_check_outlined,
              label: l10n.manageCounts,
              allowed: true,
              onTap: () => context.push('/manage/counts'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // 하차 — 관리자도 바로(사용자 2026-11-26 "pda mfc 에서 하차 작업 좀 하자"). 관리자 계정은 센터 작업자 등록이 없어
        // 아래 업무 칸(작업자 정보)이 안 떠도 여기서 들어간다. 권한 판정은 서버(그 MFC 운영자).
        Consumer(
          builder: (context, ref, _) {
            final n = ref.watch(arrivedTripsProvider).value ?? 0;
            return FilledButton.icon(
              key: const ValueKey('manage-unload'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(60),
              ),
              onPressed: () => context.push('/unload'),
              icon: const Icon(Icons.local_shipping_outlined),
              label: Text(n > 0 ? l10n.unloadBand(n) : l10n.unloadMenu),
            );
          },
        ),
        const Divider(height: 24),
      ],
    );
  }
}

/// 업무를 고른 뒤 안내 화면 위 큰 카드 — 첫 화면 칸이 [Hero] 로 커져 이 카드가 된다.
class AreaHeroCard extends StatelessWidget {
  const AreaHeroCard({super.key, required this.area});

  final WorkArea area;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Hero(
      tag: 'area-card-${area.name}',
      flightShuttleBuilder: _areaShuttle(area),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(17),
          side: BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      workAreaText(l10n, area),
                      key: const ValueKey('area-hero-title'),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      workAreaDesc(l10n, area),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: PdaColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              GradientBadge(
                icon: workAreaIcon(area),
                size: 84,
                iconSize: 46,
                gradient: workAreaGradient(area),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 칸 → 큰 카드로 커지는 동안 그리는 모습. 그림은 칸 자리(왼쪽, 52)에서 카드 자리(오른쪽, 84)로
/// 크기와 함께 이어서 움직이고, 칸 이름은 흐려지며 카드 제목·설명이 나타난다(사용자 2026-11-19
/// "픽토그램도 전후 움직임 끊기지 않게"). 돌아갈 때는 같은 길을 거꾸로.
HeroFlightShuttleBuilder _areaShuttle(WorkArea area) =>
    (_, animation, _, _, _) => _AreaFlight(area: area, animation: animation);

class _AreaFlight extends StatelessWidget {
  const _AreaFlight({required this.area, required this.animation});

  final WorkArea area;
  final Animation<double> animation;

  // 칸([_AreaTile] — 가로로 긴 한 줄)과 카드([AreaHeroCard])의 치수 — 두 쪽을 바꾸면 여기도 맞춘다.
  static const _tilePad = 16.0;
  static const _tileGap = 12.0;
  static const _tileCircle = 44.0;
  static const _tileIcon = 23.0;
  static const _cardCircle = 84.0;
  static const _cardIcon = 46.0;
  static const _cardPad = 15.0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = Curves.easeInOutCubic.transform(animation.value);
        double lerp(double a, double b) => a + (b - a) * t;
        final tileText = (1 - t * 2).clamp(0.0, 1.0);
        final cardText = (t * 2 - 1).clamp(0.0, 1.0);
        return Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(lerp(14, 17)),
            side: BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, c) {
              final w = c.maxWidth;
              final h = c.maxHeight;
              final d = lerp(_tileCircle, _cardCircle);
              // 그림은 칸 왼쪽에서 카드 오른쪽으로, 세로는 늘 가운데.
              final cx = lerp(
                _tilePad + _tileCircle / 2,
                w - _cardPad - _cardCircle / 2,
              );
              final cy = h / 2;
              return Stack(
                children: [
                  if (tileText > 0)
                    Positioned(
                      left: _tilePad + _tileCircle + _tileGap,
                      right: _tilePad + 24,
                      top: 0,
                      bottom: 0,
                      child: Opacity(
                        opacity: tileText,
                        child: _AreaTileText(area: area),
                      ),
                    ),
                  if (cardText > 0)
                    Positioned(
                      left: _cardPad,
                      right: d + _cardPad * 2,
                      top: 0,
                      bottom: 0,
                      child: Opacity(
                        opacity: cardText,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              workAreaText(l10n, area),
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              softWrap: false,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.6,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              workAreaDesc(l10n, area),
                              maxLines: 2,
                              overflow: TextOverflow.clip,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: PdaColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Positioned(
                    left: cx - d / 2,
                    top: cy - d / 2,
                    width: d,
                    height: d,
                    child: GradientBadge(
                      icon: workAreaIcon(area),
                      size: d,
                      iconSize: lerp(_tileIcon, _cardIcon),
                      gradient: workAreaGradient(area),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// 업무마다 결이 다른 보라 그라데이션(사용자 2026-11-27 "디자인 요소").
LinearGradient workAreaGradient(WorkArea a) => switch (a) {
  WorkArea.pickPack => PdaGradients.violet,
  WorkArea.inbound => PdaGradients.indigo,
  WorkArea.inspection => PdaGradients.orchid,
  WorkArea.stockMove => PdaGradients.lavenderBlue,
  WorkArea.stockCount => PdaGradients.plum,
};

/// 업무 한 줄 설명(안내 화면 위 카드).
String workAreaDesc(AppLocalizations l10n, WorkArea a) => switch (a) {
  WorkArea.pickPack => l10n.featuredPickPack,
  WorkArea.inbound => l10n.areaDescInbound,
  WorkArea.inspection => l10n.areaDescInspection,
  WorkArea.stockMove => l10n.areaDescStockMove,
  WorkArea.stockCount => l10n.areaDescStockCount,
};

/// 가로 칸의 글 — 이름(18·800) + 한 줄 설명. 날아가는 동안([_AreaFlight])에도 같은 모양으로 그린다.
class _AreaTileText extends StatelessWidget {
  const _AreaTileText({required this.area});

  final WorkArea area;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          workAreaText(l10n, area),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          style: TextStyle(
            color: PdaColors.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
        ),
        ...[
          const SizedBox(height: 2),
          Text(
            workAreaDesc(l10n, area),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: theme.textTheme.bodySmall?.copyWith(color: PdaColors.muted),
          ),
        ],
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    enabled: onTap != null,
    child: Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 62),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: PdaColors.softer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: PdaColors.primary),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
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

/// 관리 메뉴 칸(센터 관리자) — 기타 업무 칸과 같은 모양.
class _MenuButton extends StatelessWidget {
  const _MenuButton({
    super.key,
    required this.icon,
    required this.label,
    required this.allowed,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool allowed;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: _Tile(
      icon: allowed ? icon : Icons.lock_outline,
      label: label,
      onTap: onTap,
    ),
  );
}

/// 아래 도구 줄(시안 tools) — 작은 그림 + 이름.
class _ToolButton extends StatelessWidget {
  const _ToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.allowed,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool allowed;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(allowed ? icon : Icons.lock_outline, color: PdaColors.muted),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: PdaColors.muted),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 업무 설명 한 장(스크롤 없음). 확인을 누르면 작업을 받을 수 있다고 서버에 알린다(다음 작업 받기).
class WorkGuideScreen extends ConsumerWidget {
  const WorkGuideScreen({super.key, required this.area});

  final WorkArea area;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // 단계마다 픽토그램(아이콘)과 한 줄 안내.
    final steps = switch (area) {
      WorkArea.inbound => [
        (Icons.local_shipping_rounded, l10n.guideInbound1),
        (Icons.qr_code_scanner_rounded, l10n.guideInbound2),
        (Icons.format_list_numbered_rounded, l10n.guideInbound3),
        (Icons.report_problem_rounded, l10n.guideInbound4),
      ],
      WorkArea.inspection => [
        (Icons.qr_code_scanner_rounded, l10n.guideInspection1),
        (Icons.event_available_rounded, l10n.guideInspection2),
        (Icons.health_and_safety_rounded, l10n.guideInspection3),
        (Icons.recycling_rounded, l10n.guideInspection4),
      ],
      WorkArea.stockMove => [
        (Icons.shelves, l10n.guideStockMove1),
        (Icons.move_down_rounded, l10n.guideStockMove2),
        (Icons.sync_alt_rounded, l10n.guideStockMove3),
        (Icons.report_problem_rounded, l10n.guideStockMove4),
      ],
      WorkArea.stockCount => [
        (Icons.place_rounded, l10n.guideStockCount1),
        (Icons.numbers_rounded, l10n.guideStockCount2),
        (Icons.visibility_rounded, l10n.guideStockCount3),
        (Icons.verified_user_rounded, l10n.guideStockCount4),
      ],
      WorkArea.pickPack => [
        (Icons.shelves, l10n.guidePickPack1),
        (Icons.shopping_cart_checkout_rounded, l10n.guidePickPack2),
        (Icons.report_problem_rounded, l10n.guidePickPack3),
        (Icons.inventory_2_rounded, l10n.guidePickPack4),
      ],
    };
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(title: Text(l10n.guideTitle(workAreaText(l10n, area)))),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            key: const ValueKey('guide'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AreaHeroCard(area: area),
              const SizedBox(height: 12),
              // 업무 카드 아래 회색 한 줄 + 번호를 선으로 이은 단계 목록.
              Text(
                l10n.guideLead,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: PdaColors.muted,
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: Column(
                  children: [
                    for (final (i, (icon, text)) in steps.indexed)
                      Expanded(
                        child: _GuideStep(
                          n: i + 1,
                          icon: icon,
                          text: text,
                          last: i == steps.length - 1,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              NoticeBox(text: l10n.guideCommon),
              const SizedBox(height: 12),
              // 하차는 입고의 첫 단계 — 아래 도구 줄이 아니라 입고 안에서(사용자 2026-11-27 "하차는 입고 업무 아니야?")
              // 하다 만 입고(도착 등록한 RECEIVING) — 다시 들어가기(사용자 2026-11-27 "뒤로 가니 다시 들어갈 수가 없어")
              if (area == WorkArea.inbound)
                for (final p
                    in ref.watch(receivingPromisesProvider).value ??
                        const <InboundPromiseView>[])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FilledButton.tonalIcon(
                      key: ValueKey('guide-resume-${p.trfId}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(60),
                      ),
                      onPressed: () => context.push('/inbound/${p.trfId}'),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(
                        l10n.guideResumeReceipt(
                          p.trfNumber ?? l10n.noNumber,
                          p.lines.length,
                        ),
                      ),
                    ),
                  ),
              if (area == WorkArea.inbound &&
                  (ref.watch(meProvider).value?.canUse(PdaMenu.unload) ??
                      false)) ...[
                OutlinedButton.icon(
                  key: const ValueKey('guide-unload'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(60),
                  ),
                  onPressed: () => context.push('/unload'),
                  icon: const Icon(Icons.local_shipping_rounded),
                  label: Text(switch (ref.watch(arrivedTripsProvider).value ??
                      0) {
                    0 => l10n.guideUnload,
                    final n => l10n.guideUnloadArrived(n),
                  }),
                ),
                const SizedBox(height: 8),
              ],
              FilledButton(
                key: const ValueKey('guide-ok'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(64),
                  textStyle: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: () => context.pushReplacement('/work/${area.name}'),
                child: Text(l10n.guideOk),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 근무 중 화면. 서버가 준 작업 하나를 보이고, 끝내고 돌아오면 다음 작업을 다시 받는다.
class WorkSessionScreen extends ConsumerWidget {
  const WorkSessionScreen({super.key, required this.area});

  final WorkArea area;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = ref.watch(workSessionProvider(area));
    final ctl = ref.read(workSessionProvider(area).notifier);

    Widget center(List<Widget> children) => Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );

    final body = switch (s.phase) {
      SessionPhase.pulling => center([
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: 16),
        Text(
          l10n.sessionPulling,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium,
        ),
      ]),
      SessionPhase.unknown => center([
        Text(
          l10n.sessionUnknown,
          key: const ValueKey('session-unknown'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const ValueKey('session-retry'),
          onPressed: ctl.pull,
          child: Text(l10n.checkAgain),
        ),
      ]),
      SessionPhase.unavailable => center([
        Icon(
          s.code == WorkProblemCode.noTaskAvailable
              ? Icons.hourglass_empty
              : Icons.block,
          size: 56,
        ),
        const SizedBox(height: 12),
        Text(
          switch (s.code) {
            WorkProblemCode.noTaskAvailable => l10n.nextNoTask,
            WorkProblemCode.onBreak => l10n.nextOnBreak,
            WorkProblemCode.offShift => l10n.nextOffShift,
            WorkProblemCode.dailyNotEnrolled => l10n.nextNotEnrolled,
            WorkProblemCode.workAreaNotAllowed => l10n.nextWorkAreaNotAllowed,
            WorkProblemCode.workerNotActive => l10n.nextWorkerNotActive,
            WorkProblemCode.workerNotRegistered => l10n.nextWorkerNotRegistered,
            WorkProblemCode.configRequired => l10n.nextConfigRequired,
            ProblemCode.forbidden => l10n.nextForbidden,
            _ => l10n.nextNotAllowed,
          },
          key: const ValueKey('session-unavailable'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium,
        ),
        // 서버 코드 — 관리자가 원인을 바로 찾게(작업 없음은 빼고).
        if (s.code case final code?
            when code != WorkProblemCode.noTaskAvailable) ...[
          const SizedBox(height: 5),
          Text(
            l10n.nextReasonCode(code),
            key: const ValueKey('session-unavailable-code'),
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          key: const ValueKey('session-retry'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          onPressed: ctl.pull,
          child: Text(l10n.nextRetry),
        ),
      ]),
      SessionPhase.assigned => _AssignedView(
        area: area,
        task: s.task!,
        onRun: () async {
          await context.push(s.task!.route!);
          // 작업 화면에서 돌아오면 서버에 다음 작업을 다시 받는다(끝나지 않았으면 같은 작업).
          await ctl.pull();
        },
        onRetry: ctl.pull,
      ),
    };

    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Text(workAreaText(l10n, area)),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: body),
              const SizedBox(height: 10),
              OutlinedButton(
                key: const ValueKey('session-end'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(60),
                ),
                onPressed: () => context.go('/'),
                child: Text(l10n.sessionEnd),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AssignedView extends StatelessWidget {
  const _AssignedView({
    required this.area,
    required this.task,
    required this.onRun,
    required this.onRetry,
  });

  final WorkArea area;
  final AssignedTask task;
  final Future<void> Function() onRun;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      key: ValueKey('assigned-${task.taskId}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        StepCaption(l10n.sessionNow),
        const SizedBox(height: 2),
        Row(
          children: [
            Text(
              assignedTypeText(l10n, task.taskType),
              key: const ValueKey('assigned-type'),
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
              ),
            ),
            if (task.urgent) ...[
              const SizedBox(width: 8),
              Chip(label: Text(l10n.urgent)),
            ],
          ],
        ),
        if (task.promisedReadyAt case final t?) ...[
          const SizedBox(height: 4),
          Text(
            task.taskType == 'RECEIVE'
                ? l10n.inboundPlannedAt(formatSeoulTime(t))
                : l10n.promisedReadyAt(formatSeoulTime(t)),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: PdaColors.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        const SizedBox(height: 2),
        if (!area.taskTypes.contains(task.taskType) &&
            !preAssignedTaskTypes.contains(task.taskType))
          Text(
            l10n.areaMismatch,
            key: const ValueKey('area-mismatch'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        const SizedBox(height: 12),
        // 받은 작업의 상품을 전부 보인다("외 N개" 없이).
        Expanded(
          child: Card(
            margin: EdgeInsets.zero,
            child: ListView.separated(
              key: const ValueKey('assigned-lines'),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: task.lines.length,
              separatorBuilder: (_, _) => const Divider(),
              itemBuilder: (_, i) {
                final l = task.lines[i];
                // 실사처럼 상품 없이 칸만 있는 줄은 칸을 제목으로("-" 제목이 떴다, 에뮬레이터 확인 2026-11-20).
                if (l.productName == null &&
                    l.sku == null &&
                    l.fromLocation != null &&
                    l.qty == null &&
                    l.boxes == null) {
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.place_outlined,
                      color: PdaColors.primary,
                    ),
                    title: Text(
                      l.fromLocation!,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  );
                }
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    l.productName ?? l.sku ?? '-',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  // 수량·칸은 이 작업의 핵심 — 회색 한 줄 대신 수량 보라 굵게, 칸 진하게(사용자 2026-11-20).
                  subtitle: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: [
                            if (l.boxes case final b?) l10n.boxesUnit(b),
                            if (l.qty case final q?) l10n.qtyUnit(q),
                          ].join(' · '),
                          style: const TextStyle(
                            color: PdaColors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextSpan(
                          text: [
                            '',
                            ?l.fromLocation,
                            if (l.toLocation case final t?) '→ $t',
                          ].join('   '),
                          style: const TextStyle(
                            color: PdaColors.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (l.notice case final n?)
                          TextSpan(
                            text: '\n$n',
                            style: const TextStyle(color: PdaColors.body),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (!task.detailAvailable) Text(l10n.detailUnavailable),
        const SizedBox(height: 10),
        if (task.runnable)
          CommandButton(
            key: const ValueKey('run-task'),
            label: l10n.runTask,
            onPressed: onRun,
          )
        else ...[
          Text(
            l10n.taskScreenNotYet,
            key: const ValueKey('task-not-runnable'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: onRetry, child: Text(l10n.checkAgain)),
        ],
      ],
    );
  }
}

/// 안내 한 단계: 번호 + 픽토그램 + 한 줄.
/// 안내 한 단계(시안 flow) — 왼쪽 번호 원(아래로 선), 옅은 보라 그림 칸, 한 줄 안내. 아래 구분선.
class _GuideStep extends StatelessWidget {
  const _GuideStep({
    required this.n,
    required this.icon,
    required this.text,
    required this.last,
  });

  final int n;
  final IconData icon;
  final String text;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 단계마다 흰 둥근 카드 + 그라데이션 그림 배지 + 번호(사용자 2026-11-27 "디자인 요소")
    return Container(
      key: ValueKey('guide-step-$n'),
      margin: EdgeInsets.only(bottom: last ? 0 : 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: PdaShadows.sm,
      ),
      child: Row(
        children: [
          GradientBadge(
            icon: icon,
            size: 42,
            iconSize: 22,
            gradient: PdaGradients.all[(n - 1) % PdaGradients.all.length],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
          ),
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: Colors.transparent, // 2026-12-10 연보라 동그라미 바탕 뺌(PPT 느낌)
              shape: BoxShape.circle,
            ),
            child: Text(
              '$n',
              style: const TextStyle(
                color: PdaColors.primary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 휴게 시작 — 센터 관리자 4자리 번호(로그인 비밀번호 아님). 서버가 받아야 닫힌다.
/// 번호는 이 창 안에만 두고 저장·기록하지 않는다. 틀리면 지우고 다시 입력.
class BreakPinDialog extends StatefulWidget {
  const BreakPinDialog({required this.onSubmit, super.key});

  final Future<BreakStartOutcome> Function(String pin) onSubmit;

  @override
  State<BreakPinDialog> createState() => _BreakPinDialogState();
}

class _BreakPinDialogState extends State<BreakPinDialog> {
  final _pin = TextEditingController();
  bool _busy = false;
  String? _error;

  /// 잠김·미설정·서버 미지원 — 더 받지 않는다.
  bool _closed = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    if (_pin.text.length != 4 || _busy || _closed) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    BreakStartOutcome? outcome;
    try {
      outcome = await widget.onSubmit(_pin.text);
    } on PmartFailure {
      outcome = null;
    }
    if (!mounted) return;
    _pin.clear();
    switch (outcome) {
      case BreakStarted():
        Navigator.of(context).pop();
      case BreakRejected(
        :final code,
        :final remainingAttempts,
        :final lockedUntil,
      ):
        setState(() {
          _busy = false;
          _closed =
              code == BreakProblemCode.pinLocked ||
              code == BreakProblemCode.pinNotSet;
          _error = switch (code) {
            BreakProblemCode.pinInvalid => switch (remainingAttempts) {
              final n? => l10n.breakPinWrongLeft(n),
              null => l10n.breakPinWrong,
            },
            BreakProblemCode.pinLocked => switch (lockedUntil) {
              final u? => l10n.breakPinLockedUntil(formatSeoulTime(u)),
              null => l10n.breakPinLocked,
            },
            BreakProblemCode.pinNotSet => l10n.breakPinNotSet,
            _ => l10n.breakFailed,
          };
        });
      case null:
        setState(() {
          _busy = false;
          _error = l10n.breakFailed;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ready = _pin.text.length == 4 && !_busy && !_closed;
    return AlertDialog(
      key: const ValueKey('break-pin-dialog'),
      icon: const Icon(Icons.lock_outline),
      title: Text(l10n.breakPinTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.breakPinHelp),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('break-pin'),
            controller: _pin,
            enabled: !_busy && !_closed,
            autofocus: true,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            maxLength: 4,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: Theme.of(context).textTheme.headlineSmall,
            decoration: const InputDecoration(counterText: ''),
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _submit(),
          ),
          if (_error case final e?) ...[
            const SizedBox(height: 10),
            Text(
              e,
              key: const ValueKey('break-pin-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('break-pin-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('break-pin-ok'),
          onPressed: ready ? _submit : null,
          child: Text(l10n.breakPinOk),
        ),
      ],
    );
  }
}

/// 홈 상단바 제목 — "픽PDA" 작게(흰색 70%) + 직원 이름 크게(흰색).
class _HomeTitle extends StatelessWidget {
  const _HomeTitle({required this.me});

  final WorkerProfile? me;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // 이름은 본문 인사로(참고 화면 2026-11-27) — 상단바는 앱 이름 + 센터
    return Text.rich(
      key: const ValueKey('home-title'),
      TextSpan(
        children: [
          TextSpan(
            text: l10n.homeTitle,
            style: const TextStyle(
              color: PdaColors.primary,
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
          if (me != null) const TextSpan(text: '  '),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 근무 상태 칩(상단바 오른쪽) — 작업 대기는 옅은 보라, 휴게 중은 노랑.
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.onBreak});

  final bool onBreak;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Container(
      margin: const EdgeInsets.only(right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: onBreak ? PdaColors.warning : PdaColors.lilac,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        onBreak ? l10n.statusOnBreak : l10n.statusReady,
        key: const ValueKey('worker-status'),
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w700,
          color: onBreak ? PdaColors.onWarning : PdaColors.onNotice,
        ),
      ),
    );
  }
}

/// 홈 머리(참고 화면 2026-11-27): 인사·센터 칩 → 보라 그라데이션 "오늘 작업 N건"(누르면 업무 내역) → 종류별 건수 칸.
/// 수는 서버 오늘 업무 내역(mfc-capacity work-activities) 그대로 — 못 읽으면 "—".
class _HomeHero extends ConsumerWidget {
  const _HomeHero({required this.me});

  final WorkerProfile me;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final work = ref.watch(myTodayWorkProvider).value;
    final n = work?.items.length;
    final totals = [...?work?.totals]
      ..sort((a, b) => b.count.compareTo(a.count));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.homeHello(me.displayName ?? me.workerId),
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          l10n.homeHeroSafe,
          style: theme.textTheme.bodyMedium?.copyWith(color: PdaColors.muted),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
            decoration: BoxDecoration(
              color: PdaColors.softer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.place_rounded,
                  size: 14,
                  color: PdaColors.primary,
                ),
                const SizedBox(width: 3),
                Text(
                  ref.watch(currentMfcIdProvider),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: PdaColors.dark,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Pressable(
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Ink(
              key: const ValueKey('home-hero'),
              height: 92,
              decoration: const BoxDecoration(gradient: PdaGradients.hero),
              child: InkWell(
                // 예전 "업무 내역" 칩 자리(시험·화면이 누르는 자리)
                key: const ValueKey('my-work-chip'),
                onTap: () => context.push('/my-work'),
                child: CustomPaint(
                  painter: const BubblesPainter(),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                l10n.homeTodayWork,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white.withValues(alpha: 0.85),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                n == null ? '—' : l10n.homeTodayCount(n),
                                style: const TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  letterSpacing: -0.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.view_in_ar_rounded,
                          size: 46,
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                        const SizedBox(width: 10),
                        const Icon(
                          Icons.arrow_forward_rounded,
                          color: Colors.white,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (totals.isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              for (final (i, t) in totals.take(3).indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    key: ValueKey('home-total-${t.type}'),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: PdaShadows.sm,
                    ),
                    child: Column(
                      children: [
                        Text(
                          activityTypeText(l10n, t.type),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: PdaColors.primary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.homeTodayCount(t.count),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: PdaColors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

/// 업무 2열 칸(참고 화면) — 그림 + 이름, 주 업무(첫 칸)는 보라 그라데이션. 권한이 없으면 자물쇠·흐림.
class _AreaGrid extends StatelessWidget {
  const _AreaGrid({
    required this.areas,
    required this.allowed,
    required this.onTap,
  });

  final List<WorkArea> areas;
  final bool Function(WorkArea) allowed;
  final void Function(WorkArea) onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, c) {
        const gap = 10.0;
        final w = (c.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (i, a) in areas.indexed)
              SizedBox(
                width: w,
                height: 86,
                child: EnterFade(
                  index: i,
                  child: Pressable(
                    child: Hero(
                      tag: 'area-card-${a.name}',
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        clipBehavior: Clip.antiAlias,
                        child: Ink(
                          decoration: BoxDecoration(
                            gradient: i == 0 && allowed(a)
                                ? workAreaGradient(a)
                                : null,
                            color: i == 0 && allowed(a) ? null : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: PdaShadows.sm,
                          ),
                          child: InkWell(
                            key: ValueKey('area-${a.name}'),
                            onTap: () => onTap(a),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  allowed(a)
                                      ? workAreaIcon(a)
                                      : Icons.lock_rounded,
                                  size: 28,
                                  color: i == 0 && allowed(a)
                                      ? Colors.white
                                      : allowed(a)
                                      ? PdaColors.primary
                                      : PdaColors.onBarMuted,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  workAreaText(l10n, a),
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: i == 0 && allowed(a)
                                        ? Colors.white
                                        : allowed(a)
                                        ? PdaColors.ink
                                        : PdaColors.onBarMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
