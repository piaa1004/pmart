import 'package:flutter/material.dart';

import '../../../l10n/gen/app_localizations.dart';
import 'reviews_controller.dart' show ReviewPhotoSource;

/// 사진을 어디서 가져올지 묻는 시트(카메라 · 사진첩) — 리뷰·문의·반품·교환이 같이 쓴다. 닫으면 null.
Future<ReviewPhotoSource?> showPhotoSourceSheet(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showModalBottomSheet<ReviewPhotoSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('review-photo-camera'),
            title: Text(l10n.reviewPhotoFromCamera),
            onTap: () => Navigator.pop(context, ReviewPhotoSource.camera),
          ),
          ListTile(
            key: const ValueKey('review-photo-gallery'),
            title: Text(l10n.reviewPhotoFromGallery),
            onTap: () => Navigator.pop(context, ReviewPhotoSource.gallery),
          ),
        ],
      ),
    ),
  );
}
