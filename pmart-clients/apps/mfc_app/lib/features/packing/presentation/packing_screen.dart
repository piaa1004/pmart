import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_ui/pmart_ui.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../work/domain/work.dart';
import '../../work/presentation/work_screens.dart' show backToSession;
import '../../../shared/printer/label.dart';
import '../../../shared/field_widgets.dart';
import '../../../shared/pda_sheet.dart';
import '../../../shared/pda_theme.dart';
import '../../../shared/product_hints.dart';
import '../../../shared/printer/printer_ui.dart';
import '../../../shared/printer/reprint.dart';
import '../../../shared/scanner/scan_input.dart';
import '../../../shared/scanner/scanner.dart';
import '../../../shared/ui_state_of.dart';
import '../../tasks/domain/task_list.dart';
import '../../tasks/presentation/task_controllers.dart';
import '../domain/packing.dart';
import 'packing_controller.dart';

String zoneText(AppLocalizations l10n, TemperatureZone z) => switch (z) {
  TemperatureZone.chilled => l10n.zoneChilled,
  TemperatureZone.frozen => l10n.zoneFrozen,
  TemperatureZone.ambient => l10n.zoneAmbient,
};

String storageZoneText(AppLocalizations l10n, StorageZone z) =>
    zoneText(l10n, TemperatureZone.values.byName(z.name));

String packScanText(AppLocalizations l10n, PackScan r) => switch (r) {
  PackScan.matched => '',
  PackScan.wrongItem => l10n.packWrongItem,
  PackScan.overExpected => l10n.packOver,
  PackScan.otherZone => l10n.packOtherZone,
};

String packageStateText(AppLocalizations l10n, PackageState s) => switch (s) {
  PackageState.open => l10n.pkgOpen,
  PackageState.sealed => l10n.pkgSealed,
  PackageState.handedOver => l10n.pkgHandedOver,
  PackageState.invalidated => l10n.pkgInvalidated,
  PackageState.voided => l10n.pkgVoided,
  PackageState.unknown => l10n.tsUnknown,
};

/// 패킹(WK-07). 유효 포장 합계 = 확정 피킹량이어야 준비 완료다(서버 판정).
class PackingScreen extends ConsumerStatefulWidget {
  const PackingScreen({super.key, required this.taskId});

  final String taskId;

  @override
  ConsumerState<PackingScreen> createState() => _PackingScreenState();
}

class _PackingScreenState extends ConsumerState<PackingScreen> {
  Future<void> _repack(ShipmentView s, PackageView p) async {
    final l10n = AppLocalizations.of(context);
    final reason = await showPdaChoice<RepackReason>(
      context,
      title: l10n.repackTitle,
      choices: [
        for (final r in RepackReason.values)
          PdaChoice(
            value: r,
            tileKey: ValueKey('repack-${r.name}'),
            label: switch (r) {
              RepackReason.damagedBag => l10n.repackDamaged,
              RepackReason.contentChange => l10n.repackContent,
              RepackReason.labelUnreadable => l10n.repackLabel,
              RepackReason.shortageAdjust => l10n.repackShortage,
            },
            icon: switch (r) {
              RepackReason.damagedBag => Icons.broken_image_outlined,
              RepackReason.contentChange => Icons.swap_horiz_rounded,
              RepackReason.labelUnreadable => Icons.qr_code_rounded,
              RepackReason.shortageAdjust =>
                Icons.remove_shopping_cart_outlined,
            },
          ),
      ],
    );
    if (reason == null || !mounted) return;
    final outcome = await ref
        .read(packingProvider(widget.taskId).notifier)
        .repack(s.shipmentId, p, reason);
    if (!mounted) return;
    switch (outcome) {
      case PackRejected():
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.repackRejected)));
      case PackUnknown():
        // 결과 모름을 말없이 넘기지 않는다 — 같은 사유로 다시 누르면 같은 요청으로 확인.
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.repackUnknown)));
      case PackDone():
        break; // 새 라벨은 lastSealed 를 듣는 쪽이 바로 출력한다.
    }
  }

  /// 봉투 나누기: 새 봉투로 옮길 수량을 고른다(주문 줄마다). 하나 이상 옮기고 하나 이상 남겨야 한다.
  Future<void> _split(
    TaskDetailView task,
    ShipmentView s,
    PackageView p,
  ) async {
    final l10n = AppLocalizations.of(context);
    final qtyByLine = <String, int>{};
    for (final c in p.contents) {
      qtyByLine[c.orderLineId] = (qtyByLine[c.orderLineId] ?? 0) + c.qty;
    }
    String nameOf(String ol) {
      final l = task.lines.where((x) => x.orderLineId == ol).firstOrNull;
      return l?.productName ?? l?.sku ?? ol;
    }

    final moved = await showPdaSheet<Map<String, int>>(
      context,
      sheetKey: const ValueKey('split-dialog'),
      title: l10n.splitTitle,
      detail: l10n.splitHelp,
      builder: (_) => _SplitForm(
        lines: [
          for (final e in qtyByLine.entries)
            (id: e.key, name: nameOf(e.key), qty: e.value),
        ],
      ),
    );
    if (moved == null || !mounted) return;
    final outcome = await ref
        .read(packingProvider(widget.taskId).notifier)
        .split(s.shipmentId, p, moved);
    if (!mounted) return;
    switch (outcome) {
      case RegroupDone(:final packages):
        // 새 봉투마다 새 라벨(새 QR) — 옛 라벨은 떼어 낸다.
        final fresh = await ref.read(shipmentProvider(s.shipmentId).future);
        for (final np in packages) {
          if (!mounted) return;
          if (np.qrCode != null) {
            await printPackageLabel(context, ref, PackageLabel.of(fresh, np));
          }
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.splitDone(packages.length))),
          );
        }
      case RegroupRejected(:final code):
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              code == PackProblemCode.contentMismatch
                  ? l10n.splitMismatch
                  : l10n.splitRejected,
            ),
          ),
        );
      case RegroupUnknown():
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.splitUnknown)));
    }
  }

  Widget _scanError(AppLocalizations l10n, ThemeData theme, PackingState p) =>
      SizedBox(
        height: 20,
        child: switch (p.stepError) {
          final e? => Text(
            switch (e) {
              PackStepError.notStation => l10n.packNotStation,
              PackStepError.notCart => l10n.pickNotCart,
              PackStepError.otherCart => l10n.packOtherCart,
              PackStepError.notRack => l10n.packNotRack,
              PackStepError.notFinished => l10n.packNotFinished,
              PackStepError.finishCheckFailed => l10n.packFinishCheckFailed,
            },
            key: const ValueKey('pack-step-error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
          null => null,
        },
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final taskValue = ref.watch(taskDetailProvider(widget.taskId));
    final packing = ref.watch(packingProvider(widget.taskId));
    final ctl = ref.read(packingProvider(widget.taskId).notifier);
    // 밀봉되면 라벨을 바로 출력한다(같은 포장 ID·QR). 다시 출력은 포장 목록의 버튼.
    ref.listen(packingProvider(widget.taskId).select((s) => s.lastSealed), (
      prev,
      next,
    ) async {
      final id = taskValue.value?.shipmentId;
      if (next == null || next.packageId == prev?.packageId || id == null) {
        return;
      }
      final s = await ref.read(shipmentProvider(id).future);
      if (!mounted || next.qrCode == null) return;
      await printPackageLabel(this.context, ref, PackageLabel.of(s, next));
    });
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(title: Text(l10n.packingTitle)),
      body: UiStateView<TaskDetailView>(
        state: uiStateOf(taskValue),
        onRetry: () => ref.invalidate(taskDetailProvider(widget.taskId)),
        ready: (context, task) {
          final shipmentId = task.shipmentId;
          if (shipmentId == null) return Center(child: Text(l10n.noShipment));
          final shipmentValue = ref.watch(shipmentProvider(shipmentId));
          return UiStateView<ShipmentView>(
            state: uiStateOf(shipmentValue),
            onRetry: () => ref.invalidate(shipmentProvider(shipmentId)),
            ready: (context, s) {
              // 패킹 중 주문 취소 — 서버가 출고를 CANCELLED 로, 밀봉 포장은 무효로 바꾸고 취소품 복귀 작업을 따로 만든다.
              // 더 담거나 밀봉하지 않게 결과 화면만(스캔 칸 없음).
              if (s.state == ShipmentState.cancelled) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: OrderCancelledView(
                    key: const ValueKey('pack-cancelled'),
                    returnHint: true,
                    onNext: () async =>
                        backToSession(context, WorkArea.pickPack),
                  ),
                );
              }
              if (packing.packingFinished) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: ResultView(
                    key: const ValueKey('packing-finished'),
                    icon: Icons.check_circle,
                    text: l10n.packingFinished,
                    detail: l10n.packingFinishedRack(packing.rack ?? '-'),
                    action: l10n.nextTask,
                    onAction: () async =>
                        backToSession(context, WorkArea.pickPack),
                  ),
                );
              }
              final ready = s.state == ShipmentState.ready;
              final expectedCart = ref.watch(orderCartProvider)[shipmentId];
              // 지금 단계: 패킹대 → 장바구니 → 배차 요청 → 담기 → 출하대기 랙.
              final step = packing.station == null
                  ? 0
                  : packing.cart == null
                  ? 1
                  : s.dispatchRequest == null
                  ? 2
                  : !ready
                  ? 3
                  : 4;
              // 시안 pda-preview.html: 위 = 단계·주문·큰 제목·카드, 아래 고정 칸(actions) = 스캔·주 버튼.
              final actions = <Widget>[];
              final children = <Widget>[
                StepHeader(
                  names: [
                    l10n.packStepStation,
                    l10n.packStepCart,
                    l10n.packStepDispatch,
                    l10n.packStepBag,
                    l10n.packStepRack,
                  ],
                  current: step,
                  // 담기는 상품 목록이 길다 — 이전·다음 줄을 빼고 목록을 올린다
                  trail: step != 3,
                ),
                // 어느 주문인지 — 장바구니·패킹대 확인 전에도 보인다. 주문번호·배차·포장 완료 예정은 작업자가
                // 라이더·관리자와 맞춰 보는 값이라 회색 작은 글씨 대신 카드로 크게(사용자 2026-11-20).
                _OrderCard(
                  orderNumber: s.orderNumber ?? s.orderId ?? shipmentId,
                  // 취소된 수량(부분 결품)은 담을 것이 아니다 — 종류·개수 모두 빼고 센다.
                  summary: l10n.packOrderItems(
                    task.lines.where((l) => packQtyOf(l) > 0).length,
                    task.lines.fold(0, (n, l) => n + packQtyOf(l)),
                  ),
                  readyAt: switch (s.dispatchRequest) {
                    final d? when step >= 3 => formatSeoulTime(
                      d.estimatedReadyAt,
                    ),
                    _ => null,
                  },
                ),
                const SizedBox(height: 14),
              ];
              switch (step) {
                case 0:
                  children.addAll([
                    ScanPrompt(
                      key: const ValueKey('target-station'),
                      text: l10n.packStationTitle,
                      detail: l10n.packScanStation,
                    ),
                    _scanError(l10n, theme, packing),
                  ]);
                  actions.add(
                    ScanInput(
                      id: 'station-scan',
                      done: false, // 찍으면 다음 단계로
                      testValues: [
                        for (final x in const ['PAK-C-01', 'PAK-C-02'])
                          TestScan(l10n.tsStation, x),
                        TestScan(l10n.tsWrong, 'C-S1-01-1-01'),
                      ],
                      label: l10n.packScanStationBtn,
                      cameraTitle: l10n.packingTitle,
                      continuous: false,
                      autofocus: false,
                      onScan: (c) => ctl.scanStation(c)
                          ? const ScanFeedback.ok()
                          : ScanFeedback.error(l10n.packNotStation),
                    ),
                  );
                case 1:
                  children.addAll([
                    ScanPrompt(
                      key: const ValueKey('target-cart'),
                      text: l10n.packCartTitle,
                      detail: l10n.packStationConfirmed(packing.station!),
                    ),
                    if (expectedCart != null)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.shopping_cart_outlined,
                                color: PdaColors.primary,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                expectedCart,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    _scanError(l10n, theme, packing),
                  ]);
                  actions.add(
                    ScanInput(
                      id: 'pack-cart-scan',
                      done: false, // 찍으면 다음 단계로
                      testValues: [
                        TestScan(l10n.tsCart, expectedCart ?? 'CRT-C-01'),
                        TestScan(l10n.tsOtherCart, 'CRT-C-09'),
                      ],
                      label: l10n.packScanCartBtn,
                      cameraTitle: l10n.packingTitle,
                      continuous: false,
                      autofocus: false,
                      onScan: (c) => ctl.scanCart(c, expected: expectedCart)
                          ? const ScanFeedback.ok()
                          : ScanFeedback.error(l10n.packOtherCart),
                    ),
                  );
                case 2:
                  // D-5: 포장을 시작하면 예상 포장 시간과 함께 배차를 요청한다(직원 요청만).
                  children.addAll([
                    ScanPrompt(
                      text: l10n.packMinutesTitle,
                      detail: l10n.packDispatchFirst,
                    ),
                    DispatchSection(taskId: widget.taskId, shipment: s),
                  ]);
                case 3:
                  final sealedCount = s.packages
                      .where(
                        (p) =>
                            p.state == PackageState.sealed ||
                            p.state == PackageState.handedOver,
                      )
                      .length;
                  final inBag = packing.bag.values.fold(0, (a, b) => a + b);
                  final leftAfter = ctl.leftAfterBag(task, s);
                  final zone = ctl.bagZone(task);
                  final full = ctl.bagFull(task, s);
                  children.addAll([
                    // 봉투 번호 + 지금 봉투 온도대(크게 — 다른 온도대를 섞지 않게, 사용자 2026-11-20).
                    Row(
                      children: [
                        Text(
                          l10n.packBagNo(sealedCount + 1),
                          key: const ValueKey('bag-no'),
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.6,
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (zone != null)
                          ZoneChip(
                            key: const ValueKey('bag-zone'),
                            code: zone.name,
                            text: l10n.bagZone(storageZoneText(l10n, zone)),
                            large: true,
                          ),
                      ],
                    ),
                    if (zone == null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          ctl.zonesKnown(task)
                              ? l10n.bagZoneEmpty
                              : l10n.zoneUnknownPick,
                          key: const ValueKey('bag-zone-empty'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: PdaColors.body,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    Wrap(
                      key: const ValueKey('pack-split-progress'),
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        StatBox(
                          label: l10n.packInBagLabel,
                          value: l10n.countN(inBag),
                          valueKey: const ValueKey('bag-in'),
                          strong: true,
                        ),
                        StatBox(
                          label: l10n.packLeftLabel,
                          value: l10n.countN(leftAfter + inBag),
                          valueKey: const ValueKey('bag-left'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (sealedCount > 0 && inBag == 0 && !packing.sealUnknown)
                      NoticeBox(
                        textKey: const ValueKey('pack-next-bag'),
                        text: l10n.packNextBag(sealedCount, leftAfter),
                      )
                    else if (sealedCount == 0 && inBag == 0)
                      NoticeBox(
                        textKey: const ValueKey('pack-split-hint'),
                        text: l10n.packSplitHint,
                      )
                    else if (full)
                      NoticeBox(
                        textKey: const ValueKey('pack-bag-full'),
                        icon: Icons.check_rounded,
                        text: leftAfter > 0 && zone != null
                            ? l10n.packZoneFull(storageZoneText(l10n, zone))
                            : l10n.packAllIn,
                      ),
                    if (!ctl.zonesKnown(task))
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: SegmentedButton<TemperatureZone>(
                          key: const ValueKey('zone-select'),
                          segments: [
                            for (final z in TemperatureZone.values)
                              ButtonSegment(
                                value: z,
                                label: Text(zoneText(l10n, z)),
                              ),
                          ],
                          selected: {packing.zone},
                          onSelectionChanged: (v) => ctl.setZone(v.first),
                        ),
                      ),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Column(
                          children: [
                            for (final (i, l) in [
                              for (final l in task.lines)
                                if (ctl.room(l, s) > 0 ||
                                    packing.inBag(l.orderLineId) > 0)
                                  l,
                            ].indexed) ...[
                              if (i > 0) const Divider(),
                              Padding(
                                key: ValueKey('pack-line-${l.orderLineId}'),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                // 다른 온도대는 다음 봉투 차례 — 흐리게
                                child: Opacity(
                                  opacity:
                                      zone != null &&
                                          ctl.zoneOf(l) != null &&
                                          ctl.zoneOf(l) != zone
                                      ? 0.4
                                      : 1,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        // 온도대는 이름 옆(길면 아래로) — 상품이 한 화면에 더 들어온다
                                        child: Wrap(
                                          spacing: 8,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              l.productName ?? l.sku,
                                              style: theme.textTheme.titleSmall,
                                            ),
                                            if (ctl.zoneOf(l) case final z?)
                                              Text(
                                                storageZoneText(l10n, z),
                                                style: theme
                                                    .textTheme
                                                    .labelMedium
                                                    ?.copyWith(
                                                      color: PdaColors.body,
                                                    ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        l10n.packLineLeft(
                                          packing.inBag(l.orderLineId),
                                          ctl.room(l, s) +
                                              packing.inBag(l.orderLineId),
                                        ),
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (packing.lastScan != null &&
                        packing.lastScan != PackScan.matched)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          packScanText(l10n, packing.lastScan!),
                          key: const ValueKey('pack-scan-error'),
                          style: TextStyle(
                            color: theme.colorScheme.error,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (packing.sealUnknown)
                      Text(
                        l10n.sealUnknown,
                        key: const ValueKey('seal-unknown'),
                      ),
                    if (packing.rejectCode case final c?)
                      Text(
                        c == PackProblemCode.contentMismatch
                            ? l10n.sealMismatch
                            : l10n.sealRejected,
                        key: const ValueKey('seal-rejected'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                  ]);
                  actions.addAll([
                    ScanInput(
                      id: 'pack-scan',
                      done: full,
                      enabled: !packing.busy && !packing.sealUnknown,
                      reprint: [
                        for (final l in task.lines)
                          ReprintTarget(
                            sku: l.sku,
                            name: l.productName,
                            barcode: l.barcode,
                          ),
                      ],
                      testValues: [
                        for (final l in task.lines)
                          if (l.barcode case final bc?)
                            TestScan(l.productName ?? l.sku, bc),
                        TestScan(l10n.tsWrong, '0000000000000'),
                      ],
                      label: l10n.pickScanItem,
                      cameraTitle: l10n.packCameraTitle,
                      // 피킹처럼 한 번에 하나 — 맞게 인식하면 카메라를 내린다(사용자 2026-11-19). 한 번 스캔 = 1개.
                      continuous: false,
                      onScan: (code) => switch (ctl.scan(task, s, code)) {
                        PackScan.matched => const ScanFeedback.ok(),
                        final r => ScanFeedback.error(packScanText(l10n, r)),
                      },
                    ),
                    CommandButton(
                      key: const ValueKey('seal'),
                      busy: packing.busy,
                      // 담을 것이 남았으면 스캔이 주 단추, 밀봉은 보조. 다 담으면 밀봉만 눌린다.
                      secondary: inBag > 0 && !full && !packing.sealUnknown,
                      label: packing.sealUnknown
                          ? l10n.checkAgain
                          : inBag > 0 && leftAfter > 0
                          ? l10n.sealPartial
                          : l10n.seal,
                      onPressed: (packing.bag.isNotEmpty || packing.sealUnknown)
                          ? () => ctl.seal(task, s)
                          : null,
                    ),
                  ]);
                default:
                  // 5. 라벨 붙인 봉투를 출하대기 랙에 올리고 랙을 찍는다(업무 문서 §7-6 13단계).
                  children.addAll([
                    ScanPrompt(
                      key: const ValueKey('target-rack'),
                      text: packing.rack == null
                          ? l10n.packRackTitle
                          : l10n.packRackDoneTitle,
                      detail: l10n.packToRack(
                        s.packages
                            .where((p) => p.state == PackageState.sealed)
                            .length,
                      ),
                    ),
                    DoneLine(
                      text: l10n.shipmentReady,
                      textKey: const ValueKey('shipment-state'),
                    ),
                    if (packing.rack case final rack?)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: TargetLine(
                            label: l10n.packStepRack,
                            code: rack,
                            confirmed: true,
                          ),
                        ),
                      ),
                    if (packing.stageBusy && packing.rackPending != null)
                      Text(
                        l10n.packStageBusy(packing.rackPending!),
                        key: const ValueKey('stage-busy'),
                      ),
                    if (packing.stageUnknown)
                      Text(
                        l10n.packStageUnknown,
                        key: const ValueKey('stage-unknown'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    if (packing.stageRejectCode case final code?)
                      Text(
                        switch (code) {
                          PackProblemCode.stagingRejected => l10n.packNotRack,
                          PackProblemCode.invalidState => l10n.packStageInvalid,
                          _ => l10n.packStageRejected(code),
                        },
                        key: const ValueKey('stage-rejected'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    _scanError(l10n, theme, packing),
                  ]);
                  actions.addAll([
                    // 결과를 모르면 같은 키로 다시 확인(새로 찍지 않는다)
                    if (packing.stageUnknown)
                      CommandButton(
                        key: const ValueKey('stage-recheck'),
                        busy: packing.stageBusy,
                        label: l10n.checkAgain,
                        onPressed: () => ctl.stage(s),
                      )
                    else if (packing.rack == null)
                      ScanInput(
                        id: 'rack-scan',
                        done: false, // 찍으면 다음 단계로
                        testValues: [
                          TestScan(l10n.tsRack, 'DSP-A-01'),
                          TestScan(l10n.tsWrong, 'PAK-C-01'),
                        ],
                        label: l10n.packScanRackBtn,
                        cameraTitle: l10n.packingTitle,
                        continuous: false,
                        autofocus: false,
                        onScan: (c) => ctl.scanRack(c, s)
                            ? const ScanFeedback.ok()
                            : ScanFeedback.error(l10n.packNotRack),
                      ),
                    FilledButton(
                      key: const ValueKey('finish-packing'),
                      onPressed:
                          packing.rack == null ||
                              packing.busy ||
                              packing.stageBusy
                          ? null
                          : () => ctl.finish(task, s),
                      child: Text(l10n.finishPacking),
                    ),
                  ]);
              }
              // 밀봉한 포장(라벨 다시 출력·재포장).
              if (s.packages.isNotEmpty && step >= 3) {
                children.addAll([
                  const Divider(height: 24),
                  Text(l10n.packagesTitle, style: theme.textTheme.titleSmall),
                  // 봉투마다 카드 한 장: 위에 상태·온도대·QR, 아래에 버튼(항상 왼쪽부터 같은 자리).
                  for (final (p, buttons) in [
                    for (final p in s.packages)
                      (
                        p,
                        <(String, String, VoidCallback)>[
                          if (p.state == PackageState.sealed &&
                              p.qrCode != null)
                            (
                              'print-${p.packageId}',
                              l10n.printLabel,
                              () => printPackageLabel(
                                context,
                                ref,
                                PackageLabel.of(s, p),
                              ),
                            ),
                          if (p.canRepack &&
                              p.contents.fold(0, (n, c) => n + c.qty) >= 2)
                            (
                              'split-${p.packageId}',
                              l10n.splitPackage,
                              () => _split(task, s, p),
                            ),
                          if (p.canRepack)
                            (
                              'repack-${p.packageId}',
                              l10n.repack,
                              () => _repack(s, p),
                            ),
                        ],
                      ),
                  ])
                    Card(
                      key: ValueKey('package-${p.packageId}'),
                      margin: const EdgeInsets.only(top: 10),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap:
                            p.state == PackageState.sealed ||
                                p.state == PackageState.handedOver
                            ? () => context.push(
                                '/packages/${p.packageId}/handover',
                              )
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.inventory_2_outlined,
                                    size: 20,
                                    color: theme.colorScheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      [
                                        packageStateText(l10n, p.state),
                                        if (p.temperatureZone case final z?)
                                          zoneText(
                                            l10n,
                                            TemperatureZone.values.byName(
                                              z.toLowerCase(),
                                            ),
                                          ),
                                      ].join(' · '),
                                      style: theme.textTheme.titleSmall,
                                    ),
                                  ),
                                  // 포장 번호 = 라벨의 인계 번호(4자리, 예전 포장 6자리)(ADR-0070 — QR 원문·포장 ID 대신).
                                  Text(
                                    p.handoverCode ?? l10n.packNoHandoverCode,
                                    key: ValueKey('pkg-code-${p.packageId}'),
                                    style: p.handoverCode != null
                                        ? theme.textTheme.titleMedium?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 2,
                                          )
                                        : theme.textTheme.bodySmall?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                  ),
                                ],
                              ),
                              if (buttons.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Row(
                                    children: [
                                      for (final (i, (key, text, onTap))
                                          in buttons.indexed) ...[
                                        if (i > 0) const SizedBox(width: 8),
                                        Expanded(
                                          child: OutlinedButton(
                                            key: ValueKey(key),
                                            style: OutlinedButton.styleFrom(
                                              minimumSize: const Size(0, 46),
                                              padding: EdgeInsets.zero,
                                              foregroundColor: PdaColors.ink,
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              textStyle: const TextStyle(
                                                fontFamily: PdaTheme.fontFamily,
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            onPressed: onTap,
                                            child: Text(text),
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
                    ),
                ]);
              }
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: children,
                    ),
                  ),
                  ActionBar(children: actions),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// 피킹·패킹 중 주문 취소 결과 — "주문이 취소됐어요" + [다음 작업](결과 화면 모양, 스캔 칸 없음).
/// 집은 상품은 서버가 따로 만드는 취소품 복귀 작업으로 선반에 돌린다 — [returnHint] 면 그 안내 한 줄.
class OrderCancelledView extends StatelessWidget {
  const OrderCancelledView({
    super.key,
    required this.returnHint,
    required this.onNext,
    this.below = const [],
  });

  final bool returnHint;
  final Future<void> Function() onNext;

  /// 안내 아래에 더 둘 것(거절된 실적 등).
  final List<Widget> below;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ResultView(
          icon: Icons.cancel_outlined,
          text: l10n.pickOrderCancelled,
          action: l10n.nextTask,
          onAction: onNext,
        ),
        if (returnHint)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(
              l10n.pickCancelledReturn,
              key: const ValueKey('order-cancelled-return'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: PdaColors.body,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ...below,
      ],
    );
  }
}

/// 예상 포장 시간 선택지(분). 계약 범위 1~180.
const packMinuteChoices = [5, 10, 15, 20, 30];

/// 배차 요청 — 직원 요청만 쓴다(자동 요청 없음, 2026-11-10). 서버에 요청이 있으면 그것만 보이고,
/// 없으면 예상 포장 시간을 받아 요청한다. 서버가 자동 요청(AUTO_ON_READY)을 보내면 숨기지 않고 알린다.
class DispatchSection extends ConsumerStatefulWidget {
  const DispatchSection({
    super.key,
    required this.taskId,
    required this.shipment,
  });

  final String taskId;
  final ShipmentView shipment;

  @override
  ConsumerState<DispatchSection> createState() => _DispatchSectionState();
}

class _DispatchSectionState extends ConsumerState<DispatchSection> {
  int? _minutes;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final packing = ref.watch(packingProvider(widget.taskId));
    final ctl = ref.read(packingProvider(widget.taskId).notifier);
    final shipmentId = widget.shipment.shipmentId;

    if (widget.shipment.dispatchRequest case final d?) {
      return Card(
        key: const ValueKey('dispatch-requested'),
        color: d.trigger == DispatchTrigger.manual
            ? null
            : theme.colorScheme.errorContainer,
        child: ListTile(
          leading: const Icon(Icons.delivery_dining),
          title: Text(
            d.trigger == DispatchTrigger.manual
                ? l10n.dispatchRequested
                : l10n.dispatchRequestedAuto,
          ),
          subtitle: Text(
            l10n.dispatchReadyAt(formatSeoulTime(d.estimatedReadyAt)),
          ),
        ),
      );
    }

    final minutes = _minutes;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 자동 요청이 없어 직원이 잊으면 배차가 시작되지 않는다.
          if (widget.shipment.state == ShipmentState.ready &&
              !packing.dispatchUnknown)
            Text(
              l10n.dispatchMissing,
              key: const ValueKey('dispatch-missing'),
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          // PDA 에서는 키보드 대신 버튼으로 고른다.
          if (!packing.dispatchUnknown) ...[
            Text(l10n.packMinutesLabel, style: theme.textTheme.labelLarge),
            Wrap(
              spacing: 8,
              children: [
                for (final m in packMinuteChoices)
                  ChoiceChip(
                    key: ValueKey('pack-min-$m'),
                    label: Text(l10n.minutesN(m)),
                    selected: _minutes == m,
                    onSelected: (_) => setState(() => _minutes = m),
                  ),
              ],
            ),
          ],
          if (packing.dispatchUnknown)
            Text(l10n.dispatchUnknown, key: const ValueKey('dispatch-unknown')),
          if (packing.dispatchRejectCode case final c?)
            Text(
              c == PackProblemCode.invalidState
                  ? l10n.dispatchInvalidState
                  : l10n.dispatchRejected,
              key: const ValueKey('dispatch-rejected'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          const SizedBox(height: 10),
          CommandButton(
            key: const ValueKey('request-dispatch'),
            busy: packing.dispatchBusy,
            label: packing.dispatchUnknown
                ? l10n.checkAgain
                : l10n.requestDispatch,
            onPressed: packing.dispatchUnknown
                ? () => ctl.recheckDispatch(shipmentId)
                : minutes != null
                ? () => ctl.requestDispatch(shipmentId, minutes)
                : null,
          ),
        ],
      ),
    );
  }
}

/// 패킹 머리 주문 카드 — 주문번호(크게)·상품 수, 배차 요청 뒤에는 "배차 요청함" 칩과 포장 완료 예정 시각.
class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.orderNumber,
    required this.summary,
    this.readyAt,
  });

  final String orderNumber;
  final String summary;
  final String? readyAt;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('pack-order'),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      // 흰 바탕 — 보라는 지금 단계와 누를 버튼에만 남겨 눈에 띄게
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PdaColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.packOrderLabel,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: PdaColors.muted,
                      ),
                    ),
                    Text(
                      orderNumber,
                      key: const ValueKey('pack-order-number'),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: PdaColors.ink,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                summary,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: PdaColors.ink,
                ),
              ),
            ],
          ),
          if (readyAt case final t?) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1, color: PdaColors.line),
            ),
            Row(
              key: const ValueKey('dispatch-requested'),
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: PdaColors.okSoft,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    l10n.packDispatchChip,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: PdaColors.okInk,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                // 시각이 "오후 12:05"처럼 길면 4px 넘쳤다(시험 시각에 따라) — 좁으면 줄여 한 줄에.
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          l10n.packReadyAtLabel,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: PdaColors.muted,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          t,
                          key: const ValueKey('pack-ready-at'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: PdaColors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 봉투 나누기 창 안 — 위에 두 봉투의 수(이 봉투 → 새 봉투), 아래 상품마다 옮길 수.
class _SplitForm extends StatefulWidget {
  const _SplitForm({required this.lines});

  final List<({String id, String name, int qty})> lines;

  @override
  State<_SplitForm> createState() => _SplitFormState();
}

class _SplitFormState extends State<_SplitForm> {
  late final _moved = <String, int>{for (final l in widget.lines) l.id: 0};

  Widget _bag(String label, int n, {required bool strong}) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        color: strong ? PdaColors.softer : PdaColors.soft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(
              color: PdaColors.body,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            AppLocalizations.of(context).countN(n),
            style: TextStyle(
              color: strong ? PdaColors.primary : PdaColors.ink,
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _step(String key, IconData icon, VoidCallback? onTap) =>
      SizedBox.square(
        dimension: 48,
        child: IconButton.outlined(
          key: ValueKey(key),
          style: IconButton.styleFrom(
            foregroundColor: PdaColors.ink,
            side: const BorderSide(color: PdaColors.line, width: 1.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onPressed: onTap,
          icon: Icon(icon, size: 24),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final total = widget.lines.fold(0, (n, l) => n + l.qty);
    final n = _moved.values.fold(0, (a, b) => a + b);
    final ok = n >= 1 && n < total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _bag(l10n.splitKeep, total - n, strong: false),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Icon(Icons.arrow_forward_rounded, color: PdaColors.muted),
            ),
            _bag(l10n.splitNew, n, strong: true),
          ],
        ),
        const SizedBox(height: 8),
        for (final (i, l) in widget.lines.indexed) ...[
          if (i > 0) const Divider(height: 1, color: PdaColors.line),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 이름 한 줄, 그 아래 오른쪽에 수량 단추(상품마다 같은 자리)
                Text(
                  l.name,
                  style: const TextStyle(
                    color: PdaColors.ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _step(
                      'split-less-${l.id}',
                      Icons.remove_rounded,
                      _moved[l.id]! > 0
                          ? () =>
                                setState(() => _moved[l.id] = _moved[l.id]! - 1)
                          : null,
                    ),
                    SizedBox(
                      width: 64,
                      child: Text(
                        l10n.splitLineQty(_moved[l.id]!, l.qty),
                        key: ValueKey('split-qty-${l.id}'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: PdaColors.ink,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    _step(
                      'split-more-${l.id}',
                      Icons.add_rounded,
                      _moved[l.id]! < l.qty
                          ? () =>
                                setState(() => _moved[l.id] = _moved[l.id]! + 1)
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        // 안내 줄 높이를 늘 두어 아래 단추 자리가 움직이지 않는다
        SizedBox(
          height: 30,
          child: ok
              ? null
              : Text(
                  n == 0 ? l10n.splitNone : l10n.splitInvalid,
                  key: const ValueKey('split-invalid'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: n == 0 ? PdaColors.muted : PdaColors.danger,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
        const SizedBox(height: 6),
        FilledButton(
          key: const ValueKey('split-confirm'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(60),
            textStyle: const TextStyle(
              fontFamily: PdaTheme.fontFamily,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          onPressed: ok ? () => Navigator.of(context).pop({..._moved}) : null,
          child: Text(l10n.splitConfirm),
        ),
      ],
    );
  }
}
