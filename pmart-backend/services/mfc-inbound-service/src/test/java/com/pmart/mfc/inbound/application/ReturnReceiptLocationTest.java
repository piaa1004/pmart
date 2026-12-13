package com.pmart.mfc.inbound.application;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatCode;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.pmart.common.web.PmartException;
import com.pmart.mfc.inbound.application.ReturnReceiptService.Line;
import com.pmart.mfc.inbound.application.ReturnReceiptService.Row;
import java.time.Instant;
import java.util.List;
import org.jspecify.annotations.Nullable;
import org.junit.jupiter.api.Test;

/** 온도대별 반품 칸(0.28.0) — 줄마다 칸, 없으면 반입의 칸. */
class ReturnReceiptLocationTest {

  private static Line line(String sku, @Nullable String to) {
    return new Line(null, sku, 1, null, null, null, null, null, to);
  }

  private static Row row(Line... lines) {
    return new Row(
        "RRC-1",
        "MFC-1",
        "CLM-1",
        "DLV-1",
        null,
        "RTN-A-01",
        List.of(lines),
        "APPLIED",
        null,
        null,
        "PENDING",
        "wrk-1",
        Instant.EPOCH,
        "CLAIM_RETURN",
        null,
        null,
        null);
  }

  @Test
  void eachLineKeepsItsCellAndFallsBackToTheReceiptCell() {
    Row r = row(line("MILK", "RTN-C-01"), line("CHIPS", null));
    assertThat(r.locationOf(r.lines().get(0))).isEqualTo("RTN-C-01");
    assertThat(r.locationOf(r.lines().get(1))).isEqualTo("RTN-A-01");
    // 검수 결과(상품 코드만 있음)로 적치·격리 이동의 출발 칸을 찾는다
    assertThat(r.locationOfSku("MILK")).isEqualTo("RTN-C-01");
    assertThat(r.locationOfSku("CHIPS")).isEqualTo("RTN-A-01");
    assertThat(r.locationOfSku("UNKNOWN")).isEqualTo("RTN-A-01");
  }

  @Test
  void splittingByOrderLineKeepsTheCell() {
    var out =
        ReturnArrivals.withOrderLines(
            List.of(new Line(null, "MILK", 3, null, null, null, null, null, "RTN-C-01")),
            List.of(
                new ReturnArrivals.ArrivalLine("OL-1", "MILK", 1),
                new ReturnArrivals.ArrivalLine("OL-2", "MILK", 2)));
    assertThat(out).extracting(Line::orderLineId).containsExactly("OL-1", "OL-2");
    assertThat(out).extracting(Line::toLocation).containsOnly("RTN-C-01");
  }

  @Test
  void oneProductGoesToOneCell() {
    assertThatCode(
            () ->
                ReturnReceiptService.requireOneLocationPerSku(
                    "RTN-A-01", List.of(line("MILK", "RTN-C-01"), line("CHIPS", null))))
        .doesNotThrowAnyException();
    assertThatThrownBy(
            () ->
                ReturnReceiptService.requireOneLocationPerSku(
                    "RTN-A-01", List.of(line("MILK", "RTN-C-01"), line("MILK", null))))
        .isInstanceOf(PmartException.class);
    assertThatThrownBy(
            () ->
                ReturnReceiptService.requireOneLocationPerSku(
                    "RTN-A-01", List.of(line("MILK", " "))))
        .isInstanceOf(PmartException.class);
  }
}
