import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pmart_core/pmart_core.dart';

import '../../../shared/codes.dart';
import '../../../shared/providers.dart';
import '../../packing/presentation/packing_controller.dart'
    show mfcClockProvider;
import '../../tasks/presentation/task_controllers.dart';
import '../data/inbound_repository.dart';
import '../data/mock_inbound_repository.dart';
import '../domain/inbound.dart';

final inboundRepositoryProvider = Provider<InboundRepository>(
  (ref) => switch (ref.watch(envProvider)) {
    PmartEnv.mock => MockInboundRepository(),
    PmartEnv.local => ApiInboundRepository(ref.watch(dioProvider)),
  },
);

/// 재고 반영 조회 간격·횟수. 다 돌아도 안 끝나면 "반영 대기"로 두고 다시 확인한다.
/// 이 센터에서 하다 만 입고(RECEIVING) — 입고 안내 화면 "이어서 하기"
final receivingPromisesProvider =
    FutureProvider.autoDispose<List<InboundPromiseView>>(
      (ref) => ref
          .watch(inboundRepositoryProvider)
          .receiving(ref.watch(currentMfcIdProvider)),
    );

final applyPollPolicyProvider = Provider<({Duration interval, int attempts})>(
  (_) => (interval: const Duration(seconds: 1), attempts: 5),
);

enum InboundPhase {
  loading,

  /// 1단계: 도착 등록·하차.
  arrival,

  /// 2단계(박스가 있으면): 박스 검수 — 예정 박스가 다 왔는지, 박스째 파손인지.
  boxCheck,

  /// 3단계(박스가 있으면): 박스를 하나씩 열어 안의 낱개 검수.
  boxInspect,

  /// 2단계(박스 목록이 없을 때 — 계약 그대로): 상품별 수령 계수.
  counting,

  /// 3단계: 확인 후 수령 등록.
  review,

  /// 4단계: 접수됨, 재고 반영 기다림.
  applying,

  /// 반영 완료(TIN_POSTED / APPLIED).
  applied,

  /// 재고 반영이 거절됐다.
  applyRejected,
  cancelled,

  /// 센터 관리자가 입고 종결(더 받지 않음)
  closed,
  loadError,
}

/// 스캔 결과.
enum InboundScan { counted, otherLine, unknownCode }

/// 박스 스캔 결과.
enum BoxScan { ok, already, notThisTruck }

@immutable
class InboundState {
  const InboundState({
    this.phase = InboundPhase.loading,
    this.promise,
    this.counts = const {},
    this.index = 0,
    this.busy = false,
    this.unknown = false,
    this.code,
    this.receiptId,
    this.lastScan,
    this.arrived = const {},
    this.damaged = const {},
    this.boxCounts = const {},
    this.selectedBox,
    this.lastBox,
    this.lastBoxScan,
    this.expandedLine,
    this.handover,
    this.receivingAt = const {},
    this.rejectDetail,
    this.earlierReceipt = false,
  });

  /// 반영 중인 수령이 이번 것이 아니라 앞서 결과를 모른 채 남은 수령이다 — 새 수령이 "재고 반영 전인 수령"(INVALID_STATE)으로
  /// 막혀 다시 불러와 보니 열린 수령이 있었다. 서버가 그 수령을 같은 receiptId 로 스스로 다시 보낸다.
  final bool earlierReceipt;

  /// 수령 입고칸 — 온도대(모르면 ANY) → 스캔한 위치 코드(시뮬레이터 C-6)
  final Map<String, String> receivingAt;

  /// 수령 거절의 서버 detail
  final String? rejectDetail;

  /// 하차 인계 결과(운행이 있는 송장만) — 수령은 이와 상관없이 이어 한다(정차에 TRF 가 여럿이면 [needsUnload])
  final InboundCommandOutcome? handover;

  /// 정차에 TRF 가 여럿이고 아직 인계 전 — 하차 화면에서 정차 전체를 인계해야 박스 열기로 넘어간다.
  bool get needsUnload => switch (handover) {
    InboundRejected(code: InboundProblemCode.unloadFirst) => true,
    _ => false,
  };

  /// 박스 검수에서 박스 번호를 펼친 상품(행 key).
  final String? expandedLine;

  /// 박스 검수: 확인한 박스 ID.
  final Set<String> arrived;

  /// 박스째 파손 — 열지 않고 입수 전부 격리.
  final Set<String> damaged;

  /// 박스별 낱개 검수 결과(있으면 그 박스는 검수 끝).
  final Map<String, ReceiptCount> boxCounts;

  /// 지금 열어 보는 박스.
  final String? selectedBox;

  /// 마지막으로 확인한 박스(파손 표시용).
  final String? lastBox;
  final BoxScan? lastBoxScan;

  final InboundPhase phase;
  final InboundPromiseView? promise;

  /// 행 key → 현장 계수.
  final Map<String, ReceiptCount> counts;

  /// 계수 중인 행.
  final int index;
  final bool busy;

  /// 보낸 명령의 결과를 모른다 — "다시 확인"은 같은 키로만.
  final bool unknown;

  /// 거절 코드 등 안내용.
  final String? code;
  final String? receiptId;
  final InboundScan? lastScan;

  InboundLine? get line {
    final ls = promise?.lines ?? const <InboundLine>[];
    return index < ls.length ? ls[index] : null;
  }

  ReceiptCount countOf(InboundLine l) => counts[l.key] ?? const ReceiptCount();

  InboundState copyWith({
    InboundPhase? phase,
    InboundPromiseView? promise,
    Map<String, ReceiptCount>? counts,
    int? index,
    bool? busy,
    bool? unknown,
    String? Function()? code,
    String? Function()? receiptId,
    InboundScan? Function()? lastScan,
    Set<String>? arrived,
    Set<String>? damaged,
    Map<String, ReceiptCount>? boxCounts,
    String? Function()? selectedBox,
    String? Function()? lastBox,
    BoxScan? Function()? lastBoxScan,
    String? Function()? expandedLine,
    InboundCommandOutcome? Function()? handover,
    Map<String, String>? receivingAt,
    String? Function()? rejectDetail,
    bool? earlierReceipt,
  }) => InboundState(
    phase: phase ?? this.phase,
    promise: promise ?? this.promise,
    counts: counts ?? this.counts,
    index: index ?? this.index,
    busy: busy ?? this.busy,
    unknown: unknown ?? this.unknown,
    code: code != null ? code() : this.code,
    receiptId: receiptId != null ? receiptId() : this.receiptId,
    lastScan: lastScan != null ? lastScan() : this.lastScan,
    arrived: arrived ?? this.arrived,
    damaged: damaged ?? this.damaged,
    boxCounts: boxCounts ?? this.boxCounts,
    selectedBox: selectedBox != null ? selectedBox() : this.selectedBox,
    lastBox: lastBox != null ? lastBox() : this.lastBox,
    lastBoxScan: lastBoxScan != null ? lastBoxScan() : this.lastBoxScan,
    expandedLine: expandedLine != null ? expandedLine() : this.expandedLine,
    handover: handover != null ? handover() : this.handover,
    receivingAt: receivingAt ?? this.receivingAt,
    rejectDetail: rejectDetail != null ? rejectDetail() : this.rejectDetail,
    earlierReceipt: earlierReceipt ?? this.earlierReceipt,
  );

  bool get usesBoxes => promise?.boxList.isNotEmpty ?? false;

  InboundBox? boxById(String id) =>
      promise?.boxList.where((b) => b.boxId == id).firstOrNull;

  /// 박스(고유 LPN) — 한 LPN 에 상품 줄이 여럿일 수 있다(시뮬레이터 C-5). 박스 수·미도착은 이것으로 센다.
  List<String> get boxIds => [
    ...{for (final b in promise?.boxList ?? const <InboundBox>[]) b.boxId},
  ];

  /// 그 박스 안 상품 줄들
  List<InboundBox> entriesOf(String boxId) => [
    for (final b in promise?.boxList ?? const <InboundBox>[])
      if (b.boxId == boxId) b,
  ];

  /// 그 박스 입수 합(상품 줄 합)
  int unitsOf(String boxId) =>
      entriesOf(boxId).fold(0, (a, b) => a + b.unitsPerBox);

  /// 열어 볼 박스(고유 LPN 마다 첫 줄) = 확인했고 박스째 파손이 아닌 것.
  List<InboundBox> get openable => [
    for (final id in boxIds)
      if (arrived.contains(id) && !damaged.contains(id)) entriesOf(id).first,
  ];

  /// 그 박스의 상품 줄을 모두 셌나
  bool boxDone(String boxId) =>
      entriesOf(boxId).every((e) => boxCounts.containsKey(e.entryKey));

  bool get allBoxesInspected => openable.every((b) => boxDone(b.boxId));

  /// 수령 입고칸을 고를 온도대 — 줄 온도대(모르면 ANY), 줄 순서대로
  static String zoneOf(InboundLine l) => l.temperatureZone ?? 'ANY';
  List<String> get receivingZones => [
    ...{for (final l in promise?.lines ?? const <InboundLine>[]) zoneOf(l)},
  ];
  bool get hasReceivingLocations =>
      receivingZones.every((z) => (receivingAt[z] ?? '').isNotEmpty);

  /// 박스 결과를 상품(행)별로 합친다. 미도착 박스는 0, 박스째 파손은 입수 전부 격리(파손).
  Map<String, ReceiptCount> get aggregated {
    final out = <String, ReceiptCount>{};
    for (final l in promise?.lines ?? const <InboundLine>[]) {
      var n = 0;
      var q = 0;
      var pend = 0;
      DiscrepancyReason? reason;
      for (final b in promise!.boxesOf(l)) {
        if (!arrived.contains(b.boxId)) continue;
        if (damaged.contains(b.boxId)) {
          q += b.unitsPerBox;
          reason ??= DiscrepancyReason.damaged;
          continue;
        }
        final c = boxCounts[b.entryKey];
        if (c == null) continue;
        n += c.normal;
        q += c.quarantined;
        pend += c.pending;
        if (c.quarantined > 0) {
          reason = reason == DiscrepancyReason.temperature
              ? reason
              : (c.quarantineReason ?? reason);
        }
      }
      out[l.key] = ReceiptCount(
        normal: n,
        quarantined: q,
        pending: pend,
        quarantineReason: q > 0 ? (reason ?? DiscrepancyReason.damaged) : null,
      );
    }
    return out;
  }
}

/// 입고 1건(TRF). 서버가 준 입고 작업을 단계별로 진행한다.
final inboundFlowProvider = NotifierProvider.autoDispose
    .family<InboundFlowController, InboundState, String>(
      InboundFlowController.new,
    );

class InboundFlowController extends Notifier<InboundState> {
  InboundFlowController(this.trfId);

  final String trfId;
  IdempotencyKey? _arrivalKey;
  IdempotencyKey? _handoverKey;

  /// 수령 키와 그 키로 보낸 본문(예상 버전·수령 시각·수량·입고칸). 결과를 모르면 같은 키로 **똑같은 본문**을 보낸다 —
  /// 서버는 같은 키의 본문 전체를 비교해 다르면 409 IDEMPOTENCY_CONFLICT. 수량·입고칸을 바꾸면 새 키.
  _SentReceipt? _receipt;

  InboundRepository get _repo => ref.read(inboundRepositoryProvider);
  String get _me => ref.read(currentWorkerIdProvider);
  DateTime _now() => ref.read(mfcClockProvider)();

  @override
  InboundState build() {
    Future.microtask(load);
    return const InboundState();
  }

  /// 서버 상태로 단계를 정한다. 계수는 화면에만 있으므로 유지한다.
  Future<void> load() async {
    InboundPromiseView p;
    try {
      p = await _repo.promise(trfId);
    } on PmartFailure {
      if (ref.mounted) state = state.copyWith(phase: InboundPhase.loadError);
      return;
    }
    if (!ref.mounted) return;
    final open = p.receipts.where((r) => !r.applyStatus.finished).lastOrNull;
    final phase = switch (p.state) {
      PromiseState.expected => InboundPhase.arrival,
      PromiseState.receiving when open != null => InboundPhase.applying,
      PromiseState.receiving when state.phase == InboundPhase.review =>
        InboundPhase.review,
      PromiseState.receiving when state.phase == InboundPhase.boxInspect =>
        InboundPhase.boxInspect,
      PromiseState.receiving when p.boxList.isNotEmpty => InboundPhase.boxCheck,
      PromiseState.receiving => InboundPhase.counting,
      PromiseState.tinPosted => InboundPhase.applied,
      PromiseState.cancelled => InboundPhase.cancelled,
      PromiseState.closed => InboundPhase.closed,
      PromiseState.unknown => InboundPhase.loadError,
    };
    state = state.copyWith(
      phase: phase,
      promise: p,
      receiptId: open == null ? null : () => open.receiptId,
    );
  }

  /// 1단계: 도착 등록. 접수 뒤 예정 상태를 다시 읽어 RECEIVING 이어야 다음 단계다.
  Future<void> arrive() async {
    final p = state.promise;
    if (p == null || state.busy) return;
    state = state.copyWith(busy: true, code: () => null);
    final key = _arrivalKey ??= IdempotencyKey.generate();
    final outcome = await _repo.recordArrival(
      trfId,
      version: p.version,
      arrivedAt: _now(),
      recordedBy: _me,
      key: key,
    );
    if (!ref.mounted) return;
    switch (outcome) {
      case InboundAccepted():
        _arrivalKey = null;
        state = state.copyWith(busy: false, unknown: false);
        await load();
      case InboundRejected(:final code):
        _arrivalKey = null;
        state = state.copyWith(busy: false, unknown: false, code: () => code);
        // 이미 도착 등록됐을 수 있다 — 서버 상태로 다시 정한다.
        await load();
      case InboundUnknown():
        state = state.copyWith(busy: false, unknown: true);
    }
  }

  /// 화면의 테스트 일괄 동작이 현재 상태를 읽는다.
  InboundState get current => state;

  // ───── 박스 검수 ─────

  /// 박스 바코드(박스 번호). 이 송장 박스면 확인.
  BoxScan scanBox(String code) {
    final id = code.trim();
    final b = state.boxById(id);
    final BoxScan r;
    if (b == null) {
      r = BoxScan.notThisTruck;
    } else if (state.arrived.contains(id)) {
      r = BoxScan.already;
    } else {
      state = state.copyWith(arrived: {...state.arrived, id});
      r = BoxScan.ok;
    }
    state = state.copyWith(
      lastBoxScan: () => r,
      lastBox: b == null ? null : () => id,
    );
    return r;
  }

  /// 상품 줄을 눌러 박스 번호를 펼치거나 접는다.
  void toggleLine(String lineKey) => state = state.copyWith(
    expandedLine: () => state.expandedLine == lineKey ? null : lineKey,
  );

  /// 박스째 파손 표시/해제(확인한 박스만).
  void toggleDamaged(String boxId) {
    if (!state.arrived.contains(boxId)) return;
    final d = {...state.damaged};
    if (!d.remove(boxId)) d.add(boxId);
    state = state.copyWith(damaged: d);
  }

  /// 박스 검수 끝 → (운행으로 온 송장이면) 하차 인계 기록 → 박스 열기. 안 온 박스는 미도착으로 남는다.
  /// 정차에 TRF 가 여럿이고 아직 인계 전이면 넘어가지 않는다 — 하차 화면에서 정차 전체를 인계한 뒤 다시 누른다
  /// (이 송장 박스만 보내면 다른 TRF 박스가 미도착으로 남는다). 이미 인계됐으면 그대로 이어 한다.
  Future<void> finishBoxCheck() async {
    if (state.arrived.isEmpty || state.busy) return;
    if (state.handover is! InboundAccepted) await sendHandover();
    if (!ref.mounted) return;
    if (state.needsUnload) return;
    state = state.copyWith(phase: InboundPhase.boxInspect);
  }

  /// 하차 화면에서 돌아왔다 — 정차 인계를 기다리던 중이면 인계 상태를 다시 읽는다(정차 인계됐으면 [needsUnload] 가 풀려
  /// [박스 확인 끝]으로 이어 한다). TRF 가 여럿인 정차는 이 화면에서 보내지 않고 운행 상태만 본다.
  Future<void> afterUnload() async {
    if (!state.needsUnload || state.busy) return;
    await sendHandover();
  }

  /// 하차 인계(C-01) — 결과 불명이면 같은 키로 다시
  Future<void> sendHandover() async {
    final p = state.promise;
    final trip = p?.tripId;
    final mfc = p?.mfcId;
    if (p == null || trip == null || mfc == null) return;
    state = state.copyWith(busy: true);
    final key = _handoverKey ??= IdempotencyKey.generate();
    final r = await _repo.recordHandover(
      trfId: trfId,
      mfcId: mfc,
      tripId: trip,
      received: [...state.arrived],
      damaged: [...state.damaged],
      key: key,
    );
    if (!ref.mounted) return;
    if (r is! InboundUnknown) _handoverKey = null;
    state = state.copyWith(busy: false, handover: () => r);
  }

  void backToBoxCheck() => state = state.copyWith(
    phase: InboundPhase.boxCheck,
    selectedBox: () => null,
  );

  // ───── 박스별 낱개 검수 ─────

  /// 박스를 연다(목록에서 누르거나 박스 바코드 스캔).
  bool openBox(String code) {
    final id = code.trim();
    final ok = state.openable.any((b) => b.boxId == id);
    if (ok) state = state.copyWith(selectedBox: () => id);
    return ok;
  }

  void closeBox() {
    _draft.clear();
    state = state.copyWith(selectedBox: () => null);
  }

  /// 수령 입고칸 스캔(온도대마다) — MFC 위치 코드만(송장 라벨 `TRF:…` 등은 받지 않는다, 사용자 2026-11-27 실기기).
  /// 받으면 true.
  bool setReceivingLocation(String zone, String code) {
    final c = code.trim().toUpperCase();
    if (c.isEmpty || !isMfcLocation(c) || isCartLocation(c)) return false;
    state = state.copyWith(
      receivingAt: {...state.receivingAt, zone: c},
      code: () => null,
      rejectDetail: () => null,
    );
    return true;
  }

  void clearReceivingLocation(String zone) =>
      state = state.copyWith(receivingAt: {...state.receivingAt}..remove(zone));

  /// 박스 안 상품 줄의 검수 결과(아직이면 0) — 키는 [InboundBox.entryKey].
  ReceiptCount boxCountOf(String entryKey) =>
      _draft[entryKey] ?? state.boxCounts[entryKey] ?? const ReceiptCount();

  /// 연 박스에서 세는 중인 값(저장 전) — 저장하면 boxCounts 로
  final _draft = <String, ReceiptCount>{};

  void setBoxCount(String entryKey, ReceiptCount c) {
    _draft[entryKey] = c;
    state = state.copyWith(boxCounts: {...state.boxCounts});
  }

  /// 연 박스의 상품 바코드 — 그 박스 안 상품이면 그 줄 정상 +1. 맞는 줄이 없으면 false.
  bool scanBoxItem(String code) {
    final id = state.selectedBox;
    if (id == null) return false;
    final lines = state.promise?.lines ?? const <InboundLine>[];
    for (final e in state.entriesOf(id)) {
      final l = lines.where((x) => x.key == e.lineKey).firstOrNull;
      if (l != null && l.matchesBarcode(code)) {
        final now = boxCountOf(e.entryKey);
        setBoxCount(e.entryKey, now.copyWith(normal: now.normal + 1));
        return true;
      }
    }
    return false;
  }

  /// 박스 검수 저장 — 박스 안 상품 줄 모두(격리가 있으면 사유를 골라야 한다).
  void saveBox() {
    final id = state.selectedBox;
    if (id == null) return;
    final entries = state.entriesOf(id);
    final counts = {
      for (final e in entries) e.entryKey: boxCountOf(e.entryKey),
    };
    if (counts.values.any((c) => !c.complete)) return;
    if (counts.values.fold(0, (a, c) => a + c.total) == 0) return;
    for (final k in counts.keys) {
      _draft.remove(k);
    }
    state = state.copyWith(
      boxCounts: {...state.boxCounts, ...counts},
      selectedBox: () => null,
    );
  }

  /// 모든 박스를 열어 봤으면 상품별로 합쳐 확인 단계로.
  void boxesToReview() {
    if (!state.allBoxesInspected) return;
    state = state.copyWith(
      counts: state.aggregated,
      phase: InboundPhase.review,
    );
  }

  /// 상품 스캔: 지금 행의 바코드면 정상 +1.
  InboundScan scan(String code) {
    final l = state.line;
    final c = code.trim();
    final InboundScan r;
    if (l != null && l.matchesBarcode(c)) {
      _set(l, state.countOf(l).copyWith(normal: state.countOf(l).normal + 1));
      r = InboundScan.counted;
    } else if (state.promise?.lines.any((x) => x.matchesBarcode(c)) ?? false) {
      r = InboundScan.otherLine;
    } else {
      r = InboundScan.unknownCode;
    }
    state = state.copyWith(lastScan: () => r);
    return r;
  }

  void setCount(InboundLine l, ReceiptCount c) => _set(l, c);

  /// 박스째 정상 +입수(박스 바코드가 계약에 없어 버튼으로 — BR-53 R17).
  void addBox(InboundLine l) {
    final per = l.unitsPerBox;
    if (per == null) return;
    _set(l, state.countOf(l).copyWith(normal: state.countOf(l).normal + per));
  }

  void _set(InboundLine l, ReceiptCount c) =>
      state = state.copyWith(counts: {...state.counts, l.key: c});

  void next() {
    final p = state.promise;
    final l = state.line;
    if (p == null || l == null || !state.countOf(l).complete) return;
    state = state.index + 1 < p.lines.length
        ? state.copyWith(index: state.index + 1, lastScan: () => null)
        : state.copyWith(phase: InboundPhase.review, lastScan: () => null);
  }

  void back() {
    if (state.phase == InboundPhase.review) {
      state = state.copyWith(
        phase: state.usesBoxes
            ? InboundPhase.boxInspect
            : InboundPhase.counting,
      );
    } else if (state.index > 0) {
      state = state.copyWith(index: state.index - 1, lastScan: () => null);
    }
  }

  /// 3단계: 수령 등록. 접수(202) ≠ 반영 — 반영은 수령 결과 조회로 확인한다.
  /// 버전 충돌 뒤 한 번만 다시 보낸다(서버는 운송 ETA 등 사건마다 예정 버전을 올린다 — mfc-inbound touch).
  bool _retried = false;

  Future<void> submit() async {
    final p = state.promise;
    if (p == null || state.busy || !state.hasReceivingLocations) return;
    state = state.copyWith(
      busy: true,
      code: () => null,
      rejectDetail: () => null,
    );
    final counts = [for (final l in p.lines) (l, state.countOf(l))];
    final toLocations = {
      for (final l in p.lines)
        l.key: state.receivingAt[InboundState.zoneOf(l)] ?? '',
    };
    final body = _SentReceipt.bodyOf(counts, toLocations);
    // 결과를 모른 수령의 다시 확인 — 같은 키에 그때 본문 그대로(새 버전·새 시각을 넣지 않는다)
    final sent = _receipt?.body == body
        ? _receipt!
        : _SentReceipt(
            key: IdempotencyKey.generate(),
            version: p.version,
            receivedAt: _now(),
            counts: counts,
            toLocations: toLocations,
            body: body,
          );
    _receipt = sent;
    final outcome = await _repo.recordReceipt(
      trfId,
      version: sent.version,
      counts: sent.counts,
      toLocations: sent.toLocations,
      receivedAt: sent.receivedAt,
      receivedBy: _me,
      key: sent.key,
    );
    if (!ref.mounted) return;
    switch (outcome) {
      case InboundAccepted(:final resultId):
        _receipt = null;
        state = state.copyWith(
          busy: false,
          unknown: false,
          earlierReceipt: false,
          phase: InboundPhase.applying,
          receiptId: () => resultId,
        );
        await pollApply();
      case InboundRejected(:final code, :final detail):
        _receipt = null;
        state = state.copyWith(
          busy: false,
          unknown: false,
          code: () => code,
          rejectDetail: () => detail,
        );
        if (code == InboundProblemCode.versionConflict ||
            code == InboundProblemCode.invalidState) {
          final before = [for (final l in p.lines) '${l.key}:${l.expectedQty}'];
          await load();
          if (!ref.mounted) return;
          // 반영 전인 앞 수령이 있다(결과를 모른 채 남은 수령 — 서버가 같은 receiptId 로 다시 보낸다).
          // 새로 보내지 않고 그 수령의 반영을 본다.
          if (state.phase == InboundPhase.applying && state.receiptId != null) {
            state = state.copyWith(
              earlierReceipt: true,
              code: () => null,
              rejectDetail: () => null,
            );
            await pollApply();
            return;
          }
          final now = state.promise;
          final same =
              now != null &&
              now.state == PromiseState.receiving &&
              before.join('|') ==
                  [for (final l in now.lines) '${l.key}:${l.expectedQty}']
                      .join('|');
          // 상품 줄이 그대로면 같은 수량으로 한 번 다시(새 버전) — 바뀌었으면 작업자가 확인
          if (code == InboundProblemCode.versionConflict && same && !_retried) {
            _retried = true;
            state = state.copyWith(code: () => null);
            await submit();
            _retried = false;
            return;
          }
        }
      case InboundUnknown():
        state = state.copyWith(busy: false, unknown: true);
    }
  }

  /// 4단계: 재고 반영 확인. 끝나지 않으면 "반영 대기"로 두고 다시 확인한다.
  Future<void> pollApply() async {
    final id = state.receiptId;
    if (id == null) {
      // 접수 응답에 receiptId 가 없으면 예정의 수령 목록으로 확인한다.
      await load();
      return;
    }
    state = state.copyWith(busy: true);
    final policy = ref.read(applyPollPolicyProvider);
    ReceiptView? last;
    for (var i = 0; i < policy.attempts; i++) {
      if (i > 0) await Future<void>.delayed(policy.interval);
      if (!ref.mounted) return;
      try {
        last = await _repo.receipt(trfId, id);
      } on PmartFailure {
        continue;
      }
      if (last.applyStatus.finished) break;
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      busy: false,
      phase: switch (last?.applyStatus) {
        ApplyStatus.applied => InboundPhase.applied,
        ApplyStatus.rejected => InboundPhase.applyRejected,
        _ => InboundPhase.applying,
      },
    );
  }
}

/// 보낸 수령 본문 — 결과 모름 뒤 다시 확인에 그대로 쓴다.
@immutable
class _SentReceipt {
  const _SentReceipt({
    required this.key,
    required this.version,
    required this.receivedAt,
    required this.counts,
    required this.toLocations,
    required this.body,
  });

  final IdempotencyKey key;
  final int version;
  final DateTime receivedAt;
  final List<(InboundLine, ReceiptCount)> counts;
  final Map<String, String> toLocations;

  /// 수량·사유·입고칸을 한 줄로 — 같으면 같은 수령(같은 키)이다.
  final String body;

  static String bodyOf(
    List<(InboundLine, ReceiptCount)> counts,
    Map<String, String> toLocations,
  ) => [
    for (final (l, c) in counts)
      '${l.key}:${c.normal}/${c.quarantined}/${c.pending}'
          ':${c.reasonFor(l.expectedQty)?.wire}@${toLocations[l.key]}',
  ].join('|');
}
