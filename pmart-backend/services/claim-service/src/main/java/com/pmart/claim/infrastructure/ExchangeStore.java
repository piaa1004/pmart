package com.pmart.claim.infrastructure;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.time.Instant;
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
      @Nullable String decidedBy) {}

  /** 품목 부가 정보 — 접수 때 온도대, 재고 없어 취소한 수량. */
  public record ExchangeLineRow(
      String claimLineId, @Nullable String storageType, int cancelledQty) {}

  private final JdbcTemplate jdbc;

  public ExchangeStore(JdbcTemplate jdbc) {
    this.jdbc = jdbc;
  }

  public void insert(ExchangeRow x, List<ExchangeLineRow> lines, String claimId, Instant now) {
    jdbc.update(
        "INSERT INTO claim_exchange (claim_id, approval_required, pickup_note, redelivery_note,"
            + " created_at, updated_at) VALUES (?,?,?,?,?,?)",
        x.claimId(),
        x.approvalRequired(),
        x.pickupNote(),
        x.redeliveryNote(),
        Timestamp.from(now),
        Timestamp.from(now));
    for (ExchangeLineRow l : lines) {
      jdbc.update(
          "INSERT INTO claim_exchange_line (claim_line_id, claim_id, storage_type) VALUES (?,?,?)",
          l.claimLineId(),
          claimId,
          l.storageType());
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
                  rs.getInt("cancelled_qty")));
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

  public void cancelLine(String claimLineId, int qty) {
    jdbc.update(
        "UPDATE claim_exchange_line SET cancelled_qty = ? WHERE claim_line_id = ?",
        qty,
        claimLineId);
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
        rs.getString("decided_by"));
  }
}
