package com.pmart.claim.domain;

import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.jspecify.annotations.Nullable;

/**
 * 교환 규칙 — ADR-0087(2026-11-25 사용자 결정, 계약 0.17.0 2026-12-11). 프레임워크 없음.
 *
 * <ul>
 *   <li>고객 앱(채널 CUSTOMER_APP)·고객센터(CS_AGENT·OPERATOR_ADMIN) 모두 접수. 같은 SKU·같은 수량만(재발송 흐름 — 결정 2).
 *   <li>교환 가능 수량 = 전달 완료 수량 − 이 주문의 진행·완료 반품·교환 수량(결정 8). 1+1·2+1 줄은 반품과 같은 묶음 단위.
 *   <li>모두 상온이면 바로 진행, 냉장·냉동·온도대 모름이 하나라도 있으면 상담원 승인 대기(결정 3).
 *   <li>고객 사유(변심·주문 실수)는 교환비 = 반품 회수비 9,000원(결정 4), 그 밖은 회사 잘못 — 상세 이유·사진 1~3장 필수(결정 8).
 *   <li>"일부 안 왔어요"(MISSING_ITEM)는 교환 사유가 아니다(결정 7 — 오배송·누락 문의로).
 * </ul>
 */
public final class ExchangeRules {

  private ExchangeRules() {}

  public static final String EXCHANGE = "EXCHANGE";

  /** 상담원 승인 대기(냉장·냉동 — 결정 3). */
  public static final String UNDER_REVIEW = "UNDER_REVIEW";

  public static final String REJECTED = "REJECTED";

  public static final String AMBIENT = "AMBIENT";

  /** 교환비가 드는 고객 사유(결정 4). */
  public static final Set<String> CUSTOMER_REASONS = Set.of("CHANGE_OF_MIND", "ADDRESS_ERROR");

  /** 회사 잘못 사유 — 교환비 없음, 상세 이유·사진 필수. */
  public static final Set<String> COMPANY_REASONS =
      Set.of("DEFECT", "WRONG_ITEM", "NOT_AS_ADVERTISED", "DAMAGED_IN_DELIVERY", "OTHER");

  /** 사진 장수(계약 evidenceRefs 1~3). */
  public static final int MAX_PHOTOS = 3;

  /** 회수·재배달 요청사항 글자 수(결정 6). */
  public static final int MAX_NOTE = 50;

  /** 결제창 표시용 주문명(교환비). */
  public static final String FEE_ORDER_NAME = "교환비";

  // 재발송 진행(Claim.reshipment.state)
  public static final String RESHIP_APPROVED = "APPROVED";
  public static final String RESHIP_FULFILLMENT_CREATED = "FULFILLMENT_CREATED";
  public static final String RESHIP_OUT_OF_STOCK = "OUT_OF_STOCK";

  // 재발송 결과(orchestration exchange-results)
  public static final String SHIPPED = "SHIPPED";
  public static final String PARTIALLY_CANCELLED = "PARTIALLY_CANCELLED";
  public static final String CANCELLED = "CANCELLED";

  // ClaimClosed outcome(교환)
  public static final String OUTCOME_SHIPPED = "EXCHANGE_SHIPPED";
  public static final String OUTCOME_PARTIALLY_CANCELLED = "EXCHANGE_PARTIALLY_CANCELLED";
  public static final String OUTCOME_OUT_OF_STOCK = "EXCHANGE_OUT_OF_STOCK";
  public static final String OUTCOME_REJECTED = "EXCHANGE_REJECTED";
  public static final String OUTCOME_FEE_UNPAID = "EXCHANGE_FEE_UNPAID";

  /** 진행 중인 교환 상태(같은 주문에 하나 — DUPLICATE_CLAIM). */
  public static final Set<String> ACTIVE_STATES =
      Set.of(ReturnRules.FEE_PENDING, UNDER_REVIEW, ReturnRules.IN_PROGRESS);

  /** 교환비(원) — 고객 사유면 반품 회수비와 같은 값, 아니면 0. */
  public static long fee(String reason) {
    return CUSTOMER_REASONS.contains(reason) ? ReturnRules.RECOVERY_FEE : 0;
  }

  /** 교환 사유가 아니면 사람이 읽을 이유(400), 맞으면 null. */
  public static @Nullable String reasonRejection(String reason) {
    if ("MISSING_ITEM".equals(reason)) {
      return "일부 안 온 상품은 교환할 실물이 없습니다 — 오배송·누락 문의로 접수해 주세요(ADR-0087 결정 7).";
    }
    if (!CUSTOMER_REASONS.contains(reason) && !COMPANY_REASONS.contains(reason)) {
      return "교환 사유가 아닙니다: " + reason;
    }
    return null;
  }

  /**
   * 증빙 검사(회사 잘못 사유만 필수 — 결정 8). 고객 사유도 사진을 보낼 수 있지만 3장까지. 어긋나면 {@link ClaimRules.Rejection}
   * EVIDENCE_REQUIRED.
   */
  public static void checkEvidence(
      String reason, @Nullable String reasonDetail, List<String> evidenceRefs) {
    if (evidenceRefs.size() > MAX_PHOTOS) {
      throw new ClaimRules.Rejection("EVIDENCE_REQUIRED", "사진은 " + MAX_PHOTOS + "장까지입니다.");
    }
    if (evidenceRefs.stream().anyMatch(r -> r == null || r.isBlank())
        || new HashSet<>(evidenceRefs).size() != evidenceRefs.size()) {
      throw new ClaimRules.Rejection("EVIDENCE_REQUIRED", "빈 사진 ID 나 같은 사진이 두 번 있습니다.");
    }
    if (CUSTOMER_REASONS.contains(reason)) {
      return;
    }
    if (reasonDetail == null || reasonDetail.isBlank()) {
      throw new ClaimRules.Rejection(
          "EVIDENCE_REQUIRED", "상품·배달 문제 교환은 상세 이유(reasonDetail)가 필요합니다.");
    }
    if (evidenceRefs.isEmpty()) {
      throw new ClaimRules.Rejection(
          "EVIDENCE_REQUIRED", "상품·배달 문제 교환은 사진(evidenceRefs) 1~" + MAX_PHOTOS + "장이 필요합니다.");
    }
  }

  /** 상담원 승인이 필요한가(결정 3) — 상온(AMBIENT)이 아니거나 온도대를 모르는 품목이 하나라도 있으면. */
  public static boolean approvalRequired(Collection<@Nullable String> storageTypes) {
    return storageTypes.isEmpty() || storageTypes.stream().anyMatch(t -> !AMBIENT.equals(t));
  }

  public static boolean approvalRequired(@Nullable String storageType) {
    return !AMBIENT.equals(storageType);
  }

  /** 재발송 사가 멱등 키(사건 newShipmentRef). */
  public static String reshipmentRef(String claimId) {
    return "EX-" + claimId;
  }

  /** 교환비 결제 주문 참조 — 원주문 결제·반품 회수비(RTF-)와 따로. */
  public static String feeChargeRef(String claimId) {
    return "EXF-" + claimId;
  }

  /** 요청 행(같은 SKU — exchangeSku 는 비거나 그 줄 SKU). */
  public record Requested(String orderLineId, int qty, @Nullable String exchangeSku) {}

  /**
   * 행별 교환 가능 수량 심사(결정 8). 통과하면 아무것도 돌려주지 않고, 아니면 {@link ClaimRules.Rejection} — NOT_HANDED_OVER(전달
   * 완료 수량 없음)·QUANTITY_EXCEEDS_AVAILABLE·RETURN_BUNDLE_REQUIRED·SAME_SKU_ONLY(다른 SKU).
   *
   * @param occupied 이 주문의 진행·완료 반품·교환 수량(행별)
   */
  public static void checkExchangeable(
      List<ReturnRules.OrderLine> lines, List<Requested> requested, Map<String, Integer> occupied) {
    Map<String, ReturnRules.OrderLine> byId = new HashMap<>();
    int delivered = 0;
    for (ReturnRules.OrderLine l : lines) {
      byId.put(l.orderLineId(), l);
      delivered += l.deliveredQty();
    }
    if (delivered == 0) {
      throw new ClaimRules.Rejection("NOT_HANDED_OVER", "받으신 상품이 없습니다 — 교환은 전달 완료 뒤에만 신청할 수 있습니다.");
    }
    Set<String> seen = new HashSet<>();
    for (Requested r : requested) {
      ReturnRules.OrderLine l = byId.get(r.orderLineId());
      if (l == null) {
        throw new ClaimRules.Rejection(
            "QUANTITY_EXCEEDS_AVAILABLE", "주문에 없는 상품입니다: " + r.orderLineId());
      }
      if (!seen.add(r.orderLineId())) {
        throw new ClaimRules.Rejection(
            "QUANTITY_EXCEEDS_AVAILABLE", "같은 상품이 두 번 들어 있습니다: " + r.orderLineId());
      }
      if (r.exchangeSku() != null && !r.exchangeSku().equals(l.sku())) {
        throw new ClaimRules.Rejection(
            "SAME_SKU_ONLY", "교환은 같은 상품으로만 합니다(ADR-0087 결정 2): " + r.orderLineId());
      }
      if (r.qty() < 1) {
        throw new ClaimRules.Rejection("QUANTITY_EXCEEDS_AVAILABLE", "수량은 1 이상입니다.");
      }
      if (l.deliveredQty() == 0) {
        throw new ClaimRules.Rejection("NOT_HANDED_OVER", "아직 받지 않은 상품입니다: " + r.orderLineId());
      }
      int bundle = ReturnRules.bundleSize(l.originalQty(), l.freeQuantity());
      if (bundle > 1 && r.qty() % bundle != 0) {
        throw new ClaimRules.Rejection(
            "RETURN_BUNDLE_REQUIRED",
            "1+1·2+1 상품은 함께 받은 무료 상품까지 묶음(" + bundle + "개) 단위로만 교환할 수 있습니다: " + r.orderLineId());
      }
      int taken = occupied.getOrDefault(r.orderLineId(), 0);
      int available = l.deliveredQty() - taken;
      if (r.qty() > available) {
        throw new ClaimRules.Rejection(
            "QUANTITY_EXCEEDS_AVAILABLE",
            "교환 가능한 수량("
                + Math.max(0, available)
                + " = 전달 완료 "
                + l.deliveredQty()
                + " − 진행·완료 반품·교환 "
                + taken
                + ")보다 많습니다: "
                + r.orderLineId());
      }
    }
  }

  /** 자격 조회 한 줄(계약 ExchangeEligibility.lines·unavailable). */
  public record EligibleLine(
      ReturnRules.OrderLine line,
      int requestableQty,
      int bundleSize,
      @Nullable String storageType,
      @Nullable String unavailableReason) {

    public boolean available() {
      return unavailableReason == null;
    }
  }

  /** 자격 조회 결과. notAllowedReason 이 null 이면 신청 가능. */
  public record Eligibility(List<EligibleLine> lines, @Nullable String notAllowedReason) {}

  /**
   * 교환 신청 자격(결정 8). 품목별 신청 가능 = 전달 완료 − 진행·완료 반품·교환(묶음 줄은 묶음 배수로 내림). 0 이면 unavailable
   * (NOT_HANDED_OVER·ALREADY_CLAIMED). 신청 불가 이유는 받은 상품 없음 → 진행 중 교환 → 남은 것 없음 순.
   */
  public static Eligibility eligibility(
      List<ReturnRules.OrderLine> lines,
      Map<String, Integer> occupied,
      Map<String, String> storageTypes,
      boolean exchangeInProgress) {
    List<EligibleLine> out = new ArrayList<>();
    int delivered = 0;
    boolean any = false;
    for (ReturnRules.OrderLine l : lines) {
      delivered += l.deliveredQty();
      int bundle = ReturnRules.bundleSize(l.originalQty(), l.freeQuantity());
      int left = Math.max(0, l.deliveredQty() - occupied.getOrDefault(l.orderLineId(), 0));
      int requestable = bundle > 1 ? (left / bundle) * bundle : left;
      String why =
          l.deliveredQty() == 0 ? "NOT_HANDED_OVER" : requestable == 0 ? "ALREADY_CLAIMED" : null;
      any |= why == null;
      out.add(new EligibleLine(l, requestable, bundle, storageTypes.get(l.sku()), why));
    }
    String notAllowed =
        delivered == 0
            ? "NOT_HANDED_OVER"
            : exchangeInProgress ? "EXCHANGE_IN_PROGRESS" : !any ? "NOTHING_LEFT" : null;
    return new Eligibility(out, notAllowed);
  }

  /** 상담원 결정 — 모든 줄 같은 값(APPROVED·REJECTED)만(부분 승인은 아직 없음). 섞이거나 비면 {@link ClaimRules.Rejection}. */
  public static String uniformDecision(List<String> decisions) {
    if (decisions.isEmpty()) {
      throw new ClaimRules.Rejection("VALIDATION_FAILED", "결정할 줄(lines)이 필요합니다.");
    }
    Set<String> set = new HashSet<>(decisions);
    if (set.size() != 1) {
      throw new ClaimRules.Rejection(
          "VALIDATION_FAILED", "교환은 모든 줄을 함께 승인하거나 함께 거절합니다(부분 승인은 아직 없음).");
    }
    String d = set.iterator().next();
    if (!"APPROVED".equals(d) && !"REJECTED".equals(d)) {
      throw new ClaimRules.Rejection("VALIDATION_FAILED", "알 수 없는 결정입니다: " + d);
    }
    return d;
  }

  /** 재발송 결과 → 클레임 상태·재발송 상태·ClaimClosed outcome. */
  public record ResultEffect(String claimState, String reshipmentState, String outcome) {}

  public static ResultEffect resultEffect(String outcome) {
    return switch (outcome) {
      case SHIPPED ->
          new ResultEffect(ReturnRules.CLOSED, RESHIP_FULFILLMENT_CREATED, OUTCOME_SHIPPED);
      case PARTIALLY_CANCELLED ->
          new ResultEffect(
              ReturnRules.CLOSED, RESHIP_FULFILLMENT_CREATED, OUTCOME_PARTIALLY_CANCELLED);
      case CANCELLED ->
          new ResultEffect(ReturnRules.CANCELLED, RESHIP_OUT_OF_STOCK, OUTCOME_OUT_OF_STOCK);
      default -> throw new ClaimRules.Rejection("VALIDATION_FAILED", "알 수 없는 결과입니다: " + outcome);
    };
  }

  /** 취소 품목 한 줄. */
  public record CancelledLine(String orderLineId, int qty) {}

  /**
   * 재발송 결과의 취소 품목 검사·채우기. PARTIALLY_CANCELLED 는 1줄 이상 필요, CANCELLED 는 비면 교환 전 품목 × 요청 수량. 각 줄은 이
   * 교환의 품목이고 수량 ≤ 요청 수량(아니면 {@link ClaimRules.Rejection} VALIDATION_FAILED).
   *
   * @param requested 이 교환의 orderLineId → 요청 수량
   */
  public static Map<String, Integer> cancelledQty(
      String outcome, List<CancelledLine> cancelled, Map<String, Integer> requested) {
    Map<String, Integer> out = new HashMap<>();
    if (SHIPPED.equals(outcome)) {
      if (!cancelled.isEmpty()) {
        throw new ClaimRules.Rejection("VALIDATION_FAILED", "모두 보냈으면(SHIPPED) 취소 품목이 없어야 합니다.");
      }
      return out;
    }
    if (cancelled.isEmpty()) {
      if (PARTIALLY_CANCELLED.equals(outcome)) {
        throw new ClaimRules.Rejection(
            "VALIDATION_FAILED", "일부 취소(PARTIALLY_CANCELLED)는 취소 품목이 필요합니다.");
      }
      out.putAll(requested);
      return out;
    }
    for (CancelledLine c : cancelled) {
      Integer max = requested.get(c.orderLineId());
      if (max == null) {
        throw new ClaimRules.Rejection("VALIDATION_FAILED", "이 교환의 품목이 아닙니다: " + c.orderLineId());
      }
      int total = out.merge(c.orderLineId(), c.qty(), Integer::sum);
      if (c.qty() < 1 || total > max) {
        throw new ClaimRules.Rejection(
            "VALIDATION_FAILED", "취소 수량이 교환 수량(" + max + ")을 넘습니다: " + c.orderLineId());
      }
    }
    return out;
  }
}
