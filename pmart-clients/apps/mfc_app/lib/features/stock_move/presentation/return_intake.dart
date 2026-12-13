// 회수품 반입 — 반납 도착 대기에서 골라 반품 칸에 반입(mfc-inbound 0.13.0, 백엔드 요청
// clients/mfc-app/2026-11-19-request-return-arrivals MI-1·MI-2).
// 대기 목록(종류·도착 시각·상품 × 수량, 시스템 ID 없음 — ADR-0070) → 반품 칸 스캔 → 상품 확인(스캔·수량) → 반입.
// 냉장·냉동 상품은 그 온도대 반품 칸(RTN-C-01·RTN-F-01)에 넣는다 — 온도대가 섞인 반납은 칸을 온도대마다 찍는다(mfc-inbound 0.28.0).
// claimId·회수 ID·주문 줄 번호는 서버가 대기 건에서 채운다. 받은 수량이 대기와 같으면 줄을 보내지 않는다.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/codes.dart';
import '../../../shared/field_outcome.dart';
import '../../../shared/field_repositories.dart';
import '../../../shared/field_widgets.dart';
import '../../../shared/pda_theme.dart';
import '../../../shared/product_hints.dart';
import '../../../shared/scanner/scan_input.dart';
import '../../../shared/scanner/scanner.dart';
import '../../../shared/ui_state_of.dart';
import '../../tasks/presentation/task_controllers.dart';
import '../data/stock_move_repository.dart';
import '../domain/stock_move.dart';

/// 반납 종류 이름.
String arrivalPurposeText(AppLocalizations l10n, String p) => switch (p) {
  'CLAIM_RETURN' => l10n.rhPurposeClaim,
  'MISDELIVERY_RECOVERY' => l10n.rhPurposeMisdelivery,
  'FAILED_DELIVERY_RETURN' => l10n.rhPurposeFailed,
  _ => l10n.rhPurposeOther,
};

/// 찍어야 할 반품 칸의 온도대 글자(A·C·F). 온도대를 아는 상품이 없으면 비어 있다(아무 반품 칸이나 하나).
List<String> returnZonesOf(ReturnArrival a) {
  final have = {for (final l in a.lines) ?zoneLetterOf(l.zone)};
  return [
    for (final z in const ['A', 'C', 'F'])
      if (have.contains(z)) z,
  ];
}

String _zoneName(AppLocalizations l10n, String letter) => switch (letter) {
  'C' => l10n.zoneChilled,
  'F' => l10n.zoneFrozen,
  _ => l10n.zoneAmbient,
};

final returnArrivalsProvider = FutureProvider.autoDispose<List<ReturnArrival>>(
  (ref) => ref
      .watch(stockMoveRepositoryProvider)
      .returnArrivals(ref.watch(currentMfcIdProvider)),
);

enum IntakePhase { editing, sending, done, unknown, rejected }

@immutable
class IntakeState {
  const IntakeState({
    this.locations = const {},
    this.counts = const {},
    this.phase = IntakePhase.editing,
    this.rejectCode,
    this.scanError,
    this.already = false,
  });

  /// 찍은 반품 칸 — 온도대 글자(A·C·F) → 칸.
  final Map<String, String> locations;

  /// SKU → 받은 수량(스캔·수기).
  final Map<String, int> counts;
  final IntakePhase phase;
  final String? rejectCode;
  final String? scanError;

  /// 끝([IntakePhase.done])이 이번 반입이 아니라 이미 반입된 반납이라서(409 ARRIVAL_ALREADY_RECEIVED).
  /// 결과를 모른 채 화면을 나가도 서버가 같은 반입을 스스로 다시 보내 반영한다 — 다시 들어와 보내면 이렇게 온다.
  final bool already;

  int countOf(String sku) => counts[sku] ?? 0;

  /// 이 상품을 넣을 칸. 온도대를 모르는 상품은 찍은 칸 중 하나(상온 먼저).
  String? cellOf(ReturnArrivalLine l) {
    final z = zoneLetterOf(l.zone);
    if (z != null) return locations[z];
    return locations['A'] ?? locations.values.firstOrNull;
  }

  /// 칸과 상품을 다 찍었다 — 더 찍을 것이 없다.
  bool allDone(ReturnArrival a) =>
      a.lines.every((l) => cellOf(l) != null && countOf(l.sku) >= l.qty);

  /// 반입할 수 있다 — 받은 상품마다 넣을 칸을 찍었다(오지 않은 상품의 칸은 찍지 않아도 된다).
  bool canSubmit(ReturnArrival a) {
    final got = a.lines.where((l) => countOf(l.sku) > 0);
    return got.isNotEmpty && got.every((l) => cellOf(l) != null);
  }

  IntakeState copyWith({
    Map<String, String>? locations,
    Map<String, int>? counts,
    IntakePhase? phase,
    String? Function()? rejectCode,
    String? Function()? scanError,
    bool? already,
  }) => IntakeState(
    locations: locations ?? this.locations,
    counts: counts ?? this.counts,
    phase: phase ?? this.phase,
    rejectCode: rejectCode != null ? rejectCode() : this.rejectCode,
    scanError: scanError != null ? scanError() : this.scanError,
    already: already ?? this.already,
  );
}

final returnIntakeProvider = NotifierProvider.autoDispose
    .family<ReturnIntakeController, IntakeState, String>(
      ReturnIntakeController.new,
    );

class ReturnIntakeController extends Notifier<IntakeState> {
  ReturnIntakeController(this.arrivalId);

  final String arrivalId;

  /// 반입 키와 그때 보낸 본문 — 결과를 모르면 같은 키·같은 본문(수령 시각까지)으로만 다시 보낸다.
  /// 서버는 같은 키의 본문 전체를 비교해 다르면 409 IDEMPOTENCY_CONFLICT 로 막는다. 수량·칸을 바꾸면 새 키.
  ({IdempotencyKey key, String sig, DateTime receivedAt})? _pending;

  @override
  IntakeState build() => const IntakeState();

  /// 틀린 스캔 안내(화면 문구 종류) — 'location' 반품 칸 아님, 'zone:C' 그 온도대 상품 없음, 'item' 이 반납의 상품 아님.
  bool scanLocation(ReturnArrival a, String code) {
    if (!isReturnLocation(code)) {
      state = state.copyWith(scanError: () => 'location');
      return false;
    }
    final cell = code.trim();
    final z = cell.split('-')[1];
    if (!returnZonesOf(a).contains(z) &&
        a.lines.every((l) => zoneLetterOf(l.zone) != null)) {
      state = state.copyWith(scanError: () => 'zone:$z');
      return false;
    }
    state = state.copyWith(
      locations: {...state.locations, z: cell},
      scanError: () => null,
    );
    return true;
  }

  /// 상품 바코드 — 이 반납의 상품이면 +1. 아니면 false.
  bool scanItem(ReturnArrival a, String code) {
    final hit = ref.read(productHintsProvider).byBarcode(code.trim());
    final sku = hit?.$1 ?? code.trim();
    final line = a.lines.where((l) => l.sku == sku).firstOrNull;
    if (line == null) {
      state = state.copyWith(scanError: () => 'item');
      return false;
    }
    setCount(line.sku, state.countOf(line.sku) + 1);
    state = state.copyWith(scanError: () => null);
    return true;
  }

  void setCount(String sku, int n) {
    if (state.phase == IntakePhase.sending) return;
    state = state.copyWith(
      counts: {...state.counts, sku: n < 0 ? 0 : n},
      phase: IntakePhase.editing,
    );
  }

  /// 대기 수량 그대로 받음.
  void receiveAll(ReturnArrival a) => state = state.copyWith(
    counts: {for (final l in a.lines) l.sku: l.qty},
    phase: IntakePhase.editing,
  );

  Future<void> submit(ReturnArrival a) async {
    if (!state.canSubmit(a) || state.phase == IntakePhase.sending) return;
    final same =
        a.lines.every((l) => state.countOf(l.sku) == l.qty) &&
        state.counts.keys.every((k) => a.lines.any((l) => l.sku == k));
    final got = a.lines.where((l) => state.countOf(l.sku) > 0).toList();
    final cells = {for (final l in got) state.cellOf(l)!};
    final to = cells.first;
    // 칸이 둘 이상이면 어느 상품이 어느 칸인지 줄로 알린다. 한 칸에 수량도 같으면 줄을 생략한다.
    final lines = same && cells.length == 1
        ? null
        : [
            for (final l in got)
              ReturnReceiptLine(
                sku: l.sku,
                qty: state.countOf(l.sku),
                toLocationCode: cells.length == 1 ? null : state.cellOf(l),
              ),
          ];
    final sig =
        '$to|${lines?.map((l) => '${l.sku}:${l.qty}:${l.toLocationCode}').join(',') ?? 'ALL'}';
    final sent = _pending?.sig == sig
        ? _pending!
        : (
            key: IdempotencyKey.generate(),
            sig: sig,
            receivedAt: DateTime.now().toUtc(),
          );
    _pending = sent;
    state = state.copyWith(phase: IntakePhase.sending, rejectCode: () => null);
    final repo = ref.read(stockMoveRepositoryProvider);
    final outcome = await repo.receiveReturn(
      mfcId: ref.read(currentMfcIdProvider),
      arrivalId: arrivalId,
      toLocationCode: to,
      receivedBy: ref.read(currentWorkerIdProvider),
      receivedAt: sent.receivedAt,
      lines: lines,
      key: sent.key,
    );
    if (!ref.mounted) return;
    switch (outcome) {
      case FieldDone():
        _pending = null;
        state = state.copyWith(phase: IntakePhase.done);
        ref.invalidate(returnArrivalsProvider);
      case FieldRejected(code: ReturnIntakeCode.alreadyReceived):
        // 이미 반입된 반납(앞서 결과를 모른 반입을 서버가 다시 보내 반영했거나 다른 직원이 반입) — 끝으로 보인다
        _pending = null;
        state = state.copyWith(phase: IntakePhase.done, already: true);
        ref.invalidate(returnArrivalsProvider);
      case FieldRejected(:final code, :final resultId):
        _pending = null;
        // 202 REJECTED 는 재고 거절 — 사유는 반입 기록(rejectReason)에 있다
        final why = code == 'REJECTED' && resultId != null
            ? await _rejectCodeOf(repo, resultId)
            : code;
        if (!ref.mounted) return;
        state = state.copyWith(
          phase: IntakePhase.rejected,
          rejectCode: () => why,
        );
        if (why == ReturnIntakeCode.arrivalNotFound) {
          ref.invalidate(returnArrivalsProvider);
        }
      case FieldUnknown():
        state = state.copyWith(phase: IntakePhase.unknown);
    }
  }

  /// 거절된 반입의 거절 코드(`INVENTORY_REJECTED:TEMPERATURE_ZONE_MISMATCH …` → TEMPERATURE_ZONE_MISMATCH).
  /// 조회가 안 되거나 사유를 모르면 REJECTED 그대로.
  Future<String> _rejectCodeOf(StockMoveRepository repo, String id) async {
    try {
      return rejectCodeOf((await repo.returnReceipt(id)).rejectReason) ??
          'REJECTED';
    } on PmartFailure {
      return 'REJECTED';
    }
  }
}

/// 회수품 반입 거절 코드(mfc-inbound).
abstract final class ReturnIntakeCode {
  static const alreadyReceived = 'ARRIVAL_ALREADY_RECEIVED';
  static const arrivalNotFound = 'RETURN_ARRIVAL_NOT_FOUND';
  static const temperatureZoneMismatch = 'TEMPERATURE_ZONE_MISMATCH';
}

/// 대기 목록.
class ReturnArrivalsScreen extends ConsumerWidget {
  const ReturnArrivalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(title: Text(l10n.riTitle)),
      body: UiStateView<List<ReturnArrival>>(
        state: uiStateOf(
          ref.watch(returnArrivalsProvider),
          isEmpty: (l) => l.isEmpty,
        ),
        onRetry: () => ref.invalidate(returnArrivalsProvider),
        empty: (_) => Center(
          key: const ValueKey('ri-empty'),
          child: Text(l10n.riEmpty, style: theme.textTheme.titleMedium),
        ),
        ready: (context, list) => RefreshIndicator(
          onRefresh: () => ref.refresh(returnArrivalsProvider.future),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                l10n.riIntro,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: PdaColors.body,
                ),
              ),
              for (final a in list)
                Card(
                  key: ValueKey('ri-${a.arrivalId}'),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(13),
                    onTap: () =>
                        context.push('/return-arrivals/${a.arrivalId}'),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  arrivalPurposeText(l10n, a.purpose),
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Text(
                                l10n.riArrivedAt(formatSeoulTime(a.arrivedAt)),
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: PdaColors.body,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          for (final l in a.lines)
                            Text(
                              l10n.riLine(l.productName ?? l.sku, l.qty),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: PdaColors.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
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
}

/// 한 건 반입: 반품 칸 → 상품 확인 → 반입.
class ReturnIntakeScreen extends ConsumerWidget {
  const ReturnIntakeScreen({super.key, required this.arrivalId});

  final String arrivalId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final list = ref.watch(returnArrivalsProvider);
    final s = ref.watch(returnIntakeProvider(arrivalId));
    final ctl = ref.read(returnIntakeProvider(arrivalId).notifier);
    if (s.phase == IntakePhase.done) {
      return Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: AppBar(title: Text(l10n.riTitle)),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: ResultView(
            key: const ValueKey('ri-done'),
            icon: Icons.check_circle,
            text: s.already ? l10n.riAlreadyDone : l10n.riDone,
            // 이미 반입된 반납은 이번에 찍은 칸이 놓인 칸이라는 보장이 없다 — 칸을 보이지 않는다
            detail: s.already
                ? null
                : l10n.riDoneDetail(s.locations.values.join(' · ')),
            action: l10n.riBackToList,
            onAction: () async => context.pop(),
          ),
        ),
      );
    }
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(title: Text(l10n.riTitle)),
      body: UiStateView<List<ReturnArrival>>(
        state: uiStateOf(list),
        onRetry: () => ref.invalidate(returnArrivalsProvider),
        ready: (context, items) {
          final a = items.where((x) => x.arrivalId == arrivalId).firstOrNull;
          if (a == null) {
            return Center(
              key: const ValueKey('ri-gone'),
              child: Text(l10n.riGone, style: theme.textTheme.titleMedium),
            );
          }
          // 한 화면(사용자 2026-11-20 "반품 칸이랑 상품 확인을 나누면 안 되지 — 무거운데 넘길 시간이 어딨냐"):
          // 반품 칸 줄 + 상품 목록을 같이 보이고, 스캔 단추 하나가 반품 칸(RTN-…)이면 칸으로, 아니면 상품으로 받는다.
          // 순서는 자유 — 상품을 먼저 찍어도 되고, 반입 단추는 칸을 찍어야 켜진다.
          final total = s.counts.values.fold(0, (x, y) => x + y);
          final zones = returnZonesOf(a);
          final done = s.allDone(a);
          final body = <Widget>[
            // 어떤 반납인지 — 옅은 보라 상자(종류 굵게·도착 시각).
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: PdaColors.softer,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: PdaColors.lilac),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      arrivalPurposeText(l10n, a.purpose),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    l10n.riArrivedAt(formatSeoulTime(a.arrivedAt)),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: PdaColors.primary,
                    ),
                  ),
                ],
              ),
            ),
            // 클레임이 없는 반납은 검수 결과가 환불로 이어지지 않는다(요청 3).
            if (!a.hasClaim)
              NoticeBox(
                textKey: const ValueKey('ri-no-claim'),
                text: l10n.riNoClaim,
              ),
            const SizedBox(height: 12),
            ScanPrompt(
              text: done ? l10n.riAllTitle : l10n.riOneTitle,
              detail: l10n.riOneHelp,
            ),
            // 반품 칸 — 온도대마다 한 줄. 찍었으면 ✓ 상자, 아직이면 노란 "반품 칸을 찍어요" 상자.
            for (final z in zones.isEmpty ? const <String?>[null] : zones)
              _ReturnCellRow(
                zone: z,
                code: z == null
                    ? s.locations.values.firstOrNull
                    : s.locations[z],
              ),
            if (s.scanError != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  switch (s.scanError) {
                    'location' => l10n.riNotReturnLocation,
                    final e? when e.startsWith('zone:') => l10n.riNoZoneItems(
                      _zoneName(l10n, e.substring(5)),
                    ),
                    _ => l10n.riNotThisReturn,
                  },
                  key: const ValueKey('ri-scan-error'),
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Column(
                  children: [
                    for (final (i, l) in a.lines.indexed) ...[
                      if (i > 0) const Divider(),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                // 온도대가 섞인 반납만 — 어느 칸에 넣을 상품인지.
                                if (zones.length > 1)
                                  if (zoneLetterOf(l.zone) case final z?) ...[
                                    ZoneChip(code: z, text: _zoneName(l10n, z)),
                                    const SizedBox(width: 8),
                                  ],
                                Expanded(
                                  child: Text(
                                    l.productName ?? l.sku,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l10n.riExpected(l.qty),
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: PdaColors.body,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  key: ValueKey('ri-less-${l.sku}'),
                                  onPressed: s.countOf(l.sku) > 0
                                      ? () => ctl.setCount(
                                          l.sku,
                                          s.countOf(l.sku) - 1,
                                        )
                                      : null,
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                                SizedBox(
                                  width: 36,
                                  child: Text(
                                    '${s.countOf(l.sku)}',
                                    key: ValueKey('ri-count-${l.sku}'),
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: s.countOf(l.sku) == l.qty
                                          ? PdaColors.primary
                                          : PdaColors.ink,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  key: ValueKey('ri-more-${l.sku}'),
                                  onPressed: () =>
                                      ctl.setCount(l.sku, s.countOf(l.sku) + 1),
                                  icon: const Icon(Icons.add_circle_outline),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const ValueKey('ri-all'),
                onPressed: () => ctl.receiveAll(a),
                child: Text(l10n.riReceiveAll),
              ),
            ),
            if (s.phase == IntakePhase.unknown)
              NoticeBox(
                warning: true,
                textKey: const ValueKey('ri-unknown'),
                text: l10n.riUnknown,
              ),
            if (s.phase == IntakePhase.rejected)
              NoticeBox(
                warning: true,
                textKey: const ValueKey('ri-rejected'),
                text: switch (s.rejectCode) {
                  ReturnIntakeCode.alreadyReceived => l10n.riAlreadyReceived,
                  ReturnIntakeCode.arrivalNotFound => l10n.riGone,
                  ReturnIntakeCode.temperatureZoneMismatch =>
                    l10n.riTempMismatch,
                  final c => l10n.riRejected(c ?? '-'),
                },
              ),
          ];
          final actions = <Widget>[
            ScanInput(
              id: 'ri-scan',
              done: done,
              enabled:
                  s.phase != IntakePhase.sending &&
                  s.phase != IntakePhase.unknown,
              testValues: [
                for (final z in zones.isEmpty ? const ['A'] : zones)
                  TestScan(
                    zones.length > 1
                        ? '${_zoneName(l10n, z)} ${l10n.riTestLocation}'
                        : l10n.riTestLocation,
                    'RTN-$z-01',
                  ),
                for (final l in a.lines)
                  if (ref.read(productHintsProvider).bySku(l.sku)?.barcode
                      case final bc?)
                    TestScan(l.productName ?? l.sku, bc),
                TestScan(l10n.tsWrong, 'C-S1-01-1-01'),
              ],
              label: l10n.riScanBoth,
              cameraTitle: l10n.riTitle,
              autofocus: false,
              onScan: (c) {
                // 반품 칸 모양이면 칸으로, 아니면 상품으로.
                if (isReturnLocation(c)) {
                  return ctl.scanLocation(a, c)
                      ? const ScanFeedback.ok()
                      : ScanFeedback.error(
                          l10n.riNoZoneItems(
                            _zoneName(l10n, c.trim().split('-')[1]),
                          ),
                        );
                }
                if (isMfcLocation(c)) {
                  ctl.scanLocation(a, c); // 반품 칸이 아닌 칸 — 안내만
                  return ScanFeedback.error(l10n.riNotReturnLocation);
                }
                return ctl.scanItem(a, c)
                    ? const ScanFeedback.ok()
                    : ScanFeedback.error(l10n.riNotThisReturn);
              },
            ),
            CommandButton(
              key: const ValueKey('ri-submit'),
              busy: s.phase == IntakePhase.sending,
              secondary: s.phase != IntakePhase.unknown && !done,
              label: s.locations.isEmpty || (total > 0 && !s.canSubmit(a))
                  ? l10n.riNeedLocationBtn
                  : total == 0
                  // "0개 반입"으로 보이지 않게(에뮬레이터 확인 2026-11-20).
                  ? l10n.riNeedItemsBtn
                  : s.phase == IntakePhase.unknown
                  ? l10n.checkAgain
                  : l10n.riSubmit(total),
              onPressed: s.canSubmit(a) ? () => ctl.submit(a) : null,
            ),
          ];
          return StepBody(
            actions: actions,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              children: body,
            ),
          );
        },
      ),
    );
  }
}

/// 반품 칸 한 줄 — 온도대 칩 + 찍은 칸(아직이면 "반품 칸을 찍어요").
class _ReturnCellRow extends StatelessWidget {
  const _ReturnCellRow({required this.zone, required this.code});

  /// A·C·F. 상품의 온도대를 모르면 null(칩 없음).
  final String? zone;
  final String? code;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final done = code != null;
    final color = done ? PdaColors.ink : PdaColors.onWarning;
    return Container(
      key: ValueKey(
        'ri-location-${done ? 'confirmed' : 'needed'}-${zone ?? 'any'}',
      ),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: done ? Colors.white : PdaColors.warning,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: done
              ? PdaColors.line
              : PdaColors.onWarning.withValues(alpha: 0.3),
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          Icon(
            done ? Icons.check_circle : Icons.place_outlined,
            color: done ? theme.colorScheme.primary : PdaColors.onWarning,
          ),
          const SizedBox(width: 8),
          if (zone case final z?) ...[
            ZoneChip(code: z, text: _zoneName(l10n, z)),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              code ?? l10n.riLocationNeeded,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
