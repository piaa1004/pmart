import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_ui/pmart_ui.dart';

import '../l10n/gen/app_localizations.dart';
import '../features/my_work/presentation/my_work.dart'
    show activityTypeText, myTodayWorkProvider;
import 'location_guide.dart';
import 'pda_decor.dart';
import 'pda_motion.dart';
import 'pda_theme.dart';
import 'scanner/scan_input.dart' show CubeIcon, ScanFrameIcon;

/// 단계 표시 — 번호 원 옆에 이름(2026-12-10 사용자 기준 화면 "① 위치 ──── ② 상품"): 끝난 단계 = 옅은 보라 원 + ✓,
/// 지금 단계 = 진한 보라 원 + 흰 번호(이름 굵게), 다음 단계 = 흰 원 + 회색 번호. 사이 선은 지나온 곳만 보라.
/// [trail] 이면 아래에 이전·다음 두 줄([StepTrail]) — DC 화면은 진행 막대 아래에 따로 둔다.
class StepHeader extends StatelessWidget {
  const StepHeader({
    super.key,
    required this.names,
    required this.current,
    this.trail = true,
  });

  final List<String> names;
  final int current;
  final bool trail;

  @override
  Widget build(BuildContext context) {
    final d = PdaMotion.of(context, PdaMotion.slow);
    const dot = 24.0; // 기준 화면 실측 24dp(2026-12-11)
    Widget circle(int i) {
      final done = i < current, now = i == current;
      return AnimatedContainer(
        duration: d,
        curve: PdaMotion.enter,
        width: dot,
        height: dot,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: now
              ? PdaColors.primary
              : done
              ? PdaColors.lilac
              : Colors.white,
          border: now || done
              ? null
              : Border.all(color: const Color(0xFFD3D1DB), width: 1.5),
        ),
        child: done
            ? const PopIn(
                child: Icon(
                  Icons.check_rounded,
                  size: 14,
                  color: PdaColors.primary,
                ),
              )
            : Text(
                '${i + 1}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: now ? Colors.white : PdaColors.onBarMuted,
                ),
              ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 지금 단계 표시(시험·화면이 읽는 자리).
          SizedBox.shrink(key: ValueKey('step-$current')),
          LayoutBuilder(
            builder: (context, box) {
              // 이름은 다 보이게 — 동그라미 옆에 두고, 글자를 조금 줄여도 안 들어가면(5단계 360 폭 등) 동그라미 아래로 내린다
              final k = names.length;
              const base = 14.5;
              final scaler = MediaQuery.textScalerOf(context);
              var natural = 0.0;
              for (final n in names) {
                final tp = TextPainter(
                  text: TextSpan(
                    text: n,
                    style: const TextStyle(
                      fontFamily: PdaTheme.fontFamily,
                      fontSize: base,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  textDirection: TextDirection.ltr,
                  textScaler: scaler,
                  maxLines: 1,
                )..layout();
                natural += tp.width;
                tp.dispose();
              }
              // 선은 짧아져도 된다(최소 6 + 좌우 4)
              final avail = box.maxWidth - k * (dot + 6) - (k - 1) * 14 - 1;
              final fs = natural <= avail ? base : base * avail / natural;
              final below = fs < 13;
              Widget name(int i, String n, double size) =>
                  AnimatedDefaultTextStyle(
                    duration: d,
                    style: TextStyle(
                      fontFamily: PdaTheme.fontFamily,
                      fontSize: size,
                      fontWeight: i == current
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: i == current
                          ? PdaColors.ink
                          : i < current
                          ? PdaColors.body
                          : PdaColors.onBarMuted,
                    ),
                    child: Text(n, maxLines: 1, softWrap: false),
                  );
              Widget line(bool reached) => AnimatedContainer(
                duration: d,
                height: 2,
                color: reached ? PdaColors.primary : PdaColors.line,
              );
              if (below) {
                return Row(
                  children: [
                    for (final (i, n) in names.indexed)
                      Expanded(
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: i == 0
                                      ? const SizedBox()
                                      : line(i <= current),
                                ),
                                const SizedBox(width: 4),
                                circle(i),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: i == k - 1
                                      ? const SizedBox()
                                      : line(i < current),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: name(i, n, 13.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              }
              return Row(
                children: [
                  for (final (i, n) in names.indexed) ...[
                    if (i > 0)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: line(i <= current),
                        ),
                      ),
                    circle(i),
                    const SizedBox(width: 6),
                    name(i, n, fs),
                  ],
                ],
              );
            },
          ),
          if (trail) ...[
            const SizedBox(height: 12),
            StepTrail(names: names, current: current),
          ],
        ],
      ),
    );
  }
}

/// 이전·다음 두 줄 — "이전  적치 INB-T-1 · 오후 10:49" / "다음  상품"(기준 화면). 이전 = 오늘 업무 내역의 마지막 건(서버 값).
/// 누르면 오늘 업무 내역으로.
class StepTrail extends ConsumerWidget {
  const StepTrail({super.key, required this.names, required this.current});

  final List<String> names;
  final int current;

  static final _lead = RegExp(r'^\S+ · ');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final acts = ref.watch(myTodayWorkProvider).value?.items;
    final last = acts == null || acts.isEmpty
        ? null
        : acts.reduce((a, b) => a.at.isAfter(b.at) ? a : b);
    final next = current + 1 < names.length ? names[current + 1] : null;
    final prevText = last == null
        ? l10n.trailNoPrevious
        // 긴 내부 id(TRF-SR-uuid 등)는 빼고 종류·시각만 — 작업자가 읽을 수 없는 값
        : switch (last.taskId ?? last.refId) {
            final id when id.length <= 16 => l10n.trailPrevious(
              activityTypeText(l10n, last.type),
              id,
              formatSeoulTime(last.at),
            ),
            _ => l10n.trailPreviousShort(
              activityTypeText(l10n, last.type),
              formatSeoulTime(last.at),
            ),
          };
    final nextText = next == null ? l10n.trailNextLast : l10n.trailNext(next);
    Widget line(String label, String value, Color color, Key key) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          // 기준 화면 실측: 이름 칸 36dp·글자 13(2026-12-11)
          SizedBox(
            width: 36,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              key: key,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
    String head(String s) => s.split(' · ').first;
    return InkWell(
      key: const ValueKey('trail'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => GoRouter.of(context).push('/my-work'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          line(
            head(prevText),
            prevText.replaceFirst(_lead, ''),
            PdaColors.muted,
            const ValueKey('trail-previous'),
          ),
          line(
            head(nextText),
            nextText.replaceFirst(_lead, ''),
            PdaColors.ink,
            const ValueKey('trail-next'),
          ),
        ],
      ),
    );
  }
}

/// 지금 할 일 — 시안의 큰 제목(예 "장바구니를 스캔하세요") + 한 줄 설명(진한 글씨, 한 줄에 들어가게 짧게).
class ScanPrompt extends StatelessWidget {
  const ScanPrompt({
    super.key,
    required this.text,
    this.detail,
    this.icon,
    this.confirmed,
  });

  final String text;
  final String? detail;

  static IconData _guess(String t) {
    // 순서 중요: "고르세요"·"확인하세요" 의 '세' 가 세기로 잡히던 것(2026-12-11)
    if (t.contains('스캔') || t.contains('찍')) {
      return Icons.qr_code_scanner_rounded;
    }
    if (t.contains('고르') || t.contains('선택')) return Icons.article_outlined;
    if (t.contains('확인') || t.contains('검')) return Icons.fact_check_outlined;
    if (t.contains('이동') || t.contains('위치') || t.contains('칸')) {
      return Icons.place_outlined;
    }
    if (t.contains('담') || t.contains('넣')) {
      return Icons.shopping_basket_outlined;
    }
    if (t.contains('세어') || t.contains('수량')) return Icons.calculate_outlined;
    return Icons.inventory_2_outlined;
  }

  /// "위치 확인됨 CDC01-…" → 앞 두 낱말은 보라, 나머지(값)는 진하게
  static TextSpan _confirmedSpans(String c) {
    final m = RegExp(r'^(\S+ \S+)\s+(.+)$').firstMatch(c);
    if (m == null) {
      return TextSpan(
        text: c,
        style: const TextStyle(color: PdaColors.primary),
      );
    }
    return TextSpan(
      children: [
        TextSpan(
          text: m.group(1),
          style: const TextStyle(color: PdaColors.primary),
        ),
        const TextSpan(text: '  '),
        TextSpan(text: m.group(2)),
      ],
    );
  }

  /// 바로 앞 스캔이 맞았다는 줄(예: "위치 확인됨 CDC01-…") — 제목 위에 ✓ 와 함께 크게.
  /// 2026-12-10 사용자 "위치 바코드를 찍고 나서 제대로 됐는지 표시가 부족해 넘어갔는지 모르겠다".
  final String? confirmed;

  /// 제목 옆 배지 그림 — 비우면 문구로 고른다(스캔·이동·담기·세기·확인).
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 지금 할 일 — 처음 짜임새(옆 그림 칸 + 제목 + 설명, 사용자 2026-12-10 "글자 키우랬더니 UI 가 퇴화") 그대로, 글자만 18 → 20.
    // 바로 앞 스캔이 맞았으면 위에 초록 ✓ 줄.
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 12),
      child: EnterFade(
        key: ValueKey(text),
        offset: 8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (confirmed case final c?) ScanConfirmed(c),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 옅은 보라 네모 + 보라 그림(2026-12-10 기준 화면 — 채운 배지 대신)
                // 기준 화면 실측: 그림 네모 44 · 제목 23.5(2026-12-11)
                PopIn(
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: PdaColors.lilac,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Center(
                      child: icon != null
                          ? Icon(icon, size: 23, color: PdaColors.primary)
                          // 스캔 머리 그림은 기준 화면처럼 직접 그린다 — BOX 는 상자, 나머지는 꺾쇠 바코드
                          : (text.contains('스캔') || text.contains('찍'))
                          ? (text.contains('BOX')
                                ? const CubeIcon(
                                    size: 22,
                                    color: PdaColors.primary,
                                  )
                                : const ScanFrameIcon(
                                    size: 23,
                                    color: PdaColors.primary,
                                  ))
                          : Icon(
                              _guess(text),
                              size: 23,
                              color: PdaColors.primary,
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        text,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          height: 1.25,
                        ),
                      ),
                      if (detail case final d?)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            d,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: PdaColors.muted,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 바로 앞 스캔이 맞았다는 줄 — 흰 카드 + 보라 ✓ 원 + "위치 확인됨"(보라) + 값(진하게) (2026-12-10 기준 화면)
class ScanConfirmed extends StatelessWidget {
  const ScanConfirmed(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = text;
    return Container(
      key: const ValueKey('scan-confirmed'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
            child: Text.rich(
              ScanPrompt._confirmedSpans(c),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: PdaColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 되돌릴 수 없는 일 확인 창(2026-12-10 사용자 "이 UI 가 맞다고 생각하니") — 제목 = 묻는 말, 본문 = 무엇을(굵게 한 줄, 같은 말 반복 없이),
/// 빨간 경고 줄, 아래 같은 크기 두 단추(취소 | 확정). 확정이면 true.
Future<bool> confirmIrreversible(
  BuildContext context, {
  required String title,
  required String what,
  required String warning,
  required String cancel,
  required String ok,
  String dialogKey = 'confirm-dialog',
  String cancelKey = 'confirm-cancel',
  String okKey = 'confirm-ok',
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (context) {
      // 2026-12-10 기준 화면: 굵은 제목 → 무엇을 한 줄 → 옅은 보라 안내 상자(ⓘ 보라 굵게) → 취소(좁게) | 확정(넓게)
      // 기준 화면 실측(2026-12-11): 양옆 24 띄운 넓은 창 · 단추 52
      return AlertDialog(
        key: ValueKey(dialogKey),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        titlePadding: const EdgeInsets.fromLTRB(23, 28, 23, 0),
        contentPadding: const EdgeInsets.fromLTRB(23, 10, 23, 24),
        title: Text(
          title,
          style: const TextStyle(
            color: PdaColors.ink,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
        ),
        content: SizedBox(
          width: 342,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                what,
                style: const TextStyle(
                  color: PdaColors.body,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                key: const ValueKey('irreversible-note'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: PdaColors.softer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.info_outline_rounded,
                      color: PdaColors.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        warning,
                        style: const TextStyle(
                          color: PdaColors.tagInk,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(23, 0, 23, 20),
        actions: [
          Row(
            children: [
              Expanded(
                flex: 4,
                child: OutlinedButton(
                  key: ValueKey(cancelKey),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: const TextStyle(
                      fontFamily: PdaTheme.fontFamily,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(cancel),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 5,
                child: FilledButton(
                  key: ValueKey(okKey),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: const TextStyle(
                      fontFamily: PdaTheme.fontFamily,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(ok),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
  return r ?? false;
}

/// 되돌릴 수 없는 일 경고 — 빨간 ⚠ + 굵은 글자(2026-12-10 사용자 "경고를 누가 작은 회색 글씨로 하냐").
/// 확인 창 본문 아래에 따로 한 줄로 둔다.
class IrreversibleNote extends StatelessWidget {
  const IrreversibleNote({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('irreversible-note'),
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: PdaColors.dangerSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: theme.colorScheme.error,
            size: 24,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 진행 줄 — "확정 n / 지시 m" + 막대(시안 progress).
class ProgressLine extends StatelessWidget {
  const ProgressLine({
    super.key,
    required this.text,
    required this.done,
    required this.total,
    this.textKey,
    this.card = true,
  });

  final String text;
  final int done;
  final int total;
  final Key? textKey;

  /// 흰 카드(회색 본문 위 — 상차 기준 화면). 흰 머리 띠 안(피킹·분배)이면 false
  final bool card;

  static final _firstNumber = RegExp(r'\d+');

  @override
  Widget build(BuildContext context) {
    final ratio = total == 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
    // "처리 0 / 지시 36" — 첫 숫자(지금 한 수)만 크고 굵게(2026-12-10 기준 화면). 상자 없이 글 + 얇은 막대
    final m = _firstNumber.firstMatch(text);
    const base = TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w500,
      color: PdaColors.muted,
    );
    return Container(
      margin: EdgeInsets.only(bottom: card ? 14 : 15.5),
      padding: card
          ? const EdgeInsets.fromLTRB(18, 14, 18, 16)
          : EdgeInsets.zero,
      decoration: card
          ? BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: PdaColors.line),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text.rich(
                  key: textKey,
                  m == null
                      ? TextSpan(text: text)
                      : TextSpan(
                          children: [
                            TextSpan(text: text.substring(0, m.start)),
                            TextSpan(
                              text: m.group(0),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: PdaColors.ink,
                              ),
                            ),
                            TextSpan(text: text.substring(m.end)),
                          ],
                        ),
                  style: base,
                ),
              ),
              Text(
                '${(ratio * 100).round()}%',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: PdaColors.primary,
                ),
              ),
            ],
          ),
          SizedBox(height: card ? 8 : 6.5),
          // 확정될 때마다 막대가 부드럽게 찬다.
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 5,
              color: const Color(0xFFECEBF1),
              alignment: Alignment.centerLeft,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: ratio),
                duration: PdaMotion.of(context, PdaMotion.slow),
                curve: PdaMotion.enter,
                builder: (_, v, _) => FractionallySizedBox(
                  widthFactor: v,
                  child: Container(
                    decoration: BoxDecoration(
                      color: PdaColors.primary,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 화면 아래 고정 버튼 칸(시안 actions) — 흰 바탕, 위 선, 버튼 사이 7.
/// 스캔 칸·주 버튼·보조 버튼을 넣는다. 비면 아무것도 그리지 않는다.
class ActionBar extends StatelessWidget {
  const ActionBar({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    // 이 단계를 끝내는 주 단추(채운 보라)가 따로 있으면 스캔 단추는 보조(옅은 보라)로 — 같은 무게의 보라 단추 둘이
    // 겹쳐 무엇이 주 동작인지 안 보였다(사용자 2026-11-20). 스캐너는 단추를 누르지 않아도 읽는다.
    // 주 단추가 아직 눌리지 않는 상태(스캔해야 켜짐)면 스캔이 지금 할 일이라 스캔 단추를 그대로 진하게 둔다.
    final hasCommand = children.any(
      (c) => switch (c) {
        CommandButton(:final onPressed, :final busy, :final secondary) =>
          !secondary && (onPressed != null || busy),
        FilledButton(:final onPressed) => onPressed != null,
        _ => false,
      },
    );
    return ActionScope(
      secondaryScan: hasCommand,
      child: DecoratedBox(
        // 바탕 위에 단추만 — 선·흰 띠 없이(사용자 2026-11-27 "부드럽게")
        // 흰 바탕 + 위 옅은 선(2026-12-10 기준 화면)
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: PdaColors.line)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            // 기준 화면: 위 13 · 아래 24(2026-12-11)
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 24),
            // 아래 작업 단추는 두껍게(높이 60·글자 18 굵게) — 장갑 낀 손으로도 잘 눌리게(사용자 2026-11-27 "세로가 얇아 잘 안 눌린다")
            child: Theme(
              data: _thickButtons(Theme.of(context)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, c) in children.indexed) ...[
                    if (i > 0) const SizedBox(height: 8),
                    c,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

ThemeData _thickButtons(ThemeData t) {
  // 기준 화면 실측: 아래 단추 높이 57dp·글자 17(2026-12-11)
  const size = WidgetStatePropertyAll(Size(96, 56));
  const text = WidgetStatePropertyAll(
    TextStyle(
      fontFamily: PdaTheme.fontFamily,
      fontSize: 17,
      fontWeight: FontWeight.w800,
    ),
  );
  return t.copyWith(
    filledButtonTheme: FilledButtonThemeData(
      style: (t.filledButtonTheme.style ?? const ButtonStyle()).copyWith(
        minimumSize: size,
        textStyle: text,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: (t.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
        minimumSize: size,
        textStyle: text,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: (t.elevatedButtonTheme.style ?? const ButtonStyle()).copyWith(
        minimumSize: size,
        textStyle: text,
      ),
    ),
  );
}

/// 아래 버튼 칸 안의 정보 — 스캔 단추를 보조 모양으로 그릴지.
class ActionScope extends InheritedWidget {
  const ActionScope({
    super.key,
    required this.secondaryScan,
    required super.child,
  });

  final bool secondaryScan;

  static bool secondaryScanOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ActionScope>()
          ?.secondaryScan ??
      false;

  @override
  bool updateShouldNotify(ActionScope old) =>
      old.secondaryScan != secondaryScan;
}

/// 다음 단계 단추 — 할 일이 남았으면 흰 테두리(스캔이 주 단추), 다 했으면 보라 주 단추.
class StepNextButton extends StatelessWidget {
  const StepNextButton({
    super.key,
    required this.ready,
    required this.onPressed,
    required this.label,
  });

  /// 이 단계에서 할 일을 다 했다.
  final bool ready;
  final VoidCallback? onPressed;
  final String label;

  @override
  Widget build(BuildContext context) => ready
      ? FilledButton(onPressed: onPressed, child: Text(label))
      : OutlinedButton(onPressed: onPressed, child: Text(label));
}

/// 단계 화면 몸통 — 위 내용(좌우 16) + 아래 고정 버튼 칸([ActionBar]).
/// [child] 는 남은 높이를 다 받는다(안에서 `Expanded` 목록을 써도 된다).
class StepBody extends StatelessWidget {
  const StepBody({super.key, required this.child, this.actions = const []});

  final Widget child;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: Padding(
          // 위아래 여유(사용자 2026-11-20 "전반적으로 위아래 간격을 여유롭게").
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: child,
        ),
      ),
      ActionBar(children: actions),
    ],
  );
}

/// 작은 회색 머리줄(예 "상품 2 / 7", "칸 1 / 3").
class StepCaption extends StatelessWidget {
  const StepCaption(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: PdaColors.muted, fontWeight: FontWeight.w700),
    ),
  );
}

/// 끝 표시(시안 complete) — 옅은 보라 원 안의 ✓ + 큰 제목 + 설명.
class DoneMark extends StatelessWidget {
  const DoneMark({
    super.key,
    required this.title,
    this.message,
    this.messageKey,
  });

  final String title;
  final String? message;
  final Key? messageKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // 기준 화면 실측(2026-12-11): 고리 96 · 안 원 68 · 제목 22 굵게
      padding: const EdgeInsets.fromLTRB(0, 36, 0, 30),
      child: Column(
        children: [
          // 옅은 보라 고리 안 보라 ✓ 원(2026-12-10 기준 화면 — 끝 화면과 같은 모양)
          PopIn(
            child: Container(
              width: 96,
              height: 96,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: PdaColors.lilac,
                shape: BoxShape.circle,
              ),
              child: Container(
                width: 68,
                height: 68,
                decoration: const BoxDecoration(
                  color: PdaColors.primary,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check_rounded,
                  color: Colors.white,
                  size: 38,
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
            ),
          ),
          if (message case final m?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                m,
                key: messageKey,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: PdaColors.muted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 안내 띠 — 보통은 옅은 보라, [warning] 이면 노랑(같은 LOT 다른 칸·입수와 다름처럼
/// 작업자가 멈춰 확인해야 하는 주의. 사용자 2026-11-19 "주의 안내만 노랑으로").
class NoticeBox extends StatelessWidget {
  const NoticeBox({
    super.key,
    required this.text,
    this.textKey,
    this.warning = false,
    this.info = false,
    this.icon,
  });

  final String text;

  /// 알약 앞 그림 — 비우면 전구(기준 화면 "BOX-A1 봉인을 보냈어요" 는 ✓)
  final IconData? icon;

  /// 안의 [Text] 키(시험·화면이 문구를 읽는 자리).
  final Key? textKey;
  final bool warning;

  /// 알림 상자 — 줄 가득 옅은 보라 + ⓘ(기준 화면 "이미 합격 판정이 있어요" — 팁 알약과 다름)
  final bool info;

  @override
  Widget build(BuildContext context) {
    final color = warning ? PdaColors.onWarning : PdaColors.onNotice;
    if (info) {
      return EnterFade(
        offset: 6,
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          decoration: BoxDecoration(
            color: PdaColors.softer,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: PdaColors.lilac),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: PdaColors.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  key: textKey,
                  style: const TextStyle(
                    color: PdaColors.tagInk,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    // 보통 안내 = 흰 알약에 회색 글(글 길이만큼) — 보라는 지금 단계·누를 버튼에만 남긴다. 주의만 노란 띠(줄 가득).
    final box = Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 7, 16, 7),
      decoration: BoxDecoration(
        color: warning ? PdaColors.warning : Colors.white,
        borderRadius: BorderRadius.circular(warning ? 12 : 20),
        border: warning ? null : Border.all(color: PdaColors.line),
      ),
      child: Row(
        mainAxisSize: warning ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8, top: 1),
            child: Icon(
              warning
                  ? Icons.priority_high_rounded
                  : (icon ?? Icons.lightbulb_outline_rounded),
              size: 18,
              color: warning ? color : PdaColors.muted,
            ),
          ),
          Flexible(
            child: Text(
              text,
              key: textKey,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: warning ? color : PdaColors.body,
                fontWeight: warning ? FontWeight.w800 : FontWeight.w600,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
    return EnterFade(
      offset: 6,
      child: warning ? box : Align(alignment: Alignment.centerLeft, child: box),
    );
  }
}

/// "이동하세요" 안내 — 물건을 실은 뒤 도착 칸으로 가는 동안 보인다.
class GoBanner extends StatelessWidget {
  const GoBanner({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return EnterFade(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(Icons.directions_walk, color: scheme.onPrimaryContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    text,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 작업 하나가 끝났을 때의 완료 화면: 제목 + 한 줄 요약 + 요약 줄(무엇을·어디서·어디로) + "다음 작업".
///
/// "다음 작업"을 [autoNextAfter] 안에 누르지 않으면 누른 것과 똑같이 자동으로 다음 작업을 받는다
/// (사용자 2026-11-13: 10초). 남은 초를 버튼 위에 보인다. 서버가 끝났다고 답한 뒤에만 띄운다.
/// [autoNext] 가 false(휴게 중)면 자동으로 넘어가지 않고 버튼만 둔다(사용자 2026-11-14).
class TaskDoneView extends StatefulWidget {
  const TaskDoneView({
    super.key,
    required this.title,
    required this.message,
    required this.rows,
    required this.onNext,
    this.autoNext = true,
    this.nextLabel,
    this.autoNextText,
  });

  static const autoNextAfter = Duration(seconds: 10);

  /// "다음 작업" 대신 단추 글(예: DC 피킹 끝 → "분배·패킹으로")
  final String? nextLabel;

  /// 자동으로 넘어가기까지 안내(남은 초) — 없으면 "N초 뒤 자동으로 다음 작업을 받아요"
  final String Function(int seconds)? autoNextText;

  final String title;
  final String message;

  /// (이름, 값) 줄.
  final List<(String, String)> rows;
  final Future<void> Function() onNext;
  final bool autoNext;

  @override
  State<TaskDoneView> createState() => _TaskDoneViewState();
}

class _TaskDoneViewState extends State<TaskDoneView> {
  Timer? _tick;
  int _left = TaskDoneView.autoNextAfter.inSeconds;
  bool _going = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoNext) _startTimer();
  }

  @override
  void didUpdateWidget(TaskDoneView old) {
    super.didUpdateWidget(old);
    if (_going || old.autoNext == widget.autoNext) return;
    // 휴게가 바뀌면(또는 본인 정보가 늦게 오면) 타이머를 처음부터 다시 켜거나 끈다.
    _tick?.cancel();
    _tick = null;
    _left = TaskDoneView.autoNextAfter.inSeconds;
    if (widget.autoNext) _startTimer();
  }

  void _startTimer() {
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_left > 1) {
        setState(() => _left -= 1);
      } else {
        _next();
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// 버튼을 눌렀든 시간이 됐든 한 번만 넘어간다.
  Future<void> _next() async {
    if (_going) return;
    _tick?.cancel();
    setState(() {
      _going = true;
      _left = 0;
    });
    await widget.onNext();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // 2026-12-10 기준 화면: 옅은 보라 고리 안 보라 ✓ 원 → 큰 제목 → 회색 한 줄 → 회색 요약 상자(이름 왼쪽·값 오른쪽, 사이 선)
    // → "10초 뒤 …"(초는 굵은 보라) → 주 단추(→) → 글 단추 "작업 끝내기 (홈으로)"
    final autoText = widget.autoNext
        ? (widget.autoNextText?.call(_left) ?? l10n.moveDoneAutoNext(_left))
        : l10n.doneAutoNextOnBreak;
    final sec = RegExp(r'^(\d+\S*)(.*)$').firstMatch(autoText);
    final valueNum = RegExp(r'^(\d[\d,]*)(\D{0,2})$');
    // 짧은 화면(폰 작은 것)은 사이를 줄여 요약 다섯 줄(상품~도착)이 다 보이게 한다.
    final compact = MediaQuery.sizeOf(context).height < 800;
    // 요약 줄이 많거나 화면이 짧으면 위쪽만 밀어 보고, 단추는 늘 아래에 있다.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 기준 화면 실측(2026-12-11): 고리는 머리 띠 아래 55 — 가운데 몰지 않는다
                SizedBox(height: compact ? 12 : 55),
                PopIn(
                  haptic: true,
                  child: Center(
                    // 기준 화면 실측: 고리 96 · 안 원 68(2026-12-11)
                    child: Container(
                      width: 96,
                      height: 96,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: PdaColors.lilac,
                        shape: BoxShape.circle,
                      ),
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: const BoxDecoration(
                          color: PdaColors.primary,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check_rounded,
                          color: Colors.white,
                          size: 38,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  widget.title,
                  key: const ValueKey('done-title'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: PdaColors.ink,
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: PdaColors.muted,
                    fontSize: 17,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (widget.rows.isNotEmpty) ...[
                  SizedBox(height: compact ? 14 : 28),
                  EnterFade(
                    index: 2,
                    child: Container(
                      key: const ValueKey('done-summary'),
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: PdaColors.soft,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        children: [
                          for (final (k, (label, value))
                              in widget.rows.indexed) ...[
                            if (k > 0)
                              const Divider(height: 1, color: PdaColors.line),
                            Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: compact ? 11 : 14.5,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    label,
                                    style: const TextStyle(
                                      color: PdaColors.muted,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: switch (valueNum.firstMatch(value)) {
                                      final m? => Text.rich(
                                        TextSpan(
                                          children: [
                                            TextSpan(
                                              text: m.group(1),
                                              style: const TextStyle(
                                                color: PdaColors.primary,
                                                fontSize: 18,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                            if ((m.group(2) ?? '').isNotEmpty)
                                              TextSpan(
                                                text: ' ${m.group(2)}',
                                                style: const TextStyle(
                                                  color: PdaColors.muted,
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                          ],
                                        ),
                                        textAlign: TextAlign.right,
                                      ),
                                      _ => Text(
                                        value,
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                          color: PdaColors.ink,
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
        if (!_going)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text.rich(
              sec == null || !widget.autoNext
                  ? TextSpan(text: autoText)
                  : TextSpan(
                      children: [
                        TextSpan(
                          text: sec.group(1),
                          style: const TextStyle(
                            color: PdaColors.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        TextSpan(text: sec.group(2)),
                      ],
                    ),
              key: ValueKey(
                widget.autoNext ? 'done-auto-next' : 'done-auto-next-off',
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: PdaColors.muted,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        SizedBox(
          height: 56,
          child: CommandButton(
            key: const ValueKey('result-action'),
            label: '${widget.nextLabel ?? l10n.nextTask}  →',
            busy: _going,
            onPressed: _next,
          ),
        ),
        // 다음 작업 / 작업 끝내기 둘(2026-12-10). 끝내기는 자동 넘김을 멈추고 홈으로 — 글 단추(기준 화면)
        if (!_going)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 8),
            child: TextButton(
              key: const ValueKey('done-finish'),
              style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                foregroundColor: PdaColors.ink,
                textStyle: const TextStyle(
                  fontFamily: PdaTheme.fontFamily,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              onPressed: () {
                _tick?.cancel();
                GoRouter.of(context).go('/');
              },
              child: Text(l10n.doneFinish),
            ),
          ),
      ],
    );
  }
}

/// 끝·대기·오류 안내 + 버튼 하나.
class ResultView extends StatelessWidget {
  const ResultView({
    super.key,
    required this.icon,
    required this.text,
    required this.action,
    required this.onAction,
    this.busy = false,
    this.detail,
  });

  final IconData icon;
  final String text;

  /// 제목 아래 크게 한 줄(예 출하대기 랙 코드).
  final String? detail;
  final String action;
  final Future<void> Function() onAction;
  final bool busy;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (busy)
        const Center(child: CircularProgressIndicator())
      else
        PopIn(
          child: MarkCircle(
            icon: icon == Icons.check_circle ? Icons.check : icon,
          ),
        ),
      const SizedBox(height: 16),
      Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
      if (detail case final d?)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            d,
            key: const ValueKey('result-detail'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: PdaColors.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      const SizedBox(height: 24),
      CommandButton(
        key: const ValueKey('result-action'),
        label: action,
        busy: busy,
        onPressed: onAction,
      ),
    ],
  );
}

/// 이 칸에 왔는지 확인하는 줄: 지시 위치 + 스캔했으면 ✓.
class TargetLine extends StatelessWidget {
  const TargetLine({
    super.key,
    required this.label,
    required this.code,
    required this.confirmed,
  });

  final String label;
  final String code;
  final bool confirmed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final row = Row(
      children: [
        // 칸을 찍어 맞으면 위치 그림이 ✓ 로 튀어 바뀐다.
        AnimatedSwitcher(
          duration: PdaMotion.of(context, PdaMotion.base),
          transitionBuilder: (c, a) => ScaleTransition(
            scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack),
            child: c,
          ),
          child: Icon(
            confirmed ? Icons.check_circle : Icons.place_outlined,
            key: ValueKey(confirmed),
            color: confirmed ? theme.colorScheme.primary : null,
          ),
        ),
        const SizedBox(width: 8),
        Text(label, style: theme.textTheme.titleMedium),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            code,
            style: theme.textTheme.headlineSmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    // 아직 가야 할 선반 칸이면 조각 색 블록을 아래에 크게(위치 스캔 화면 구성 — 사용자 2026-11-16).
    if (confirmed || ShelfCode.parse(code) == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        const SizedBox(height: 4),
        LocationBlocks(code: code),
        const SizedBox(height: 4),
      ],
    );
  }
}

/// 수량 −/＋, 숫자를 누르면 직접 입력.
class QtyStepper extends StatelessWidget {
  const QtyStepper({
    super.key,
    required this.id,
    required this.label,
    required this.value,
    required this.onChanged,
    this.max,
    this.enabled = true,
    this.plusEnabled = true,
    this.typeEnabled = true,
  });

  final String id;
  final String label;
  final int value;
  final int? max;
  final bool enabled;

  /// ＋ 버튼. 스캔으로 세는 칸에서는 끈다(스캔이 +1).
  final bool plusEnabled;

  /// 숫자를 눌러 직접 넣기.
  final bool typeEnabled;
  final ValueChanged<int> onChanged;

  void _set(int v) {
    final m = max;
    onChanged(v < 0 ? 0 : (m != null && v > m ? m : v));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(child: Text(label, style: theme.textTheme.titleMedium)),
        IconButton.outlined(
          key: ValueKey('$id-minus'),
          onPressed: enabled && value > 0 ? () => _set(value - 1) : null,
          // 작게(참고 화면) — 누르는 자리는 36
          style: IconButton.styleFrom(fixedSize: const Size(36, 36)),
          iconSize: 18,
          icon: const Icon(Icons.remove_rounded),
        ),
        InkWell(
          key: ValueKey('$id-value'),
          onTap: enabled && typeEnabled
              ? () async {
                  final v = await showDialog<int>(
                    context: context,
                    builder: (_) => QtyDialog(title: label, initial: value),
                  );
                  if (v != null) _set(v);
                }
              : null,
          child: SizedBox(
            width: 56,
            child: ClipRect(
              child: _Counter(
                value: value,
                child: Text(
                  '$value',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
              ),
            ),
          ),
        ),
        IconButton.filledTonal(
          key: ValueKey('$id-plus'),
          onPressed: enabled && plusEnabled && (max == null || value < max!)
              ? () => _set(value + 1)
              : null,
          style: IconButton.styleFrom(fixedSize: const Size(36, 36)),
          iconSize: 18,
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    );
  }
}

/// 수량 직접 입력. 컨트롤러는 다이얼로그가 닫힌 뒤 해제한다.
class QtyDialog extends StatefulWidget {
  const QtyDialog({super.key, required this.title, required this.initial});

  final String title;
  final int initial;

  @override
  State<QtyDialog> createState() => _QtyDialogState();
}

class _QtyDialogState extends State<QtyDialog> {
  late final _c = TextEditingController(text: '${widget.initial}');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey('qty-input'),
        controller: _c,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('qty-ok'),
          onPressed: () =>
              Navigator.of(context).pop(int.tryParse(_c.text.trim())),
          child: Text(l10n.confirmOk),
        ),
      ],
    );
  }
}

/// 현장 명령 거절 문구. 담당 아님(409 `NOT_ASSIGNEE` — 이동 지시, 입고 작업 mfc-inbound 0.9.0)은 따로 알린다.
String fieldRejectedText(AppLocalizations l10n, String code) =>
    code == 'NOT_ASSIGNEE'
    ? l10n.startNotAssignee
    // 칸이 꽉 참 — 관리자 일이 아니라 다른 칸을 찍으면 된다
    : code.startsWith('LOCATION_CAPACITY_EXCEEDED')
    ? l10n.putawayCellFull
    : code.startsWith('TEMPERATURE_ZONE_MISMATCH')
    ? l10n.putawayTempMismatch
    : l10n.inspectRejected(code);

/// 스캔해 센 수량 — 첫 개를 스캔한 뒤 보인다(사용자 2026-11-17, 피킹·이동·적치·복귀 같게).
/// 스캔마다 +1(화면 밖), + 버튼, 숫자 수기(완료 키·바깥 누르면 반영). 범위 판단은 [onSet] 쪽.
class CountQtyField extends StatefulWidget {
  const CountQtyField({
    super.key,
    required this.id,
    required this.label,
    required this.help,
    required this.addLabel,
    required this.value,
    required this.max,
    required this.onAdd,
    required this.onSet,
    this.inline = false,
  });

  /// 카드 안 한 줄 모양 — 왼쪽 이름 · 흰 칸 · 옅은 보라 "+1개"(2026-12-10 DC 피킹 기준 화면). 도움말은 숨긴다
  final bool inline;

  /// 입력칸 키 `id`, + 버튼 키 `id-add`.
  final String id;
  final String label;
  final String help;
  final String addLabel;
  final int value;
  final int max;
  final VoidCallback onAdd;
  final ValueChanged<int> onSet;

  @override
  State<CountQtyField> createState() => _CountQtyFieldState();
}

class _CountQtyFieldState extends State<CountQtyField> {
  late final _text = TextEditingController(text: '${widget.value}');

  @override
  void didUpdateWidget(CountQtyField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _text.text = '${widget.value}';
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _apply() {
    final n = int.tryParse(_text.text.trim());
    if (n == null) {
      _text.text = '${widget.value}';
      return;
    }
    widget.onSet(n);
    // 범위 밖이라 값이 그대로면 칸을 원래 값으로 돌린다.
    if (mounted) _text.text = '${widget.value}';
  }

  Widget _inline(BuildContext context) => Row(
    children: [
      Text(
        widget.label,
        style: const TextStyle(
          color: PdaColors.ink,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: SizedBox(
          height: 44,
          child: TextField(
            key: ValueKey(widget.id),
            controller: _text,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: PdaColors.ink,
            ),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Color(0xFFD9D6E3)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(
                  color: PdaColors.primary,
                  width: 1.5,
                ),
              ),
            ),
            onSubmitted: (_) => _apply(),
            onTapOutside: (_) {
              FocusManager.instance.primaryFocus?.unfocus();
              _apply();
            },
          ),
        ),
      ),
      const SizedBox(width: 10),
      SizedBox(
        height: 44,
        child: FilledButton(
          key: ValueKey('${widget.id}-add'),
          onPressed: widget.value < widget.max ? widget.onAdd : null,
          style: FilledButton.styleFrom(
            minimumSize: const Size(72, 44),
            backgroundColor: PdaColors.lilac,
            foregroundColor: PdaColors.primary,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            textStyle: const TextStyle(
              fontFamily: PdaTheme.fontFamily,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          child: Text(widget.addLabel),
        ),
      ),
    ],
  );

  @override
  // 기준 화면(분배·패킹, 2026-12-11): 위 굵은 이름표 → 흰 칸 56 + "+1개" 56(78 폭) → 아래 회색 도움말
  Widget build(BuildContext context) => widget.inline
      ? _inline(context)
      : Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.label,
                style: const TextStyle(
                  color: PdaColors.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 56,
                      child: TextField(
                        key: ValueKey(widget.id),
                        controller: _text,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.done,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: PdaColors.ink,
                        ),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: Colors.white,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 16,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: Color(0xFFD9D6E3),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: PdaColors.primary,
                              width: 1.5,
                            ),
                          ),
                        ),
                        onSubmitted: (_) => _apply(),
                        onTapOutside: (_) {
                          FocusManager.instance.primaryFocus?.unfocus();
                          _apply();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  // "+1개" 글자만(2026-12-10 사용자 "+ 1개 칸에 + 가 왜 두 개") — + 그림을 뺐다
                  SizedBox(
                    height: 56,
                    child: FilledButton(
                      key: ValueKey('${widget.id}-add'),
                      onPressed: widget.value < widget.max
                          ? widget.onAdd
                          : null,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(78, 56),
                        backgroundColor: PdaColors.lilac,
                        foregroundColor: PdaColors.primary,
                        disabledBackgroundColor: const Color(0xFFEDEEF2),
                        disabledForegroundColor: PdaColors.muted,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontFamily: PdaTheme.fontFamily,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      child: Text(widget.addLabel),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                widget.help,
                style: const TextStyle(color: PdaColors.muted, fontSize: 13.5),
              ),
            ],
          ),
        );
}

/// 옅은 보라 원 안의 그림(시안 complete 의 ✓).
class MarkCircle extends StatelessWidget {
  const MarkCircle({super.key, required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => Center(
    child: icon == Icons.check
        ? const SuccessBurst(size: 64)
        : PopIn(child: GradientBadge(icon: icon, size: 64, circle: true)),
  );
}

/// 온도대 칩(냉장 하늘·냉동 보라·상온 살구) — 봉투·상품의 온도대처럼 놓치면 안 되는 값을 크게.
/// [code] 는 C·F·A 또는 CHILLED·FROZEN·AMBIENT.
class ZoneChip extends StatelessWidget {
  const ZoneChip({
    super.key,
    required this.code,
    required this.text,
    this.large = false,
  });

  final String code;
  final String text;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final c = switch (code.toUpperCase()) {
      'C' || 'CHILLED' => 'C',
      'F' || 'FROZEN' => 'F',
      _ => 'A',
    };
    final theme = Theme.of(context);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: large ? 12 : 8,
        vertical: large ? 5 : 2,
      ),
      decoration: BoxDecoration(
        color: tempChipColor(c),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        text,
        style:
            (large ? theme.textTheme.titleMedium : theme.textTheme.labelLarge)
                ?.copyWith(fontWeight: FontWeight.w700, color: PdaColors.ink),
      ),
    );
  }
}

/// 숫자 칸 — 작은 이름 + 큰 숫자(예 "이 봉투 3개"). [strong] 이면 보라.
class StatBox extends StatelessWidget {
  const StatBox({
    super.key,
    required this.label,
    required this.value,
    this.strong = false,
    this.valueKey,
  });

  final String label;
  final String value;
  final bool strong;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: strong ? PdaColors.softer : PdaColors.soft,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: strong ? PdaColors.lilac : PdaColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(color: PdaColors.body),
          ),
          const SizedBox(width: 8),
          SwapValue(
            value: value,
            child: Text(
              value,
              key: valueKey,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: strong ? PdaColors.primary : PdaColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 됐다는 한 줄(초록 체크 + 굵은 글씨) — "모든 상품 포장 끝" 처럼 확인된 상태.
class DoneLine extends StatelessWidget {
  const DoneLine({super.key, required this.text, this.textKey});

  final String text;
  final Key? textKey;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 4),
    child: Row(
      children: [
        const PopIn(
          child: Icon(Icons.check_circle, size: 20, color: PdaColors.ok),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            key: textKey,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700, color: PdaColors.okInk),
          ),
        ),
      ],
    ),
  );
}

/// 이름표 + 값 한 쌍(예 "LOT  L261107000497", "유통기한  2026-11-05") — 값은 진하게.
class MetaPair extends StatelessWidget {
  const MetaPair({super.key, required this.label, required this.value});

  final String label;
  final String value;

  // 이름(회색, 고정 너비) | 값(굵게) 두 칸 — 값이 세로로 줄 맞춤(2026-12-10 기준 화면)
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 76,
          child: Text(
            label,
            style: const TextStyle(
              color: PdaColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              color: PdaColors.ink,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    ),
  );
}

/// 수량 숫자 — 늘면 아래에서, 줄면 위에서 새 숫자가 들어온다.
class _Counter extends StatefulWidget {
  const _Counter({required this.value, required this.child});

  final int value;
  final Widget child;

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  bool _up = true;

  @override
  void didUpdateWidget(_Counter old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _up = widget.value > old.value;
  }

  @override
  Widget build(BuildContext context) =>
      SwapValue(value: widget.value, up: _up, child: widget.child);
}
