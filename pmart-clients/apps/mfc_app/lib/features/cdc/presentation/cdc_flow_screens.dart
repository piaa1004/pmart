import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/field_widgets.dart';
import '../../../shared/pda_motion.dart';
import '../../../shared/pda_theme.dart';
import '../../../shared/providers.dart';
import '../../../shared/scanner/scan_input.dart';
import '../../../shared/scanner/scanner.dart';
import '../data/cdc_flow_repository.dart';
import '../domain/cdc_flow.dart';
import 'cdc_home.dart';
import 'cdc_location.dart';
import 'cdc_widgets.dart';

/// DC 분배·검품·상차·지게차 적치 — MFC 업무 화면과 같은 흐름(단계 알약·진행 막대·큰 지시·스캔 칸·완료 표시).
/// 사용자 2026-11-26 "업무화면 다 만들어", "mfc 쪽 업무화면 참고해봐".
/// 분배·검품·상차는 계약이 TRF·LPN 단위(cdc-outbound results)라 피킹 끝난 TRF 를 고른 뒤 스캔으로 진행한다.
/// 결과 등록은 202 접수 — 보낸 뒤 서버 값을 다시 읽어 그것만 보인다.
final cdcFlowRepositoryProvider = Provider<CdcFlowRepository>(
  (ref) => switch (ref.watch(envProvider)) {
    PmartEnv.mock => MockCdcFlowRepository(),
    PmartEnv.local => ApiCdcFlowRepository(ref.watch(dioProvider)),
  },
);

/// BOX 줄 아래 — 상품 번호(SKU) 대신 모두 몇 개인지만(2026-12-10 사용자 "상차 등록할 때 E-0000172 가 왜 따로 뜨나").
String? _contents(AppLocalizations l10n, CdcLpn l) {
  final n = l.contents.fold<int>(0, (a, c) => a + c.qty);
  return n == 0 ? null : l10n.cdcBoxQty(n); // 내용 없는 회수 상자는 "0개"를 보이지 않는다
}

/// 피킹 끝난 TRF 고르기(분배·검품·상차 첫 단계)
/// 분배·패킹 TRF 목록 표시(저장소 [CdcFlowRepository.sortTransfers] — 덜 담은 INSPECTED 도 넣는다)
const sortStates = ['PICKED', 'SORTED'];

class _TrfPick extends ConsumerStatefulWidget {
  const _TrfPick({
    required this.steps,
    required this.onPick,
    required this.states,
    required this.emptyText,
  });

  final List<String> steps;

  /// 이 화면이 다루는 TRF 상태(분배·패킹 PICKED·SORTED, 검품 SORTED·INSPECTED)
  final List<String> states;
  final String emptyText;
  final ValueChanged<CdcTrf> onPick;

  @override
  ConsumerState<_TrfPick> createState() => _TrfPickState();
}

class _TrfPickState extends ConsumerState<_TrfPick> {
  AsyncValue<List<CdcTrf>> _trfs = const AsyncLoading();

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() => _trfs = const AsyncLoading());
    final v = await AsyncValue.guard(
      () => widget.states == sortStates
          ? ref.read(cdcFlowRepositoryProvider).sortTransfers(cdcCenterOf(ref))
          : ref
                .read(cdcFlowRepositoryProvider)
                .transfers(cdcCenterOf(ref), widget.states),
    );
    if (mounted) setState(() => _trfs = v);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return switch (_trfs) {
      AsyncData(:final value) when value.isEmpty => CdcCenterNotice(
        key: const ValueKey('cdc-empty'),
        icon: Icons.hourglass_empty,
        text: widget.emptyText,
        action: FilledButton(
          key: const ValueKey('cdc-reload'),
          onPressed: _load,
          child: Text(l10n.nextRetry),
        ),
      ),
      AsyncData(:final value) => cdcStepBody(
        step: 'trf',
        body: [
          StepHeader(names: widget.steps, current: 0),
          ScanPrompt(text: l10n.cdcTrfTitle),
          for (final (i, t) in value.indexed)
            EnterFade(
              key: ValueKey('fade-${t.trfId}'),
              index: i,
              child: _TrfCard(
                key: ValueKey('cdc-trf-${t.trfId}'),
                trf: t,
                onTap: () => widget.onPick(t),
              ),
            ),
        ],
        actions: const [],
      ),

      AsyncError() => CdcCenterNotice(
        icon: Icons.cloud_off,
        text: l10n.cdcLoadFailed,
        action: FilledButton(
          key: const ValueKey('cdc-reload'),
          onPressed: _load,
          child: Text(l10n.retry),
        ),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

class _TrfCard extends StatelessWidget {
  const _TrfCard({super.key, required this.trf, required this.onTap});

  final CdcTrf trf;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Pressable(
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: PdaColors.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          trf.label,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          trf.mfcId,
                          style: const TextStyle(
                            color: PdaColors.muted,
                            fontSize: 14.5,
                          ),
                        ),
                        const SizedBox(height: 8),
                        // 기한은 옅은 보라 알약(2026-12-10 기준 화면)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: PdaColors.lilac,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            l10n.cdcPickDue(formatSeoulDateTime(trf.dueAt)),
                            style: const TextStyle(
                              color: PdaColors.tagInk,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // 기준 화면: 숫자 30 굵게 + 아래 회색 "집음"
                      Text(
                        '${trf.pickedQty}',
                        style: const TextStyle(
                          color: PdaColors.ink,
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.8,
                          height: 1.1,
                        ),
                      ),
                      Text(
                        l10n.cdcTrfPickedLabel,
                        style: const TextStyle(
                          color: PdaColors.muted,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_right, color: PdaColors.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 화면 틀 — 위 제목(업무·TRF), 뒤로 가면 한 단계 앞으로
class _Frame extends StatelessWidget {
  const _Frame({
    required this.area,
    required this.title,
    required this.subtitle,
    required this.canPop,
    required this.onBack,
    required this.child,
    this.busy = false,
  });

  final CdcWorkArea area;
  final bool busy;
  final String title;
  final String? subtitle;
  final bool canPop;
  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onBack();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          toolbarHeight: 64,
          titleSpacing: 0, // 기준 화면: 제목이 뒤로 단추 바로 옆(54dp)
          title: Row(
            children: [
              CdcBarIcon(area: area),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 작은 회색 업무 이름 + 굵은 제목(2026-12-10 기준 화면)
                    if (subtitle != null)
                      Text(
                        title,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: PdaColors.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    Text(
                      subtitle ?? title,
                      key: const ValueKey('cdc-flow-title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: PdaColors.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottom: busy
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(3),
                  child: LinearProgressIndicator(minHeight: 3),
                )
              : null,
        ),
        body: SafeArea(child: child),
      ),
    );
  }
}

// ---------------------------------------------------------------- 분배·라인

/// 패킹(박스 닫기) — MFC 한 곳 몫(TRF 하나)을 빈 BOX 에 담아 닫는다. 분배·패킹 메뉴에서 묶음이 TRF 하나면 이 화면이 열린다
/// (사용자 2026-11-26 "분배·패킹을 합쳐줘" — 묶음 피킹은 칸으로 나누고, 한 곳 몫은 바로 BOX 에).
class CdcSortScreen extends ConsumerStatefulWidget {
  const CdcSortScreen({super.key, this.initialTrf, this.onExit});

  /// 분배·패킹 메뉴에서 고른 TRF — 있으면 TRF 고르기 없이 바로
  final CdcTrf? initialTrf;

  /// 뒤로·다른 묶음 — 분배·패킹 묶음 목록으로
  final VoidCallback? onExit;

  @override
  ConsumerState<CdcSortScreen> createState() => _CdcSortScreenState();
}

class _CdcSortScreenState extends ConsumerState<CdcSortScreen> with CdcCommand {
  CdcTrf? _trf;
  AsyncValue<(List<CdcSortItem>, List<CdcLpn>)> _data = const AsyncLoading();
  String? _box;
  String? _zone;

  /// 이 BOX 에 담은 수(줄 키 → 수)
  final _inBox = <String, int>{};
  String? _last;
  String? _scanError;
  String? _notice;

  CdcFlowRepository get _repo => ref.read(cdcFlowRepositoryProvider);

  @override
  void initState() {
    super.initState();
    if (widget.initialTrf case final t?) {
      _trf = t;
      Future.microtask(_load);
    }
  }

  void _exit() {
    if (widget.onExit case final f?) {
      f();
    } else {
      setState(() {
        _trf = null;
        _notice = null;
      });
    }
  }

  Future<void> _load() async {
    final trf = _trf!;
    final had = _data.hasValue;
    setState(() {
      if (had) {
        reloading = true;
      } else {
        _data = const AsyncLoading();
      }
    });
    final v = await AsyncValue.guard(
      () async => (
        await _repo.sortItems(cdcCenterOf(ref), trf),
        await _repo.lpns(cdcCenterOf(ref), trf.trfId),
      ),
    );
    if (mounted) {
      setState(() {
        reloading = false;
        // 다시 읽기 실패면 보던 화면을 그대로 둔다
        if (!(had && v.hasError)) _data = v;
      });
    }
  }

  void _resetBox() {
    _box = null;
    _zone = null;
    _inBox.clear();
    _last = null;
    _scanError = null;
  }

  void _back() => setState(() {
    if (_box != null) {
      _resetBox();
    } else if (widget.onExit != null) {
      widget.onExit!();
    } else {
      _trf = null;
      _notice = null;
      failText = null;
      resend = null;
    }
  });

  ScanFeedback _scanBox(List<CdcLpn> lpns, String code) {
    final l10n = AppLocalizations.of(context);
    final c = code.trim();
    if (lpns.any((l) => l.lpn == c)) {
      setState(() => _scanError = l10n.cdcErrLpnSealed);
      return ScanFeedback.error(l10n.cdcErrLpnSealed);
    }
    setState(() {
      _box = c;
      _scanError = null;
      _notice = null;
    });
    return const ScanFeedback.ok();
  }

  ScanFeedback _scanItem(List<CdcSortItem> items, String code) {
    final l10n = AppLocalizations.of(context);
    final matches = items
        .where((i) => i.remaining > 0 && cdcCodeIsItem(code, i.sku, i.lot))
        .toList();
    if (matches.isEmpty) {
      setState(() => _scanError = l10n.cdcSortNotThisTrf);
      return ScanFeedback.error(l10n.cdcSortNotThisTrf);
    }
    // 같은 상품이 LOT 여럿이면(SKU 스캔) 이 BOX 에 이미 담은 수를 빼고 아직 남은 LOT 부터
    final hit = matches
        .where((i) => (_inBox[i.key] ?? 0) < i.remaining)
        .firstOrNull;
    if (hit == null) {
      setState(() => _scanError = l10n.cdcErrSortExceeds);
      return ScanFeedback.error(l10n.cdcErrSortExceeds);
    }
    final n = (_inBox[hit.key] ?? 0) + 1;
    setState(() {
      _inBox[hit.key] = n;
      _last = hit.key;
      _scanError = null;
    });
    return const ScanFeedback.ok();
  }

  Future<void> _seal(List<CdcSortItem> items) async {
    final l10n = AppLocalizations.of(context);
    final box = _box!;
    final contents = [
      for (final i in items)
        if ((_inBox[i.key] ?? 0) > 0)
          CdcLpnContent(sku: i.sku, lot: i.lot, qty: _inBox[i.key]!),
    ];
    // 뒤처리는 onDone 으로 — 결과 모름 뒤 "다시 보내기"로 성공해도 담은 수량을 비운다.
    await send(
      (key) => _repo.reportSort(
        trf: _trf!,
        workerId: cdcWorkerOf(ref),
        box: CdcBoxDraft(lpn: box, temperatureZone: _zone, contents: contents),
        key: key,
      ),
      reload: _load,
      onDone: () async {
        if (!mounted) return;
        setState(() {
          _resetBox();
          _notice = l10n.cdcSortDone(box);
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final steps = [l10n.cdcStepTrf, l10n.cdcStepBox, l10n.cdcStepItem];
    final trf = _trf;
    return _Frame(
      area: CdcWorkArea.distribute,
      busy: busy || reloading,
      title: l10n.cdcAreaDistribute,
      subtitle: trf == null ? null : l10n.cdcPackSubtitle(trf.label, trf.mfcId),
      canPop: trf == null && widget.onExit == null,
      onBack: _back,
      child: trf == null
          ? _TrfPick(
              states: sortStates,
              emptyText: l10n.cdcTrfEmptySort,
              steps: steps,
              onPick: (t) {
                setState(() => _trf = t);
                _load();
              },
            )
          : switch (_data) {
              AsyncData(:final value) => _work(l10n, steps, value.$1, value.$2),
              AsyncError() => CdcCenterNotice(
                icon: Icons.cloud_off,
                text: l10n.cdcLoadFailed,
                action: FilledButton(
                  key: const ValueKey('cdc-reload'),
                  onPressed: _load,
                  child: Text(l10n.retry),
                ),
              ),
              _ => const Center(child: CircularProgressIndicator()),
            },
    );
  }

  Widget _work(
    AppLocalizations l10n,
    List<String> steps,
    List<CdcSortItem> items,
    List<CdcLpn> lpns,
  ) {
    final picked = items.fold<int>(0, (a, i) => a + i.pickedQty);
    final sorted = items.fold<int>(0, (a, i) => a + i.sortedQty);
    final body = <Widget>[];
    final actions = <Widget>[];
    final left = items.where((i) => i.remaining > 0).toList();
    final step = left.isEmpty
        ? 'done'
        : _box == null
        ? 'box-${lpns.length}'
        : 'items-$_box';
    if (left.isNotEmpty) {
      body.add(StepHeader(names: steps, current: _box == null ? 1 : 2));
    }
    body.add(
      ProgressLine(
        textKey: const ValueKey('cdc-sort-progress'),
        text: l10n.cdcSortProgress(sorted, picked),
        done: sorted,
        total: picked,
      ),
    );
    if (_notice case final n?) {
      body.add(
        NoticeBox(
          text: n,
          textKey: const ValueKey('cdc-notice'),
          icon: Icons.check_rounded,
        ),
      );
    }
    if (left.isEmpty) {
      body.add(
        DoneMark(
          key: const ValueKey('cdc-sort-done'),
          title: l10n.cdcSortAllDone,
          message: l10n.cdcSortBoxes(lpns.length),
        ),
      );
      actions.addAll([
        FilledButton(
          key: const ValueKey('cdc-go-inspect'),
          onPressed: () => context.pushReplacement('/cdc/work/inspect'),
          child: Text(l10n.cdcGoInspect),
        ),
        OutlinedButton(
          key: const ValueKey('cdc-other-trf'),
          onPressed: _exit,
          child: Text(l10n.cdcDistOtherWave),
        ),
      ]);
      return cdcStepBody(step: step, body: body, actions: actions);
    }
    if (_box == null) {
      body.add(
        ScanPrompt(
          text: l10n.cdcSortScanBoxTitle,
          detail: l10n.cdcSortBoxNth(lpns.length + 1),
        ),
      );
      for (final i in left) {
        body.add(
          CdcItemCard(
            key: ValueKey('cdc-sort-${i.key}'),
            name: i.productName ?? i.sku,
            sku: i.sku,
            lot: i.lot,
            qty: i.remaining,
            qtyLabel: l10n.cdcLeftUnit,
          ),
        );
      }
      actions.add(
        ScanInput(
          id: 'cdc-box-scan',
          done: false, // 찍으면 다음 단계로
          label: l10n.cdcScanBox,
          cameraTitle: l10n.cdcScanBox,
          continuous: false,
          autofocus: false,
          testValues: [
            TestScan(l10n.cdcTsNewBox, 'BOX-2611260${lpns.length + 11}'),
            for (final l in lpns) TestScan(l10n.cdcTsUsedBox, l.lpn),
          ],
          onScan: (code) => _scanBox(lpns, code),
        ),
      );
    } else {
      final inBox = _inBox.values.fold<int>(0, (a, n) => a + n);
      body.add(
        ScanPrompt(
          text: l10n.cdcSortScanItemTitle,
          detail: l10n.cdcSortBoxIs(_box!),
        ),
      );
      body.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Wrap(
            spacing: 8,
            children: [
              for (final z in cdcTemperatureZones)
                ChoiceChip(
                  key: ValueKey('cdc-zone-$z'),
                  label: Text(_zoneText(l10n, z)),
                  selected: _zone == z,
                  onSelected: (s) => setState(() => _zone = s ? z : null),
                ),
            ],
          ),
        ),
      );
      for (final i in left) {
        final n = _inBox[i.key] ?? 0;
        body.add(
          CdcReveal(
            trigger: _last == i.key ? n : null,
            child: CdcItemCard(
              key: ValueKey('cdc-sort-${i.key}'),
              name: i.productName ?? i.sku,
              sku: i.sku,
              lot: i.lot,
              qty: i.remaining - n,
              qtyLabel: l10n.cdcLeftUnit,
              footer: n > 0 ? l10n.cdcSortInBox(n) : null,
              emphasize: _last == i.key && i.remaining - n > 0,
              doneLabel: i.remaining - n == 0 ? l10n.cdcSortItemDone : null,
            ),
          ),
        );
      }
      if (_last case final k?) {
        final i = left.where((i) => i.key == k).firstOrNull;
        if (i != null) {
          body.add(
            CountQtyField(
              id: 'cdc-sort-qty',
              label: l10n.cdcSortQtyLabel,
              help: l10n.cdcSortQtyHelp(i.productName ?? i.sku, i.remaining),
              addLabel: l10n.pickQtyAdd,
              value: _inBox[k] ?? 0,
              max: i.remaining,
              onAdd: () => setState(() => _inBox[k] = (_inBox[k] ?? 0) + 1),
              onSet: (v) => setState(() {
                if (v >= 0 && v <= i.remaining) _inBox[k] = v;
              }),
            ),
          );
        }
      }
      // 이 TRF 에 남은 것을 다 담았으면 스캔 칸을 치우고 닫기만(사용자 2026-11-26 "다 담았는데 상품 바코드 칸이 남아 덜 담은 줄")
      final allIn = left.every((i) => (_inBox[i.key] ?? 0) >= i.remaining);
      if (allIn) {
        body.add(
          NoticeBox(
            text: l10n.cdcSortAllIn,
            textKey: const ValueKey('cdc-sort-all-in'),
          ),
        );
      }
      actions.addAll([
        if (resendButton(context) case final b?)
          b
        else
          // 담을 것이 남았으면 봉인은 흰 보조 단추(스캔이 주 단추) — 다 담으면 보라 주 단추(2026-12-10 사용자
          // "봉인 등록을 눌러야 하는지 상품 스캔을 계속해야 하는지 모르겠다"). 남은 게 있어도 BOX 가 차면 닫을 수는 있다
          // 기준 화면: 봉인 단추가 위(자물쇠 + "BOX 닫기(봉인)"), 아직 담을 게 있으면 흰 테두리 단추, 다 담으면 보라 주 단추
          FilledButton.icon(
            key: const ValueKey('cdc-sort-go'),
            style: FilledButton.styleFrom(
              backgroundColor: allIn ? null : Colors.white,
              foregroundColor: allIn ? null : PdaColors.primary,
              disabledBackgroundColor: const Color(0xFFF4F5F8),
              disabledForegroundColor: const Color(0xFF9A9AA6),
              side: allIn
                  ? null
                  : BorderSide(
                      color: inBox == 0 || busy
                          ? const Color(0xFFDADBE2)
                          : PdaColors.primary,
                      width: 1.5,
                    ),
            ),
            onPressed: inBox == 0 || busy ? null : () => _seal(items),
            icon: const Icon(Icons.lock_outline_rounded, size: 20),
            label: Text(
              allIn ? l10n.cdcSortSeal(inBox) : l10n.cdcSortSealEarly(inBox),
            ),
          ),
        if (!allIn)
          ScanInput(
            id: 'cdc-sort-item-scan',
            done: allIn,
            enabled: !busy,
            label: l10n.cdcScanItem,
            cameraTitle: l10n.cdcCameraItem,
            continuous: false,
            testValues: [
              // 같은 상품의 LOT 이 여럿이어도 SKU 시험 값은 하나(값이 키라 겹치면 안 된다)
              for (final i in left)
                if (identical(left.firstWhere((x) => x.sku == i.sku), i))
                  TestScan(i.productName ?? i.sku, i.sku),
              TestScan(l10n.tsWrong, 'SKU-0000'),
            ],
            onScan: (code) => _scanItem(items, code),
          ),
      ]);
    }
    if (_scanError case final e?) {
      actions.insert(0, CdcErrorLine(e, key: const ValueKey('cdc-scan-error')));
    }
    if (failText case final f?) {
      actions.insert(0, CdcErrorLine(f, key: const ValueKey('cdc-message')));
    }
    return cdcStepBody(step: step, body: body, actions: actions);
  }
}

String _zoneText(AppLocalizations l10n, String z) => switch (z) {
  'CHILLED' => l10n.cdcZoneChilled,
  'FROZEN' => l10n.cdcZoneFrozen,
  _ => l10n.cdcZoneAmbient,
};

// ---------------------------------------------------------------- 검품

class CdcInspectScreen extends ConsumerStatefulWidget {
  const CdcInspectScreen({super.key});

  @override
  ConsumerState<CdcInspectScreen> createState() => _CdcInspectScreenState();
}

class _CdcInspectScreenState extends ConsumerState<CdcInspectScreen>
    with CdcCommand {
  CdcTrf? _trf;
  AsyncValue<List<CdcLpn>> _lpns = const AsyncLoading();
  CdcLpn? _box;

  /// 다 합격한 뒤 박스를 다시 검품하려고 스캔을 열었다
  bool _again = false;

  /// 검품하는 출고대기 자리(통로 91) — C-01 "출고대기 박스 스캔"
  String? _staging;
  final _temp = TextEditingController();

  @override
  void dispose() {
    _temp.dispose();
    super.dispose();
  }

  String? _scanError;
  String? _notice;

  CdcFlowRepository get _repo => ref.read(cdcFlowRepositoryProvider);

  Future<void> _load() async {
    final had = _lpns.hasValue;
    setState(() {
      if (had) {
        reloading = true;
      } else {
        _lpns = const AsyncLoading();
      }
    });
    final v = await AsyncValue.guard(
      () => _repo.lpns(cdcCenterOf(ref), _trf!.trfId),
    );
    if (mounted) {
      setState(() {
        reloading = false;
        if (!(had && v.hasError)) _lpns = v;
      });
    }
  }

  void _back() => setState(() {
    if (_box != null) {
      _box = null;
    } else if (_staging != null) {
      _staging = null;
      _scanError = null;
    } else {
      _trf = null;
      _notice = null;
      failText = null;
      resend = null;
    }
  });

  ScanFeedback _scanStaging(String code) {
    final l10n = AppLocalizations.of(context);
    final c = code.trim().toUpperCase();
    if (CdcLocationCode.parse(c)?.aisle != '91') {
      setState(() => _scanError = l10n.cdcInspectNotStaging);
      return ScanFeedback.error(l10n.cdcInspectNotStaging);
    }
    setState(() {
      _staging = c;
      _scanError = null;
    });
    return const ScanFeedback.ok();
  }

  ScanFeedback _scanBox(List<CdcLpn> lpns, String code) {
    final l10n = AppLocalizations.of(context);
    final hit = lpns
        .where((l) => l.lpn == code.trim() && !l.loaded)
        .firstOrNull;
    if (hit == null) {
      setState(() => _scanError = l10n.cdcNotThisTrfBox);
      return ScanFeedback.error(l10n.cdcNotThisTrfBox);
    }
    setState(() {
      _box = hit;
      _temp.clear();
      _scanError = null;
      _notice = null;
    });
    return const ScanFeedback.ok();
  }

  Future<void> _judge(bool passed) async {
    final l10n = AppLocalizations.of(context);
    final box = _box!;
    String? reason;
    if (!passed) {
      reason = await showCdcReasonDialog(
        context,
        title: l10n.cdcInspectReason,
        keyPrefix: 'cdc-fail',
        options: [
          ('QTY_MISMATCH', Icons.exposure, l10n.cdcFailQty),
          ('SEAL_BROKEN', Icons.lock_open, l10n.cdcFailSeal),
          ('TEMPERATURE', Icons.thermostat, l10n.cdcFailTemp),
          ('DAMAGE', Icons.broken_image_outlined, l10n.cdcFailDamage),
          ('WRONG_TRF', Icons.swap_horiz, l10n.cdcFailWrongTrf),
          ('OTHER', Icons.more_horiz, l10n.cdcShortOther),
        ],
      );
      if (reason == null || !mounted) return;
    }
    await send(
      (key) => _repo.reportInspection(
        trfId: _trf!.trfId,
        inspectorId: cdcWorkerOf(ref),
        items: [
          CdcInspection(
            lpn: box.lpn,
            passed: passed,
            failReason: reason,
            temperatureC: double.tryParse(
              _temp.text.trim().replaceAll(',', '.'),
            ),
          ),
        ],
        key: key,
      ),
      reload: _load,
      onDone: () async {
        if (!mounted) return;
        setState(() {
          _box = null;
          _again = false;
          _notice = passed
              ? l10n.cdcInspectSentPass(box.lpn)
              : l10n.cdcInspectSentFail(box.lpn);
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final steps = [
      l10n.cdcStepTrf,
      l10n.cdcStepStaging,
      l10n.cdcStepBox,
      l10n.cdcStepJudge,
    ];
    final trf = _trf;
    return _Frame(
      area: CdcWorkArea.inspect,
      busy: busy || reloading,
      title: l10n.cdcAreaInspect,
      subtitle: trf?.label,
      canPop: trf == null,
      onBack: _back,
      child: trf == null
          ? _TrfPick(
              states: const ['SORTED', 'INSPECTED'],
              emptyText: l10n.cdcTrfEmptyInspect,
              steps: steps,
              onPick: (t) {
                setState(() => _trf = t);
                _load();
              },
            )
          : switch (_lpns) {
              AsyncData(:final value) => _work(l10n, steps, value),
              AsyncError() => CdcCenterNotice(
                icon: Icons.cloud_off,
                text: l10n.cdcLoadFailed,
                action: FilledButton(
                  key: const ValueKey('cdc-reload'),
                  onPressed: _load,
                  child: Text(l10n.retry),
                ),
              ),
              _ => const Center(child: CircularProgressIndicator()),
            },
    );
  }

  Widget _work(AppLocalizations l10n, List<String> steps, List<CdcLpn> all) {
    final lpns = all.where((l) => !l.loaded).toList();
    if (lpns.isEmpty) {
      return CdcCenterNotice(
        key: const ValueKey('cdc-empty'),
        icon: Icons.inventory_2_outlined,
        text: l10n.cdcInspectEmpty,
      );
    }
    final done = lpns.where((l) => l.inspection != null).length;
    final body = <Widget>[];
    final actions = <Widget>[];
    body.add(
      StepHeader(
        names: steps,
        current: _staging == null ? 1 : (_box == null ? 2 : 3),
      ),
    );
    body.add(
      ProgressLine(
        textKey: const ValueKey('cdc-inspect-progress'),
        text: l10n.cdcInspectProgress(done, lpns.length),
        done: done,
        total: lpns.length,
      ),
    );
    if (_notice case final n?) {
      body.add(
        NoticeBox(
          text: n,
          textKey: const ValueKey('cdc-notice'),
          icon: Icons.check_rounded,
        ),
      );
    }
    final box = _box;
    final step = _staging == null
        ? 'staging'
        : box == null
        ? 'list'
        : 'box-${box.lpn}';
    if (lpns.any((l) => l.inspection == 'FAILED')) {
      body.add(
        NoticeBox(
          text: l10n.cdcInspectRepack,
          textKey: const ValueKey('cdc-repack'),
          warning: true,
        ),
      );
    }
    if (_staging == null) {
      body.add(
        ScanPrompt(
          text: l10n.cdcInspectStagingTitle,
          detail: l10n.cdcInspectStagingHelp,
        ),
      );
      actions.add(
        ScanInput(
          id: 'cdc-staging-scan',
          done: false, // 찍으면 다음 단계로
          label: l10n.cdcStepStaging,
          cameraTitle: l10n.cdcStepStaging,
          continuous: false,
          autofocus: false,
          testValues: [
            const TestScan('6층 출고대기 01', 'CDC01-A-6-91-01-0-1'),
            TestScan(l10n.tsWrong, 'CDC01-A-6-90-01-0-1'),
          ],
          onScan: _scanStaging,
        ),
      );
    } else if (box == null) {
      final allJudged = done == lpns.length;
      final allPassed = allJudged && lpns.every((l) => l.passed);
      body.add(
        allPassed
            ? DoneMark(
                key: const ValueKey('cdc-inspect-done'),
                title: l10n.cdcInspectAllDone,
                message: l10n.cdcInspectNextLoad,
              )
            : ScanPrompt(
                text: done == lpns.length
                    ? l10n.cdcInspectAllDone
                    : l10n.cdcInspectScanTitle,
                detail: l10n.cdcInspectScanHelp,
              ),
      );
      if (allPassed) {
        actions.add(
          FilledButton(
            key: const ValueKey('cdc-go-load'),
            onPressed: () => context.pushReplacement('/cdc/work/load'),
            child: Text(l10n.cdcGoLoad),
          ),
        );
      }
      // 다 판정한 뒤 다시 볼 박스(합격 뒤 문제 발견·불합격 재포장)는 눌러야 스캔이 열린다
      if (allJudged && !_again) {
        actions.add(
          OutlinedButton(
            key: const ValueKey('cdc-insp-again'),
            onPressed: () => setState(() => _again = true),
            child: Text(l10n.cdcInspectReopen),
          ),
        );
      }
      for (final l in lpns) {
        // 다 끝났으면 기준 화면처럼 납작한 줄(✓ + 번호 + 회색 "검품 완료")
        body.add(_BoxLine(lpn: l, compact: allPassed));
      }
      // 다 판정했으면 찍을 것이 없다
      if (!allJudged || _again) {
        actions.add(
          ScanInput(
            id: 'cdc-insp-scan',
            done: false, // 찍으면 판정으로
            enabled: !busy,
            label: l10n.cdcScanBox,
            cameraTitle: l10n.cdcScanBox,
            continuous: false,
            autofocus: false,
            testValues: [
              for (final l in lpns) TestScan(l.lpn, l.lpn),
              TestScan(l10n.tsWrong, 'BOX-0000'),
            ],
            onScan: (code) => _scanBox(lpns, code),
          ),
        );
      }
    } else {
      body.add(ScanPrompt(text: l10n.cdcInspectCheckTitle, detail: box.lpn));
      // 볼 것 꼬리표 줄 "수량 봉인 온도 파손 을 봐요"(기준 화면)
      body.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final w in l10n.cdcInspectLookItems.split('·'))
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: PdaColors.lilac,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    w,
                    style: const TextStyle(
                      color: PdaColors.tagInk,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              Text(
                l10n.cdcInspectLookSuffix,
                style: const TextStyle(color: PdaColors.muted, fontSize: 14.5),
              ),
            ],
          ),
        ),
      );
      for (final c in box.contents) {
        body.add(
          CdcItemCard(
            name: c.sku,
            sku: c.sku,
            lot: c.lot,
            qty: c.qty,
            qtyLabel: l10n.cdcQtyUnit,
          ),
        );
      }
      // 이름은 칸 위(굵게 + 회색 덧말), 칸 안은 예시(기준 화면)
      body.add(
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 8),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: l10n.cdcInspectTempLabel,
                  style: const TextStyle(
                    color: PdaColors.ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                TextSpan(
                  text: '  ${l10n.cdcInspectTempNote}',
                  style: const TextStyle(
                    color: PdaColors.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            style: const TextStyle(fontSize: 14.5),
          ),
        ),
      );
      body.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            key: const ValueKey('cdc-temp'),
            controller: _temp,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              hintText: l10n.cdcInspectTempHint,
              suffixText: '°C',
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Color(0xFFD9D6E3)),
              ),
            ),
          ),
        ),
      );
      if (box.inspection != null) {
        body.add(
          NoticeBox(
            text: l10n.cdcInspectAgain(
              box.passed ? l10n.cdcInspectPassed : l10n.cdcInspectFailed,
            ),
            info: true,
          ),
        );
      }
      if (resendButton(context) case final b?) {
        actions.add(b);
      } else {
        // 불합격(보라 테두리, 좁게) | 합격(채운 보라, 넓게) 한 줄(2026-12-10 기준 화면)
        actions.add(
          Row(
            children: [
              Expanded(
                flex: 4,
                child: OutlinedButton.icon(
                  key: const ValueKey('cdc-fail'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(60),
                    foregroundColor: PdaColors.primary,
                    side: const BorderSide(
                      color: PdaColors.primary,
                      width: 1.5,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: busy ? null : () => _judge(false),
                  icon: const Icon(Icons.error_outline_rounded),
                  label: Text(l10n.cdcInspectFail),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 5,
                child: FilledButton.icon(
                  key: const ValueKey('cdc-pass'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(60),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: busy ? null : () => _judge(true),
                  icon: const Icon(Icons.check_circle_outline_rounded),
                  label: Text(l10n.cdcInspectPass),
                ),
              ),
            ],
          ),
        );
      }
    }
    if (_scanError case final e?) {
      actions.insert(0, CdcErrorLine(e, key: const ValueKey('cdc-scan-error')));
    }
    if (failText case final f?) {
      actions.insert(0, CdcErrorLine(f, key: const ValueKey('cdc-message')));
    }
    return cdcStepBody(step: step, body: body, actions: actions);
  }
}

/// BOX 한 줄(번호·내용·검품 상태)
class _BoxLine extends StatelessWidget {
  const _BoxLine({
    required this.lpn,
    this.checked = false,
    this.trfNumber,
    this.compact = false,
  });

  final CdcLpn lpn;
  final bool checked;

  /// 검품을 다 마친 목록 — 한 줄 납작(기준 화면)
  final bool compact;

  /// 이 박스의 TRF 화면 번호(상차 — 어느 TRF 박스인지)
  final String? trfNumber;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // 상태 알약(2026-12-10 기준 화면): 실음 = 진한 보라 + ✓, 합격·검품 완료 = 옅은 보라, 불합격 = 옅은 빨강, 아직 = 회색
    final (text, bg, fg, tick) = lpn.loaded
        ? (l10n.cdcBoxLoaded, PdaColors.primary, Colors.white, true)
        : switch (lpn.inspection) {
            'PASSED' => (
              l10n.cdcInspectPassed,
              PdaColors.lilac,
              PdaColors.tagInk,
              false,
            ),
            'FAILED' => (
              l10n.cdcInspectFailed,
              PdaColors.dangerSoft,
              PdaColors.danger,
              false,
            ),
            _ => (l10n.cdcInspectNone, PdaColors.soft, PdaColors.muted, false),
          };
    if (compact) {
      return Container(
        key: ValueKey('cdc-lpn-${lpn.lpn}'),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: PdaColors.line),
        ),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(
                color: PdaColors.primary,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_rounded,
                color: Colors.white,
                size: 16,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                lpn.lpn,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16.5,
                  color: PdaColors.ink,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF0F4),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                l10n.cdcInspectDoneTag,
                style: const TextStyle(
                  color: PdaColors.body,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return AnimatedContainer(
      key: ValueKey('cdc-lpn-${lpn.lpn}'),
      duration: PdaMotion.of(context, PdaMotion.base),
      curve: PdaMotion.standard,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: PdaColors.line),
      ),
      child: Row(
        children: [
          if (checked)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: PopIn(
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: const BoxDecoration(
                    color: PdaColors.primary,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: Colors.white,
                    size: 17,
                  ),
                ),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  lpn.lpn,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 19,
                    color: PdaColors.ink,
                  ),
                ),
                if ([
                  ?trfNumber,
                  ?_contents(AppLocalizations.of(context), lpn),
                ].isNotEmpty)
                  Text(
                    [
                      ?trfNumber,
                      ?_contents(AppLocalizations.of(context), lpn),
                    ].join(' · '),
                    style: const TextStyle(
                      color: PdaColors.muted,
                      fontSize: 15,
                    ),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (tick) ...[
                  Icon(Icons.check_rounded, size: 16, color: fg),
                  const SizedBox(width: 3),
                ],
                Text(
                  text,
                  key: ValueKey('cdc-insp-${lpn.lpn}'),
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w800,
                    fontSize: 14.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- 상차

/// 상차(DC 시뮬레이터 요청 C-01) — 도크(통로 90) 스캔 → 그 도크의 운행(계획완료 때 자동 배정, transport-execution) →
/// 차량 확인 → 검품 합격 BOX 스캔 → `POST /loading-results`(TRF 마다, 도크·구획 = 운행 온도대) → 다 실으면
/// `POST /trips/{tripId}/loading-completions`(입차한 운행만 — CHECKED_IN → LOADED). 상차는 출발이 아니다.
class CdcLoadScreen extends ConsumerStatefulWidget {
  const CdcLoadScreen({super.key});

  @override
  ConsumerState<CdcLoadScreen> createState() => _CdcLoadScreenState();
}

class _CdcLoadScreenState extends ConsumerState<CdcLoadScreen> with CdcCommand {
  CdcTrip? _trip;
  bool _vehicleOk = false;
  bool _looking = false;

  /// 운행의 TRF 마다 LPN(서버 값)
  AsyncValue<Map<String, List<CdcLpn>>> _lpns = const AsyncLoading();

  /// 스캔한 BOX → 그 TRF
  final _scanned = <String, String>{};
  String? _scanError;
  String? _notice;

  CdcFlowRepository get _repo => ref.read(cdcFlowRepositoryProvider);

  Future<void> _load() async {
    final trip = _trip;
    if (trip == null) return;
    final had = _lpns.hasValue;
    setState(() {
      if (had) {
        reloading = true;
      } else {
        _lpns = const AsyncLoading();
      }
    });
    final v = await AsyncValue.guard(() async {
      final cdc = cdcCenterOf(ref);
      return {for (final t in trip.trfIds) t: await _repo.lpns(cdc, t)};
    });
    if (mounted) {
      setState(() {
        reloading = false;
        if (!(had && v.hasError)) _lpns = v;
      });
    }
  }

  Future<void> _reloadTrip() async {
    final t = await AsyncValue.guard(() => _repo.trip(_trip!.tripId));
    if (mounted && t.hasValue) setState(() => _trip = t.value);
  }

  void _back() => setState(() {
    _scanError = null;
    if (_scanned.isNotEmpty) {
      _scanned.clear();
    } else if (_vehicleOk) {
      _vehicleOk = false;
    } else {
      _trip = null;
      _notice = null;
      failText = null;
      resend = null;
    }
  });

  ScanFeedback _scanDock(String code) {
    final l10n = AppLocalizations.of(context);
    final c = code.trim().toUpperCase();
    if (CdcLocationCode.parse(c)?.aisle != '90') {
      setState(() => _scanError = l10n.cdcLoadNotDock);
      return ScanFeedback.error(l10n.cdcLoadNotDock);
    }
    setState(() {
      _looking = true;
      _scanError = null;
    });
    () async {
      final r = await AsyncValue.guard(
        () => _repo.tripAtDock(cdcCenterOf(ref), c),
      );
      if (!mounted) return;
      setState(() {
        _looking = false;
        switch (r) {
          case AsyncData(:final value?):
            _trip = value;
            _vehicleOk = false;
            _scanned.clear();
            _notice = null;
          case AsyncData():
            _scanError = l10n.cdcLoadNoTrip(c);
          default:
            _scanError = l10n.cdcLoadFailed;
        }
      });
      if (_trip != null) await _load();
    }();
    return const ScanFeedback.ok();
  }

  ScanFeedback _scanVehicle(String code) {
    final l10n = AppLocalizations.of(context);
    if (!_trip!.isVehicle(code)) {
      setState(() => _scanError = l10n.cdcLoadWrongVehicle);
      return ScanFeedback.error(l10n.cdcLoadWrongVehicle);
    }
    setState(() {
      _vehicleOk = true;
      _scanError = null;
    });
    return const ScanFeedback.ok();
  }

  ScanFeedback _scanBox(Map<String, List<CdcLpn>> all, String code) {
    final l10n = AppLocalizations.of(context);
    final c = code.trim();
    String? trf;
    CdcLpn? hit;
    for (final e in all.entries) {
      final l = e.value.where((l) => l.lpn == c).firstOrNull;
      if (l != null) {
        trf = e.key;
        hit = l;
      }
    }
    final error = switch (hit) {
      null => l10n.cdcLoadNotThisTrip,
      final l when l.loaded => l10n.cdcLoadAlready,
      final l when !l.passed => l10n.cdcErrNotPassed,
      _ when _scanned.containsKey(c) => l10n.cdcLoadScannedAlready,
      _ => null,
    };
    if (error != null) {
      setState(() => _scanError = error);
      return ScanFeedback.error(error);
    }
    setState(() {
      _scanned[c] = trf!;
      _scanError = null;
      _notice = null;
    });
    return const ScanFeedback.ok();
  }

  /// 스캔한 BOX 를 TRF 마다 상차 등록(TRF 하나 = 한 번, 결과 불명이면 같은 키로 다시).
  /// 한 TRF 가 끝나면(onDone) 남은 TRF 를 이어 보낸다 — "다시 보내기"로 성공해도 나머지 TRF 가 빠지지 않게.
  Future<void> _submit({int sent = 0}) async {
    final l10n = AppLocalizations.of(context);
    final trip = _trip;
    if (trip == null) return;
    final byTrf = <String, List<String>>{};
    for (final e in _scanned.entries) {
      (byTrf[e.value] ??= []).add(e.key);
    }
    final next = byTrf.entries.firstOrNull;
    if (next == null) {
      if (sent > 0) setState(() => _notice = l10n.cdcLoadDone(sent));
      return;
    }
    await send(
      (key) => _repo.reportLoading(
        trfId: next.key,
        tripId: trip.tripId,
        vehicleId: trip.vehicleId ?? '',
        dockCode: trip.dockCode,
        compartment: trip.tempClass,
        workerId: cdcWorkerOf(ref),
        lpns: next.value,
        key: key,
      ),
      reload: _load,
      onDone: () async {
        if (!mounted) return;
        setState(() => next.value.forEach(_scanned.remove));
        await _submit(sent: sent + next.value.length);
      },
    );
  }

  Future<void> _complete(Map<String, List<CdcLpn>> all) async {
    final trip = _trip!;
    // 덜 실었으면 확인부터(사용자 2026-11-26 "박스 스캔 다 안 했는데 상차완료가 그대로 됐다") — 서버는 받지만
    // 안 실은 TRF 는 미상차(NOT_LOADED)로 이번 운행 출발 구성에서 빠진다(transport-execution loading-completions).
    final missing = [
      for (final l in all.values.expand((l) => l))
        if (l.passed && !l.loaded) l,
    ].length;
    if (missing > 0) {
      final l10n = AppLocalizations.of(context);
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('cdc-load-partial-dialog'),
          title: Text(l10n.cdcLoadPartialTitle(missing)),
          content: Text(l10n.cdcLoadPartialBody),
          actions: [
            TextButton(
              key: const ValueKey('cdc-load-partial-cancel'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.cdcLoadPartialKeep),
            ),
            FilledButton(
              key: const ValueKey('cdc-load-partial-ok'),
              style: FilledButton.styleFrom(backgroundColor: PdaColors.danger),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.cdcLoadPartialGo),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    } else {
      // 다 실었어도 한 번 더 묻는다(사용자 2026-11-27 "상차완료할 거냐고 한 번 더 확인") — 되돌릴 수 없는 운행 확정
      final l10n = AppLocalizations.of(context);
      final boxes = all.values
          .expand((l) => l)
          .where((l) => l.loaded && l.tripId == trip.tripId)
          .length;
      final ok = await confirmIrreversible(
        context,
        title: l10n.cdcLoadConfirmTitle,
        what: l10n.cdcLoadConfirmBody(boxes, all.length),
        warning: l10n.irreversible,
        cancel: l10n.cancel,
        ok: l10n.cdcLoadConfirmGo,
        dialogKey: 'cdc-load-confirm-dialog',
        cancelKey: 'cdc-load-confirm-cancel',
        okKey: 'cdc-load-confirm-ok',
      );
      if (ok != true || !mounted) return;
    }
    bool mine(CdcLpn l) => l.loaded && l.tripId == trip.tripId;
    // BOX 만 — 그릇(R/T·PLT)은 개수로(MFC 인계 비교는 BOX 끼리)
    final transfers = {
      for (final e in all.entries)
        e.key: [
          for (final l in e.value)
            if (mine(l) && l.unitType == 'BOX') l.lpn,
        ],
    };
    final rtCounts = {
      for (final e in all.entries)
        if (e.value.any((l) => mine(l) && l.unitType != 'BOX'))
          e.key: e.value.where((l) => mine(l) && l.unitType != 'BOX').length,
    };
    await send((key) async {
      final t = await _repo.completeLoading(
        tripId: trip.tripId,
        transfers: transfers,
        rtCounts: rtCounts,
        key: key,
      );
      if (mounted) setState(() => _trip = t);
    }, reload: _load);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final trip = _trip;
    return _Frame(
      area: CdcWorkArea.load,
      busy: busy || reloading || _looking,
      title: l10n.cdcAreaLoad,
      // 긴 tripId 대신 실을 TRF 번호(T…)
      subtitle: trip == null
          ? null
          : trip.trfNumbers.isEmpty
          ? l10n.cdcLoadTripNoNumber
          : l10n.cdcLoadTripIs(trip.trfNumbers.join(' · ')),
      canPop: trip == null,
      onBack: _back,
      child: trip == null
          ? _dockStep(l10n)
          : switch (_lpns) {
              AsyncData(:final value) => _work(l10n, trip, value),
              AsyncError() => CdcCenterNotice(
                icon: Icons.cloud_off,
                text: l10n.cdcLoadFailed,
                action: FilledButton(
                  key: const ValueKey('cdc-reload'),
                  onPressed: _load,
                  child: Text(l10n.retry),
                ),
              ),
              _ => const Center(child: CircularProgressIndicator()),
            },
    );
  }

  List<String> _steps(AppLocalizations l10n) => [
    l10n.cdcStepDock,
    l10n.cdcStepVehicle,
    l10n.cdcStepBox,
    l10n.cdcStepLoadDone,
  ];

  Widget _dockStep(AppLocalizations l10n) => cdcStepBody(
    step: 'dock',
    body: [
      StepHeader(names: _steps(l10n), current: 0),
      ScanPrompt(text: l10n.cdcLoadDockTitle, detail: l10n.cdcLoadDockHelp),
    ],
    actions: [
      if (_scanError case final e?)
        CdcErrorLine(e, key: const ValueKey('cdc-scan-error')),
      ScanInput(
        id: 'cdc-dock-scan',
        done: false, // 찍으면 다음 단계로
        label: l10n.cdcLoadDock,
        cameraTitle: l10n.cdcLoadDock,
        continuous: false,
        autofocus: false,
        testValues: [
          const TestScan('6층 1번 도크', 'CDC01-A-6-90-01-0-1'),
          TestScan(l10n.tsWrong, 'CDC01-A-6-90-04-0-1'),
        ],
        onScan: _scanDock,
      ),
    ],
  );

  // 흰 카드: 이름|값 줄 → 선 → "들를 MFC" 번호 원 목록(2026-12-10 기준 화면)
  Widget _tripCard(AppLocalizations l10n, CdcTrip t) => Container(
    key: const ValueKey('cdc-trip-card'),
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: PdaColors.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetaPair(label: l10n.cdcLoadVehicle, value: t.vehicleLabel),
        if (t.driverName case final d?)
          MetaPair(label: l10n.cdcLoadDriver, value: d),
        MetaPair(label: l10n.cdcLoadTemp, value: _zoneText(l10n, t.tempClass)),
        if (t.dockCode case final d?)
          MetaPair(label: l10n.cdcLoadDock, value: d),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Divider(height: 1, color: PdaColors.line),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 88,
              child: Text(
                l10n.cdcLoadStops,
                style: const TextStyle(
                  color: PdaColors.muted,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final s in t.stops)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Row(
                        children: [
                          Container(
                            width: 22,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(
                              color: PdaColors.lilac,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '${s.seq}',
                              style: const TextStyle(
                                color: PdaColors.tagInk,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: s.mfcId,
                                    style: const TextStyle(
                                      color: PdaColors.ink,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14.5,
                                    ),
                                  ),
                                  if (s.knownNumbers.isNotEmpty)
                                    TextSpan(
                                      text: '  ${s.knownNumbers.join(' · ')}',
                                      style: const TextStyle(
                                        color: PdaColors.muted,
                                        fontWeight: FontWeight.w500,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                ],
                              ),
                              style: const TextStyle(fontSize: 15),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _work(
    AppLocalizations l10n,
    CdcTrip trip,
    Map<String, List<CdcLpn>> all,
  ) {
    final passed = [
      for (final l in all.values.expand((l) => l))
        if (l.passed) l,
    ];
    final loaded = passed.where((l) => l.loaded).length;
    final body = <Widget>[];
    final actions = <Widget>[];
    final allLoaded = passed.isNotEmpty && loaded == passed.length;
    final allScanned =
        passed.isNotEmpty &&
        passed.every((l) => l.loaded || _scanned.containsKey(l.lpn));
    final stepId = trip.loadedDone
        ? 'done'
        : !_vehicleOk
        ? 'vehicle'
        : allLoaded
        ? 'complete'
        : 'boxes';
    final step = !_vehicleOk ? 1 : (allLoaded ? 3 : 2);
    if (!trip.loadedDone) {
      body.add(StepHeader(names: _steps(l10n), current: step));
    }
    body.add(_tripCard(l10n, trip));
    if (_notice case final n?) {
      body.add(
        NoticeBox(
          text: n,
          textKey: const ValueKey('cdc-notice'),
          icon: Icons.check_rounded,
        ),
      );
    }
    if (trip.loadedDone) {
      body.add(
        DoneMark(
          key: const ValueKey('cdc-load-done'),
          title: l10n.cdcLoadCompleted,
          message: l10n.cdcLoadNotDeparture,
        ),
      );
      actions.add(
        // 상차완료면 이 일은 끝 — 홈으로(사용자 2026-11-26 "상차 완료하면 끝이지 왜 다른 도크로 가기가 뜨니")
        FilledButton(
          key: const ValueKey('cdc-load-finish'),
          onPressed: () => context.go('/'),
          child: Text(l10n.cdcLoadFinish),
        ),
      );
      return cdcStepBody(step: stepId, body: body, actions: actions);
    }
    if (!_vehicleOk) {
      body.add(
        ScanPrompt(
          text: l10n.cdcLoadVehicleTitle,
          detail: l10n.cdcLoadVehicleHelp(trip.vehicleLabel),
        ),
      );
      actions.add(
        ScanInput(
          id: 'cdc-vehicle-scan',
          done: false, // 찍으면 다음 단계로
          label: l10n.cdcLoadVehicle,
          cameraTitle: l10n.cdcLoadVehicle,
          continuous: false,
          autofocus: false,
          testValues: [
            TestScan(trip.vehicleLabel, trip.vehicleLabel),
            TestScan(l10n.tsWrong, '대구99사9999'),
          ],
          onScan: _scanVehicle,
        ),
      );
    } else {
      body.add(
        ProgressLine(
          textKey: const ValueKey('cdc-load-progress'),
          text: l10n.cdcLoadProgress(loaded, passed.length),
          done: loaded,
          total: passed.length,
        ),
      );
      if (passed.isEmpty) {
        body.add(
          CdcCenterNotice(
            key: const ValueKey('cdc-empty'),
            icon: Icons.inventory_2_outlined,
            text: l10n.cdcLoadEmpty,
          ),
        );
      }
      for (final l in passed) {
        body.add(
          CdcReveal(
            trigger: _scanned.isNotEmpty && _scanned.keys.last == l.lpn
                ? _scanned.length
                : null,
            child: _BoxLine(
              lpn: l,
              checked: _scanned.containsKey(l.lpn),
              trfNumber: [
                for (final e in all.entries)
                  if (e.value.any((x) => x.lpn == l.lpn))
                    trip.trfNumberOf(e.key),
              ].nonNulls.firstOrNull,
            ),
          ),
        );
      }
      if (allLoaded && !trip.checkedIn) {
        body.add(
          NoticeBox(
            text: l10n.cdcLoadWaitCheckIn,
            textKey: const ValueKey('cdc-wait-check-in'),
          ),
        );
      }
      if (!allLoaded) {
        actions.add(
          ScanInput(
            id: 'cdc-load-scan',
            // 다 찍었으면(아직 안 보냈어도) 잠근다 — 보내기만 눌린다
            done: allScanned,
            enabled: !busy,
            label: l10n.cdcScanBox,
            cameraTitle: l10n.cdcScanBox,
            continuous: false,
            testValues: [
              for (final l in passed.where((l) => !l.loaded))
                TestScan(l.lpn, l.lpn),
              TestScan(l10n.tsWrong, 'BOX-0000'),
            ],
            onScan: (code) => _scanBox(all, code),
          ),
        );
      }
      if (resendButton(context) case final b?) {
        actions.add(b);
      } else if (_scanned.isNotEmpty) {
        actions.add(
          StepNextButton(
            key: const ValueKey('cdc-load-go'),
            ready: allScanned,
            onPressed: busy ? null : () => _submit(),
            label: l10n.cdcLoadSubmit(_scanned.length),
          ),
        );
      } else if (loaded > 0) {
        actions.add(
          trip.checkedIn
              ? (allLoaded
                    ? FilledButton(
                        key: const ValueKey('cdc-load-complete'),
                        onPressed: busy ? null : () => _complete(all),
                        child: Text(l10n.cdcLoadComplete(loaded)),
                      )
                    : OutlinedButton(
                        key: const ValueKey('cdc-load-complete'),
                        onPressed: busy ? null : () => _complete(all),
                        child: Text(
                          l10n.cdcLoadCompletePartial(loaded, passed.length),
                        ),
                      ))
              : OutlinedButton(
                  key: const ValueKey('cdc-trip-reload'),
                  onPressed: busy ? null : _reloadTrip,
                  child: Text(l10n.cdcLoadReloadTrip),
                ),
        );
      }
    }
    if (_scanError case final e?) {
      actions.insert(0, CdcErrorLine(e, key: const ValueKey('cdc-scan-error')));
    }
    if (failText case final f?) {
      actions.insert(0, CdcErrorLine(f, key: const ValueKey('cdc-message')));
    }
    return cdcStepBody(step: stepId, body: body, actions: actions);
  }
}

// ---------------------------------------------------------------- 분배·라인(DAS)

/// 분배·라인(DAS, DC 시뮬레이터 요청 C-01) — 피킹이 끝난 묶음(Wave)을 고르고, 상품을 스캔하면
/// 칸(= TRF·MFC)마다 넣을 수량(작업 줄 shares 로 집은 몫 − 이미 BOX 에 담은 것)이 뜬다. 넣은 것은 이 화면에만 적고,
/// MFC 몫을 다 넣으면 그 칸 BOX 를 닫는다 → `POST /sorting-results`(한 BOX = 한 TRF). 서버에 남는 것은 닫은 BOX 뿐이다.
class CdcDistributeScreen extends ConsumerStatefulWidget {
  const CdcDistributeScreen({super.key});

  @override
  ConsumerState<CdcDistributeScreen> createState() =>
      _CdcDistributeScreenState();
}

class _CdcDistributeScreenState extends ConsumerState<CdcDistributeScreen>
    with CdcCommand {
  AsyncValue<List<CdcTrf>> _trfs = const AsyncLoading();
  String? _wave;

  /// MFC 한 곳 몫 묶음 — 칸 나누기 없이 패킹 화면으로
  CdcTrf? _pack;
  AsyncValue<Map<String, List<CdcSortItem>>> _items = const AsyncLoading();

  /// 칸(TRF)마다 넣은 수량(아직 BOX 를 닫지 않은 것) — 상품 키 → 수량
  final _put = <String, Map<String, int>>{};
  String? _item;
  String? _closing;
  String? _scanError;
  String? _notice;

  CdcFlowRepository get _repo => ref.read(cdcFlowRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _loadTrfs();
  }

  Future<void> _loadTrfs() async {
    setState(() => _trfs = const AsyncLoading());
    final v = await AsyncValue.guard(
      () => _repo.sortTransfers(cdcCenterOf(ref)),
    );
    if (mounted) setState(() => _trfs = v);
  }

  List<CdcTrf> get _slots => [
    for (final t in _trfs.value ?? const <CdcTrf>[])
      if (t.waveId == _wave) t,
  ];

  Future<void> _loadItems() async {
    final had = _items.hasValue;
    setState(() {
      if (had) {
        reloading = true;
      } else {
        _items = const AsyncLoading();
      }
    });
    final v = await AsyncValue.guard(() async {
      final cdc = cdcCenterOf(ref);
      return {for (final t in _slots) t.trfId: await _repo.sortItems(cdc, t)};
    });
    if (mounted) {
      setState(() {
        reloading = false;
        if (!(had && v.hasError)) _items = v;
      });
    }
  }

  int _left(String trfId, CdcSortItem i) =>
      i.remaining - (_put[trfId]?[i.key] ?? 0);

  int _putCount(String trfId) =>
      (_put[trfId] ?? const <String, int>{}).values.fold(0, (a, b) => a + b);

  void _back() => setState(() {
    _scanError = null;
    if (_closing != null) {
      _closing = null;
    } else if (_item != null) {
      _item = null;
    } else {
      _wave = null;
      _put.clear();
      _notice = null;
      failText = null;
      resend = null;
      _items = const AsyncLoading();
    }
  });

  ScanFeedback _scanItem(Map<String, List<CdcSortItem>> all, String code) {
    final l10n = AppLocalizations.of(context);
    for (final e in all.entries) {
      for (final i in e.value) {
        if (cdcCodeIsItem(code, i.sku, i.lot) && _left(e.key, i) > 0) {
          setState(() {
            _item = i.key;
            _scanError = null;
            _notice = null;
          });
          return const ScanFeedback.ok();
        }
      }
    }
    setState(() => _scanError = l10n.cdcDistNoItem);
    return ScanFeedback.error(l10n.cdcDistNoItem);
  }

  void _putAll(String trfId, CdcSortItem i) {
    PdaHaptics.scanned();
    setState(() {
      final m = _put[trfId] ??= {};
      m[i.key] = (m[i.key] ?? 0) + _left(trfId, i);
      final more = (_items.value ?? const {}).entries.any(
        (e) => e.value.any((x) => x.key == _item && _left(e.key, x) > 0),
      );
      if (!more) _item = null;
    });
  }

  ScanFeedback _scanBox(CdcTrf trf, String code) {
    final l10n = AppLocalizations.of(context);
    final lpn = code.trim();
    if (lpn.isEmpty) return ScanFeedback.error(l10n.cdcErrLpnSealed);
    final contents = [
      for (final e in (_put[trf.trfId] ?? const <String, int>{}).entries)
        if (e.value > 0)
          CdcLpnContent(
            sku: e.key.split('|').first,
            lot: e.key.split('|').last,
            qty: e.value,
          ),
    ];
    final slot = _slots.indexOf(trf) + 1;
    send(
      (key) => _repo.reportSort(
        trf: trf,
        workerId: cdcWorkerOf(ref),
        box: CdcBoxDraft(lpn: lpn, temperatureZone: null, contents: contents),
        key: key,
      ),
      reload: _loadItems,
      onDone: () async {
        if (!mounted) return;
        setState(() {
          _put.remove(trf.trfId);
          _closing = null;
          _notice = l10n.cdcDistClosed(slot);
        });
      },
    );
    return const ScanFeedback.ok();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_pack case final t?) {
      return CdcSortScreen(
        key: ValueKey('pack-${t.trfId}'),
        initialTrf: t,
        onExit: () {
          setState(() => _pack = null);
          _loadTrfs();
        },
      );
    }
    final wave = _wave;
    final waveLabel = _slots.firstOrNull?.waveNumber ?? wave;
    return _Frame(
      area: CdcWorkArea.distribute,
      busy: busy || reloading,
      title: l10n.cdcAreaDistribute,
      subtitle: wave == null ? null : waveLabel,
      canPop: wave == null,
      onBack: _back,
      child: switch (_trfs) {
        AsyncError() => CdcCenterNotice(
          icon: Icons.cloud_off,
          text: l10n.cdcLoadFailed,
          action: FilledButton(
            key: const ValueKey('cdc-reload'),
            onPressed: _loadTrfs,
            child: Text(l10n.retry),
          ),
        ),
        AsyncData(:final value) when wave == null => _waves(l10n, value),
        AsyncData() => switch (_items) {
          AsyncData(:final value) => _work(l10n, value),
          AsyncError() => CdcCenterNotice(
            icon: Icons.cloud_off,
            text: l10n.cdcLoadFailed,
            action: FilledButton(
              key: const ValueKey('cdc-reload'),
              onPressed: _loadItems,
              child: Text(l10n.retry),
            ),
          ),
          _ => const Center(child: CircularProgressIndicator()),
        },
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  List<String> _steps(AppLocalizations l10n) => [
    l10n.cdcStepWave,
    l10n.cdcStepItem,
    l10n.cdcStepSlot,
    l10n.cdcStepClose,
  ];

  Widget _waves(AppLocalizations l10n, List<CdcTrf> trfs) {
    final waves = <String, List<CdcTrf>>{};
    for (final t in trfs) {
      // 묶음(Wave)마다 — 묶음이 없는 TRF 는 그 TRF 하나로
      (waves[t.waveId ?? t.trfId] ??= []).add(t);
    }
    if (waves.isEmpty) {
      return CdcCenterNotice(
        key: const ValueKey('cdc-empty'),
        icon: Icons.inventory_2_outlined,
        text: l10n.cdcDistEmpty,
      );
    }
    // 흰 머리 띠(단계·이전·다음) + 회색 목록(2026-12-10 기준 화면)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 2),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: PdaColors.line)),
          ),
          child: StepHeader(names: _steps(l10n), current: 0),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ScanPrompt(text: l10n.cdcDistPickWave),
              for (final e in waves.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Pressable(
                    child: GestureDetector(
                      onTap: () {
                        if (e.value.length == 1) {
                          setState(() => _pack = e.value.single);
                          return;
                        }
                        setState(() => _wave = e.key);
                        _loadItems();
                      },
                      // 묶음 번호(굵게) → 옅은 보라 알약(나누는 방식) → 회색 MFC 줄, 오른쪽 ›
                      child: Container(
                        key: ValueKey('cdc-wave-${e.key}'),
                        padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: PdaColors.line),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    e.value.first.waveNumber ?? e.key,
                                    style: const TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w800,
                                      color: PdaColors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: PdaColors.lilac,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      e.value.length == 1
                                          ? l10n.cdcDistModePackTag
                                          : l10n.cdcDistModeSplitTag(
                                              e.value.length,
                                            ),
                                      style: const TextStyle(
                                        color: PdaColors.tagInk,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    [for (final t in e.value) t.mfcId]
                                        .join(' · '),
                                    style: const TextStyle(
                                      color: PdaColors.muted,
                                      fontSize: 14.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right_rounded,
                              color: PdaColors.onBarMuted,
                              size: 26,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _slotCard(
    AppLocalizations l10n,
    int n,
    CdcTrf t, {
    required Widget trailing,
    String? detail,
    bool strong = false,
    String keyPrefix = 'cdc-slot',
  }) =>
      // 기준 화면: 고를 칸 = 왼쪽 옅은 보라 "칸 1" 네모 + MFC 굵게 + 회색 한 줄 / 지금 넣는 칸(strong) = 보라 테두리, 작은 "칸 1" 위 MFC 아래
      Container(
        key: ValueKey('$keyPrefix-${t.trfId}'),
        margin: const EdgeInsets.only(bottom: 14),
        padding: EdgeInsets.fromLTRB(
          strong ? 17 : 16,
          strong ? 12 : 16,
          14,
          strong ? 12 : 16,
        ),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: strong ? PdaColors.primary : PdaColors.line,
            width: strong ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            if (!strong) ...[
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: PdaColors.softer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  l10n.cdcDistSlotNo(n),
                  style: const TextStyle(
                    color: PdaColors.primary,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (strong)
                    Text(
                      l10n.cdcDistSlotNo(n),
                      style: const TextStyle(
                        color: PdaColors.primary,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  Text(
                    t.mfcId,
                    style: const TextStyle(
                      color: PdaColors.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (detail != null)
                    Text(
                      detail,
                      style: const TextStyle(
                        color: PdaColors.muted,
                        fontSize: 14.5,
                      ),
                    ),
                ],
              ),
            ),
            trailing,
          ],
        ),
      );

  /// 칸(TRF)에 넣을 것이 남았나 — 다 넣었고 넣은 것이 있으면 BOX 를 닫을 차례
  bool _slotFull(String trfId, Map<String, List<CdcSortItem>> all) =>
      _putCount(trfId) > 0 &&
      (all[trfId] ?? const <CdcSortItem>[]).every((i) => _left(trfId, i) == 0);

  Widget _work(AppLocalizations l10n, Map<String, List<CdcSortItem>> all) {
    final slots = _slots;
    final picked = all.values
        .expand((l) => l)
        .fold<int>(0, (a, i) => a + i.pickedQty);
    final done =
        all.values.expand((l) => l).fold<int>(0, (a, i) => a + i.sortedQty) +
        [for (final t in slots) _putCount(t.trfId)]
            .fold<int>(0, (a, b) => a + b);
    final leftAll = [
      for (final e in all.entries)
        for (final i in e.value)
          if (_left(e.key, i) > 0) i,
    ];
    // 한 번에 한 단계만(사용자 2026-11-26 "BOX 닫기·담기·칸·묶음이 왔다갔다 해서 헷갈려"):
    // 다 찬 칸이 있으면 그 칸 BOX 닫기 → 상품을 골랐으면 그 상품 넣기 → 아니면 상품 스캔 → 남은 것이 없으면 끝.
    final closing =
        slots.where((t) => t.trfId == _closing).firstOrNull ??
        slots.where((t) => _slotFull(t.trfId, all)).firstOrNull;
    final item = closing == null ? _item : null;
    final finished = leftAll.isEmpty && closing == null;
    final body = <Widget>[];
    final actions = <Widget>[];
    if (!finished) {
      body.add(
        StepHeader(
          names: _steps(l10n),
          current: closing != null ? 3 : (item == null ? 1 : 2),
        ),
      );
    }
    body.add(
      ProgressLine(
        textKey: const ValueKey('cdc-dist-progress'),
        text: l10n.cdcDistProgress(done, picked),
        done: done,
        total: picked,
      ),
    );
    if (_notice case final n?) {
      body.add(
        NoticeBox(
          text: n,
          textKey: const ValueKey('cdc-notice'),
          icon: Icons.check_rounded,
        ),
      );
    }
    String step;
    if (finished) {
      step = 'done';
      body.add(
        DoneMark(
          key: const ValueKey('cdc-dist-done'),
          title: l10n.cdcDistAllDone,
          message: l10n.cdcDistNextInspect,
        ),
      );
      actions.addAll([
        FilledButton(
          key: const ValueKey('cdc-go-inspect'),
          onPressed: () => context.pushReplacement('/cdc/work/inspect'),
          child: Text(l10n.cdcGoInspect),
        ),
        OutlinedButton(
          key: const ValueKey('cdc-other-wave'),
          onPressed: () => setState(() {
            _wave = null;
            _put.clear();
            _notice = null;
            _items = const AsyncLoading();
            _loadTrfs();
          }),
          child: Text(l10n.cdcDistOtherWave),
        ),
      ]);
    } else if (closing != null) {
      step = 'close-${closing.trfId}';
      final n = slots.indexOf(closing) + 1;
      body.add(
        ScanPrompt(
          text: l10n.cdcDistCloseTitle(n),
          detail: l10n.cdcDistCloseHelp(
            closing.mfcId,
            _putCount(closing.trfId),
          ),
        ),
      );
      body.add(NoticeBox(text: l10n.cdcDistCloseTip));
      actions.add(
        ScanInput(
          id: 'cdc-dist-box-scan',
          done: false, // 찍으면 다음 단계로
          label: l10n.cdcScanBox,
          cameraTitle: l10n.cdcScanBox,
          continuous: false,
          testValues: const [TestScan('BOX-26112600101', 'BOX-26112600101')],
          onScan: (code) => _scanBox(closing, code),
        ),
      );
    } else if (item == null) {
      step = 'item';
      body.add(ScanPrompt(text: l10n.cdcDistScanItem));
      // 칸마다 남은 수는 보기만(단추 없음)
      for (final (k, t) in slots.indexed) {
        final left = (all[t.trfId] ?? const <CdcSortItem>[]).fold<int>(
          0,
          (a, i) => a + _left(t.trfId, i),
        );
        body.add(
          _slotCard(
            l10n,
            k + 1,
            t,
            keyPrefix: 'cdc-slot-sum',
            detail: l10n.cdcDistSlotState(_putCount(t.trfId), left),
            trailing: left == 0
                ? const Icon(Icons.check_circle, color: PdaColors.primary)
                : const SizedBox.shrink(),
          ),
        );
      }
      actions.add(
        ScanInput(
          id: 'cdc-dist-item-scan',
          done: false, // 찍으면 다음 단계로
          label: l10n.cdcDistItemLabel,
          cameraTitle: l10n.cdcDistItemLabel,
          continuous: false,
          testValues: [
            for (final i in {for (final i in leftAll) i.key: i}.values)
              TestScan(i.productName ?? i.sku, i.sku),
            TestScan(l10n.tsWrong, 'SKU-0000'),
          ],
          onScan: (code) => _scanItem(all, code),
        ),
      );
    } else {
      step = item;
      final first = all.values
          .expand((l) => l)
          .firstWhere((i) => i.key == item);
      body.add(
        CdcItemCard(
          key: const ValueKey('cdc-dist-item'),
          name: first.productName ?? first.sku,
          sku: first.sku,
          lot: first.lot,
          qty: [
            for (final e in all.entries)
              for (final i in e.value)
                if (i.key == item) _left(e.key, i),
          ].fold<int>(0, (a, b) => a + b),
          qtyLabel: l10n.cdcUnitEa,
          emphasize: true,
        ),
      );
      body.add(const SizedBox(height: 22));
      body.add(ScanPrompt(text: l10n.cdcDistPutTitle));
      for (final (k, t) in slots.indexed) {
        final i = (all[t.trfId] ?? const <CdcSortItem>[])
            .where((i) => i.key == item)
            .firstOrNull;
        if (i == null) continue;
        final left = _left(t.trfId, i);
        if (left == 0) continue;
        body.add(
          _slotCard(
            l10n,
            k + 1,
            t,
            strong: true,
            trailing: FilledButton(
              key: ValueKey('cdc-put-${t.trfId}'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 50),
                padding: const EdgeInsets.symmetric(horizontal: 18),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontFamily: PdaTheme.fontFamily,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              onPressed: () => _putAll(t.trfId, i),
              child: Text(l10n.cdcDistPut(left)),
            ),
          ),
        );
      }
      // 기준 화면: 아래 단추 줄 없이 칸 카드 아래 오른쪽 흰 알약 단추
      body.add(
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: OutlinedButton.icon(
              key: const ValueKey('cdc-dist-other-item'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                foregroundColor: PdaColors.tagInk,
                side: const BorderSide(color: Color(0xFFD9D6E3)),
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontFamily: PdaTheme.fontFamily,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              onPressed: () => setState(() => _item = null),
              icon: const Icon(Icons.swap_horiz_rounded, size: 20),
              label: Text(l10n.cdcDistOtherItem),
            ),
          ),
        ),
      );
    }
    if (resendButton(context) case final b?) actions.add(b);
    if (_scanError case final e?) {
      actions.insert(0, CdcErrorLine(e, key: const ValueKey('cdc-scan-error')));
    }
    if (failText case final f?) {
      actions.insert(0, CdcErrorLine(f, key: const ValueKey('cdc-message')));
    }
    return cdcStepBody(step: step, body: body, actions: actions);
  }
}
