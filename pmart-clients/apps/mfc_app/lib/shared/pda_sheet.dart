import 'package:flutter/material.dart';

import '../l10n/gen/app_localizations.dart';
import 'pda_theme.dart';

/// 아래에서 올라오는 창 — 무엇을 고르거나 수량을 정하는 자리. 가운데 작은 대화 상자는 글자·단추가 작아 장갑 낀 손으로
/// 누르기 어려웠다. 화면 폭을 다 쓰고, 큰 제목 + 닫기(X), 그 아래 내용.
Future<T?> showPdaSheet<T>(
  BuildContext context, {
  required String title,
  String? detail,
  Key? sheetKey,
  required WidgetBuilder builder,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  builder: (context) => SafeArea(
    key: sheetKey,
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: PdaColors.ink,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('sheet-close'),
                tooltip: AppLocalizations.of(context).cancel,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 26),
              ),
            ],
          ),
          if (detail != null)
            Text(
              detail,
              style: const TextStyle(
                color: PdaColors.muted,
                fontSize: 15.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          const SizedBox(height: 16),
          builder(context),
        ],
      ),
    ),
  ),
);

/// 고르기 창의 한 줄.
@immutable
class PdaChoice<T> {
  const PdaChoice({
    required this.value,
    required this.label,
    this.note,
    this.icon,
    this.tileKey,
  });

  final T value;
  final String label;

  /// 이름 아래 회색 한 줄.
  final String? note;
  final IconData? icon;
  final Key? tileKey;
}

/// 하나 고르기 — 누르면 바로 그 값으로 닫힌다. 안 고르고 닫으면 null.
Future<T?> showPdaChoice<T>(
  BuildContext context, {
  required String title,
  String? detail,
  Key? sheetKey,
  required List<PdaChoice<T>> choices,
}) => showPdaSheet<T>(
  context,
  title: title,
  detail: detail,
  sheetKey: sheetKey,
  builder: (context) => Column(
    children: [
      for (final (i, c) in choices.indexed) ...[
        if (i > 0) const SizedBox(height: 10),
        Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: PdaColors.line, width: 1.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: c.tileKey,
            onTap: () => Navigator.of(context).pop(c.value),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    if (c.icon case final icon?) ...[
                      Icon(icon, size: 24, color: PdaColors.body),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.label,
                            style: const TextStyle(
                              color: PdaColors.ink,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (c.note case final n?)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                n,
                                style: const TextStyle(
                                  color: PdaColors.muted,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: PdaColors.muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ],
  ),
);
