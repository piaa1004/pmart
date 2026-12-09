package com.pmart.cdc.quality.domain;

import static org.assertj.core.api.Assertions.assertThat;

import com.pmart.cdc.quality.domain.HqApprovalRules.Line;
import com.pmart.cdc.quality.domain.HqApprovalRules.Price;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

/** CDC 본사 재고 승인 기준 — 손실 금액 또는 한 SKU 수량이 기준 이상이면 본사, 단가 없는 감소는 미평가로 본사. */
class HqApprovalRulesTest {

  static final long LOSS = 100_000;
  static final int QTY = 50;

  @Test
  void smallPricedLossStaysWithCenter() {
    var a =
        HqApprovalRules.assess(
            List.of(new Line("B-1", 3, 3)), Map.of("B-1", new Price(10_000, 7)), LOSS, QTY);
    assertThat(a.hqRequired()).isFalse();
    assertThat(a.loss()).isEqualTo(30_000);
    assertThat(a.reasons()).isEmpty();
    assertThat(a.lines().get(0)).containsEntry("requestedAmount", 30_000L);
  }

  @Test
  void lossAtThresholdNeedsHq() {
    var a =
        HqApprovalRules.assess(
            List.of(new Line("B-1", 10, 10)), Map.of("B-1", new Price(10_000, 1)), LOSS, QTY);
    assertThat(a.hqRequired()).isTrue();
    assertThat(a.reasons()).anySatisfy(r -> assertThat(r).contains("손실 100000원"));
  }

  @Test
  void skuQuantityAtThresholdNeedsHqEvenWithoutLoss() {
    // 늘어나는 정정(감소 0)이라도 수량 기준은 본다
    var a =
        HqApprovalRules.assess(
            List.of(new Line("B-2", QTY, 0)), Map.of("B-2", new Price(100, 1)), LOSS, QTY);
    assertThat(a.hqRequired()).isTrue();
    assertThat(a.loss()).isZero();
  }

  @Test
  void unpricedDecreaseIsNotGuessedAndGoesToHq() {
    var a = HqApprovalRules.assess(List.of(new Line("B-3", 1, 1)), Map.of(), LOSS, QTY);
    assertThat(a.hqRequired()).isTrue();
    assertThat(a.loss()).isZero(); // 근거 없는 금액을 만들지 않는다
    @SuppressWarnings("unchecked")
    Map<String, Object> attrs = (Map<String, Object>) a.lines().get(0).get("attributes");
    assertThat(attrs).containsEntry("unpriced", true);
  }

  @Test
  void sameSkuLinesAreMergedBeforeJudging() {
    var a =
        HqApprovalRules.assess(
            List.of(new Line("B-1", 30, 0), new Line("B-1", 20, 0)),
            Map.of("B-1", new Price(1, 1)),
            LOSS,
            QTY);
    assertThat(a.lines()).hasSize(1);
    assertThat(a.lines().get(0)).containsEntry("requestedQty", 50);
    assertThat(a.hqRequired()).isTrue();
  }

  @Test
  void executionMustStayInsideApprovedQuantities() {
    assertThat(HqApprovalRules.outOfScope(List.of(new Line("B-1", 5, 5)), Map.of("B-1", 5)))
        .isNull();
    assertThat(HqApprovalRules.outOfScope(List.of(new Line("B-1", 6, 6)), Map.of("B-1", 5)))
        .contains("새 승인이 필요합니다");
    assertThat(HqApprovalRules.outOfScope(List.of(new Line("B-9", 1, 1)), Map.of("B-1", 5)))
        .contains("승인에 없는 SKU");
  }
}
