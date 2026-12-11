package com.pmart.order.orchestration.infrastructure;

import com.pmart.order.orchestration.domain.ReshipmentRules;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.time.Instant;
import java.util.List;
import java.util.Optional;
import org.jspecify.annotations.Nullable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

/**
 * 오배송 재발송 사가(V8, JDBC). 줄 묶음은 JSON 문자열 그대로 둔다(규칙 쪽이 읽고 쓴다). V13(2026-12-11): 교환 재발송(source
 * EXCHANGE) — 교환 클레임·품절 처리·라이더 요청사항·알린 결과. V14(2026-12-11): 교환 재발송 피킹 중 품절 — 받은 품절 사건({@code
 * reshipment_pick_shortage})·처리 중 묶음·취소 누계·포장 완료·알린 결과.
 */
@Repository
public class ReshipmentStore {

  public record ReshipmentRow(
      String sagaId,
      String caseId,
      @Nullable String deliveryId,
      @Nullable String orderId,
      @Nullable String mfcId,
      @Nullable String shipmentId,
      String linesJson,
      String reservedJson,
      String shortJson,
      int reserveAttempt,
      @Nullable String reservationId,
      @Nullable String fulfillmentId,
      @Nullable String claimId,
      String mode,
      String state,
      String currentStep,
      @Nullable String lastErrorStep,
      @Nullable String lastErrorCode,
      @Nullable String lastErrorMessage,
      @Nullable Instant confirmedAt,
      Instant startedAt,
      Instant updatedAt,
      @Nullable Instant finishedAt,
      String source,
      @Nullable String exchangeClaimId,
      @Nullable String outOfStockPreference,
      @Nullable String pickupNote,
      @Nullable String redeliveryNote,
      @Nullable String exchangeOutcome,
      String pickBatchJson,
      int pickBatchNo,
      String pickCancelledJson,
      @Nullable Instant pickFinishedAt,
      @Nullable String pickOutcome) {

    public boolean exchange() {
      return "EXCHANGE".equals(source);
    }
  }

  private final JdbcTemplate jdbc;

  public ReshipmentStore(JdbcTemplate jdbc) {
    this.jdbc = jdbc;
  }

  /** 같은 사건(caseId)이면 만들지 않는다. true = 새로 만듦. */
  public boolean insert(
      String sagaId,
      String caseId,
      String deliveryId,
      @Nullable String orderId,
      @Nullable Instant confirmedAt,
      String mode,
      String firstStep,
      Instant now) {
    return jdbc.update(
            "INSERT INTO reshipment_saga (saga_id, case_id, delivery_id, order_id, mode, source,"
                + " state, current_step, confirmed_at, started_at, updated_at) VALUES"
                + " (?,?,?,?,?,?,'RUNNING',?,?,?,?) ON CONFLICT (case_id) DO NOTHING",
            sagaId,
            caseId,
            deliveryId,
            orderId,
            mode,
            ReshipmentRules.sourceOf(caseId),
            firstStep,
            confirmedAt == null ? null : Timestamp.from(confirmedAt),
            Timestamp.from(now),
            Timestamp.from(now))
        == 1;
  }

  /**
   * 교환 재발송(2026-12-11, ADR-0087) — 같은 교환({@code EX-<claimId>})이면 만들지 않는다. 보낼 줄은 사건의 줄(주문 원장에서
   * 센터·상품명을 채우기 전). true = 새로 만듦.
   */
  public boolean insertExchange(
      String sagaId,
      String caseId,
      String claimId,
      String orderId,
      String linesJson,
      @Nullable String outOfStockPreference,
      @Nullable String pickupNote,
      @Nullable String redeliveryNote,
      @Nullable Instant approvedAt,
      String firstStep,
      Instant now) {
    return jdbc.update(
            "INSERT INTO reshipment_saga (saga_id, case_id, order_id, lines, mode, source,"
                + " exchange_claim_id, out_of_stock_preference, pickup_note, redelivery_note,"
                + " state, current_step, confirmed_at, started_at, updated_at) VALUES"
                + " (?,?,?,?::jsonb,'RESHIP','EXCHANGE',?,?,?,?,'RUNNING',?,?,?,?) ON CONFLICT"
                + " (case_id) DO NOTHING",
            sagaId,
            caseId,
            orderId,
            linesJson,
            claimId,
            outOfStockPreference,
            pickupNote,
            redeliveryNote,
            firstStep,
            approvedAt == null ? null : Timestamp.from(approvedAt),
            Timestamp.from(now),
            Timestamp.from(now))
        == 1;
  }

  public Optional<ReshipmentRow> find(String sagaId) {
    return jdbc
        .query("SELECT * FROM reshipment_saga WHERE saga_id = ?", (rs, i) -> row(rs), sagaId)
        .stream()
        .findFirst();
  }

  public Optional<ReshipmentRow> lock(String sagaId) {
    return jdbc
        .query(
            "SELECT * FROM reshipment_saga WHERE saga_id = ? FOR UPDATE SKIP LOCKED",
            (rs, i) -> row(rs),
            sagaId)
        .stream()
        .findFirst();
  }

  public Optional<ReshipmentRow> byCase(String caseId) {
    return jdbc
        .query("SELECT * FROM reshipment_saga WHERE case_id = ?", (rs, i) -> row(rs), caseId)
        .stream()
        .findFirst();
  }

  public List<ReshipmentRow> byOrder(String orderId) {
    return jdbc.query(
        "SELECT * FROM reshipment_saga WHERE order_id = ? ORDER BY started_at",
        (rs, i) -> row(rs),
        orderId);
  }

  public List<String> due(Instant stuckBefore) {
    return jdbc.queryForList(
        "SELECT saga_id FROM reshipment_saga WHERE state = 'RUNNING' AND updated_at < ?"
            + " ORDER BY updated_at LIMIT 100",
        String.class,
        Timestamp.from(stuckBefore));
  }

  /** 주문 찾음 — 주문·센터·출고·보낼 줄. */
  public void resolved(
      String sagaId,
      String orderId,
      String mfcId,
      String shipmentId,
      String linesJson,
      String shortJson,
      String nextStep,
      Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET order_id = ?, mfc_id = ?, shipment_id = ?, lines = ?::jsonb,"
            + " short_lines = ?::jsonb, current_step = ?, updated_at = ? WHERE saga_id = ?",
        orderId,
        mfcId,
        shipmentId,
        linesJson,
        shortJson,
        nextStep,
        Timestamp.from(at),
        sagaId);
  }

  /** 예약 결과 — 예약된 줄·못 보내는 줄·시도 수(줄여 다시 예약할 때). */
  public void reservation(
      String sagaId,
      @Nullable String reservationId,
      String reservedJson,
      String shortJson,
      int attempt,
      String step,
      Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET reservation_id = ?, reserved = ?::jsonb, short_lines ="
            + " ?::jsonb, reserve_attempt = ?, current_step = ?, updated_at = ? WHERE saga_id = ?",
        reservationId,
        reservedJson,
        shortJson,
        attempt,
        step,
        Timestamp.from(at),
        sagaId);
  }

  /** 교환 — 주문 원장에서 정한 품절 처리(결정 5). */
  public void preference(String sagaId, String outOfStockPreference) {
    jdbc.update(
        "UPDATE reshipment_saga SET out_of_stock_preference = ? WHERE saga_id = ?",
        outOfStockPreference,
        sagaId);
  }

  /** 교환 — 못 보내는 줄 환불 뒤(환불 클레임 기록) 결과 알리기로. */
  public void refunded(String sagaId, @Nullable String claimId, String step, Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET claim_id = COALESCE(?, claim_id), current_step = ?,"
            + " updated_at = ? WHERE saga_id = ?",
        claimId,
        step,
        Timestamp.from(at),
        sagaId);
  }

  /** 교환 — claim 에 알린 결과. */
  public void exchangeOutcome(String sagaId, String outcome) {
    jdbc.update(
        "UPDATE reshipment_saga SET exchange_outcome = ? WHERE saga_id = ?", outcome, sagaId);
  }

  public void work(String sagaId, String fulfillmentId, String step, Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET fulfillment_id = ?, current_step = ?, updated_at = ? WHERE"
            + " saga_id = ?",
        fulfillmentId,
        step,
        Timestamp.from(at),
        sagaId);
  }

  public void step(String sagaId, String step, Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET current_step = ?, updated_at = ? WHERE saga_id = ?",
        step,
        Timestamp.from(at),
        sagaId);
  }

  public void touch(String sagaId, Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET updated_at = ? WHERE saga_id = ?", Timestamp.from(at), sagaId);
  }

  public void finish(
      String sagaId,
      String state,
      @Nullable String claimId,
      @Nullable String errorStep,
      @Nullable String errorCode,
      @Nullable String errorMessage,
      Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET state = ?, claim_id = COALESCE(?, claim_id), last_error_step"
            + " = ?, last_error_code = ?, last_error_message = ?, updated_at = ?, finished_at = ?"
            + " WHERE saga_id = ?",
        state,
        claimId,
        errorStep,
        errorCode,
        errorMessage == null
            ? null
            : errorMessage.substring(0, Math.min(500, errorMessage.length())),
        Timestamp.from(at),
        Timestamp.from(at),
        sagaId);
  }

  // ---------- 교환 재발송 피킹 중 품절(V14) ----------

  /** 받은 품절 사건 한 건. */
  public record PickShortageRow(
      String eventId,
      String sagaId,
      @Nullable String fulfillmentId,
      String orderLineId,
      @Nullable String sku,
      int shortQty,
      @Nullable String reason,
      @Nullable Integer batchNo,
      Instant receivedAt) {}

  /** 행 잠금(기다림) — 사건 구독이 진행 중인 단계 트랜잭션이 끝나기를 기다린 뒤 상태를 본다(SKIP LOCKED 아님). */
  public Optional<ReshipmentRow> lockWait(String sagaId) {
    return jdbc
        .query(
            "SELECT * FROM reshipment_saga WHERE saga_id = ? FOR UPDATE",
            (rs, i) -> row(rs),
            sagaId)
        .stream()
        .findFirst();
  }

  /** 같은 사건이면 넣지 않는다. true = 새로 넣음. */
  public boolean insertPickShortage(
      String eventId,
      String sagaId,
      @Nullable String fulfillmentId,
      String orderLineId,
      @Nullable String sku,
      int shortQty,
      @Nullable String reason,
      Instant at) {
    return jdbc.update(
            "INSERT INTO reshipment_pick_shortage (event_id, saga_id, fulfillment_id,"
                + " order_line_id, sku, short_qty, reason, received_at) VALUES (?,?,?,?,?,?,?,?)"
                + " ON CONFLICT (event_id) DO NOTHING",
            eventId,
            sagaId,
            fulfillmentId,
            orderLineId,
            sku,
            shortQty,
            reason,
            Timestamp.from(at))
        == 1;
  }

  /** 아직 묶음으로 가져가지 않은 품절(받은 순서). */
  public List<PickShortageRow> pendingPickShortages(String sagaId) {
    return jdbc.query(
        "SELECT * FROM reshipment_pick_shortage WHERE saga_id = ? AND batch_no IS NULL"
            + " ORDER BY received_at, event_id",
        (rs, i) -> pickShortage(rs),
        sagaId);
  }

  public List<PickShortageRow> pickShortages(String sagaId) {
    return jdbc.query(
        "SELECT * FROM reshipment_pick_shortage WHERE saga_id = ? ORDER BY received_at, event_id",
        (rs, i) -> pickShortage(rs),
        sagaId);
  }

  /** 품절 묶음을 정한다 — 가져간 사건에 묶음 번호, 사가에 처리할 항목. */
  public void takePickBatch(
      String sagaId,
      List<String> eventIds,
      int batchNo,
      String batchJson,
      String step,
      Instant at) {
    for (String id : eventIds) {
      jdbc.update(
          "UPDATE reshipment_pick_shortage SET batch_no = ? WHERE event_id = ? AND saga_id = ?",
          batchNo,
          id,
          sagaId);
    }
    jdbc.update(
        "UPDATE reshipment_saga SET pick_batch = ?::jsonb, pick_batch_no = ?, current_step = ?,"
            + " updated_at = ? WHERE saga_id = ?",
        batchJson,
        batchNo,
        step,
        Timestamp.from(at),
        sagaId);
  }

  /** 묶음 환불까지 끝 — 취소 누계를 바꾸고 묶음을 비운다(환불 클레임 기록). */
  public void pickBatchDone(
      String sagaId, String cancelledJson, @Nullable String claimId, String step, Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET pick_cancelled = ?::jsonb, pick_batch = '[]'::jsonb, claim_id ="
            + " COALESCE(?, claim_id), current_step = ?, updated_at = ? WHERE saga_id = ?",
        cancelledJson,
        claimId,
        step,
        Timestamp.from(at),
        sagaId);
  }

  /** 재발송 포장이 끝났다(PackingFinished) — 그 뒤로는 피킹 중 품절이 없다. 처음 본 시각만. */
  public void pickFinished(String sagaId, Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET pick_finished_at = COALESCE(pick_finished_at, ?) WHERE"
            + " saga_id = ?",
        Timestamp.from(at),
        sagaId);
  }

  /** claim 에 알린 PICKING_SHORTAGE 결과. */
  public void pickOutcome(String sagaId, String outcome) {
    jdbc.update("UPDATE reshipment_saga SET pick_outcome = ? WHERE saga_id = ?", outcome, sagaId);
  }

  /** 끝난(COMPLETED) 교환 재발송 사가를 피킹 중 품절 처리로 다시 연다. */
  public void reopen(String sagaId, String step, Instant at) {
    jdbc.update(
        "UPDATE reshipment_saga SET state = 'RUNNING', current_step = ?, finished_at = NULL,"
            + " last_error_step = NULL, last_error_code = NULL, last_error_message = NULL,"
            + " updated_at = ? WHERE saga_id = ? AND state = 'COMPLETED'",
        step,
        Timestamp.from(at),
        sagaId);
  }

  private static PickShortageRow pickShortage(ResultSet rs) throws SQLException {
    int batch = rs.getInt("batch_no");
    Integer batchNo = rs.wasNull() ? null : batch;
    return new PickShortageRow(
        rs.getString("event_id"),
        rs.getString("saga_id"),
        rs.getString("fulfillment_id"),
        rs.getString("order_line_id"),
        rs.getString("sku"),
        rs.getInt("short_qty"),
        rs.getString("reason"),
        batchNo,
        rs.getTimestamp("received_at").toInstant());
  }

  private static ReshipmentRow row(ResultSet rs) throws SQLException {
    Timestamp f = rs.getTimestamp("finished_at");
    Timestamp c = rs.getTimestamp("confirmed_at");
    Timestamp p = rs.getTimestamp("pick_finished_at");
    return new ReshipmentRow(
        rs.getString("saga_id"),
        rs.getString("case_id"),
        rs.getString("delivery_id"),
        rs.getString("order_id"),
        rs.getString("mfc_id"),
        rs.getString("shipment_id"),
        rs.getString("lines"),
        rs.getString("reserved"),
        rs.getString("short_lines"),
        rs.getInt("reserve_attempt"),
        rs.getString("reservation_id"),
        rs.getString("fulfillment_id"),
        rs.getString("claim_id"),
        rs.getString("mode"),
        rs.getString("state"),
        rs.getString("current_step"),
        rs.getString("last_error_step"),
        rs.getString("last_error_code"),
        rs.getString("last_error_message"),
        c == null ? null : c.toInstant(),
        rs.getTimestamp("started_at").toInstant(),
        rs.getTimestamp("updated_at").toInstant(),
        f == null ? null : f.toInstant(),
        rs.getString("source"),
        rs.getString("exchange_claim_id"),
        rs.getString("out_of_stock_preference"),
        rs.getString("pickup_note"),
        rs.getString("redelivery_note"),
        rs.getString("exchange_outcome"),
        rs.getString("pick_batch"),
        rs.getInt("pick_batch_no"),
        rs.getString("pick_cancelled"),
        p == null ? null : p.toInstant(),
        rs.getString("pick_outcome"));
  }
}
