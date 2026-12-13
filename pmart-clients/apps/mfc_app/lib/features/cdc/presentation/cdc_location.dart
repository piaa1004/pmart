import 'package:flutter/material.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/pda_theme.dart';

/// DC 위치 코드를 조각으로 나눈 것 — 백엔드 `docs/simulator/cdc/chilgok-dc.md`
/// CDC-3 `{센터}-{구역}-{층}-{통로}-{베이}-{단}-{슬롯}`(예 `CDC01-C-5-02-24-3-1`),
/// CDC-4 구역 글자 — **R-22(2026-11-26)**: A~F 상온(E·F 생활용품)·G 냉장·H 냉동, R-25 층 5F G·H, 6F A~D, 7F E·F.
/// CDC-5 통로 90 층 도크·91 출고대기·92 승강기 문, CDC-7 통로 61~89 피킹 선반(C-6·F-7 의 61~62 는 오토스토어 — 단 1~16), 93 바닥 레인.
/// 온도대는 표시용 추정이다 — 백엔드 인수인계는 판정에 cdc-location 조회(온도대·유형)를 쓰라고 한다(이 카드는 판정하지 않는다).
/// 조각은 표시용이고 판정은 서버가 한다. 형식이 아니면 null(코드 그대로 보인다).
@immutable
class CdcLocationCode {
  const CdcLocationCode({
    required this.center,
    required this.zone,
    required this.floor,
    required this.aisle,
    required this.bay,
    required this.level,
    required this.slot,
  });

  final String center;

  /// 구역 글자(온도대를 함께 뜻함)
  final String zone;

  /// 층(`5`·`6`·`7`)
  final String floor;
  final String aisle;
  final String bay;
  final String level;
  final String slot;

  static final _re = RegExp(
    r'^([A-Z]+[0-9]+)-([A-H])-([0-9]{1,2})-([0-9]{2})-([0-9]{2})-([0-9]{1,2})-([0-9])$',
  );

  static CdcLocationCode? parse(String code) {
    final m = _re.firstMatch(code.trim().toUpperCase());
    if (m == null) return null;
    return CdcLocationCode(
      center: m[1]!,
      zone: m[2]!,
      floor: m[3]!,
      aisle: m[4]!,
      bay: m[5]!,
      level: m[6]!,
      slot: m[7]!,
    );
  }

  int get _aisleNo => int.parse(aisle);

  /// 통로 90~92 — 랙이 아닌 자리(단 0·슬롯 1 로 채움)
  bool get isSpot => _aisleNo >= 90 && _aisleNo <= 92;
  bool get isShelf => _aisleNo >= 61 && _aisleNo <= 89 && !isAutoStore;

  /// 오토스토어(R-25 — 6층 C·7층 F 통로 61~62)
  bool get isAutoStore =>
      ((zone == 'C' && floor == '6') || (zone == 'F' && floor == '7')) &&
      (_aisleNo == 61 || _aisleNo == 62);

  /// 바닥 레인(통로 93, 냉장 야채)
  bool get isLane => _aisleNo == 93;

  /// MFC 온도대 칩 색 글자(A 상온·C 냉장·F 냉동)로 — 색만 같은 것을 쓴다.
  String get tempLetter => switch (zone) {
    'H' => 'F',
    'G' => 'C',
    _ => 'A',
  };
}

String _tempText(AppLocalizations l10n, String zone) => switch (zone) {
  'H' => l10n.zoneFrozen,
  'G' => l10n.zoneChilled,
  _ => l10n.zoneAmbient,
};

String _kindText(AppLocalizations l10n, CdcLocationCode c) =>
    switch (int.parse(c.aisle)) {
      90 => l10n.cdcLocDock,
      91 => l10n.cdcLocStaging,
      92 => l10n.cdcLocLift,
      93 => l10n.cdcLocLane,
      _ when c.isAutoStore => l10n.cdcLocAutoStore,
      >= 61 => l10n.cdcLocShelf,
      _ => l10n.cdcLocRack,
    };

/// DC 위치 안내 — MFC [LocationGuide] 와 같은 배치(큰 제목 → 카드), 카드만 DC 코드에 맞춘다.
class CdcLocationGuide extends StatelessWidget {
  const CdcLocationGuide({
    super.key,
    required this.code,
    this.codeKey,
    this.title,
    this.detail,
  });

  final String code;
  final Key? codeKey;
  final String? title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // 작은 회색 "상품 1 / 2" → 큰 제목 → 위치 카드(2026-12-10 기준 화면 — 그림 배지 없이)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (detail case final d?)
          Text(
            d,
            style: const TextStyle(
              color: PdaColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 14),
          child: Text(
            title ?? l10n.locGoTo,
            style: const TextStyle(
              color: PdaColors.ink,
              fontSize: 25,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              height: 1.25,
            ),
          ),
        ),
        CdcLocationCard(code: code, codeKey: codeKey),
      ],
    );
  }
}

/// DC 위치 카드 — 위에 온도대·구역·자리 종류 칩과 코드 원문, 아래 큰 조각:
/// 랙·선반은 층·통로·베이·단·칸, 접안·출고대기·승강기 문은 층·자리 번호.
class CdcLocationCard extends StatelessWidget {
  const CdcLocationCard({super.key, required this.code, this.codeKey});

  final String code;
  final Key? codeKey;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = CdcLocationCode.parse(code);
    final floor = c?.floor;
    final tiles = c == null
        ? [(code, null)]
        : c.isSpot
        ? [(floor!, l10n.cdcLocFloor), (c.bay, l10n.cdcLocSpot)]
        : [
            (floor!, l10n.cdcLocFloor),
            (c.aisle, l10n.cdcLocAisle),
            (c.bay, l10n.cdcLocBay),
            (c.level, l10n.locLevel),
            (c.slot, l10n.locSlot),
          ];
    // 흰 카드: 칩 줄 → 칸이 이어진 큰 상자(옅은 보라, 칸 사이 세로 선) → 코드 원문(2026-12-10 기준 화면)
    return Container(
      key: const ValueKey('cdc-location-card'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: PdaColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (c != null) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _Chip(text: _tempText(l10n, c.zone)),
                _Chip(text: l10n.cdcLocZone(c.zone)),
                _Chip(text: _kindText(l10n, c)),
              ],
            ),
            const SizedBox(height: 14),
          ],
          ExcludeSemantics(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 15),
              decoration: BoxDecoration(
                color: PdaColors.softer,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: PdaColors.lilac, width: 1.5),
              ),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    for (final (i, (value, label)) in tiles.indexed) ...[
                      if (i > 0)
                        const VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: Color(0xFFDCD6F5),
                        ),
                      Expanded(
                        child: Column(
                          key: ValueKey('cdc-loc-tile-$i'),
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                child: Text(
                                  value,
                                  style: const TextStyle(
                                    color: PdaColors.primary,
                                    fontSize: 31,
                                    height: 1.15,
                                    fontWeight: FontWeight.w800,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (label != null)
                              Text(
                                label,
                                style: const TextStyle(
                                  color: PdaColors.muted,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            code,
            key: codeKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: PdaColors.muted,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(
      color: PdaColors.lilac,
      borderRadius: BorderRadius.circular(9),
    ),
    child: Text(
      text,
      style: const TextStyle(
        color: PdaColors.tagInk,
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}
