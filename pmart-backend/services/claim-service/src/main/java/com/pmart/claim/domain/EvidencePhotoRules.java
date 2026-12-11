package com.pmart.claim.domain;

import java.time.Duration;
import java.util.Optional;

/**
 * 교환 증빙 사진 규칙(0.17.0 — case 문의 사진 {@code InquiryRules} 와 같은 값). JPEG·PNG·WEBP(파일 앞부분으로 판정), 장당
 * 10MB, 24시간 안에 클레임에 붙지 않으면 지운다. 프레임워크 없음.
 */
public final class EvidencePhotoRules {

  private EvidencePhotoRules() {}

  public static final int MAX_PHOTO_BYTES = 10 * 1024 * 1024;

  public static final Duration ORPHAN_PHOTO_TTL = Duration.ofHours(24);

  /** 파일 앞부분으로 형식 판정(이름·보낸 Content-Type 은 믿지 않는다). JPEG·PNG·WEBP 만. */
  public static Optional<String> photoType(byte[] b) {
    if (b.length >= 3 && (b[0] & 0xFF) == 0xFF && (b[1] & 0xFF) == 0xD8 && (b[2] & 0xFF) == 0xFF) {
      return Optional.of("image/jpeg");
    }
    if (b.length >= 8
        && (b[0] & 0xFF) == 0x89
        && b[1] == 'P'
        && b[2] == 'N'
        && b[3] == 'G'
        && b[4] == 0x0D
        && b[5] == 0x0A
        && b[6] == 0x1A
        && b[7] == 0x0A) {
      return Optional.of("image/png");
    }
    if (b.length >= 12
        && b[0] == 'R'
        && b[1] == 'I'
        && b[2] == 'F'
        && b[3] == 'F'
        && b[8] == 'W'
        && b[9] == 'E'
        && b[10] == 'B'
        && b[11] == 'P') {
      return Optional.of("image/webp");
    }
    return Optional.empty();
  }

  /** 사진 크기·형식 문제(없으면 빈 값 — 422 PHOTO_INVALID). */
  public static Optional<String> photoProblem(byte[] b) {
    if (b.length == 0) {
      return Optional.of("빈 파일입니다.");
    }
    if (b.length > MAX_PHOTO_BYTES) {
      return Optional.of("사진은 장당 10MB 까지입니다.");
    }
    if (photoType(b).isEmpty()) {
      return Optional.of("JPEG·PNG·WEBP 사진만 올릴 수 있습니다.");
    }
    return Optional.empty();
  }
}
