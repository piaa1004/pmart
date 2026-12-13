import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 고객 앱의 얇은 선 아이콘. 기본 Material 아이콘은 굵고 채워져 있어 레퍼런스(얇은 선)와 인상이 다르다.
/// 아이콘 패키지를 더하지 않고 24x24 좌표로 직접 그린다.
enum PmartLineIcons {
  home,
  search,
  cart,
  bell,
  grid,
  user,
  chevronDown,
  chevronUp,
  chevronRight,
  back,
  plus,
  minus,

  /// 사진 올리기(고객앱 리뷰 쓰기).
  camera,

  /// 사진 붙이기 칸의 채운 카메라.
  cameraFilled,

  /// 현재 위치로 찾기(고객앱 주소 검색, 레퍼런스 2-4 — 원 + 네 방향 눈금).
  locate,

  /// 배달 오토바이(고객앱 배송 현황 — 라이더 마커·지금 단계).
  scooter,

  /// 상담(고객앱 배송 현황 "문의하기").
  headset,

  /// 닫기 X.
  close,

  /// 체크 ✓.
  check,

  /// 원 안 체크(완료).
  checkCircle,

  /// 위치 핀(주소).
  pin,

  /// 설정 톱니.
  settings,

  /// 원 안 i(안내).
  info,

  /// 원 안 !(오류·주의).
  alert,

  /// 휴지통(삭제).
  trash,

  /// 다시(↻).
  refresh,

  /// 정렬(⇅).
  sort,

  /// 필터(가로 막대 + 손잡이).
  filter,

  /// 상자(고객앱 장바구니 남은 수량 안내 — 육면체).
  box,

  /// 영수증(주문).
  receipt,

  /// 연필(편집).
  pencil,

  /// 원 안 X(지우기).
  clearCircle,
  clock,

  /// 찜(하트 — 선). 찜한 상태는 [heartFilled].
  heart,

  /// 찜한 하트(채움).
  heartFilled,

  /// 엄지(도움돼요 — 고객앱 리뷰, 레퍼런스 4. 상품리뷰).
  thumbUp,

  /// 건물(회사 — 고객앱 주소 별칭, 레퍼런스 3-1/2-5).
  building,

  /// 말풍선 안 ?(문의하기 — 고객앱 주문상세, 레퍼런스 9-1·9-2).
  questionBubble,

  /// 말풍선 안 점 세 개(채팅상담 — 고객앱 주문내역, 사용자 레퍼런스 2026-12-11).
  chatBubble,

  /// 크게 보기(↙↗ 대각선 양쪽 화살표 — 고객앱 배달 완료 사진, 레퍼런스 9-2 3-3).
  expand,

  /// 세로 점 세 개(⋮ 더보기 — 고객앱 리뷰관리 내가 쓴 리뷰, 레퍼런스 11).
  moreVertical,

  /// 사진첩(앨범에서 고르기 — 액자 + 산 + 해).
  image,

  /// 되돌리기(↶ — 꺾인 화살표).
  undo,

  /// 반품(되돌아오는 원 화살표 안 작은 상자 — 고객앱 반품·교환 1/4, 사용자 레퍼런스 2026-12-11).
  returnBox,

  /// 맞바꾸기(⇆ — 위 오른쪽 화살표, 아래 왼쪽 화살표: 교환).
  swap,

  /// 할인(% — 두 동그라미 + 사선).
  percent,

  /// 기획전(가격표 — 구멍 난 꼬리표).
  tag,

  /// 인기(트로피).
  trophy,

  /// 신상(반짝이 — 네 꼭지 별 + 작은 별).
  sparkle,

  /// 내려받기(쿠폰 받기 — 초안 10-B): 아래 화살표 + 바닥 줄.
  download,

  /// 쿠폰 티켓(쿠폰함 빈 상태 — 초안 10-D): 양옆이 파인 직사각형 + 가운데 점선.
  ticket,

  /// 달력(예약배달 — 초안 13-B-4): 둥근 상자 + 머리 줄 + 위 고리 둘 + 날짜 점 둘.
  calendar,
}

class PmartLineIcon extends StatelessWidget {
  const PmartLineIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.strokeWidth = 1.8,
  });

  final PmartLineIcons icon;

  /// 없으면 둘러싼 [IconTheme] 을 따른다(하단 탭·앱바에서 그대로 쓸 수 있다).
  final double? size;
  final Color? color;

  /// 24 좌표 기준 선 굵기.
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final s = size ?? theme.size ?? 24;
    return SizedBox.square(
      dimension: s,
      child: CustomPaint(
        painter: _LinePainter(
          icon,
          color ?? theme.color ?? Theme.of(context).colorScheme.onSurface,
          strokeWidth,
        ),
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.icon, this.color, this.strokeWidth);

  final PmartLineIcons icon;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;
    switch (icon) {
      case PmartLineIcons.building:
        canvas.drawRRect(
          RRect.fromLTRBR(5, 3.5, 19, 20.5, const Radius.circular(1)),
          line,
        );
        for (final y in [8.0, 12.0]) {
          canvas.drawLine(Offset(8.5, y), Offset(10.5, y), line);
          canvas.drawLine(Offset(13.5, y), Offset(15.5, y), line);
        }
        canvas.drawLine(const Offset(10, 20.5), const Offset(10, 16), line);
        canvas.drawLine(const Offset(10, 16), const Offset(14, 16), line);
        canvas.drawLine(const Offset(14, 16), const Offset(14, 20.5), line);
      case PmartLineIcons.thumbUp:
        canvas.drawRRect(
          RRect.fromLTRBR(3, 10, 7, 20.5, const Radius.circular(1)),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(7, 10)
            ..lineTo(11, 3.5)
            ..quadraticBezierTo(13.6, 3, 13.5, 5.6)
            ..lineTo(12.8, 9)
            ..lineTo(18.8, 9)
            ..quadraticBezierTo(21.2, 9.3, 20.8, 11.6)
            ..lineTo(19.3, 18.6)
            ..quadraticBezierTo(18.9, 20.5, 16.9, 20.5)
            ..lineTo(7, 20.5),
          line,
        );
      case PmartLineIcons.home:
        canvas.drawPath(
          Path()
            ..moveTo(4, 10.4)
            ..lineTo(12, 3.8)
            ..lineTo(20, 10.4)
            ..lineTo(20, 20)
            ..lineTo(4, 20)
            ..close(),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(12, 20)
            ..lineTo(12, 15),
          line,
        );
      case PmartLineIcons.search:
        canvas.drawCircle(const Offset(10.8, 10.8), 6.8, line);
        canvas.drawLine(const Offset(15.8, 15.8), const Offset(20, 20), line);
      case PmartLineIcons.cart:
        canvas.drawPath(
          Path()
            ..moveTo(2.8, 4.2)
            ..lineTo(5.4, 4.2)
            ..lineTo(7.4, 15.4)
            ..lineTo(18.4, 15.4)
            ..lineTo(20.4, 7.4)
            ..lineTo(6, 7.4),
          line,
        );
        canvas.drawCircle(const Offset(9, 19.4), 1.3, fill);
        canvas.drawCircle(const Offset(17, 19.4), 1.3, fill);
      case PmartLineIcons.bell:
        canvas.drawPath(
          Path()
            ..moveTo(6, 16.2)
            ..lineTo(6, 10.8)
            ..arcToPoint(
              const Offset(18, 10.8),
              radius: const Radius.circular(6),
            )
            ..lineTo(18, 16.2)
            ..lineTo(19.6, 18)
            ..lineTo(4.4, 18)
            ..close(),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(10.2, 20.6)
            ..arcToPoint(
              const Offset(13.8, 20.6),
              radius: const Radius.circular(1.9),
              clockwise: false,
            ),
          line,
        );
      case PmartLineIcons.grid:
        for (final o in const [
          Offset(4, 4),
          Offset(13.2, 4),
          Offset(4, 13.2),
          Offset(13.2, 13.2),
        ]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              o & const Size(6.8, 6.8),
              const Radius.circular(1.4),
            ),
            line,
          );
        }
      case PmartLineIcons.user:
        canvas.drawCircle(const Offset(12, 12), 8.6, line);
        canvas.drawCircle(const Offset(12, 10), 2.7, line);
        canvas.drawPath(
          Path()
            ..moveTo(6.9, 18.6)
            ..arcToPoint(
              const Offset(17.1, 18.6),
              radius: const Radius.circular(5.6),
            ),
          line,
        );
      case PmartLineIcons.chevronDown:
        canvas.drawPath(
          Path()
            ..moveTo(6.5, 9.5)
            ..lineTo(12, 15)
            ..lineTo(17.5, 9.5),
          line,
        );
      case PmartLineIcons.chevronUp:
        canvas.drawPath(
          Path()
            ..moveTo(6.5, 14.5)
            ..lineTo(12, 9)
            ..lineTo(17.5, 14.5),
          line,
        );
      case PmartLineIcons.chevronRight:
        canvas.drawPath(
          Path()
            ..moveTo(9.5, 6.5)
            ..lineTo(15, 12)
            ..lineTo(9.5, 17.5),
          line,
        );
      case PmartLineIcons.back:
        canvas.drawPath(
          Path()
            ..moveTo(11, 5)
            ..lineTo(4, 12)
            ..lineTo(11, 19)
            ..moveTo(4.4, 12)
            ..lineTo(20, 12),
          line,
        );
      case PmartLineIcons.heart:
      case PmartLineIcons.heartFilled:
        final heart = Path()
          ..moveTo(12, 20)
          ..cubicTo(5.2, 15.4, 3, 12.2, 3, 8.9)
          ..cubicTo(3, 6.2, 5.1, 4.2, 7.6, 4.2)
          ..cubicTo(9.4, 4.2, 11, 5.1, 12, 6.6)
          ..cubicTo(13, 5.1, 14.6, 4.2, 16.4, 4.2)
          ..cubicTo(18.9, 4.2, 21, 6.2, 21, 8.9)
          ..cubicTo(21, 12.2, 18.8, 15.4, 12, 20)
          ..close();
        if (icon == PmartLineIcons.heartFilled) canvas.drawPath(heart, fill);
        canvas.drawPath(heart, line);
      case PmartLineIcons.plus:
        canvas.drawLine(const Offset(12, 5), const Offset(12, 19), line);
        canvas.drawLine(const Offset(5, 12), const Offset(19, 12), line);
      case PmartLineIcons.minus:
        canvas.drawLine(const Offset(5, 12), const Offset(19, 12), line);
      case PmartLineIcons.camera:
      case PmartLineIcons.cameraFilled:
        final body = Path()
          ..moveTo(3.4, 8.6)
          ..arcToPoint(const Offset(5.4, 6.6), radius: const Radius.circular(2))
          ..lineTo(8, 6.6)
          ..lineTo(9.6, 4.4)
          ..lineTo(14.4, 4.4)
          ..lineTo(16, 6.6)
          ..lineTo(18.6, 6.6)
          ..arcToPoint(
            const Offset(20.6, 8.6),
            radius: const Radius.circular(2),
          )
          ..lineTo(20.6, 17.6)
          ..arcToPoint(
            const Offset(18.6, 19.6),
            radius: const Radius.circular(2),
          )
          ..lineTo(5.4, 19.6)
          ..arcToPoint(
            const Offset(3.4, 17.6),
            radius: const Radius.circular(2),
          )
          ..close();
        const lens = Offset(12, 12.8);
        if (icon == PmartLineIcons.cameraFilled) {
          // 렌즈 자리는 뚫는다(바탕색이 보인다).
          canvas.drawPath(
            Path.combine(
              PathOperation.difference,
              body,
              Path()..addOval(Rect.fromCircle(center: lens, radius: 3.4)),
            ),
            fill,
          );
        } else {
          canvas.drawPath(body, line);
          canvas.drawCircle(lens, 3.6, line);
        }
      case PmartLineIcons.locate:
        canvas.drawCircle(const Offset(12, 12), 8, line);
        canvas.drawLine(const Offset(12, 2.6), const Offset(12, 7), line);
        canvas.drawLine(const Offset(12, 17), const Offset(12, 21.4), line);
        canvas.drawLine(const Offset(2.6, 12), const Offset(7, 12), line);
        canvas.drawLine(const Offset(17, 12), const Offset(21.4, 12), line);
      case PmartLineIcons.scooter:
        // 바퀴 둘
        canvas.drawCircle(const Offset(5.8, 17.6), 2.4, line);
        canvas.drawCircle(const Offset(18.4, 17.6), 2.4, line);
        // 발판·앞 기둥·손잡이
        canvas.drawPath(
          Path()
            ..moveTo(8.2, 17.6)
            ..lineTo(13.6, 17.6)
            ..quadraticBezierTo(15.4, 17.6, 15.8, 15.2)
            ..lineTo(17.2, 7.6)
            ..moveTo(15.6, 7.2)
            ..lineTo(19.2, 7.2)
            ..moveTo(17.2, 7.6)
            ..lineTo(18.4, 15.2),
          line,
        );
        // 안장과 뒷몸통
        canvas.drawPath(
          Path()
            ..moveTo(4.2, 12.6)
            ..lineTo(10.6, 12.6)
            ..lineTo(12.4, 17.6),
          line,
        );
        // 짐 상자(안장 위 작게)
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4.6, 7.4, 4.8, 3.8),
            const Radius.circular(0.8),
          ),
          line,
        );
      case PmartLineIcons.headset:
        canvas.drawPath(
          Path()
            ..moveTo(4.4, 14)
            ..lineTo(4.4, 12)
            ..arcToPoint(
              const Offset(19.6, 12),
              radius: const Radius.circular(7.6),
            )
            ..lineTo(19.6, 14),
          line,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(3.4, 13, 3.6, 5.6),
            const Radius.circular(1.4),
          ),
          line,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(17, 13, 3.6, 5.6),
            const Radius.circular(1.4),
          ),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(18.8, 18.6)
            ..quadraticBezierTo(18.8, 20.8, 14, 20.8),
          line,
        );
      case PmartLineIcons.close:
        canvas.drawLine(const Offset(6, 6), const Offset(18, 18), line);
        canvas.drawLine(const Offset(18, 6), const Offset(6, 18), line);
      case PmartLineIcons.check:
        canvas.drawPath(
          Path()
            ..moveTo(5, 12.5)
            ..lineTo(10, 17.5)
            ..lineTo(19, 7),
          line,
        );
      case PmartLineIcons.checkCircle:
        canvas.drawCircle(const Offset(12, 12), 9, line);
        canvas.drawPath(
          Path()
            ..moveTo(7.8, 12.3)
            ..lineTo(10.8, 15.2)
            ..lineTo(16.4, 9.2),
          line,
        );
      case PmartLineIcons.pin:
        canvas.drawPath(
          Path()
            ..moveTo(12, 21)
            ..cubicTo(12, 21, 5, 14.6, 5, 9.8)
            ..arcToPoint(
              const Offset(19, 9.8),
              radius: const Radius.circular(7),
            )
            ..cubicTo(19, 14.6, 12, 21, 12, 21)
            ..close(),
          line,
        );
        canvas.drawCircle(const Offset(12, 9.8), 2.4, line);
      case PmartLineIcons.settings:
        canvas.drawCircle(const Offset(12, 12), 3, line);
        for (var i = 0; i < 8; i++) {
          final a = i * 3.14159265 / 4;
          final c = Offset(12 + 7.2 * _cos(a), 12 + 7.2 * _sin(a));
          final d = Offset(12 + 9.2 * _cos(a), 12 + 9.2 * _sin(a));
          canvas.drawLine(c, d, line);
        }
        canvas.drawCircle(const Offset(12, 12), 6.8, line);
      case PmartLineIcons.info:
        canvas.drawCircle(const Offset(12, 12), 9, line);
        canvas.drawLine(const Offset(12, 11), const Offset(12, 16.6), line);
        canvas.drawCircle(const Offset(12, 7.8), 1.1, fill);
      case PmartLineIcons.alert:
        canvas.drawCircle(const Offset(12, 12), 9, line);
        canvas.drawLine(const Offset(12, 7.2), const Offset(12, 13), line);
        canvas.drawCircle(const Offset(12, 16.4), 1.1, fill);
      case PmartLineIcons.expand:
        canvas.drawLine(const Offset(6, 18), const Offset(18, 6), line);
        canvas.drawPath(
          Path()
            ..moveTo(12.5, 6)
            ..lineTo(18, 6)
            ..lineTo(18, 11.5),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(6, 12.5)
            ..lineTo(6, 18)
            ..lineTo(11.5, 18),
          line,
        );
      case PmartLineIcons.questionBubble:
        // 원 모양 말풍선(왼쪽 아래 꼬리) + 가운데 ?. 왼쪽 아래 149°에서 시계 방향으로 109°까지 돌고 꼬리 끝을 거쳐 닫는다.
        canvas.drawPath(
          Path()
            ..addArc(
              Rect.fromCircle(center: const Offset(12, 12), radius: 8.6),
              2.6,
              2 * math.pi - 0.7,
            )
            ..lineTo(4.2, 20.6)
            ..close(),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(9.6, 9.8)
            ..cubicTo(9.6, 8.2, 10.7, 7.4, 12, 7.4)
            ..cubicTo(13.4, 7.4, 14.4, 8.3, 14.4, 9.6)
            ..cubicTo(14.4, 11.2, 12, 11.4, 12, 13.2),
          line,
        );
        canvas.drawCircle(const Offset(12, 16.2), 1.05, fill);
      case PmartLineIcons.chatBubble:
        // questionBubble 과 같은 말풍선 + 가운데 점 세 개.
        canvas.drawPath(
          Path()
            ..addArc(
              Rect.fromCircle(center: const Offset(12, 12), radius: 8.6),
              2.6,
              2 * math.pi - 0.7,
            )
            ..lineTo(4.2, 20.6)
            ..close(),
          line,
        );
        for (final x in const [8.4, 12.0, 15.6]) {
          canvas.drawCircle(Offset(x, 12), 1.1, fill);
        }
      case PmartLineIcons.moreVertical:
        for (final y in const [5.5, 12.0, 18.5]) {
          canvas.drawCircle(Offset(12, y), 1.7, fill);
        }
      case PmartLineIcons.trash:
        canvas.drawLine(const Offset(4.5, 6.6), const Offset(19.5, 6.6), line);
        canvas.drawPath(
          Path()
            ..moveTo(9.4, 6.6)
            ..lineTo(9.4, 4.4)
            ..lineTo(14.6, 4.4)
            ..lineTo(14.6, 6.6),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(6.4, 6.6)
            ..lineTo(7.4, 19.6)
            ..lineTo(16.6, 19.6)
            ..lineTo(17.6, 6.6),
          line,
        );
      case PmartLineIcons.image:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4, 5, 16, 14),
            const Radius.circular(2),
          ),
          line,
        );
        canvas.drawCircle(const Offset(9, 10), 1.6, line);
        canvas.drawPath(
          Path()
            ..moveTo(5, 17)
            ..lineTo(9.5, 12.5)
            ..lineTo(12.5, 15.5)
            ..lineTo(15, 13)
            ..lineTo(19, 17),
          line,
        );
      case PmartLineIcons.percent:
        canvas.drawLine(const Offset(18, 6), const Offset(6, 18), line);
        canvas.drawCircle(const Offset(7.6, 7.6), 2.4, line);
        canvas.drawCircle(const Offset(16.4, 16.4), 2.4, line);
      case PmartLineIcons.download:
        canvas.drawLine(const Offset(12, 4.5), const Offset(12, 15), line);
        canvas.drawPath(
          Path()
            ..moveTo(7.5, 10.8)
            ..lineTo(12, 15.3)
            ..lineTo(16.5, 10.8),
          line,
        );
        canvas.drawLine(
          const Offset(5.5, 19.2),
          const Offset(18.5, 19.2),
          line,
        );
      case PmartLineIcons.ticket:
        canvas.drawPath(
          Path()
            ..moveTo(3.5, 6.5)
            ..lineTo(20.5, 6.5)
            ..lineTo(20.5, 10)
            ..arcToPoint(
              const Offset(20.5, 14),
              radius: const Radius.circular(2),
              clockwise: false,
            )
            ..lineTo(20.5, 17.5)
            ..lineTo(3.5, 17.5)
            ..lineTo(3.5, 14)
            ..arcToPoint(
              const Offset(3.5, 10),
              radius: const Radius.circular(2),
              clockwise: false,
            )
            ..close(),
          line,
        );
        for (final y in [8.6, 11.2, 13.8]) {
          canvas.drawLine(Offset(14.5, y), Offset(14.5, y + 1.4), line);
        }
      case PmartLineIcons.calendar:
        canvas.drawRRect(
          RRect.fromLTRBR(4, 5.5, 20, 20, const Radius.circular(2.4)),
          line,
        );
        canvas.drawLine(const Offset(4, 10), const Offset(20, 10), line);
        canvas.drawLine(const Offset(8.5, 3.5), const Offset(8.5, 7), line);
        canvas.drawLine(const Offset(15.5, 3.5), const Offset(15.5, 7), line);
        canvas.drawCircle(const Offset(9, 14.5), 1.1, fill);
        canvas.drawCircle(const Offset(15, 14.5), 1.1, fill);
      case PmartLineIcons.tag:
        canvas.drawPath(
          Path()
            ..moveTo(12.6, 3.8)
            ..lineTo(20.2, 3.8)
            ..lineTo(20.2, 11.4)
            ..lineTo(11.4, 20.2)
            ..lineTo(3.8, 12.6)
            ..close(),
          line,
        );
        canvas.drawCircle(const Offset(16.2, 7.8), 1.4, line);
      case PmartLineIcons.trophy:
        canvas.drawPath(
          Path()
            ..moveTo(7, 4.5)
            ..lineTo(17, 4.5)
            ..lineTo(17, 9.5)
            ..arcToPoint(const Offset(7, 9.5), radius: const Radius.circular(5))
            ..close(),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(7, 6.5)
            ..lineTo(4.4, 6.5)
            ..arcToPoint(
              const Offset(7.6, 11.8),
              radius: const Radius.circular(3),
              clockwise: false,
            ),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(17, 6.5)
            ..lineTo(19.6, 6.5)
            ..arcToPoint(
              const Offset(16.4, 11.8),
              radius: const Radius.circular(3),
            ),
          line,
        );
        canvas.drawLine(const Offset(12, 14.5), const Offset(12, 17.5), line);
        canvas.drawLine(
          const Offset(8.5, 19.5),
          const Offset(15.5, 19.5),
          line,
        );
        canvas.drawLine(
          const Offset(9.5, 17.5),
          const Offset(14.5, 17.5),
          line,
        );
      case PmartLineIcons.sparkle:
        Path star(Offset c, double r) => Path()
          ..moveTo(c.dx, c.dy - r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r)
          ..close();
        canvas.drawPath(star(const Offset(10, 13), 7), line);
        canvas.drawPath(star(const Offset(18, 5.6), 2.8), line);
      case PmartLineIcons.returnBox:
        // 왼쪽(9시)에서 시작해 시계 방향으로 거의 한 바퀴 도는 원 + 시작점의 아래로 향한 화살촉, 가운데 작은 상자.
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(12.5, 12), radius: 8),
          math.pi + 0.35,
          2 * math.pi - 0.9,
          false,
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(2.4, 8.6)
            ..lineTo(4.8, 11.6)
            ..lineTo(7.6, 9.2),
          line,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(9, 9.6, 7, 5),
            const Radius.circular(1),
          ),
          line,
        );
      case PmartLineIcons.swap:
        canvas.drawLine(const Offset(4, 8), const Offset(19, 8), line);
        canvas.drawPath(
          Path()
            ..moveTo(15.5, 4.5)
            ..lineTo(19, 8)
            ..lineTo(15.5, 11.5),
          line,
        );
        canvas.drawLine(const Offset(20, 16), const Offset(5, 16), line);
        canvas.drawPath(
          Path()
            ..moveTo(8.5, 12.5)
            ..lineTo(5, 16)
            ..lineTo(8.5, 19.5),
          line,
        );
      case PmartLineIcons.undo:
        canvas.drawPath(
          Path()
            ..moveTo(9, 7)
            ..lineTo(5, 11)
            ..lineTo(9, 15),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(5, 11)
            ..lineTo(14, 11)
            ..arcToPoint(const Offset(14, 21), radius: const Radius.circular(5))
            ..lineTo(12, 21),
          line,
        );
      case PmartLineIcons.refresh:
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(12, 12), radius: 7.4),
          -1.2,
          5.2,
          false,
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(15.4, 3.6)
            ..lineTo(15.6, 6.2)
            ..lineTo(13, 6.6),
          line,
        );
      case PmartLineIcons.sort:
        canvas.drawPath(
          Path()
            ..moveTo(8, 19)
            ..lineTo(8, 5)
            ..moveTo(4.6, 8.4)
            ..lineTo(8, 5)
            ..lineTo(11.4, 8.4),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(16, 5)
            ..lineTo(16, 19)
            ..moveTo(12.6, 15.6)
            ..lineTo(16, 19)
            ..lineTo(19.4, 15.6),
          line,
        );
      case PmartLineIcons.filter:
        canvas.drawLine(const Offset(4, 7), const Offset(20, 7), line);
        canvas.drawLine(const Offset(4, 17), const Offset(20, 17), line);
        canvas.drawCircle(const Offset(9, 7), 2.2, line);
        canvas.drawCircle(const Offset(15, 17), 2.2, line);
      case PmartLineIcons.box:
        canvas.drawPath(
          Path()
            ..moveTo(12, 2.8)
            ..lineTo(20.2, 7.4)
            ..lineTo(20.2, 16.6)
            ..lineTo(12, 21.2)
            ..lineTo(3.8, 16.6)
            ..lineTo(3.8, 7.4)
            ..close()
            ..moveTo(3.8, 7.4)
            ..lineTo(12, 12)
            ..lineTo(20.2, 7.4)
            ..moveTo(12, 12)
            ..lineTo(12, 21.2)
            ..moveTo(7.9, 5.1)
            ..lineTo(16.1, 9.7),
          line,
        );
      case PmartLineIcons.receipt:
        canvas.drawPath(
          Path()
            ..moveTo(6, 3.6)
            ..lineTo(18, 3.6)
            ..lineTo(18, 20.4)
            ..lineTo(15.6, 18.8)
            ..lineTo(13.2, 20.4)
            ..lineTo(10.8, 18.8)
            ..lineTo(8.4, 20.4)
            ..lineTo(6, 18.8)
            ..close(),
          line,
        );
        canvas.drawLine(const Offset(9, 8.6), const Offset(15, 8.6), line);
        canvas.drawLine(const Offset(9, 12.4), const Offset(15, 12.4), line);
      case PmartLineIcons.pencil:
        canvas.drawPath(
          Path()
            ..moveTo(4.6, 19.4)
            ..lineTo(5.4, 15.4)
            ..lineTo(15.8, 5)
            ..lineTo(19, 8.2)
            ..lineTo(8.6, 18.6)
            ..close(),
          line,
        );
        canvas.drawLine(
          const Offset(13.6, 7.2),
          const Offset(16.8, 10.4),
          line,
        );
      case PmartLineIcons.clearCircle:
        canvas.drawCircle(const Offset(12, 12), 9, fill);
        final white = Paint()
          ..color = const Color(0xFFFFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(
          const Offset(8.8, 8.8),
          const Offset(15.2, 15.2),
          white,
        );
        canvas.drawLine(
          const Offset(15.2, 8.8),
          const Offset(8.8, 15.2),
          white,
        );
      case PmartLineIcons.clock:
        canvas.drawCircle(const Offset(12, 12), 8.6, line);
        canvas.drawLine(const Offset(12, 7.4), const Offset(12, 12), line);
        canvas.drawLine(const Offset(12, 12), const Offset(15.2, 13.8), line);
    }
  }

  static double _cos(double a) => math.cos(a);
  static double _sin(double a) => math.sin(a);

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.icon != icon || old.color != color || old.strokeWidth != strokeWidth;
}
