package com.pmart.mfc.quality.domain;

import static org.assertj.core.api.Assertions.assertThat;

import com.pmart.mfc.quality.domain.ReturnInspectionRules.LineRef;
import java.util.List;
import org.junit.jupiter.api.Test;

/** 회수품 검수 규칙(2026-12-13) — 클레임 없는 회수품의 claimId, 다시 검수, LOT 모르는 폐기 줄. */
class ReturnInspectionRulesTest {

  @Test
  void missingOrBlankClaimIdIsNotCompared() {
    assertThat(ReturnInspectionRules.claimMismatch(null, null)).isFalse();
    assertThat(ReturnInspectionRules.claimMismatch(null, "CLM-1")).isFalse();
    assertThat(ReturnInspectionRules.claimMismatch("", null)).isFalse(); // 오배송 회수에 빈 값
    assertThat(ReturnInspectionRules.claimMismatch("  ", "CLM-1")).isFalse();
    assertThat(ReturnInspectionRules.claimMismatch("CLM-1", "CLM-1")).isFalse();
    assertThat(ReturnInspectionRules.claimMismatch("CLM-1", "CLM-2")).isTrue();
    assertThat(ReturnInspectionRules.claimMismatch("CLM-1", null)).isTrue();
    assertThat(ReturnInspectionRules.claimMismatch("CLM-1", "")).isTrue();
    assertThat(ReturnInspectionRules.blankToNull(" ")).isNull();
    assertThat(ReturnInspectionRules.blankToNull("CLM-1")).isEqualTo("CLM-1");
  }

  @Test
  void onlyRejectedInspectionsAllowANewOne() {
    assertThat(ReturnInspectionRules.acceptsNewInspection(List.of())).isTrue();
    assertThat(ReturnInspectionRules.acceptsNewInspection(List.of("REJECTED"))).isTrue();
    assertThat(ReturnInspectionRules.acceptsNewInspection(List.of("REJECTED", "REJECTED")))
        .isTrue();
    assertThat(ReturnInspectionRules.acceptsNewInspection(List.of("REJECTED", "APPLIED")))
        .isFalse();
    assertThat(ReturnInspectionRules.acceptsNewInspection(List.of("UNKNOWN_RESULT"))).isFalse();
    assertThat(ReturnInspectionRules.acceptsNewInspection(List.of("SUBMITTED"))).isFalse();
    assertThat(ReturnInspectionRules.acceptsNewInspection(List.of("APPLIED"))).isFalse();
  }

  @Test
  void disposeLinesNeedLotAndLocation() {
    LineRef ok = new LineRef("E-1", "DISPOSE", "LOT-1", "RTN-A-01");
    LineRef resaleNoLot = new LineRef("E-2", "RESALE", null, null);
    assertThat(ReturnInspectionRules.disposeLineWithoutLot(List.of(ok, resaleNoLot))).isNull();
    assertThat(
            ReturnInspectionRules.disposeLineWithoutLot(
                List.of(ok, new LineRef("E-3", "DISPOSE", null, "RTN-A-01"))))
        .isEqualTo("E-3");
    assertThat(
            ReturnInspectionRules.disposeLineWithoutLot(
                List.of(new LineRef("E-4", "DISPOSE", "LOT-4", null))))
        .isEqualTo("E-4");
    assertThat(
            ReturnInspectionRules.disposeLineWithoutLot(
                List.of(new LineRef("E-5", "DISPOSE", " ", "RTN-A-01"))))
        .isEqualTo("E-5");
    assertThat(ReturnInspectionRules.disposeLineWithoutLot(List.of())).isNull();
  }
}
