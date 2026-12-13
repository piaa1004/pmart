import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 화면 문구는 폰 폭(360)에서 한 줄 — 앱 글꼴 15·굵게로 재서 300 을 넘으면 두 줄로 내려간다.
/// 넘으면 글자 크기를 줄이지 말고 문장을 줄인다.
void main() {
  test('앱 문구는 모두 한 줄에 들어간다', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final font = File('assets/fonts/Pretendard-SemiBold.otf');
    await (FontLoader('OneLine')
          ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync()))))
        .load();
    final arb = jsonDecode(
      File('lib/l10n/app_ko.arb').readAsStringSync(),
    ) as Map<String, dynamic>;
    // 채워질 값의 보통 길이
    const samples = {
      'code': 'C-S2-04-1-10',
      'codes': 'C-S2-04-1-10',
      'dock': 'C-S2-04-1-10',
      'location': 'C-S2-04-1-10',
      'name': '그릭요거트',
    };
    final long = <String>[];
    for (final MapEntry(:key, :value) in arb.entries) {
      if (key.startsWith('@') || value is! String) continue;
      final text = value.replaceAllMapped(
        RegExp(r'\{(\w+)\}'),
        (m) => samples[m[1]] ?? '120',
      );
      final p = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(
            fontFamily: 'OneLine',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (p.width > 300) long.add('$key ${p.width.round()}: $value');
      p.dispose();
    }
    expect(long, isEmpty);
  });
}
