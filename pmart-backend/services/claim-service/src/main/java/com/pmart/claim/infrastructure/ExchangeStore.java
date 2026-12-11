package com.pmart.claim.infrastructure;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.time.Instant;
import java.time.LocalDate;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import org.jspecify.annotations.Nullable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

/**
 * 교환 부가 정보(V9 {@code claim_exchange}·{@code claim_exchange_line}, ADR-0087). 클레임·품목 본체는 {@link
 * ClaimStore}.
 */
@Repository
public class ExchangeStore {

  /**
   * @param approvalRequired 접수 때 정한 상담원 승인 필요(냉장·냉동·온도대 모름)
   * @param reshipmentState 승인 전 null, APPROVED / FULFILLMENT_CREATED / OUT_OF_STOCK
   */
  public record ExchangeRow(
      String claimId,
      boolean approvalRequired,
      @Nullable String pickupNote,
      @Nullable String redeliveryNote,
      @Nullable String reshipmentState,
      @Nullable String shipmentRef,
      @Nullable String sagaId,
      @Nullable String resultOutcome,
      @Nullable String decidedBy,
      @Nullable Instant pickupDoneAt,
      @Nullable String pickupDoneBy,
      @Nullable LocalDate discoveredAt,
      @Nullable String lateNote,
      @Nullable String lateRecordedBy) {

    /** 0.18.0 모양(안 날 없음). */
    public ExchangeRow(
        String claimId,
        boolean approvalRequired,
        @Nullable String pickupNote,
        @Nullable String redeliveryNote,
        @Nullable String reshipmentState,
        @Nullable String shipmentRef,
        @Nullable String sagaId,
        @Nullable String resultOutcome,
        @Nullable String decidedBy,
        @Nullable Instant pickupDoneAt,
        @Nullable String pickupDoneBy) {
      this(
          claimId,
          approvalRequired,
          pickupNote,
          redeliveryNote,
          reshipmentState,
          shipmentRef,
          sagaId,
          resultOutcome,
          decidedBy,
          pickupDoneAt,
          pickupDoneBy,
          null,
          null,
          null);
    }

    /** 0.17.0 모양(회수 끝 없음). */
    public ExchangeRow(
        String claimId,
        boolean approvalRequired,
        @Nullable String pickupNote,
        @Nullable String redeliveryNote,
        @Nullable String reshipmentState,
        @Nullable String shipmentRef,
        @Nullable String sagaId,
        @Nullable String resultOutcome,
        @Nullable String decidedBy) {
      this(
          claimId,
          approvalRequired,
          pickupNote,
          redeliveryNote,
          reshipmentState,
          shipmentRef,
          sagaId,
          resultOutcome,
          decidedBy,
          null,
          null,
          null,
          null,
          null);
    }

    /** 0.19.0 직원이 적은 "늦게 안 경우"(안 날·근거 메모·접수 직원)를 붙인다. */
    public ExchangeRow withLateDiscovery(
        @Nullable LocalDate discoveredAt, @Nullable String note, @Nullable String recordedBy) {
      return new ExchangeRow(
          claimId,
          approvalRequired,
          pickupNote,
          redeliveryNote,
          reshipmentState,
          shipmentRef,
          sagaId,
          resultOutcome,
          decidedBy,
          pickupDoneAt,
          pickupDoneBy,
          discoveredAt,
          note,
          recordedBy);
    }
  }

  /**
   * 품목 부가 정보 — 접수 때 온도대·묶음 단위·수령시각·기한, 재고 없어 취소한 수량(누계), 상담원 줄 거절 사유(0.18.0).
   *
   * @param windowRule GENERAL_7D / FRESH_24H / DEFECT_3M / DEFECT_AWARE_30D(0.19.0) (수령시각을 모르면
   *     null)
   */
  public record ExchangeLineRow(
      String claimLineId,
      @Nullable String storageType,
      int cancelledQty,
      int bundleSize,
      @Nullable String rejectReason,
      @Nullable Instant receivedAt,
      @Nullable Instant windowDeadlineAt,
      @Nullable String windowRule) {}

  /** 재발송 결과 한 단계(0.18.0). */
  public record ResultRow(String stage, String sagaId, String outcome) {}

  private final JdbcTemplate jdbc;

  public ExchangeStore(JdbcTemplate jdbc) {
    this.jdbc = jdbc;
  }

  public void insert(ExchangeRow x, List<ExchangeLineRow> lines, String claimId, Instant now) {
    jdbc.update(
        "INSERT INTO claim_exchange (claim_id, approval_required, pickup_note, redelivery_note,"
            + " discovered_at, late_note, late_recorded_by, created_at, updated_at)"
            + " VALUES (?,?,?,?,?,?,?,?,?)",
        x.claimId(),
        x.approvalRequired(),
        x.pickupNote(),
        x.redeliveryNote(),
        x.discoveredAt(),
        x.lateNote(),
        x.lateRecordedBy(),
        Timestamp.from(now),
        Timestamp.from(now));
    for (ExchangeLineRow l : lines) {
      jdbc.update(
          "INSERT INTO claim_exchange_line (claim_line_id, claim_id, storage_type, bundle_size,"
              + " received_at, window_deadline_at, window_rule) VALUES (?,?,?,?,?,?,?)",
          l.claimLineId(),
          claimId,
          l.storageType(),
          l.bundleSize(),
          ts(l.receivedAt()),
          ts(l.windowDeadlineAt()),
          l.windowRule());
    }
  }

  public Optional<ExchangeRow> find(String claimId) {
    return jdbc
        .query("SELECT * FROM claim_exchange WHERE claim_id = ?", (rs, i) -> row(rs), claimId)
        .stream()
        .findFirst();
  }

  /** claimLineId → 부가 정보. */
  public Map<String, ExchangeLineRow> lines(String claimId) {
    Map<String, ExchangeLineRow> out = new HashMap<>();
    jdbc.query(
        "SELECT * FROM claim_exchange_line WHERE claim_id = ?",
        rs -> {
          out.put(
              rs.getString("claim_line_id"),
              new ExchangeLineRow(
                  rs.getString("claim_line_id"),
                  rs.getString("storage_type"),
                  rs.getInt("cancelled_qty"),
                  rs.getInt("bundle_size"),
                  rs.getString("reject_reason"),
                  instant(rs.getTimestamp("received_at")),
                  instant(rs.getTimestamp("window_deadline_at")),
                  rs.getString("window_rule")));
        },
        claimId);
    return out;
  }

  /** 승인 → 재발송 시작(재발송 번호·승인자). */
  public void approve(String claimId, String shipmentRef, String decidedBy, Instant now) {
    jdbc.update(
        "UPDATE claim_exchange SET reshipment_state = 'APPROVED', shipment_ref = ?, decided_by = ?,"
            + " updated_at = ? WHERE claim_id = ?",
        shipmentRef,
        decidedBy,
        Timestamp.from(now),
        claimId);
  }

  public void reject(String claimId, String decidedBy, Instant now) {
    jdbc.update(
        "UPDATE claim_exchange SET decided_by = ?, updated_at = ? WHERE claim_id = ?",
        decidedBy,
        Timestamp.from(now),
        claimId);
  }

  /** 재발송 결과(사가·결과·재발송 상태·출고 번호). */
  public void result(
      String claimId,
      String sagaId,
      String outcome,
      String reshipmentState,
      @Nullable String shipmentRef,
      Instant now) {
    jdbc.update(
        "UPDATE claim_exchange SET saga_id = ?, result_outcome = ?, reshipment_state = ?,"
            + " shipment_ref = COALESCE(?, shipment_ref), updated_at = ? WHERE claim_id = ?",
        sagaId,
        outcome,
        reshipmentState,
        shipmentRef,
        Timestamp.from(now),
        claimId);
  }

  /** 재고 없어 취소한 수량을 더한다(0.18.0 — 작업 지시·피킹 중 품절 결과가 쌓인다). */
  public void addCancelled(String claimLineId, int qty) {
    jdbc.update(
        "UPDATE claim_exchange_line SET cancelled_qty = cancelled_qty + ? WHERE claim_line_id = ?",
        qty,
        claimLineId);
  }

  /** 상담원 줄 거절 사유(0.18.0 부분 승인). */
  public void rejectLine(String claimLineId, String reason) {
    jdbc.update(
        "UPDATE claim_exchange_line SET reject_reason = ? WHERE claim_line_id = ?",
        reason.length() <= 200 ? reason : reason.substring(0, 200),
        claimLineId);
  }

  /** 쌓인 결과(피킹 중 품절 뒤 — 사가는 그대로). */
  public void updateOutcome(String claimId, String outcome, String reshipmentState, Instant now) {
    jdbc.update(
        "UPDATE claim_exchange SET result_outcome = ?, reshipment_state = ?, updated_at = ?"
            + " WHERE claim_id = ?",
        outcome,
        reshipmentState,
        Timestamp.from(now),
        claimId);
  }

  /** 기존 상품 회수 끝(MFC 반납 또는 상담원 회수 종료). 이미 끝났으면 false. */
  public boolean pickupDone(String claimId, String by, Instant now) {
    return jdbc.update(
            "UPDATE claim_exchange SET pickup_done_at = ?, pickup_done_by = ?, updated_at = ?"
                + " WHERE claim_id = ? AND pickup_done_at IS NULL",
            Timestamp.from(now),
            by,
            Timestamp.from(now),
            claimId)
        == 1;
  }

  public Optional<ResultRow> result(String claimId, String stage) {
    return jdbc
        .query(
            "SELECT stage, saga_id, outcome FROM claim_exchange_result WHERE claim_id = ? AND stage = ?",
            (rs, i) ->
                new ResultRow(
                    rs.getString("stage"), rs.getString("saga_id"), rs.getString("outcome")),
            claimId,
            stage)
        .stream()
        .findFirst();
  }

  public void insertResult(
      String claimId,
      String stage,
      String sagaId,
      String outcome,
      @Nullable String shipmentRef,
      Instant now) {
    jdbc.update(
        "INSERT INTO claim_exchange_result (claim_id, stage, saga_id, outcome, shipment_ref,"
            + " applied_at) VALUES (?,?,?,?,?,?)",
        claimId,
        stage,
        sagaId,
        outcome,
        shipmentRef,
        Timestamp.from(now));
  }

  // ---------- 품목 실제 수령시각(0.18.0 — DeliveryCompleted) ----------

  /** 배송·주문 줄마다 한 번(같은 사건 재전달·재발행은 무시). */
  public void recordReceipt(
      String deliveryId,
      String orderLineId,
      String orderId,
      int qty,
      Instant deliveredAt,
      Instant now) {
    jdbc.update(
        "INSERT INTO claim_line_receipt (delivery_id, order_line_id, order_id, qty, delivered_at,"
            + " recorded_at) VALUES (?,?,?,?,?,?) ON CONFLICT (delivery_id, order_line_id) DO NOTHING",
        deliveryId,
        orderLineId,
        orderId,
        qty,
        Timestamp.from(deliveredAt),
        Timestamp.from(now));
  }

  /** 주문 줄 → 실제 수령시각(분할배송이면 그 줄의 가장 늦은 전달). 받은 기록이 없는 줄은 없다. */
  public Map<String, Instant> receivedAt(String orderId) {
    Map<String, Instant> out = new HashMap<>();
    jdbc.query(
        "SELECT order_line_id, MAX(delivered_at) AS at FROM claim_line_receipt WHERE order_id = ?"
            + " GROUP BY order_line_id",
        rs -> {
          out.put(rs.getString("order_line_id"), rs.getTimestamp("at").toInstant());
        },
        orderId);
    return out;
  }

  private static @Nullable Timestamp ts(@Nullable Instant i) {
    return i == null ? null : Timestamp.from(i);
  }

  private static @Nullable Instant instant(@Nullable Timestamp t) {
    return t == null ? null : t.toInstant();
  }

  private static ExchangeRow row(ResultSet rs) throws SQLException {
    return new ExchangeRow(
        rs.getString("claim_id"),
        rs.getBoolean("approval_required"),
        rs.getString("pickup_note"),
        rs.getString("redelivery_note"),
        rs.getString("reshipment_state"),
        rs.getString("shipment_ref"),
        rs.getString("saga_id"),
        rs.getString("result_outcome"),
        rs.getString("decided_by"),
        instant(rs.getTimestamp("pickup_done_at")),
        rs.getString("pickup_done_by"),
        rs.getObject("discovered_at", LocalDate.class),
        rs.getString("late_note"),
        rs.getString("late_recorded_by"));
  }
}
