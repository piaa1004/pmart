package com.pmart.claim.domain;

import static org.assertj.core.api.Assertions.assertThat;

import com.pmart.claim.domain.ExchangeRules.CancelledLine;
import com.pmart.claim.domain.ExchangeRules.Requested;
import com.pmart.claim.domain.ReturnRules.OrderLine;
import java.time.Instant;
import java.time.LocalDate;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

/** 교환(ADR-0087, 계약 0.17.0 — 2026-12-11) 규칙. */
class ExchangeRulesTest {

  final List<OrderLine> lines =
      List.of(
          new OrderLine("L1", "E-00000001", 1_900, 3, 3, 0),
          new OrderLine("L2", "E-00000002", 1_000, 2, 0, 0),
          new OrderLine("L3", "E-00000003", 2_000, 4, 4, 0, 2)); // 1+1 유상 2·무료 2 → 묶음 2

  static String code(Runnable r) {
    try {
      r.run();
      return "OK";
    } catch (ClaimRules.Rejection e) {
      return e.code();
    }
  }

  @Test
  void feeOnlyForCustomerReasons() {
    assertThat(ExchangeRules.fee("CHANGE_OF_MIND")).isEqualTo(9_000);
    assertThat(ExchangeRules.fee("ADDRESS_ERROR")).isEqualTo(9_000);
    assertThat(ExchangeRules.fee("DEFECT")).isZero();
    assertThat(ExchangeRules.fee("WRONG_ITEM")).isZero();
  }

  @Test
  void missingItemAndNonExchangeReasonsAreRejected() {
    assertThat(ExchangeRules.reasonRejection("MISSING_ITEM")).isNotNull();
    assertThat(ExchangeRules.reasonRejection("OUT_OF_STOCK")).isNotNull();
    assertThat(ExchangeRules.reasonRejection("DEFECT")).isNull();
    assertThat(ExchangeRules.reasonRejection("CHANGE_OF_MIND")).isNull();
  }

  @Test
  void companyReasonsNeedDetailAndOneToThreePhotos() {
    assertThat(code(() -> ExchangeRules.checkEvidence("CHANGE_OF_MIND", null, List.of())))
        .isEqualTo("OK");
    assertThat(code(() -> ExchangeRules.checkEvidence("DEFECT", null, List.of("P1"))))
        .isEqualTo("EVIDENCE_REQUIRED");
    assertThat(code(() -> ExchangeRules.checkEvidence("DEFECT", "깨짐", List.of())))
        .isEqualTo("EVIDENCE_REQUIRED");
    assertThat(code(() -> ExchangeRules.checkEvidence("DEFECT", "깨짐", List.of("P1"))))
        .isEqualTo("OK");
    assertThat(
            code(
                () -> ExchangeRules.checkEvidence("DEFECT", "깨짐", List.of("P1", "P2", "P3", "P4"))))
        .isEqualTo("EVIDENCE_REQUIRED");
    assertThat(code(() -> ExchangeRules.checkEvidence("DEFECT", "깨짐", List.of("P1", "P1"))))
        .isEqualTo("EVIDENCE_REQUIRED");
  }

  @Test
  void approvalNeededUnlessEveryLineIsAmbient() {
    assertThat(ExchangeRules.approvalRequired(List.of("AMBIENT", "AMBIENT"))).isFalse();
    assertThat(ExchangeRules.approvalRequired(List.of("AMBIENT", "CHILLED"))).isTrue();
    assertThat(ExchangeRules.approvalRequired(Arrays.asList("AMBIENT", null))).isTrue();
    assertThat(ExchangeRules.approvalRequired(List.of())).isTrue();
  }

  @Test
  void exchangeableIsDeliveredMinusClaimsSameSkuAndBundles() {
    assertThat(
            code(
                () ->
                    ExchangeRules.checkExchangeable(
                        lines, List.of(new Requested("L1", 3, "E-00000001")), Map.of())))
        .isEqualTo("OK");
    assertThat(
            code(
                () ->
                    ExchangeRules.checkExchangeable(
                        lines, List.of(new Requested("L1", 2, null)), Map.of("L1", 2))))
        .isEqualTo("QUANTITY_EXCEEDS_AVAILABLE");
    assertThat(
            code(
                () ->
                    ExchangeRules.checkExchangeable(
                        lines, List.of(new Requested("L1", 1, "E-00000009")), Map.of())))
        .isEqualTo("SAME_SKU_ONLY");
    assertThat(
            code(
                () ->
                    ExchangeRules.checkExchangeable(
                        lines, List.of(new Requested("L2", 1, null)), Map.of())))
        .isEqualTo("NOT_HANDED_OVER");
    assertThat(
            code(
                () ->
                    ExchangeRules.checkExchangeable(
                        lines, List.of(new Requested("L3", 1, null)), Map.of())))
        .isEqualTo("RETURN_BUNDLE_REQUIRED");
    assertThat(
            code(
                () ->
                    ExchangeRules.checkExchangeable(
                        List.of(new OrderLine("L1", "S", 1, 2, 0, 0)),
                        List.of(new Requested("L1", 1, null)),
                        Map.of())))
        .isEqualTo("NOT_HANDED_OVER");
  }

  @Test
  void eligibilityListsRequestableAndUnavailableLines() {
    ExchangeRules.Eligibility e =
        ExchangeRules.eligibility(
            lines,
            Map.of("L3", 1),
            Map.of("E-00000001", "AMBIENT", "E-00000003", "CHILLED"),
            false);
    assertThat(e.notAllowedReason()).isNull();
    assertThat(e.lines()).hasSize(3);
    assertThat(e.lines().get(0).requestableQty()).isEqualTo(3);
    assertThat(e.lines().get(0).storageType()).isEqualTo("AMBIENT");
    assertThat(e.lines().get(1).unavailableReason()).isEqualTo("NOT_HANDED_OVER");
    // 4 − 1 = 3 → 묶음 2 의 배수로 내림
    assertThat(e.lines().get(2).requestableQty()).isEqualTo(2);
    assertThat(e.lines().get(2).bundleSize()).isEqualTo(2);

    assertThat(ExchangeRules.eligibility(lines, Map.of(), Map.of(), true).notAllowedReason())
        .isEqualTo("EXCHANGE_IN_PROGRESS");
    assertThat(
            ExchangeRules.eligibility(lines, Map.of("L1", 3, "L3", 4), Map.of(), false)
                .notAllowedReason())
        .isEqualTo("NOTHING_LEFT");
    assertThat(
            ExchangeRules.eligibility(
                    List.of(new OrderLine("L1", "S", 1, 2, 0, 0)), Map.of(), Map.of(), false)
                .notAllowedReason())
        .isEqualTo("NOT_HANDED_OVER");
  }

  @Test
  void partialDecisionsPerLineWithBundles() {
    List<ExchangeRules.ClaimLineToDecide> mine =
        List.of(
            new ExchangeRules.ClaimLineToDecide("C-L1", 3, 1),
            new ExchangeRules.ClaimLineToDecide("C-L2", 4, 2));
    List<ExchangeRules.DecidedLine> d =
        ExchangeRules.decide(
            mine,
            List.of(
                new ExchangeRules.LineDecision("C-L2", "APPROVED", 2, null),
                new ExchangeRules.LineDecision("C-L1", "REJECTED", null, "사진으로 불량 확인 안 됨")));
    // 클레임 줄 순서
    assertThat(d.get(0).claimLineId()).isEqualTo("C-L1");
    assertThat(d.get(0).approved()).isFalse();
    assertThat(d.get(0).rejectReason()).isEqualTo("사진으로 불량 확인 안 됨");
    assertThat(d.get(1).approvedQty()).isEqualTo(2);
    // 승인 수량이 없으면 신청 수량
    assertThat(
            ExchangeRules.decide(
                    mine,
                    List.of(
                        new ExchangeRules.LineDecision("C-L1", "APPROVED", null, null),
                        new ExchangeRules.LineDecision("C-L2", "APPROVED", null, null)))
                .get(1)
                .approvedQty())
        .isEqualTo(4);
    // 묶음 배수 아님·0·신청 초과·거절 사유 없음·줄 빠짐·겹침·모르는 결정 → 400
    for (List<ExchangeRules.LineDecision> bad :
        List.of(
            List.of(
                new ExchangeRules.LineDecision("C-L1", "APPROVED", 1, null),
                new ExchangeRules.LineDecision("C-L2", "APPROVED", 3, null)),
            List.of(
                new ExchangeRules.LineDecision("C-L1", "APPROVED", 0, null),
                new ExchangeRules.LineDecision("C-L2", "APPROVED", 2, null)),
            List.of(
                new ExchangeRules.LineDecision("C-L1", "APPROVED", 4, null),
                new ExchangeRules.LineDecision("C-L2", "APPROVED", 2, null)),
            List.of(
                new ExchangeRules.LineDecision("C-L1", "REJECTED", null, " "),
                new ExchangeRules.LineDecision("C-L2", "APPROVED", 2, null)),
            List.of(new ExchangeRules.LineDecision("C-L1", "APPROVED", 1, null)),
            List.of(
                new ExchangeRules.LineDecision("C-L1", "APPROVED", 1, null),
                new ExchangeRules.LineDecision("C-L1", "APPROVED", 1, null),
                new ExchangeRules.LineDecision("C-L2", "APPROVED", 2, null)),
            List.of(
                new ExchangeRules.LineDecision("C-L1", "MAYBE", 1, null),
                new ExchangeRules.LineDecision("C-L2", "APPROVED", 2, null)),
            List.<ExchangeRules.LineDecision>of())) {
      assertThat(code(() -> ExchangeRules.decide(mine, bad))).isEqualTo("VALIDATION_FAILED");
    }
  }

  @Test
  void windowsFollowReasonFreshnessAndSeoulCalendar() {
    // 2026-12-01 10:00 KST 수령
    Instant got = Instant.parse("2026-12-01T01:00:00Z");
    assertThat(ExchangeRules.deadline("CHANGE_OF_MIND", got, "AMBIENT"))
        .isEqualTo(Instant.parse("2026-12-08T01:00:00Z"));
    assertThat(ExchangeRules.deadline("OTHER", got, "FROZEN"))
        .isEqualTo(Instant.parse("2026-12-02T01:00:00Z"));
    // 온도대 모름은 신선으로 보지 않는다(7일)
    assertThat(ExchangeRules.deadline("ADDRESS_ERROR", got, null))
        .isEqualTo(Instant.parse("2026-12-08T01:00:00Z"));
    // 회사 잘못은 신선도 3개월
    assertThat(ExchangeRules.deadline("DEFECT", got, "CHILLED"))
        .isEqualTo(Instant.parse("2027-03-01T01:00:00Z"));
    assertThat(ExchangeRules.windowRule("DEFECT", "CHILLED")).isEqualTo("DEFECT_3M");
    assertThat(ExchangeRules.windowRule("CHANGE_OF_MIND", "CHILLED")).isEqualTo("FRESH_24H");
    assertThat(ExchangeRules.windowRule("OTHER", "AMBIENT")).isEqualTo("GENERAL_7D");
    // 말일 맞춤: 11-30 KST → 2월 28일(평년), 2027-11-30 → 2028-02-29(윤년), 한국 날짜로 잰다(UTC 로는 전날)
    assertThat(ExchangeRules.faultDeadline(Instant.parse("2026-11-30T03:00:00Z")))
        .isEqualTo(Instant.parse("2027-02-28T03:00:00Z"));
    assertThat(ExchangeRules.faultDeadline(Instant.parse("2027-11-30T03:00:00Z")))
        .isEqualTo(Instant.parse("2028-02-29T03:00:00Z"));
    // 2026-11-30 00:30 KST(UTC 로는 11-29) → 한국 달력 02-28 00:30 KST(UTC 달력이었으면 02-28 15:30Z — 하루 늦음)
    assertThat(ExchangeRules.faultDeadline(Instant.parse("2026-11-29T15:30:00Z")))
        .isEqualTo(Instant.parse("2027-02-27T15:30:00Z"));
    // 경계 포함
    Instant d = ExchangeRules.deadline("CHANGE_OF_MIND", got, "AMBIENT");
    assertThat(ExchangeRules.withinWindow(d, d)).isTrue();
    assertThat(ExchangeRules.withinWindow(d, d.plusSeconds(1))).isFalse();
    assertThat(ExchangeRules.withinWindow(null, Instant.MAX)).isTrue();
    // 수령시각 모름 → 기한 없음
    assertThat(ExchangeRules.deadline("DEFECT", null, null)).isNull();
  }

  @Test
  void expiredLinesAndEligibilityWindow() {
    Instant got = Instant.parse("2026-12-01T01:00:00Z");
    Instant eightDaysLater = Instant.parse("2026-12-09T01:00:00Z");
    List<ExchangeRules.WindowLine> req =
        List.of(
            new ExchangeRules.WindowLine("L1", got, "AMBIENT"),
            new ExchangeRules.WindowLine("L3", null, "AMBIENT"));
    List<ExchangeRules.Expired> expired =
        ExchangeRules.expiredLines("CHANGE_OF_MIND", req, eightDaysLater);
    assertThat(expired).extracting(ExchangeRules.Expired::orderLineId).containsExactly("L1");
    assertThat(expired.get(0).rule()).isEqualTo("GENERAL_7D");
    assertThat(ExchangeRules.expiredLines("DEFECT", req, eightDaysLater)).isEmpty();

    ExchangeRules.Eligibility e =
        ExchangeRules.eligibility(
            lines,
            Map.of(),
            Map.of("E-00000001", "AMBIENT"),
            Map.of("L1", got),
            false,
            eightDaysLater);
    assertThat(e.lines().get(0).receivedAt()).isEqualTo(got);
    assertThat(e.lines().get(0).changeOfMindDeadline())
        .isEqualTo(Instant.parse("2026-12-08T01:00:00Z"));
    assertThat(e.lines().get(0).faultDeadline()).isEqualTo(Instant.parse("2027-03-01T01:00:00Z"));
    assertThat(e.lines().get(0).unavailableReason()).isNull(); // 3개월 안 — 회사 잘못 사유로는 아직 가능
    assertThat(e.lines().get(2).receivedAt()).isNull(); // 모름
    assertThat(e.notAllowedReason()).isNull();

    Instant fourMonthsLater = Instant.parse("2027-04-01T00:00:00Z");
    ExchangeRules.Eligibility old =
        ExchangeRules.eligibility(
            List.of(lines.get(0)), Map.of(), Map.of(), Map.of("L1", got), false, fourMonthsLater);
    assertThat(old.lines().get(0).unavailableReason()).isEqualTo("WINDOW_EXPIRED");
    assertThat(old.notAllowedReason()).isEqualTo("WINDOW_EXPIRED");
    // 남은 줄이 기한 모름이면 막지 않는다
    assertThat(
            ExchangeRules.eligibility(
                    lines, Map.of(), Map.of(), Map.of("L1", got), false, fourMonthsLater)
                .notAllowedReason())
        .isNull();
  }

  @Test
  void lateDiscoveryExtendsFaultWindowToThirtyDaysFromDiscovery() {
    // 2026-08-01 10:00 KST 수령 → 3개월 = 2026-11-01 10:00 KST
    Instant got = Instant.parse("2026-08-01T01:00:00Z");
    LocalDate found = LocalDate.parse("2026-11-20");
    // 안 날 + 30일 그날 끝 = 2026-12-20 23:59:59.999 KST
    Instant end = Instant.parse("2026-12-20T14:59:59.999Z");
    assertThat(ExchangeRules.awareDeadline(found)).isEqualTo(end);

    // 30일째 마지막 순간까지 받는다(경계 포함), 그 다음은 지남
    ExchangeRules.LineWindow w = ExchangeRules.lineWindow("DEFECT", got, "AMBIENT", found, end);
    assertThat(w.rule()).isEqualTo("DEFECT_AWARE_30D");
    assertThat(w.deadline()).isEqualTo(end);
    List<ExchangeRules.WindowLine> req =
        List.of(
            new ExchangeRules.WindowLine("L1", got, "AMBIENT"),
            new ExchangeRules.WindowLine("L3", null, "AMBIENT")); // 수령시각 모름 — 막지 않음
    assertThat(ExchangeRules.expiredLines("DEFECT", req, found, end)).isEmpty();
    List<ExchangeRules.Expired> late =
        ExchangeRules.expiredLines("DEFECT", req, found, end.plusMillis(1));
    assertThat(late).extracting(ExchangeRules.Expired::orderLineId).containsExactly("L1");
    assertThat(late.get(0).rule()).isEqualTo("DEFECT_AWARE_30D");
    assertThat(late.get(0).deadline()).isEqualTo(end);
    // 안 날이 없으면 3개월 지난 품목은 그대로 지남
    assertThat(ExchangeRules.expiredLines("DEFECT", req, null, end)).hasSize(1);
    assertThat(ExchangeRules.expiredLines("DEFECT", req, end))
        .extracting(ExchangeRules.Expired::rule)
        .containsExactly("DEFECT_3M");

    // 3개월 안이면 넘기는 장치는 쓰이지 않는다 — DEFECT_3M 그대로
    Instant withinThreeMonths = Instant.parse("2026-10-31T01:00:00Z");
    ExchangeRules.LineWindow still =
        ExchangeRules.lineWindow(
            "WRONG_ITEM", got, "CHILLED", LocalDate.parse("2026-10-30"), withinThreeMonths);
    assertThat(still.rule()).isEqualTo("DEFECT_3M");
    assertThat(still.deadline()).isEqualTo(Instant.parse("2026-11-01T01:00:00Z"));
    // 수령시각 모름 → 규칙·기한 없음
    assertThat(ExchangeRules.lineWindow("DEFECT", null, null, found, end))
        .isEqualTo(new ExchangeRules.LineWindow(null, null));

    // 입력 검사: 회사 잘못 사유만
    Instant today = Instant.parse("2026-12-11T03:00:00Z"); // 2026-12-11 12:00 KST
    List<Instant> receipts = List.of(got);
    for (String ok : List.of("DEFECT", "WRONG_ITEM", "NOT_AS_ADVERTISED", "DAMAGED_IN_DELIVERY")) {
      assertThat(ExchangeRules.lateDiscoveryRejection(ok, found, "상담 기록", receipts, today))
          .isNull();
    }
    for (String no : List.of("CHANGE_OF_MIND", "ADDRESS_ERROR", "OTHER")) {
      assertThat(ExchangeRules.lateDiscoveryRejection(no, found, "상담 기록", receipts, today))
          .isNotNull();
    }
    // 수령일(한국 날짜) 당일은 되고 그 전날은 안 된다
    assertThat(
            ExchangeRules.lateDiscoveryRejection(
                "DEFECT", LocalDate.parse("2026-08-01"), "메모", receipts, today))
        .isNull();
    assertThat(
            ExchangeRules.lateDiscoveryRejection(
                "DEFECT", LocalDate.parse("2026-07-31"), "메모", receipts, today))
        .contains("받은 날");
    // 한국 날짜로 잰다: 2026-08-01 00:30 KST(UTC 로는 07-31) 수령이면 07-31 은 안 된다
    assertThat(
            ExchangeRules.lateDiscoveryRejection(
                "DEFECT",
                LocalDate.parse("2026-07-31"),
                "메모",
                List.of(Instant.parse("2026-07-31T15:30:00Z")),
                today))
        .isNotNull();
    // 오늘(한국 날짜)까지, 내일은 안 된다 — 2026-12-11 23:30 KST(UTC 로는 같은 날 14:30)
    Instant lateTonight = Instant.parse("2026-12-11T14:30:00Z");
    assertThat(
            ExchangeRules.lateDiscoveryRejection(
                "DEFECT", LocalDate.parse("2026-12-11"), "메모", receipts, lateTonight))
        .isNull();
    assertThat(
            ExchangeRules.lateDiscoveryRejection(
                "DEFECT", LocalDate.parse("2026-12-12"), "메모", receipts, lateTonight))
        .contains("오늘");
    // 안 날·메모 필수, 메모 500자까지
    assertThat(ExchangeRules.lateDiscoveryRejection("DEFECT", null, "메모", receipts, today))
        .isNotNull();
    assertThat(ExchangeRules.lateDiscoveryRejection("DEFECT", found, " ", receipts, today))
        .isNotNull();
    assertThat(
            ExchangeRules.lateDiscoveryRejection("DEFECT", found, "가".repeat(500), receipts, today))
        .isNull();
    assertThat(
            ExchangeRules.lateDiscoveryRejection("DEFECT", found, "가".repeat(501), receipts, today))
        .isNotNull();
    // 수령시각을 모르면 수령일 검사는 하지 않는다
    assertThat(
            ExchangeRules.lateDiscoveryRejection(
                "DEFECT", LocalDate.parse("2020-01-01"), "메모", List.of(), today))
        .isNull();
  }

  @Test
  void resultStagesAccumulateAndCloseNeedsBoth() {
    // 단계 순서
    assertThat(code(() -> ExchangeRules.checkStage("WORK_REQUESTED", "SHIPPED", null)))
        .isEqualTo("OK");
    assertThat(code(() -> ExchangeRules.checkStage("WORK_REQUESTED", "SHIPPED", "SHIPPED")))
        .isEqualTo("INVALID_STATE");
    assertThat(code(() -> ExchangeRules.checkStage("PICKING_SHORTAGE", "CANCELLED", null)))
        .isEqualTo("INVALID_STATE");
    assertThat(code(() -> ExchangeRules.checkStage("PICKING_SHORTAGE", "CANCELLED", "CANCELLED")))
        .isEqualTo("INVALID_STATE");
    assertThat(code(() -> ExchangeRules.checkStage("PICKING_SHORTAGE", "SHIPPED", "SHIPPED")))
        .isEqualTo("VALIDATION_FAILED");
    assertThat(
            code(
                () ->
                    ExchangeRules.checkStage(
                        "PICKING_SHORTAGE", "PARTIALLY_CANCELLED", "PARTIALLY_CANCELLED")))
        .isEqualTo("OK");
    assertThat(code(() -> ExchangeRules.checkStage("PACKING", "SHIPPED", null)))
        .isEqualTo("VALIDATION_FAILED");
    // 쌓인 취소
    Map<String, Integer> approved = Map.of("L1", 2, "L2", 0, "L3", 2);
    assertThat(ExchangeRules.effectiveOutcome("SHIPPED", approved, Map.of())).isEqualTo("SHIPPED");
    assertThat(ExchangeRules.effectiveOutcome("PARTIALLY_CANCELLED", approved, Map.of("L1", 1)))
        .isEqualTo("PARTIALLY_CANCELLED");
    assertThat(
            ExchangeRules.effectiveOutcome(
                "PARTIALLY_CANCELLED", approved, Map.of("L1", 2, "L3", 2)))
        .isEqualTo("CANCELLED");
    assertThat(ExchangeRules.effectiveOutcome("CANCELLED", approved, Map.of()))
        .isEqualTo("CANCELLED");
    // 회수 끝 판정: 승인 수량(거절 줄 0 은 빼고) 모두 받음
    assertThat(
            ExchangeRules.pickupComplete(
                List.of(new ExchangeRules.PickupLine(2, 2), new ExchangeRules.PickupLine(0, 0))))
        .isTrue();
    assertThat(ExchangeRules.pickupComplete(List.of(new ExchangeRules.PickupLine(2, 1)))).isFalse();
    assertThat(ExchangeRules.pickupComplete(List.of(new ExchangeRules.PickupLine(0, 0)))).isFalse();
    // 종결은 둘 다
    assertThat(ExchangeRules.closeEffect("SHIPPED", false)).isNull();
    assertThat(ExchangeRules.closeEffect(null, true)).isNull();
    assertThat(ExchangeRules.closeEffect("SHIPPED", true).outcome()).isEqualTo("EXCHANGE_SHIPPED");
    assertThat(ExchangeRules.closeEffect("CANCELLED", true).claimState()).isEqualTo("CANCELLED");
  }

  @Test
  void resultOutcomesAndCancelledLines() {
    assertThat(ExchangeRules.resultEffect("SHIPPED").claimState()).isEqualTo("CLOSED");
    assertThat(ExchangeRules.resultEffect("CANCELLED").claimState()).isEqualTo("CANCELLED");
    assertThat(ExchangeRules.resultEffect("CANCELLED").outcome())
        .isEqualTo("EXCHANGE_OUT_OF_STOCK");
    Map<String, Integer> req = Map.of("L1", 2, "L3", 2);
    assertThat(ExchangeRules.cancelledQty("CANCELLED", List.of(), req)).isEqualTo(req);
    assertThat(
            ExchangeRules.cancelledQty(
                "PARTIALLY_CANCELLED", List.of(new CancelledLine("L1", 1)), req))
        .isEqualTo(Map.of("L1", 1));
    assertThat(code(() -> ExchangeRules.cancelledQty("PARTIALLY_CANCELLED", List.of(), req)))
        .isEqualTo("VALIDATION_FAILED");
    assertThat(
            code(
                () ->
                    ExchangeRules.cancelledQty(
                        "SHIPPED", List.of(new CancelledLine("L1", 1)), req)))
        .isEqualTo("VALIDATION_FAILED");
    assertThat(
            code(
                () ->
                    ExchangeRules.cancelledQty(
                        "PARTIALLY_CANCELLED", List.of(new CancelledLine("L1", 3)), req)))
        .isEqualTo("VALIDATION_FAILED");
    assertThat(
            code(
                () ->
                    ExchangeRules.cancelledQty(
                        "PARTIALLY_CANCELLED", List.of(new CancelledLine("L9", 1)), req)))
        .isEqualTo("VALIDATION_FAILED");
    assertThat(ExchangeRules.reshipmentRef("CLM-1")).isEqualTo("EX-CLM-1");
    assertThat(ExchangeRules.feeChargeRef("CLM-1")).isEqualTo("EXF-CLM-1");
  }

  @Test
  void photoTypeSniffedFromBytes() {
    assertThat(EvidencePhotoRules.photoType(new byte[] {(byte) 0xFF, (byte) 0xD8, (byte) 0xFF}))
        .contains("image/jpeg");
    assertThat(EvidencePhotoRules.photoProblem(new byte[0])).isPresent();
    assertThat(EvidencePhotoRules.photoProblem("hello".getBytes())).isPresent();
  }
}
