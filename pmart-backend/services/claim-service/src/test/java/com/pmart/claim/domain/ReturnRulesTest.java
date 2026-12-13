package com.pmart.claim.domain;

import static org.assertj.core.api.Assertions.assertThat;

import com.pmart.claim.domain.ReturnRules.ClaimLineSlot;
import com.pmart.claim.domain.ReturnRules.OrderLine;
import com.pmart.claim.domain.ReturnRules.Requested;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

/** 반품(인계 뒤 회수, CL-1 2026-11-17) 규칙. */
class ReturnRulesTest {

  final List<OrderLine> lines =
      List.of(
          new OrderLine("L1", "E-00000001", 1_900, 10, 10, 0),
          new OrderLine("L2", "E-00000002", 1_000, 2, 0, 0));

  static String code(Runnable r) {
    try {
      r.run();
      return "OK";
    } catch (ClaimRules.Rejection e) {
      return e.code();
    }
  }

  @Test
  void returnableIsHandedOverMinusActiveReturns() {
    assertThat(
            code(
                () ->
                    ReturnRules.checkReturnable(lines, List.of(new Requested("L1", 10)), Map.of())))
        .isEqualTo("OK");
    // 진행·완료 반품 4개가 있으면 6개까지
    assertThat(
            code(
                () ->
                    ReturnRules.checkReturnable(
                        lines, List.of(new Requested("L1", 7)), Map.of("L1", 4))))
        .isEqualTo("QUANTITY_EXCEEDS_AVAILABLE");
    assertThat(
            code(
                () ->
                    ReturnRules.checkReturnable(
                        lines, List.of(new Requested("L1", 6)), Map.of("L1", 4))))
        .isEqualTo("OK");
    // 인계되지 않은 행, 주문에 없는 행, 같은 행 두 번
    assertThat(
            code(
                () ->
                    ReturnRules.checkReturnable(lines, List.of(new Requested("L2", 1)), Map.of())))
        .isEqualTo("NOT_DELIVERED_YET");
    assertThat(
            code(
                () ->
                    ReturnRules.checkReturnable(lines, List.of(new Requested("LX", 1)), Map.of())))
        .isEqualTo("QUANTITY_EXCEEDS_AVAILABLE");
    assertThat(
            code(
                () ->
                    ReturnRules.checkReturnable(
                        lines, List.of(new Requested("L1", 1), new Requested("L1", 1)), Map.of())))
        .isEqualTo("QUANTITY_EXCEEDS_AVAILABLE");
  }

  @Test
  void nothingHandedOverYet() {
    List<OrderLine> notYet = List.of(new OrderLine("L1", "E-00000001", 1_900, 10, 0, 0));
    assertThat(
            code(
                () ->
                    ReturnRules.checkReturnable(notYet, List.of(new Requested("L1", 1)), Map.of())))
        .isEqualTo("NOT_DELIVERED_YET");
  }

  @Test
  void returnFeeIsPartialUnlessNothingDeliveredIsLeft() {
    // lines: L1 전달 10, L2 전달 0 — 0.21.0 일부 4,500 / 전체 9,000
    assertThat(ReturnRules.returnFee(null, lines, List.of(new Requested("L1", 3)), Map.of(), 0))
        .isEqualTo(4_500);
    assertThat(ReturnRules.returnFee(null, lines, List.of(new Requested("L1", 10)), Map.of(), 0))
        .isEqualTo(9_000);
    // 앞서 반품·교환한 수량까지 치면 남는 것이 없으면 전체
    assertThat(
            ReturnRules.returnFee(null, lines, List.of(new Requested("L1", 4)), Map.of("L1", 6), 0))
        .isEqualTo(9_000);
    // 면제면 0
    assertThat(
            ReturnRules.returnFee("DEFECTIVE", lines, List.of(new Requested("L1", 1)), Map.of(), 0))
        .isZero();
    assertThat(ReturnRules.customerFaultCode("CHANGE_OF_MIND")).isNull();
    assertThat(ReturnRules.customerFaultCode("WRONG_ITEM")).isEqualTo("MISDELIVERY");
    assertThat(ReturnRules.customerFaultCode("DAMAGED_IN_DELIVERY"))
        .isEqualTo("DAMAGED_IN_DELIVERY");
    assertThat(ReturnRules.customerFaultCode("NOT_AS_ADVERTISED")).isEqualTo("DEFECTIVE");
  }

  /** 0.22.0 — 한 주문의 반품 회수비 합은 9,000원까지. charged = 다른 반품이 이미 물린 회수비 합. */
  @Test
  void orderFeeCapAcrossReturns() {
    List<Requested> some = List.of(new Requested("L1", 3));
    List<Requested> rest = List.of(new Requested("L1", 7));
    // 일부 4,500 → 나머지 모두 4,500
    assertThat(ReturnRules.returnFee(null, lines, some, Map.of(), 0)).isEqualTo(4_500);
    assertThat(ReturnRules.returnFee(null, lines, rest, Map.of("L1", 3), 4_500)).isEqualTo(4_500);
    // 일부 4,500 → 일부 4,500 → 나머지 0
    assertThat(ReturnRules.returnFee(null, lines, some, Map.of("L1", 3), 4_500)).isEqualTo(4_500);
    assertThat(
            ReturnRules.returnFee(
                null, lines, List.of(new Requested("L1", 4)), Map.of("L1", 6), 9_000))
        .isZero();
    // 앞선 반품이 세지 않는 것(면제·미결제 종료)뿐이면 줄지 않는다
    assertThat(ReturnRules.returnFee(null, lines, rest, Map.of("L1", 3), 0)).isEqualTo(9_000);
    // 한도 전 판에서 이미 넘게 물린 주문도 0 아래로 가지 않는다
    assertThat(ReturnRules.cappedFee(4_500, 13_500)).isZero();
    assertThat(ReturnRules.cappedFee(ReturnRules.RECOVERY_FEE, 0)).isEqualTo(9_000);
  }

  @Test
  void feeIsWaivedOnlyForCompanyFault() {
    assertThat(ReturnRules.feeWaived(null)).isFalse();
    for (String fault : ReturnRules.FAULT_CODES) {
      assertThat(ReturnRules.returnFee(fault, lines, List.of(new Requested("L1", 10)), Map.of(), 0))
          .isZero();
      assertThat(ReturnRules.feeWaived(fault)).isTrue();
    }
    assertThat(ReturnRules.FAULT_CODES)
        .containsExactlyInAnyOrder(
            "MISDELIVERY", "DEFECTIVE", "DAMAGED_IN_DELIVERY", "SEVERE_DELAY", "WRONG_SUBSTITUTE");
  }

  @Test
  void identityCheckLikeCsIntake() {
    assertThat(ReturnRules.identityRejection(null, null)).isNotNull();
    assertThat(ReturnRules.identityRejection("ORDER_DETAILS_MATCH", null)).isNull();
    assertThat(ReturnRules.identityRejection("APP_SIGNED_IN_CHAT", null)).isNull();
    assertThat(ReturnRules.identityRejection("OTHER", " ")).isNotNull();
    assertThat(ReturnRules.identityRejection("OTHER", "가족 확인 후 본인 통화")).isNull();
    assertThat(ReturnRules.identityRejection("SMS", null)).isNotNull();
  }

  @Test
  void refundIsUnitPriceTimesQtyMinusCumulativeDiscountShare() {
    // 할인 없음 — 단가 × 수량(감액 없음)
    assertThat(ReturnRules.refundAmount(1_900, 10, 0, 0, 3)).isEqualTo(5_700);
    // 할인 1,000원(원수량 3) — 누계 비례 원 미만 버림: 1개 333, 2개째 333, 3개째 334 → 합 정확히 1,000
    long a = ReturnRules.refundAmount(2_000, 3, 1_000, 0, 1);
    long b = ReturnRules.refundAmount(2_000, 3, 1_000, 1, 1);
    long c = ReturnRules.refundAmount(2_000, 3, 1_000, 2, 1);
    assertThat(List.of(a, b, c)).containsExactly(1_667L, 1_667L, 1_666L);
    assertThat(a + b + c).isEqualTo(6_000 - 1_000);
    assertThat(ReturnRules.refundAmount(2_000, 3, 1_000, 0, 3)).isEqualTo(5_000);
    assertThat(ReturnRules.refundAmount(2_000, 3, 1_000, 0, 0)).isZero();
  }

  @Test
  void onlyFirstFailureRetriesAutomatically() {
    assertThat(ReturnRules.autoRetryAfterFailure(1)).isTrue();
    assertThat(ReturnRules.autoRetryAfterFailure(2)).isFalse();
    assertThat(ReturnRules.autoRetryAfterFailure(3)).isFalse(); // 상담원 재요청 뒤 실패도 상담원으로
  }

  /** 추가 결정 3·4: 전체 3번(자동 2 + 상담원 1), 우리 잘못은 횟수에서 뺀다. */
  @Test
  void threeCountedAttemptsAndRiderIncidentNotCounted() {
    assertThat(ReturnRules.failureKind("CUSTOMER_ABSENT", null)).isEqualTo("CUSTOMER");
    assertThat(ReturnRules.failureKind("UNREACHABLE", false)).isEqualTo("CUSTOMER");
    assertThat(ReturnRules.failureKind("ADDRESS_ERROR", null)).isEqualTo("CUSTOMER");
    assertThat(ReturnRules.failureKind("REFUSED", null)).isEqualTo("CUSTOMER");
    assertThat(ReturnRules.failureKind("SOMETHING", true)).isEqualTo("CUSTOMER"); // customerReason
    assertThat(ReturnRules.failureKind("RIDER_INCIDENT", true)).isEqualTo("OURS"); // 사유 코드가 먼저
    assertThat(ReturnRules.failureKind("DAMAGED", null)).isEqualTo("OTHER");
    assertThat(ReturnRules.failureKind("OTHER", false)).isEqualTo("OTHER");
    assertThat(ReturnRules.failureKind(null, null)).isEqualTo("OTHER");

    assertThat(ReturnRules.countsAsAttempt("OURS")).isFalse();
    assertThat(ReturnRules.countsAsAttempt("CUSTOMER")).isTrue();
    assertThat(ReturnRules.countsAsAttempt(null)).isTrue(); // 모르면 센다
    assertThat(ReturnRules.countedFailures(List.of("CUSTOMER", "OURS", "OURS", "OTHER")))
        .isEqualTo(2);

    assertThat(ReturnRules.csRetryAllowed(2)).isTrue(); // 자동 2번 뒤 상담원 1번
    assertThat(ReturnRules.csRetryAllowed(3)).isFalse(); // 다 씀 — 취소만
  }

  /** 회수 배송 픽업 전 취소(재배차 없음)는 마지막·진행 중 회수 요청일 때만 회수 실패로 — 사유는 CANCELLED_, 종류는 원래 사유로. */
  @Test
  void cancelledBeforePickupCountsOnlyForLastRequestedPickup() {
    assertThat(ReturnRules.cancelledPickupCounts("CLAIM_RETURN", "C-P2", "REQUESTED", "C-P2"))
        .isTrue();
    assertThat(ReturnRules.cancelledPickupCounts(null, "C-P2", "REQUESTED", "C-P2")).isTrue();
    // 다른 목적의 배송
    String misdelivery = "MISDELIVERY_RECOVERY";
    assertThat(ReturnRules.cancelledPickupCounts(misdelivery, "C-P2", "REQUESTED", "C-P2"))
        .isFalse();
    // 옛 배송 번호의 늦은 사건
    assertThat(ReturnRules.cancelledPickupCounts("CLAIM_RETURN", "C-P1", "REQUESTED", "C-P2"))
        .isFalse();
    // 이미 끝난 회수·같은 취소가 다시 옴
    assertThat(ReturnRules.cancelledPickupCounts("CLAIM_RETURN", "C-P2", "FAILED", "C-P2"))
        .isFalse();
    assertThat(ReturnRules.cancelledPickupCounts("CLAIM_RETURN", "C-P2", "PICKED_UP", "C-P2"))
        .isFalse();
    assertThat(ReturnRules.cancelledPickupCounts("CLAIM_RETURN", "C-P2", "REQUESTED", null))
        .isFalse();

    assertThat(ReturnRules.cancelledPickupReason("STORE_REQUEST"))
        .isEqualTo("CANCELLED_STORE_REQUEST");
    assertThat(ReturnRules.cancelledPickupReason(null)).isEqualTo("CANCELLED_UNKNOWN");
    assertThat(ReturnRules.cancelledPickupReason(" ")).isEqualTo("CANCELLED_UNKNOWN");
    // dispatch 배차 취소 사유는 모두 OTHER — 횟수에 들어 첫 취소는 자동 재요청, 두 번째는 상담원
    List<String> dispatchReasons =
        List.of("RIDER_UNABLE", "STORE_REQUEST", "ORDER_CANCELLED", "NO_SHOW", "OPERATOR");
    for (String r : dispatchReasons) {
      assertThat(ReturnRules.failureKind(r, null)).isEqualTo("OTHER");
    }
    int once = ReturnRules.countedFailures(List.of("OTHER"));
    int twice = ReturnRules.countedFailures(List.of("OTHER", "OTHER"));
    assertThat(ReturnRules.autoRetryAfterFailure(once)).isTrue();
    assertThat(ReturnRules.autoRetryAfterFailure(twice)).isFalse();
  }

  /** 추가 결정 2: 취소 때 낸 회수비 — 고객 사유 그대로, 우리 잘못 돌려줌, 파손·기타 상담원(기본 그대로). */
  @Test
  void feeRefundOnCancelFollowsFailureKinds() {
    assertThat(ReturnRules.feeRefundRule(List.of("CUSTOMER", "OURS")))
        .isEqualTo(ReturnRules.FeeRefundRule.KEEP);
    assertThat(ReturnRules.feeRefundRule(List.of("OURS", "OTHER")))
        .isEqualTo(ReturnRules.FeeRefundRule.CS_DECIDES);
    assertThat(ReturnRules.feeRefundRule(List.of("CUSTOMER", "OTHER")))
        .isEqualTo(ReturnRules.FeeRefundRule.KEEP);
    assertThat(ReturnRules.feeRefundRule(List.of("OURS", "OURS")))
        .isEqualTo(ReturnRules.FeeRefundRule.REFUND);
    assertThat(ReturnRules.feeRefundRule(List.of())).isEqualTo(ReturnRules.FeeRefundRule.REFUND);

    assertThat(ReturnRules.refundFee(ReturnRules.FeeRefundRule.KEEP, null)).isFalse();
    assertThat(ReturnRules.refundFee(ReturnRules.FeeRefundRule.KEEP, false)).isFalse();
    assertThat(code(() -> ReturnRules.refundFee(ReturnRules.FeeRefundRule.KEEP, true)))
        .isEqualTo("FEE_REFUND_NOT_ALLOWED");
    assertThat(ReturnRules.refundFee(ReturnRules.FeeRefundRule.REFUND, null)).isTrue();
    assertThat(code(() -> ReturnRules.refundFee(ReturnRules.FeeRefundRule.REFUND, false)))
        .isEqualTo("FEE_REFUND_NOT_ALLOWED");
    assertThat(ReturnRules.refundFee(ReturnRules.FeeRefundRule.CS_DECIDES, null)).isFalse();
    assertThat(ReturnRules.refundFee(ReturnRules.FeeRefundRule.CS_DECIDES, true)).isTrue();
    assertThat(ClaimRules.paymentReason("RETURN_FEE")).isEqualTo("RETURN");
  }

  /** 추가 결정 5: 접수 + 7일 기한(경계 포함). */
  @Test
  void returnDeadline() {
    Instant d = Instant.parse("2026-11-24T00:00:00Z");
    assertThat(ReturnRules.pastDeadline(d, d)).isTrue();
    assertThat(ReturnRules.pastDeadline(d, d.minusSeconds(1))).isFalse();
    assertThat(ReturnRules.pastDeadline(null, d)).isFalse();
  }

  /** 추가 결정 6: 받은 만큼만 끝내기 — 정산 수량 = 받은 수량(반입·검수 중 큰 값). */
  @Test
  void shortCloseSettlesReceivedQuantity() {
    assertThat(
            ReturnRules.shortClose(
                List.of(
                    new ReturnRules.ShortLine("C-L1", 3, 2, 1),
                    new ReturnRules.ShortLine("C-L2", 2, 0, 2),
                    new ReturnRules.ShortLine("C-L3", 1, 0, 0))))
        .containsExactly(Map.entry("C-L1", 2), Map.entry("C-L2", 2), Map.entry("C-L3", 0));
    assertThat(
            code(() -> ReturnRules.shortClose(List.of(new ReturnRules.ShortLine("C-L1", 3, 0, 0)))))
        .isEqualTo("NOTHING_RECEIVED");
    assertThat(
            code(() -> ReturnRules.shortClose(List.of(new ReturnRules.ShortLine("C-L1", 3, 3, 1)))))
        .isEqualTo("NOT_SHORT");
  }

  @Test
  void feePaymentStates() {
    assertThat(ReturnRules.feeInFlight("PENDING")).isTrue();
    assertThat(ReturnRules.feeInFlight("CREATED")).isFalse();
    assertThat(ReturnRules.feeDead("FAILED")).isTrue();
    assertThat(ReturnRules.feeDead("CREATED")).isFalse();
    Instant t = Instant.parse("2026-11-17T00:00:00Z");
    assertThat(ReturnRules.expired(t, t)).isTrue();
    assertThat(ReturnRules.expired(t, t.minusSeconds(1))).isFalse();
    assertThat(ReturnRules.feeChargeRef("CLM-1")).isEqualTo("RTF-CLM-1");
    assertThat(ReturnRules.pickupRequestId("CLM-1", 2)).isEqualTo("CLM-1-P2");
  }

  @Test
  void allocateByOrderLineOrSkuWithinRoom() {
    List<ClaimLineSlot> slots =
        List.of(
            new ClaimLineSlot("C-L1", "L1", "E-00000001", 2),
            new ClaimLineSlot("C-L2", "L2", "E-00000001", 3),
            new ClaimLineSlot("C-L3", "L3", "E-00000003", 1));
    // SKU 로 앞에서부터 남은 칸까지
    assertThat(ReturnRules.allocate(slots, null, "E-00000001", 4))
        .isEqualTo(Map.of("C-L1", 2, "C-L2", 2));
    // orderLineId 가 있으면 그 행만, 넘는 수량은 버림
    assertThat(ReturnRules.allocate(slots, "L3", "E-00000003", 5)).isEqualTo(Map.of("C-L3", 1));
    assertThat(ReturnRules.allocate(slots, null, "E-99999999", 1)).isEmpty();
  }

  @Test
  void shortageRefundGoesToPaymentAsShortage() {
    assertThat(ClaimRules.paymentReason("OUT_OF_STOCK")).isEqualTo("SHORTAGE");
    assertThat(ClaimRules.paymentReason("RETURN")).isEqualTo("RETURN");
    assertThat(ClaimRules.paymentReason("CANCEL_BEFORE_SHIP")).isEqualTo("CANCEL_BEFORE_SHIP");
  }

  /** ADR-0090 A4: 수량 행사 줄은 묶음 단위로만 — 1+1(6개 중 무료 3)은 2개씩, 2+1(6개 중 무료 2)은 3개씩, 무료 없으면 1개씩. */
  @org.junit.jupiter.api.Test
  void quantityOfferLinesReturnOnlyInBundles() {
    assertThat(ReturnRules.bundleSize(6, 3)).isEqualTo(2);
    assertThat(ReturnRules.bundleSize(6, 2)).isEqualTo(3);
    assertThat(ReturnRules.bundleSize(7, 2)).isEqualTo(7);
    assertThat(ReturnRules.bundleSize(5, 0)).isEqualTo(1);
    var lines = List.of(new OrderLine("L1", "E-00000001", 1_900, 6, 6, 5_700, 3));
    ReturnRules.checkReturnable(
        lines, List.of(new ReturnRules.Requested("L1", 2)), java.util.Map.of());
    ReturnRules.checkReturnable(
        lines, List.of(new ReturnRules.Requested("L1", 6)), java.util.Map.of());
    org.assertj.core.api.Assertions.assertThatThrownBy(
            () ->
                ReturnRules.checkReturnable(
                    lines, List.of(new ReturnRules.Requested("L1", 1)), java.util.Map.of()))
        .isInstanceOf(ClaimRules.Rejection.class)
        .extracting(e -> ((ClaimRules.Rejection) e).code())
        .isEqualTo("RETURN_BUNDLE_REQUIRED");
  }
}
