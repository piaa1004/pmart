package com.pmart.claim.domain;

import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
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
 *   <li>0.18.0(2026-12-11): 접수 기한(품목 실제 수령시각 기준 7일·신선 24시간·회사 잘못 3개월, Asia/Seoul, 경계 포함), 상담원 부분
 *       승인, 재발송 결과 단계(작업 지시·피킹 중 품절)와 누적 취소, 종결 = 재발송 결과 + 기존 상품 회수 둘 다 끝.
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
      Set.of(
          ReturnRules.FEE_PENDING,
          UNDER_REVIEW,
          ReturnRules.IN_PROGRESS,
          ReturnRules.RECOVERY_FAILED); // 0.18.0 — 기존 상품 회수 실패도 진행 중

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

  // ---------- 접수 기한(0.18.0 — 품목 실제 수령시각 기준, Asia/Seoul, 경계시각까지 가능) ----------

  /** 기한 판정 달력(ADR-0010 — 기한·달력 판정만 Asia/Seoul). */
  public static final ZoneId SEOUL = ZoneId.of("Asia/Seoul");

  /** 회사 잘못(상품·배달 문제) 사유 — 기한 3개월. OTHER 는 교환비는 없지만 기한은 고객 사유와 같은 7일(계약 0.18.0). */
  public static final Set<String> FAULT_WINDOW_REASONS =
      Set.of("DEFECT", "WRONG_ITEM", "NOT_AS_ADVERTISED", "DAMAGED_IN_DELIVERY");

  public static final String RULE_GENERAL_7D = "GENERAL_7D";
  public static final String RULE_FRESH_24H = "FRESH_24H";
  public static final String RULE_DEFECT_3M = "DEFECT_3M";

  /** 신선(냉장·냉동). 온도대를 모르면 신선으로 보지 않는다(계약은 CHILLED·FROZEN 만 24시간 — 모름은 어차피 상담원 승인). */
  public static boolean fresh(@Nullable String storageType) {
    return "CHILLED".equals(storageType) || "FROZEN".equals(storageType);
  }

  /** 고객 사유·기타 기한: 수령 + 7일, 신선이면 + 24시간. */
  public static Instant changeOfMindDeadline(Instant receivedAt, @Nullable String storageType) {
    ZonedDateTime r = receivedAt.atZone(SEOUL);
    return (fresh(storageType) ? r.plusHours(24) : r.plusDays(7)).toInstant();
  }

  /** 상품·배달 문제 기한: 수령 + 3개월(달력 월 — 없는 날은 그달 말일, 신선도 같음). */
  public static Instant faultDeadline(Instant receivedAt) {
    return receivedAt.atZone(SEOUL).plusMonths(3).toInstant();
  }

  /** 사유·온도대에 맞는 기한 규칙(계약 ClaimLine.windowRule). */
  public static String windowRule(String reason, @Nullable String storageType) {
    if (FAULT_WINDOW_REASONS.contains(reason)) {
      return RULE_DEFECT_3M;
    }
    return fresh(storageType) ? RULE_FRESH_24H : RULE_GENERAL_7D;
  }

  /** 사유에 맞는 접수 기한. 수령시각을 모르면 null(기한을 지어내지 않는다 — 호출자가 기한 없이 받는다). */
  public static @Nullable Instant deadline(
      String reason, @Nullable Instant receivedAt, @Nullable String storageType) {
    if (receivedAt == null) {
      return null;
    }
    return FAULT_WINDOW_REASONS.contains(reason)
        ? faultDeadline(receivedAt)
        : changeOfMindDeadline(receivedAt, storageType);
  }

  /** 기한 안인가 — 경계시각까지 가능. 기한이 없으면(수령시각 모름) 안으로 본다. */
  public static boolean withinWindow(@Nullable Instant deadline, Instant now) {
    return deadline == null || !now.isAfter(deadline);
  }

  /** 기한 검사할 품목(접수 요청 줄). */
  public record WindowLine(
      String orderLineId, @Nullable Instant receivedAt, @Nullable String storageType) {}

  /** 기한이 지난 품목. */
  public record Expired(String orderLineId, Instant receivedAt, Instant deadline, String rule) {}

  /** 접수 기한 검사(0.18.0) — 지난 품목 목록(비면 통과). 수령시각을 모르는 품목은 검사하지 않는다. */
  public static List<Expired> expiredLines(String reason, List<WindowLine> lines, Instant now) {
    return expiredLines(reason, lines, null, now);
  }

  /**
   * 접수 기한 검사(0.19.0 — 직원이 안 날을 적었으면 3개월이 지난 회사 잘못 품목은 안 날 + 30일로 잰다). 지난 품목 목록(비면 통과). 수령시각을 모르는
   * 품목은 검사하지 않는다.
   */
  public static List<Expired> expiredLines(
      String reason, List<WindowLine> lines, @Nullable LocalDate discoveredAt, Instant now) {
    List<Expired> out = new ArrayList<>();
    for (WindowLine l : lines) {
      LineWindow w = lineWindow(reason, l.receivedAt(), l.storageType(), discoveredAt, now);
      Instant got = l.receivedAt();
      if (got != null
          && w.deadline() != null
          && w.rule() != null
          && !withinWindow(w.deadline(), now)) {
        out.add(new Expired(l.orderLineId(), got, w.deadline(), w.rule()));
      }
    }
    return out;
  }

  // ---------- 안 날부터 30일(0.19.0 직원 접수만 — 2026-12-11 사용자 "직원 접수에는 기한을 넘기는 장치도") ----------

  public static final String RULE_DEFECT_AWARE_30D = "DEFECT_AWARE_30D";

  /** 안 날부터 며칠(계약 — 안 날 + 30일 그날 끝까지). */
  public static final int AWARE_DAYS = 30;

  /** 늦게 안 근거 메모 글자 수(계약 lateDiscovery.note 1~500). */
  public static final int MAX_LATE_NOTE = 500;

  /** 안 날 + 30일 그날 끝(23:59:59.999 Asia/Seoul). */
  public static Instant awareDeadline(LocalDate discoveredAt) {
    return discoveredAt.plusDays(AWARE_DAYS + 1L).atStartOfDay(SEOUL).toInstant().minusMillis(1);
  }

  /**
   * 직원이 적은 "늦게 안 경우"(lateDiscovery) 입력 검사 — 문제면 문장(400), 괜찮으면 null. 회사 잘못 사유만, 안 날·메모 필수, 안 날은
   * 오늘(한국 날짜) 이전이고 품목 수령일(한국 날짜, 아는 것만) 이후.
   *
   * @param receivedAts 신청 품목의 실제 수령시각(모르는 품목은 빼고 — 없으면 수령일 검사를 하지 않는다)
   */
  public static @Nullable String lateDiscoveryRejection(
      String reason,
      @Nullable LocalDate discoveredAt,
      @Nullable String note,
      Collection<Instant> receivedAts,
      Instant now) {
    if (!FAULT_WINDOW_REASONS.contains(reason)) {
      return "안 날부터 30일(lateDiscovery)은 상품·배달 문제 사유(DEFECT·WRONG_ITEM·NOT_AS_ADVERTISED·DAMAGED_IN_DELIVERY)에만 씁니다: "
          + reason;
    }
    if (discoveredAt == null) {
      return "안 날(lateDiscovery.discoveredAt)이 필요합니다.";
    }
    if (note == null || note.isBlank()) {
      return "늦게 안 근거(lateDiscovery.note)가 필요합니다.";
    }
    if (note.length() > MAX_LATE_NOTE) {
      return "늦게 안 근거(lateDiscovery.note)는 " + MAX_LATE_NOTE + "자까지입니다.";
    }
    if (discoveredAt.isAfter(LocalDate.ofInstant(now, SEOUL))) {
      return "안 날(" + discoveredAt + ")이 오늘보다 뒤입니다.";
    }
    for (Instant got : receivedAts) {
      LocalDate receivedDay = LocalDate.ofInstant(got, SEOUL);
      if (discoveredAt.isBefore(receivedDay)) {
        return "안 날(" + discoveredAt + ")이 상품을 받은 날(" + receivedDay + ")보다 앞입니다.";
      }
    }
    return null;
  }

  /** 품목 하나에 적용할 기한 규칙·기한(계약 ClaimLine.windowRule·windowDeadline). 수령시각을 모르면 둘 다 null. */
  public record LineWindow(@Nullable String rule, @Nullable Instant deadline) {}

  /**
   * 품목 기한(0.19.0): 평소 규칙(7일·24시간·3개월)대로이되, 직원이 안 날을 적었고 회사 잘못 사유이며 3개월이 지났으면 안 날 + 30일
   * (DEFECT_AWARE_30D). 3개월 안이면 그대로 DEFECT_3M. 둘 중 하나만 맞으면 된다 — 30일도 지났으면 기한 지남(호출자가 판정).
   */
  public static LineWindow lineWindow(
      String reason,
      @Nullable Instant receivedAt,
      @Nullable String storageType,
      @Nullable LocalDate discoveredAt,
      Instant now) {
    Instant d = deadline(reason, receivedAt, storageType);
    if (d == null) {
      return new LineWindow(null, null);
    }
    if (discoveredAt != null && FAULT_WINDOW_REASONS.contains(reason) && !withinWindow(d, now)) {
      return new LineWindow(RULE_DEFECT_AWARE_30D, awareDeadline(discoveredAt));
    }
    return new LineWindow(windowRule(reason, storageType), d);
  }

  /** 자격 조회 한 줄(계약 ExchangeEligibility.lines·unavailable). 기한 칸은 수령시각을 모르면 null. */
  public record EligibleLine(
      ReturnRules.OrderLine line,
      int requestableQty,
      int bundleSize,
      @Nullable String storageType,
      @Nullable String unavailableReason,
      @Nullable Instant receivedAt,
      @Nullable Instant changeOfMindDeadline,
      @Nullable Instant faultDeadline) {

    public boolean available() {
      return unavailableReason == null;
    }
  }

  /** 자격 조회 결과. notAllowedReason 이 null 이면 신청 가능. */
  public record Eligibility(List<EligibleLine> lines, @Nullable String notAllowedReason) {}

  /** 수령시각 없이(기한 검사 없음 — 옛 호출·시험용). */
  public static Eligibility eligibility(
      List<ReturnRules.OrderLine> lines,
      Map<String, Integer> occupied,
      Map<String, String> storageTypes,
      boolean exchangeInProgress) {
    return eligibility(lines, occupied, storageTypes, Map.of(), exchangeInProgress, Instant.EPOCH);
  }

  /**
   * 교환 신청 자격(결정 8 + 0.18.0 기한). 품목별 신청 가능 = 전달 완료 − 진행·완료 반품·교환(묶음 줄은 묶음 배수로 내림). 0 이면
   * unavailable(NOT_HANDED_OVER·ALREADY_CLAIMED), 남았어도 3개월 기한까지 지났으면 WINDOW_EXPIRED. 신청 불가 이유는 받은
   * 상품 없음 → 진행 중 교환 → (남은 품목이 모두 기한 지남 WINDOW_EXPIRED | 남은 것 없음 NOTHING_LEFT) 순.
   *
   * @param receivedAt orderLineId → 실제 수령시각(모르면 없음 — 기한 칸 null, 기한으로 막지 않는다)
   */
  public static Eligibility eligibility(
      List<ReturnRules.OrderLine> lines,
      Map<String, Integer> occupied,
      Map<String, String> storageTypes,
      Map<String, Instant> receivedAt,
      boolean exchangeInProgress,
      Instant now) {
    List<EligibleLine> out = new ArrayList<>();
    int delivered = 0;
    boolean any = false;
    boolean expired = false;
    for (ReturnRules.OrderLine l : lines) {
      delivered += l.deliveredQty();
      int bundle = ReturnRules.bundleSize(l.originalQty(), l.freeQuantity());
      int left = Math.max(0, l.deliveredQty() - occupied.getOrDefault(l.orderLineId(), 0));
      int requestable = bundle > 1 ? (left / bundle) * bundle : left;
      String storage = storageTypes.get(l.sku());
      Instant received = l.deliveredQty() == 0 ? null : receivedAt.get(l.orderLineId());
      Instant mind = received == null ? null : changeOfMindDeadline(received, storage);
      Instant fault = received == null ? null : faultDeadline(received);
      String why =
          l.deliveredQty() == 0
              ? "NOT_HANDED_OVER"
              : requestable == 0
                  ? "ALREADY_CLAIMED"
                  : !withinWindow(fault, now) ? "WINDOW_EXPIRED" : null;
      any |= why == null;
      expired |= "WINDOW_EXPIRED".equals(why);
      out.add(new EligibleLine(l, requestable, bundle, storage, why, received, mind, fault));
    }
    String notAllowed =
        delivered == 0
            ? "NOT_HANDED_OVER"
            : exchangeInProgress
                ? "EXCHANGE_IN_PROGRESS"
                : any ? null : expired ? "WINDOW_EXPIRED" : "NOTHING_LEFT";
    return new Eligibility(out, notAllowed);
  }

  // ---------- 상담원 결정(0.18.0 부분 승인) ----------

  /** 결정할 클레임 줄(신청 수량·접수 때 묶음 단위). */
  public record ClaimLineToDecide(String claimLineId, int requestedQty, int bundleSize) {}

  /** 상담원이 보낸 한 줄(approvedQty 는 APPROVED 만 — 없으면 신청 수량). */
  public record LineDecision(
      String claimLineId,
      String decision,
      @Nullable Integer approvedQty,
      @Nullable String rejectReason) {}

  /** 정해진 한 줄. 거절 줄은 approvedQty 0. */
  public record DecidedLine(String claimLineId, int approvedQty, @Nullable String rejectReason) {
    public boolean approved() {
      return approvedQty > 0;
    }
  }

  /**
   * 부분 승인 검사(0.18.0). 클레임 줄마다 한 번씩(빠지거나 겹치거나 모르는 줄은 {@link ClaimRules.Rejection}
   * VALIDATION_FAILED), APPROVED 는 approvedQty(없으면 신청 수량) 1 이상·신청 이하·묶음 배수, REJECTED 는 rejectReason
   * 필수. 결과는 클레임 줄 순서.
   */
  public static List<DecidedLine> decide(
      List<ClaimLineToDecide> claimLines, List<LineDecision> given) {
    if (given.isEmpty()) {
      throw new ClaimRules.Rejection("VALIDATION_FAILED", "결정할 줄(lines)이 필요합니다.");
    }
    Map<String, LineDecision> byId = new LinkedHashMap<>();
    for (LineDecision d : given) {
      if (byId.put(d.claimLineId(), d) != null) {
        throw new ClaimRules.Rejection("VALIDATION_FAILED", "같은 줄을 두 번 결정했습니다: " + d.claimLineId());
      }
    }
    Set<String> mine = new HashSet<>();
    claimLines.forEach(l -> mine.add(l.claimLineId()));
    if (!mine.equals(byId.keySet())) {
      throw new ClaimRules.Rejection(
          "VALIDATION_FAILED", "이 교환의 모든 줄(claimLineId)을 한 번씩 결정해야 합니다.");
    }
    List<DecidedLine> out = new ArrayList<>();
    for (ClaimLineToDecide l : claimLines) {
      LineDecision d = byId.get(l.claimLineId());
      switch (d.decision()) {
        case "APPROVED" -> {
          int q = d.approvedQty() == null ? l.requestedQty() : d.approvedQty();
          if (q < 1 || q > l.requestedQty()) {
            throw new ClaimRules.Rejection(
                "VALIDATION_FAILED",
                "승인 수량은 1 이상 신청 수량(" + l.requestedQty() + ") 이하입니다: " + l.claimLineId());
          }
          if (l.bundleSize() > 1 && q % l.bundleSize() != 0) {
            throw new ClaimRules.Rejection(
                "VALIDATION_FAILED",
                "1+1·2+1 상품은 묶음(" + l.bundleSize() + "개) 단위로만 승인합니다: " + l.claimLineId());
          }
          out.add(new DecidedLine(l.claimLineId(), q, null));
        }
        case "REJECTED" -> {
          if (d.rejectReason() == null || d.rejectReason().isBlank()) {
            throw new ClaimRules.Rejection(
                "VALIDATION_FAILED", "거절은 사유(rejectReason)가 필요합니다: " + l.claimLineId());
          }
          out.add(new DecidedLine(l.claimLineId(), 0, d.rejectReason()));
        }
        default ->
            throw new ClaimRules.Rejection("VALIDATION_FAILED", "알 수 없는 결정입니다: " + d.decision());
      }
    }
    return out;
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
   * @param requested 이 교환의 orderLineId → 아직 취소되지 않은 승인 수량(0.18.0 — 부분 승인·누적 취소 반영. 이름은 0.17.0 그대로)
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

  // ---------- 재발송 결과 단계·종결(0.18.0) ----------

  public static final String STAGE_WORK_REQUESTED = "WORK_REQUESTED";
  public static final String STAGE_PICKING_SHORTAGE = "PICKING_SHORTAGE";

  /**
   * 재발송 결과 단계 검사. WORK_REQUESTED 는 처음 한 번. PICKING_SHORTAGE 는 작업 지시 결과(SHIPPED·PARTIALLY_CANCELLED)
   * 뒤에만, 결과는 PARTIALLY_CANCELLED·CANCELLED 만. 어긋나면 {@link ClaimRules.Rejection} — 본문 잘못
   * VALIDATION_FAILED(400), 순서 잘못 INVALID_STATE(409).
   *
   * @param currentOutcome 지금까지 쌓인 결과(작업 지시 결과가 아직 없으면 null)
   */
  public static void checkStage(String stage, String outcome, @Nullable String currentOutcome) {
    switch (stage) {
      case STAGE_WORK_REQUESTED -> {
        resultEffect(outcome); // 알 수 없는 결과 400
        if (currentOutcome != null) {
          throw new ClaimRules.Rejection("INVALID_STATE", "작업 지시 결과(WORK_REQUESTED)는 이미 받았습니다.");
        }
      }
      case STAGE_PICKING_SHORTAGE -> {
        if (!PARTIALLY_CANCELLED.equals(outcome) && !CANCELLED.equals(outcome)) {
          throw new ClaimRules.Rejection(
              "VALIDATION_FAILED",
              "피킹 중 품절(PICKING_SHORTAGE) 결과는 PARTIALLY_CANCELLED·CANCELLED 입니다: " + outcome);
        }
        if (currentOutcome == null) {
          throw new ClaimRules.Rejection("INVALID_STATE", "작업 지시 결과(WORK_REQUESTED)를 먼저 받아야 합니다.");
        }
        if (CANCELLED.equals(currentOutcome)) {
          throw new ClaimRules.Rejection("INVALID_STATE", "이미 교환 전체가 취소되어 피킹할 것이 없습니다.");
        }
      }
      default -> throw new ClaimRules.Rejection("VALIDATION_FAILED", "알 수 없는 단계입니다: " + stage);
    }
  }

  /**
   * 쌓인 취소를 반영한 재발송 결과. 알린 결과가 CANCELLED 이거나 승인 수량을 모두 취소했으면 CANCELLED, 일부 취소가 있으면
   * PARTIALLY_CANCELLED, 없으면 SHIPPED.
   *
   * @param approved 승인 수량(줄 키 → 수량, 0 은 거절 줄)
   * @param cancelledTotal 지금까지 취소한 수량 누계(같은 키)
   */
  public static String effectiveOutcome(
      String reported, Map<String, Integer> approved, Map<String, Integer> cancelledTotal) {
    if (CANCELLED.equals(reported)) {
      return CANCELLED;
    }
    boolean all = true;
    boolean any = false;
    for (Map.Entry<String, Integer> a : approved.entrySet()) {
      if (a.getValue() <= 0) {
        continue;
      }
      int c = cancelledTotal.getOrDefault(a.getKey(), 0);
      any |= c > 0;
      all &= c >= a.getValue();
    }
    return all ? CANCELLED : any ? PARTIALLY_CANCELLED : SHIPPED;
  }

  /** 회수 진행 한 줄(승인 수량·라이더가 받은 수량). */
  public record PickupLine(int approvedQty, int pickedUpQty) {}

  /** 기존 상품 회수가 다 됐나 — 승인 수량이 있는 모든 줄을 다 받았다(승인 줄이 없으면 false). */
  public static boolean pickupComplete(List<PickupLine> lines) {
    boolean anyApproved = false;
    for (PickupLine l : lines) {
      if (l.approvedQty() <= 0) {
        continue;
      }
      anyApproved = true;
      if (l.pickedUpQty() < l.approvedQty()) {
        return false;
      }
    }
    return anyApproved;
  }

  /**
   * 교환 종결(0.18.0): 재발송 결과가 있고(SHIPPED·PARTIALLY_CANCELLED·CANCELLED) 기존 상품 회수가 끝났을 때만 — 둘 중 늦게 온 쪽이
   * 닫는다. 아직이면 null.
   */
  public static @Nullable ResultEffect closeEffect(@Nullable String outcome, boolean pickupDone) {
    return outcome != null && pickupDone ? resultEffect(outcome) : null;
  }
}
