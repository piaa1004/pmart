import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'pda_motion.dart';
import 'pda_theme.dart';

/// 화면 꾸밈 요소(사용자 2026-11-27 "PPT 처럼 글자만 — 다양한 디자인 요소·애니메이션, 부드럽고 세련되게, 보라 유지").
/// 그라데이션·아이콘 배지·성공 표시·은은한 빛. 새 패키지 없이 Flutter 기본만.
abstract final class PdaGradients {
  // 2026-12-10 사용자 "아이콘이랑 배경 색 때문에 PPT 로 만든 UI 느낌" — 그라데이션을 모두 단색(기본 보라)으로.
  // 이름은 부르는 곳을 그대로 두려고 남긴다.
  static const _flat = LinearGradient(
    colors: [PdaColors.primary, PdaColors.primary],
  );
  static const primary = _flat;
  static const hero = _flat;
  static const violet = _flat;
  static const indigo = _flat;
  static const orchid = _flat;
  static const lavenderBlue = _flat;
  static const plum = _flat;

  static const all = [violet, indigo, orchid, lavenderBlue, plum];

  /// 그라데이션 끝색(그림자 색으로).
  static Color tail(LinearGradient g) => g.colors.last;
}

/// 계속 도는 은은한 움직임(빛 숨쉬기 등)을 켤지 — 시험(`pumpAndSettle` 이 끝나지 않는다)·애니메이션 줄이기면 끈다.
abstract final class PdaAmbient {
  static final bool _test =
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  static bool on(BuildContext context) => !_test && !PdaMotion.reduced(context);
}

/// 둥근 네모 그라데이션 배지 + 흰 그림 + 같은 색의 옅은 그림자.
class GradientBadge extends StatelessWidget {
  const GradientBadge({
    super.key,
    required this.icon,
    this.size = 44,
    this.iconSize,
    this.gradient = PdaGradients.primary,
    this.radius,
    this.circle = false,
    this.enabled = true,
  });

  final IconData icon;
  final double size;
  final double? iconSize;
  final LinearGradient gradient;
  final double? radius;
  final bool circle;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    // 2026-12-10 사용자 "PPT 로 만든 UI 느낌" → 그라데이션·반짝임·그림자만 뺐다(옅은 칸 + 보라 그림은 남김).
    // 처음엔 칸까지 지웠다가 "UI 가 퇴화했다" — 할 일 줄의 기준점이 사라졌다. 칸은 되살림.
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: enabled ? PdaColors.lilac : const Color(0xFFEDECF1),
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle
            ? null
            : BorderRadius.circular(radius ?? size * 0.3),
      ),
      child: Icon(
        icon,
        size: iconSize ?? size * 0.56,
        color: enabled ? PdaColors.primary : const Color(0xFFB5B2BF),
      ),
    );
  }
}

/// 성공 표시 — 그라데이션 원이 튀어나오고 ✓ 가 그려지며 물결 두 겹이 퍼진다(한 번).
class SuccessBurst extends StatefulWidget {
  const SuccessBurst({super.key, this.size = 76, this.icon = Icons.check});

  final double size;
  final IconData icon;

  @override
  State<SuccessBurst> createState() => _SuccessBurstState();
}

class _SuccessBurstState extends State<SuccessBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    // 완료 화면의 자동 다음 작업 초 세기(1초)를 잡아먹지 않게 1초 안에
    duration: const Duration(milliseconds: 650),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PdaMotion.reduced(context)) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      PdaHaptics.done();
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox(
      width: s * 1.9,
      height: s * 1.9,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final pop = Curves.elasticOut.transform(
            (_c.value / 0.7).clamp(0.0, 1.0),
          );
          final check = Curves.easeOutCubic.transform(
            ((_c.value - 0.25) / 0.45).clamp(0.0, 1.0),
          );
          return Stack(
            alignment: Alignment.center,
            children: [
              for (final (i, delay) in const [(0, 0.05), (1, 0.25)].indexed)
                Builder(
                  builder: (_) {
                    final t = ((_c.value - delay.$2) / 0.75).clamp(0.0, 1.0);
                    return Opacity(
                      opacity: (1 - t) * (i == 0 ? 0.35 : 0.22),
                      child: Container(
                        width: s * (1 + 0.9 * t),
                        height: s * (1 + 0.9 * t),
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: PdaColors.primary,
                        ),
                      ),
                    );
                  },
                ),
              Transform.scale(
                scale: pop,
                child: Container(
                  width: s,
                  height: s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: PdaGradients.primary,
                    boxShadow: [
                      BoxShadow(
                        color: PdaColors.primary.withValues(alpha: 0.35),
                        blurRadius: 22,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: CustomPaint(
                    painter: _CheckPainter(check, widget.icon == Icons.check),
                    child: widget.icon == Icons.check
                        ? null
                        : Icon(widget.icon, color: Colors.white, size: s * 0.5),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.t, this.draw);

  final double t;
  final bool draw;

  @override
  void paint(Canvas canvas, Size size) {
    if (!draw || t <= 0) return;
    final w = size.width;
    final p = Path()
      ..moveTo(w * 0.29, w * 0.52)
      ..lineTo(w * 0.44, w * 0.66)
      ..lineTo(w * 0.72, w * 0.37);
    final metric = p.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * t),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.085
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.t != t;
}

/// 은은하게 숨 쉬는 빛 — 지금 눌러야 할 단추를 알린다(시험·줄이기 설정에선 멈춘 빛).
class BreathingGlow extends StatefulWidget {
  const BreathingGlow({
    super.key,
    required this.child,
    required this.radius,
    this.color = PdaColors.primary,
    this.active = true,
  });

  final Widget child;
  final double radius;
  final Color color;
  final bool active;

  @override
  State<BreathingGlow> createState() => _BreathingGlowState();
}

class _BreathingGlowState extends State<BreathingGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(BreathingGlow old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.active && PdaAmbient.on(context)) {
      if (!_c.isAnimating) _c.repeat(reverse: true);
    } else {
      _c.stop();
      _c.value = 0.5;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final v = Curves.easeInOut.transform(_c.value);
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            boxShadow: [
              BoxShadow(
                color: widget.color.withValues(alpha: 0.18 + 0.17 * v),
                blurRadius: 10 + 12 * v,
                spreadRadius: 1 + 2 * v,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// 홈 머리 카드 뒤 장식 — 옅은 원 몇 개(평평한 색면이 아니게).
class BubblesPainter extends CustomPainter {
  const BubblesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    // 2026-12-10 꾸밈 거품·고리를 그리지 않는다(사용자 "PPT 로 만든 UI 느낌") — 부르는 곳은 그대로
  }

  @override
  bool shouldRepaint(BubblesPainter old) => false;
}
