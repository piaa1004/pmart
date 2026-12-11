package com.pmart.claim.domain;

import static org.assertj.core.api.Assertions.assertThat;

import com.pmart.claim.domain.ExchangeRules.CancelledLine;
import com.pmart.claim.domain.ExchangeRules.Requested;
import com.pmart.claim.domain.ReturnRules.OrderLine;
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
  void decisionsMustBeUniform() {
    assertThat(ExchangeRules.uniformDecision(List.of("APPROVED", "APPROVED")))
        .isEqualTo("APPROVED");
    assertThat(code(() -> ExchangeRules.uniformDecision(List.of("APPROVED", "REJECTED"))))
        .isEqualTo("VALIDATION_FAILED");
    assertThat(code(() -> ExchangeRules.uniformDecision(List.of()))).isEqualTo("VALIDATION_FAILED");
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
