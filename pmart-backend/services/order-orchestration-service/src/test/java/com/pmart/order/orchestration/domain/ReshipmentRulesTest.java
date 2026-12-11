package com.pmart.order.orchestration.domain;

import static org.assertj.core.api.Assertions.assertThat;

import com.pmart.order.orchestration.domain.ReshipmentRules.Line;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

class ReshipmentRulesTest {

  /** 사고·파손 실패만, 일반·오배송 재발송 배송만(2026-11-18). */
  @Test
  void reshipsOnlyIncidentOrDamageOfForwardOrReshipment() {
    assertThat(ReshipmentRules.reshipsOnFailure("FORWARD", "", "RIDER_INCIDENT")).isTrue();
    assertThat(ReshipmentRules.reshipsOnFailure("FORWARD", "", "DAMAGED")).isTrue();
    assertThat(
            ReshipmentRules.reshipsOnFailure(
                "RESHIPMENT", "MISDELIVERY_RESHIPMENT", "RIDER_INCIDENT"))
        .isTrue();
    assertThat(ReshipmentRules.reshipsOnFailure("FORWARD", "", "CUSTOMER_ABSENT")).isFalse();
    assertThat(ReshipmentRules.reshipsOnFailure("RETURN", "CLAIM_RETURN", "DAMAGED")).isFalse();
    assertThat(
            ReshipmentRules.reshipsOnFailure(
                "RESHIPMENT", "MISDELIVERY_REDELIVERY", "RIDER_INCIDENT"))
        .isFalse();
  }

  @Test
  void failedResendIsWhatHasNotReachedTheCustomer() {
    assertThat(ReshipmentRules.failedResendQty(2, 0, 0)).isEqualTo(2);
    assertThat(ReshipmentRules.failedResendQty(3, 1, 0)).isEqualTo(2);
    assertThat(ReshipmentRules.failedResendQty(2, 0, 2)).isZero();
    assertThat(ReshipmentRules.fromFailure(ReshipmentRules.failureRef("DLV-1"))).isTrue();
    assertThat(ReshipmentRules.fromFailure("CASE-1")).isFalse();
  }

  // ---------- 교환 재발송(2026-12-11, ADR-0087 결정 2·5) ----------

  static final List<Line> EXCHANGE =
      List.of(new Line("L1", "E-A", 2, "두부"), new Line("L2", "E-B", 1, "우유"));

  /** B 가용 0 — 센터 가용 부족 거절의 details. */
  static final List<Map<String, String>> B_OUT =
      List.of(Map.of("field", "E-B", "reason", "requestedQty=1;availableQty=0"));

  /** CANCEL_OOS_ONLY(또는 선택 없음): 재고 없는 품목만 뺀다 — 나머지는 보낸다. */
  @Test
  void cancelOosOnlyCutsOnlyShortLines() {
    for (String pref : new String[] {"CANCEL_OOS_ONLY", null}) {
      List<List<Line>> cut = ReshipmentRules.cutForShortage(pref, EXCHANGE, B_OUT);
      assertThat(cut).isNotNull();
      assertThat(cut.get(0)).containsExactly(new Line("L1", "E-A", 2, "두부"));
      assertThat(cut.get(1)).containsExactly(new Line("L2", "E-B", 1, "우유"));
    }
  }

  /** CANCEL_ALL: 하나라도 모자라면 이번 교환 전부를 못 보내는 줄로(아무것도 보내지 않음). */
  @Test
  void cancelAllCutsEveryExchangeLine() {
    List<List<Line>> cut = ReshipmentRules.cutForShortage("CANCEL_ALL", EXCHANGE, B_OUT);
    assertThat(cut).isNotNull();
    assertThat(cut.get(0)).isEmpty();
    assertThat(cut.get(1)).containsExactlyElementsOf(EXCHANGE);
    // details 를 해석할 수 없어도 CANCEL_ALL 은 전부 취소
    assertThat(ReshipmentRules.cutForShortage("CANCEL_ALL", EXCHANGE, List.of()).get(1)).hasSize(2);
    assertThat(ReshipmentRules.cutForShortage("CANCEL_OOS_ONLY", EXCHANGE, List.of())).isNull();
  }

  @Test
  void preferenceDefaultsToPartialCancel() {
    assertThat(ReshipmentRules.preference("CANCEL_ALL")).isEqualTo("CANCEL_ALL");
    assertThat(ReshipmentRules.preference("CANCEL_OOS_ONLY")).isEqualTo("CANCEL_OOS_ONLY");
    assertThat(ReshipmentRules.preference(null)).isEqualTo("CANCEL_OOS_ONLY");
    assertThat(ReshipmentRules.preference("CANCEL_ITEM")).isEqualTo("CANCEL_OOS_ONLY");
  }

  /** 교환은 끝(null) 대신 결과 알리기를 한 번 더, 그 뒤 끝. 오배송·전달 실패는 그대로. */
  @Test
  void exchangeEndsWithReportingResult() {
    String report = ReshipmentRules.REPORT_EXCHANGE_RESULT;
    assertThat(ReshipmentRules.next(ReshipmentRules.REQUEST_WORK, true, false, true))
        .isEqualTo(report);
    assertThat(ReshipmentRules.next(ReshipmentRules.REQUEST_WORK, true, false, false)).isNull();
    assertThat(ReshipmentRules.next(ReshipmentRules.REQUEST_WORK, true, true, true))
        .isEqualTo(ReshipmentRules.APPLY_SHORTAGE);
    assertThat(ReshipmentRules.next(ReshipmentRules.REQUEST_REFUND, false, true, true))
        .isEqualTo(report);
    assertThat(ReshipmentRules.next(ReshipmentRules.REQUEST_REFUND, false, true, false)).isNull();
    assertThat(ReshipmentRules.next(report, true, false, true)).isNull();
    assertThat(ReshipmentRules.next(ReshipmentRules.RESERVE_INVENTORY, false, true, true))
        .isEqualTo(ReshipmentRules.APPLY_SHORTAGE);
  }

  @Test
  void exchangeOutcomeFromShippedAndCancelledLines() {
    assertThat(ReshipmentRules.exchangeOutcome(true, false)).isEqualTo("SHIPPED");
    assertThat(ReshipmentRules.exchangeOutcome(true, true)).isEqualTo("PARTIALLY_CANCELLED");
    assertThat(ReshipmentRules.exchangeOutcome(false, true)).isEqualTo("CANCELLED");
    assertThat(ReshipmentRules.exchangeRef("CLM-1")).isEqualTo("EX-CLM-1");
    assertThat(ReshipmentRules.sourceOf("DF-DLV-1")).isEqualTo("DELIVERY_FAILURE");
    assertThat(ReshipmentRules.sourceOf("CASE-1")).isEqualTo("MISDELIVERY");
  }

  // ---------- 교환 재발송 피킹 중 품절(2026-12-11, claim 0.18.0 stage PICKING_SHORTAGE) ----------

  static final List<Line> RESERVED =
      List.of(new Line("L1", "E-A", 2, "두부"), new Line("L2", "E-B", 1, "우유"));

  /** 사용자 2026-12-11: CANCEL_ALL 은 집은 양과 상관없이 전체 취소 — 집은 양이 있으면 작업 지시 단위 중지(F-14). */
  @Test
  void cancelAllCancelsWholeExchangeEvenAfterPicking() {
    assertThat(ReshipmentRules.pickCancel("CANCEL_ALL", 0))
        .isEqualTo(ReshipmentRules.PickCancel.WHOLE_UNPICKED);
    assertThat(ReshipmentRules.pickCancel("CANCEL_ALL", 3))
        .isEqualTo(ReshipmentRules.PickCancel.WHOLE_STOP);
    assertThat(ReshipmentRules.pickCancel("CANCEL_OOS_ONLY", 3))
        .isEqualTo(ReshipmentRules.PickCancel.ITEMS_ONLY);
    assertThat(ReshipmentRules.pickCancel(null, 0))
        .isEqualTo(ReshipmentRules.PickCancel.ITEMS_ONLY);
  }

  /** CANCEL_ALL + 집은 양 없음: 남은 줄 전부 — 품절 수량은 결품 사유, 나머지는 집지 않은 예약 해제. */
  @Test
  void wholeCancelCancelsEveryRemainingLine() {
    List<ReshipmentRules.Cancel> batch =
        ReshipmentRules.pickBatch(
            true,
            RESERVED,
            List.of(),
            List.of(new ReshipmentRules.Shortage("L2", "E-B", 1, "SHORT")));
    assertThat(batch)
        .containsExactly(
            new ReshipmentRules.Cancel("L1", "E-A", 2, "PARTIAL_CLOSE_CANCELLED"),
            new ReshipmentRules.Cancel("L2", "E-B", 1, "OUT_OF_STOCK_CANCELLED"));
    // 한 줄 일부만 품절이어도 그 줄 나머지까지
    assertThat(
            ReshipmentRules.pickBatch(
                true,
                RESERVED,
                List.of(),
                List.of(new ReshipmentRules.Shortage("L1", "E-A", 1, "DAMAGED"))))
        .containsExactly(
            new ReshipmentRules.Cancel("L1", "E-A", 1, "OUT_OF_STOCK_CANCELLED"),
            new ReshipmentRules.Cancel("L1", "E-A", 1, "PARTIAL_CLOSE_CANCELLED"),
            new ReshipmentRules.Cancel("L2", "E-B", 1, "PARTIAL_CLOSE_CANCELLED"));
    assertThat(ReshipmentRules.perLine(batch))
        .containsExactly(new Line("L1", "E-A", 2, null), new Line("L2", "E-B", 1, null));
  }

  /** CANCEL_OOS_ONLY(또는 이미 집은 CANCEL_ALL): 받은 품절만, 그 줄의 남은 양까지(겹친 보고는 넘지 않음). */
  @Test
  void partialCancelTakesOnlyShortQtyUpToWhatIsLeft() {
    List<ReshipmentRules.Cancel> batch =
        ReshipmentRules.pickBatch(
            false,
            RESERVED,
            List.of(new Line("L1", "E-A", 1, null)),
            List.of(
                new ReshipmentRules.Shortage("L1", "E-A", 2, "SHORT"),
                new ReshipmentRules.Shortage("L2", "E-B", 1, "PARTIAL_CLOSE"),
                new ReshipmentRules.Shortage("L2", "E-B", 1, "SHORT"),
                new ReshipmentRules.Shortage("L9", "E-Z", 1, "SHORT")));
    assertThat(batch)
        .containsExactly(
            new ReshipmentRules.Cancel("L1", "E-A", 1, "OUT_OF_STOCK_CANCELLED"),
            new ReshipmentRules.Cancel("L2", "E-B", 1, "PARTIAL_CLOSE_CANCELLED"));
    assertThat(
            ReshipmentRules.pickBatch(
                true,
                RESERVED,
                RESERVED,
                List.of(new ReshipmentRules.Shortage("L1", "E-A", 1, "SHORT"))))
        .isEmpty();
  }

  /** claim 에는 한 번 — 취소가 있고, 처리할 품절이 없고, 남은 것이 없거나 포장이 끝났을 때. */
  @Test
  void pickingShortageIsReportedOnceWhenComplete() {
    List<Line> partly = List.of(new Line("L2", "E-B", 1, null));
    assertThat(ReshipmentRules.allCancelled(RESERVED, partly)).isFalse();
    assertThat(ReshipmentRules.pickOutcome(RESERVED, partly)).isEqualTo("PARTIALLY_CANCELLED");
    assertThat(ReshipmentRules.allCancelled(RESERVED, RESERVED)).isTrue();
    assertThat(ReshipmentRules.pickOutcome(RESERVED, RESERVED)).isEqualTo("CANCELLED");
    assertThat(ReshipmentRules.allCancelled(List.of(), List.of())).isFalse();

    // 부분 취소는 포장이 끝나야(더 품절이 나올 수 있다), 전부 취소면 바로
    assertThat(ReshipmentRules.pickReportDue(false, true, false, false, false)).isFalse();
    assertThat(ReshipmentRules.pickReportDue(false, true, false, false, true)).isTrue();
    assertThat(ReshipmentRules.pickReportDue(false, true, false, true, false)).isTrue();
    // 처리할 품절이 남았거나, 취소가 없거나, 이미 알렸으면 아니다
    assertThat(ReshipmentRules.pickReportDue(false, true, true, true, true)).isFalse();
    assertThat(ReshipmentRules.pickReportDue(false, false, false, false, true)).isFalse();
    assertThat(ReshipmentRules.pickReportDue(true, true, false, true, true)).isFalse();

    assertThat(ReshipmentRules.exchangeCase("EX-CLM-1")).isTrue();
    assertThat(ReshipmentRules.exchangeCase("CASE-1")).isFalse();
    assertThat(ReshipmentRules.exchangeCase(null)).isFalse();
    assertThat(ReshipmentRules.pickReportRequestId("SAGA-R-1"))
        .isEqualTo("SAGA-R-1:REPORT_EXCHANGE_RESULT:PICKING_SHORTAGE");
    assertThat(ReshipmentRules.pickRequestId("SAGA-R-1", ReshipmentRules.PICK_REFUND, 2))
        .isEqualTo("SAGA-R-1:PICK_REFUND:2");
  }
}
