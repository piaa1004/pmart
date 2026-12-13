package com.pmart.mfc.quality.domain;

import java.util.List;
import org.jspecify.annotations.Nullable;

/** 회수품 검수 규칙(2026-12-13 — 다시 검수·클레임 없는 회수품·LOT 모르는 폐기 줄). 프레임워크 없음. */
public final class ReturnInspectionRules {

  private ReturnInspectionRules() {}

  /** 폐기 줄의 LOT·위치를 반입 기록에서 찾지 못함(422) — 재고 폐기는 LOT·위치로만 한다. */
  public static final String LOT_NOT_IN_RECEIPT = "LOT_NOT_IN_RECEIPT";

  /** 재고가 거절한 검수 — 이것만 있는 반입은 다시 검수한다. */
  public static final String REJECTED = "REJECTED";

  /** 검수 줄 중 LOT 확인에 필요한 칸(판정·정해진 LOT·위치). */
  public record LineRef(
      String sku, String verdict, @Nullable String lotId, @Nullable String locationCode) {}

  /** 빈 문자열·공백은 없음(null)으로. */
  public static @Nullable String blankToNull(@Nullable String s) {
    return s == null || s.isBlank() ? null : s;
  }

  /**
   * 검수 요청의 claimId 가 반입과 다른가. 요청이 claimId 를 빼거나 빈 값이면 비교하지 않는다(오배송 회수·전달 실패 반납은 클레임이 없다 — 검수의
   * claimId 는 반입에서). 반입 쪽 빈 값도 없음으로 본다.
   */
  public static boolean claimMismatch(@Nullable String requested, @Nullable String received) {
    String want = blankToNull(requested);
    return want != null && !want.equals(blankToNull(received));
  }

  /**
   * 이 반입에 새 검수를 받나 — 검수가 없거나 모두 재고가 거절(REJECTED)한 것일 때만. 끝나지 않았거나(SUBMITTED·UNKNOWN_RESULT) 반영된
   * (APPLIED) 검수가 있으면 이미 검수한 회수품이다.
   */
  public static boolean acceptsNewInspection(List<String> existingStatuses) {
    return existingStatuses.stream().allMatch(REJECTED::equals);
  }

  /** 폐기(DISPOSE) 줄 중 LOT 이나 위치를 모르는 첫 줄의 SKU, 없으면 null. 재판매 줄은 보지 않는다(재고가 판정). */
  public static @Nullable String disposeLineWithoutLot(List<LineRef> lines) {
    for (LineRef l : lines) {
      if ("DISPOSE".equals(l.verdict())
          && (blankToNull(l.lotId()) == null || blankToNull(l.locationCode()) == null)) {
        return l.sku();
      }
    }
    return null;
  }
}
