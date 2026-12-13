package com.pmart.mfc.inbound.application;

import com.pmart.common.messaging.EventEnvelope;
import com.pmart.common.messaging.EventEnvelopeCodec;
import com.pmart.common.messaging.EventPublisher;
import com.pmart.common.messaging.RequestIdempotency;
import com.pmart.common.messaging.RequestIdempotency.RequestKey;
import com.pmart.common.security.PmartPrincipal;
import com.pmart.common.web.CommandResponse;
import com.pmart.common.web.CommandStatus;
import com.pmart.common.web.ErrorCode;
import com.pmart.common.web.PmartException;
import com.pmart.mfc.inbound.infrastructure.InboundTaskStore;
import com.pmart.mfc.inbound.infrastructure.InventoryReceiptClient;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import org.jspecify.annotations.Nullable;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.core.type.TypeReference;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

/**
 * 회수품 반입(IV-10, 2026-11-08 사용자 결정: "환불 격리로 뒀다가 품질 검수, 적격이면 재배치").
 *
 * <ol>
 *   <li>반입 기록(SUBMITTED) → mfc-inventory 수령: 반품 위치에 **격리(QUARANTINED)** 로만(receiptId = 반입 ID, trfId
 *       = claimId, departureId = 회수 ID). 판매 가능 아님.
 *   <li>반영(APPLIED)되면 줄별 inventory lotId 를 받아 `ReturnItemReceived`(mfc.inbound.v1) → mfc-quality
 *       회수품 검수.
 *   <li>`ReturnInspected`(mfc.quality.v1) 의 RESALE 분 → 적치(PUTAWAY) 작업(반품 위치 → 선반, 진열 규칙은 inventory
 *       가 판정). DISPOSE 분은 quality 폐기 승인으로.
 * </ol>
 *
 * 냉장·냉동 회수품은 그 온도대 반품 칸에 둔다 — 줄마다 칸이 다를 수 있다(0.28.0). 온도대 판정은 inventory 가 한다.
 *
 * <p>환불(claim)은 여기서 하지 않는다 — claim 이 ReturnItemReceived·ReturnInspected 를 받아 처리(반품 클레임 구현 때).
 */
@Service
public class ReturnReceiptService {

  public static final String NOT_FOUND = "RETURN_RECEIPT_NOT_FOUND";
  private static final Logger log = LoggerFactory.getLogger(ReturnReceiptService.class);
  private static final TypeReference<List<Line>> LINES = new TypeReference<>() {};

  public record Line(
      @Nullable String orderLineId,
      String sku,
      int qty,
      @Nullable String sourceLotRef,
      @Nullable LocalDate expiryDate,
      @Nullable String conditionNote,
      @Nullable String evidenceRef,
      @Nullable String lotId,
      @Nullable String toLocation) {

    Line with(@Nullable String orderLine, int q) {
      return new Line(
          orderLine,
          sku,
          q,
          sourceLotRef,
          expiryDate,
          conditionNote,
          evidenceRef,
          lotId,
          toLocation);
    }
  }

  public record Command(
      String mfcId,
      String toLocationCode,
      @Nullable String claimId,
      @Nullable String returnPickupId,
      @Nullable String orderId,
      @Nullable Instant receivedAt,
      List<Line> lines,
      @Nullable String arrivalId) {}

  public record Row(
      String returnReceiptId,
      String mfcId,
      @Nullable String claimId,
      String returnPickupId,
      @Nullable String orderId,
      String toLocation,
      List<Line> lines,
      String state,
      @Nullable String commitId,
      @Nullable String rejectReason,
      String inspectionState,
      String receivedBy,
      Instant receivedAt,
      String purpose,
      @Nullable String caseId,
      @Nullable String originDeliveryId,
      @Nullable String arrivalId) {

    /** 줄을 둔 반품 칸(0.28.0) — 줄에 없으면 반입의 칸. */
    public String locationOf(Line l) {
      return l.toLocation() == null ? toLocation : l.toLocation();
    }

    /** 그 상품을 둔 반품 칸 — 검수 결과 줄에는 칸이 없어 상품으로 찾는다(같은 상품은 한 칸에만 받는다). */
    public String locationOfSku(String sku) {
      return lines.stream()
          .filter(l -> l.sku().equals(sku))
          .findFirst()
          .map(this::locationOf)
          .orElse(toLocation);
    }
  }

  private final JdbcTemplate jdbc;
  private final InventoryReceiptClient inventory;
  private final InboundTaskStore tasks;
  private final RequestIdempotency idempotency;
  private final EventPublisher events;
  private final EventEnvelopeCodec codec;
  private final ObjectMapper mapper;
  private final TransactionTemplate tx;
  private final Clock clock;
  private @Nullable ReturnArrivals arrivals;

  @org.springframework.beans.factory.annotation.Autowired
  void setArrivals(ReturnArrivals arrivals) {
    this.arrivals = arrivals;
  }

  public ReturnReceiptService(
      JdbcTemplate jdbc,
      InventoryReceiptClient inventory,
      InboundTaskStore tasks,
      RequestIdempotency idempotency,
      EventPublisher events,
      EventEnvelopeCodec codec,
      ObjectMapper mapper,
      PlatformTransactionManager txm,
      Clock clock) {
    this.jdbc = jdbc;
    this.inventory = inventory;
    this.tasks = tasks;
    this.idempotency = idempotency;
    this.events = events;
    this.codec = codec;
    this.mapper = mapper;
    this.tx = new TransactionTemplate(txm);
    this.clock = clock;
  }

  public CommandResponse record(String requestId, String sourceSystem, Command c) {
    String me = InboundTaskService.requireOperator(c.mfcId());
    if (c.toLocationCode() == null || c.toLocationCode().isBlank()) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "toLocationCode(반품 위치)가 필요합니다.");
    }
    if (c.lines().stream().anyMatch(l -> l.qty() < 1)) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "줄마다 수량은 1 이상입니다.");
    }
    requireOneLocationPerSku(c.toLocationCode(), c.lines());
    if (c.arrivalId() == null
        && (blank(c.claimId()) || blank(c.returnPickupId()) || c.lines().isEmpty())) {
      throw new PmartException(
          ErrorCode.VALIDATION_FAILED,
          "반납 도착 건(arrivalId)을 고르거나 claimId·returnPickupId·lines 를 보내 주세요.");
    }
    String id =
        idempotency
            .execute(
                new RequestKey(sourceSystem, requestId, "recordReturnReceipt", me),
                c,
                String.class,
                () -> {
                  String rid = "RRC-" + UUID.randomUUID();
                  Instant now = clock.instant();
                  Resolved v = resolve(c);
                  jdbc.update(
                      "INSERT INTO return_receipt (return_receipt_id, mfc_id, claim_id, return_pickup_id,"
                          + " order_id, to_location, lines, state, received_by, received_at, created_at,"
                          + " updated_at, purpose, case_id, origin_delivery_id, arrival_id)"
                          + " VALUES (?,?,?,?,?,?,?::jsonb,'SUBMITTED',?,?,?,?,?,?,?,?)",
                      rid,
                      c.mfcId(),
                      v.claimId(),
                      v.returnPickupId(),
                      v.orderId(),
                      c.toLocationCode(),
                      mapper.writeValueAsString(v.lines()),
                      me,
                      Timestamp.from(c.receivedAt() == null ? now : c.receivedAt()),
                      Timestamp.from(now),
                      Timestamp.from(now),
                      v.purpose(),
                      v.caseId(),
                      v.originDeliveryId(),
                      v.arrivalId());
                  if (v.arrivalId() != null) {
                    java.util.Objects.requireNonNull(arrivals).link(v.arrivalId(), rid);
                  }
                  log.info(
                      "회수품 반입 {} 기록 — {} 클레임 {} 반납 {} {}줄 by {}",
                      rid,
                      v.purpose(),
                      v.claimId(),
                      v.arrivalId(),
                      v.lines().size(),
                      me);
                  return rid;
                })
            .value();
    post(id);
    Row r = find(id);
    CommandStatus st =
        switch (r.state()) {
          case "APPLIED" -> CommandStatus.APPLIED;
          case "REJECTED" -> CommandStatus.REJECTED;
          default -> CommandStatus.UNKNOWN_RESULT;
        };
    return new CommandResponse(
        st,
        requestId,
        id,
        r.lines().stream().mapToInt(Line::qty).sum(),
        1,
        st == CommandStatus.UNKNOWN_RESULT,
        st == CommandStatus.UNKNOWN_RESULT ? "RETRY_SAME_KEY" : null,
        clock.instant());
  }

  /** 재고 수령(격리) — 아직 반영 안 된 반입만. 결과 모름은 같은 반입 ID 로 다시(재고는 receiptId 로 한 번). */
  private void post(String id) {
    Row r = find(id);
    if (!"SUBMITTED".equals(r.state()) && !"UNKNOWN_RESULT".equals(r.state())) {
      return;
    }
    List<Map<String, Object>> lines = new ArrayList<>();
    for (Line l : r.lines()) {
      Map<String, Object> m = new LinkedHashMap<>();
      m.put("sku", l.sku());
      m.put("normalQty", 0);
      m.put("quarantinedQty", l.qty());
      m.put("pendingQty", 0);
      m.put("toLocationCode", r.locationOf(l));
      m.put("sourceLotRef", l.sourceLotRef() == null ? "RET-" + refOf(r) : l.sourceLotRef());
      if (l.expiryDate() != null) {
        m.put("expiryDate", l.expiryDate().toString());
      }
      lines.add(m);
    }
    InventoryReceiptClient.Result res =
        inventory.postRaw(id, refOf(r), r.returnPickupId(), r.mfcId(), r.receivedAt(), lines);
    Instant now = clock.instant();
    switch (res) {
      case InventoryReceiptClient.Result.Posted p -> {
        Map<String, String> lotBySku = new LinkedHashMap<>();
        try {
          for (var rl : inventory.receiptLines(id)) {
            lotBySku.putIfAbsent(rl.sku(), rl.lotId());
          }
        } catch (RuntimeException e) {
          // 재고는 반영됐지만 LOT 을 모르면 검수·적치·폐기를 할 수 없다 — 다음에 같은 ID 로 다시(inventory 는 같은 commitId)
          log.warn("회수품 반입 {} lot 조회 실패 — 다시 확인한다: {}", id, e.getMessage());
          markUnknown(id, now);
          return;
        }
        List<Line> withLots =
            r.lines().stream()
                .map(
                    l ->
                        new Line(
                            l.orderLineId(),
                            l.sku(),
                            l.qty(),
                            l.sourceLotRef(),
                            l.expiryDate(),
                            l.conditionNote(),
                            l.evidenceRef(),
                            lotBySku.get(l.sku()),
                            l.toLocation()))
                .toList();
        tx.executeWithoutResult(
            s -> {
              int n =
                  jdbc.update(
                      "UPDATE return_receipt SET state = 'APPLIED', commit_id = ?, lines = ?::jsonb,"
                          + " updated_at = ? WHERE return_receipt_id = ? AND state IN ('SUBMITTED', 'UNKNOWN_RESULT')",
                      p.commitId(),
                      mapper.writeValueAsString(withLots),
                      Timestamp.from(now),
                      id);
              if (n == 1) {
                publishReceived(find(id));
                log.info("회수품 반입 {} 격리 반영 {}", id, p.commitId());
              }
            });
      }
      case InventoryReceiptClient.Result.Rejected rj ->
          jdbc.update(
              "UPDATE return_receipt SET state = 'REJECTED', reject_reason = ?, updated_at = ?"
                  + " WHERE return_receipt_id = ? AND state IN ('SUBMITTED', 'UNKNOWN_RESULT')",
              rj.reason(),
              Timestamp.from(now),
              id);
      default -> markUnknown(id, now);
    }
  }

  private void markUnknown(String id, Instant now) {
    jdbc.update(
        "UPDATE return_receipt SET state = 'UNKNOWN_RESULT', updated_at = ?"
            + " WHERE return_receipt_id = ? AND state IN ('SUBMITTED', 'UNKNOWN_RESULT')",
        Timestamp.from(now),
        id);
  }

  /** 결과를 모른 채 남은 반입을 같은 반입 ID 로 다시 보낸다(작업자가 화면을 나가 같은 키로 다시 보낼 수 없을 때). */
  void resendOpen(Instant before, int limit) {
    List<String> ids =
        jdbc.queryForList(
            "SELECT return_receipt_id FROM return_receipt WHERE state IN ('SUBMITTED', 'UNKNOWN_RESULT')"
                + " AND updated_at < ? ORDER BY updated_at LIMIT ?",
            String.class,
            Timestamp.from(before),
            limit);
    for (String id : ids) {
      try {
        post(id);
      } catch (RuntimeException e) {
        log.warn("회수품 반입 {} 다시 보내기 실패 — 다음 주기에: {}", id, e.getMessage());
      }
    }
  }

  private void publishReceived(Row r) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("returnReceiptId", r.returnReceiptId());
    if (r.claimId() != null) {
      p.put("claimId", r.claimId());
    }
    p.put("returnPickupId", r.returnPickupId());
    p.put("purpose", r.purpose());
    if (r.caseId() != null) {
      p.put("caseId", r.caseId());
    }
    if (r.originDeliveryId() != null) {
      p.put("originDeliveryId", r.originDeliveryId());
    }
    if (r.arrivalId() != null) {
      p.put("arrivalId", r.arrivalId());
    }
    if (r.orderId() != null) {
      p.put("orderId", r.orderId());
    }
    p.put("mfcId", r.mfcId());
    p.put(
        "lines",
        r.lines().stream()
            .map(
                l -> {
                  Map<String, Object> m = new LinkedHashMap<>();
                  m.put("sku", l.sku());
                  if (l.lotId() != null) {
                    m.put("lot", l.lotId());
                  }
                  m.put("qty", l.qty());
                  m.put("locationCode", r.locationOf(l));
                  if (l.orderLineId() != null) {
                    m.put("orderLineId", l.orderLineId());
                  }
                  return m;
                })
            .toList());
    p.put("receivedBy", r.receivedBy());
    p.put("receivedAt", r.receivedAt().toString());
    events.publish(
        codec.create(
            events.sourceSystem(),
            "ReturnItemReceived",
            1,
            "ReturnReceipt",
            r.returnReceiptId(),
            1,
            new EventEnvelope.Actor(EventEnvelope.ActorType.OPERATOR, r.receivedBy()),
            EventEnvelope.EventSource.REAL,
            p),
        SupplyRequestService.TOPIC);
  }

  /** ReturnInspected(mfc.quality.v1, inbox 트랜잭션 안) — RESALE 분 적치 작업, 검수 완료 표시. */
  public void onQualityEvent(EventEnvelope e) {
    if (!"ReturnInspected".equals(e.eventType())) {
      return;
    }
    JsonNode p = e.payload();
    String id = p.path("returnReceiptId").asString(null);
    if (id == null) {
      return;
    }
    Row r =
        jdbc
            .query(
                "SELECT * FROM return_receipt WHERE return_receipt_id = ? FOR UPDATE",
                (rs, i) -> row(rs),
                id)
            .stream()
            .findFirst()
            .orElse(null);
    if (r == null || "INSPECTED".equals(r.inspectionState())) {
      return;
    }
    Instant now = clock.instant();
    List<String> created = new ArrayList<>();
    List<String> quarantines = new ArrayList<>();
    int lineNo = 0;
    for (JsonNode l : p.path("lines")) {
      lineNo++;
      String disposition = l.path("disposition").asString();
      if ("DISPOSE".equals(disposition)) {
        // (0.17.0, IV-6) 폐기 대기 격리품은 격리 구역으로 — 반입한 사람에게(사용자 결정 2026-11-20)
        String lot = lotOf(r, l);
        if (lot != null && l.path("qty").asInt() > 0) {
          quarantines.add(
              tasks.insert(
                  "QUARANTINE_MOVE",
                  r.mfcId(),
                  id,
                  null,
                  l.path("sku").asString(),
                  lot,
                  r.locationOfSku(l.path("sku").asString()),
                  l.path("qty").asInt(),
                  "RETURN",
                  "RETURN:"
                      + id
                      + ":"
                      + p.path("inspectionId").asString(e.eventId().toString())
                      + ":"
                      + lineNo,
                  r.receivedBy(),
                  now));
        }
        continue;
      }
      if (!"RESALE".equals(disposition)) {
        continue;
      }
      String lot = l.path("lot").asString(null);
      if (lot == null) {
        lot =
            r.lines().stream()
                .filter(x -> x.sku().equals(l.path("sku").asString()))
                .map(Line::lotId)
                .filter(Objects::nonNull)
                .findFirst()
                .orElse(null);
      }
      if (lot == null) {
        log.warn("회수품 {} {} 재판매 적치 — lot 을 몰라 작업을 만들지 못함", id, l.path("sku").asString());
        continue;
      }
      created.add(
          tasks.insert(
              "PUTAWAY",
              r.mfcId(),
              id,
              null,
              l.path("sku").asString(),
              lot,
              r.locationOfSku(l.path("sku").asString()),
              l.path("qty").asInt(),
              now));
    }
    jdbc.update(
        "UPDATE return_receipt SET inspection_state = 'INSPECTED', updated_at = ? WHERE return_receipt_id = ?",
        Timestamp.from(now),
        id);
    log.info("회수품 {} 검수 결과 — 재판매 적치 작업 {}, 격리 이동 작업 {}", id, created, quarantines);
  }

  private static @Nullable String lotOf(Row r, JsonNode l) {
    String lot = l.path("lot").asString(null);
    if (lot != null) {
      return lot;
    }
    return r.lines().stream()
        .filter(x -> x.sku().equals(l.path("sku").asString()))
        .map(Line::lotId)
        .filter(Objects::nonNull)
        .findFirst()
        .orElse(null);
  }

  public Row view(String id) {
    Row r = find(id);
    PmartPrincipal p =
        PmartPrincipal.current()
            .orElseThrow(() -> new PmartException(ErrorCode.FORBIDDEN, "토큰이 필요합니다."));
    if (!p.isService()
        && (p.type() != PmartPrincipal.PrincipalType.OPERATOR || !p.canAccessCenter(r.mfcId()))) {
      throw new PmartException(ErrorCode.FORBIDDEN, "이 센터에 대한 권한이 없습니다.");
    }
    return r;
  }

  public List<String> putawayTasks(String id) {
    return jdbc.queryForList(
        "SELECT task_id FROM inbound_task WHERE receipt_id = ? AND task_type = 'PUTAWAY' ORDER BY created_at",
        String.class,
        id);
  }

  private Row find(String id) {
    return jdbc
        .query("SELECT * FROM return_receipt WHERE return_receipt_id = ?", (rs, i) -> row(rs), id)
        .stream()
        .findFirst()
        .orElseThrow(() -> PmartException.notFound(NOT_FOUND, "회수품 반입이 없습니다: " + id));
  }

  private Row row(ResultSet rs) throws SQLException {
    return new Row(
        rs.getString("return_receipt_id"),
        rs.getString("mfc_id"),
        rs.getString("claim_id"),
        rs.getString("return_pickup_id"),
        rs.getString("order_id"),
        rs.getString("to_location"),
        mapper.readValue(rs.getString("lines"), LINES),
        rs.getString("state"),
        rs.getString("commit_id"),
        rs.getString("reject_reason"),
        rs.getString("inspection_state"),
        rs.getString("received_by"),
        rs.getTimestamp("received_at").toInstant(),
        rs.getString("purpose"),
        rs.getString("case_id"),
        rs.getString("origin_delivery_id"),
        rs.getString("arrival_id"));
  }

  private record Resolved(
      @Nullable String claimId,
      String returnPickupId,
      @Nullable String orderId,
      String purpose,
      @Nullable String caseId,
      @Nullable String originDeliveryId,
      @Nullable String arrivalId,
      List<Line> lines) {}

  /**
   * 반납 도착 건이 있으면 그 값으로(본문 값은 같아야 한다), 없으면 본문 그대로(고객 반품). 기록 트랜잭션 안. arrivalId 없이 회수 ID 만 왔어도 그 센터에
   * 같은 회수의 도착 건이 있으면 잇는다 — 대기 목록에 남아 같은 물건을 두 번 받지 않게.
   */
  private Resolved resolve(Command c) {
    String arrivalId = c.arrivalId();
    if (arrivalId == null
        && arrivals != null
        && c.returnPickupId() != null
        && arrivals.exists(c.mfcId(), c.returnPickupId())) {
      arrivalId = c.returnPickupId();
    }
    if (arrivalId == null) {
      return new Resolved(
          c.claimId(),
          java.util.Objects.requireNonNull(c.returnPickupId()),
          c.orderId(),
          "CLAIM_RETURN",
          null,
          null,
          null,
          c.lines());
    }
    ReturnArrivals.Arrival a =
        java.util.Objects.requireNonNull(arrivals).lockWaiting(c.mfcId(), arrivalId);
    same("claimId", c.claimId(), a.claimId());
    same("returnPickupId", c.returnPickupId(), a.arrivalId());
    same("orderId", c.orderId(), a.orderId());
    List<Line> lines =
        c.lines().isEmpty()
            ? ReturnArrivals.linesOf(a)
            : ReturnArrivals.withOrderLines(c.lines(), a.lines());
    return new Resolved(
        a.claimId(),
        a.arrivalId(),
        a.orderId(),
        a.purpose(),
        a.caseId(),
        a.originDeliveryId(),
        a.arrivalId(),
        lines);
  }

  private static void same(String field, @Nullable String given, @Nullable String arrival) {
    if (given != null && !given.equals(arrival)) {
      throw new PmartException(
          ErrorCode.VALIDATION_FAILED, field + " 가 반납 도착 건과 다릅니다(" + arrival + ").");
    }
  }

  /** 재고 수령의 trfId·LOT 표기 — 클레임 > 오배송 사건 > 원래 배송 > 회수 배송. */
  private static String refOf(Row r) {
    if (r.claimId() != null) {
      return r.claimId();
    }
    if (r.caseId() != null) {
      return r.caseId();
    }
    return r.originDeliveryId() != null ? r.originDeliveryId() : r.returnPickupId();
  }

  /** 같은 상품을 두 칸에 나눠 받으면 검수 뒤 적치·격리 이동의 출발 칸을 정할 수 없다 — 온도대가 같으니 한 칸에 둔다. */
  static void requireOneLocationPerSku(String toLocation, List<Line> lines) {
    Map<String, String> bySku = new LinkedHashMap<>();
    for (Line l : lines) {
      if (l.toLocation() != null && l.toLocation().isBlank()) {
        throw new PmartException(ErrorCode.VALIDATION_FAILED, "줄의 반품 칸이 비어 있습니다.");
      }
      String at = l.toLocation() == null ? toLocation : l.toLocation();
      String other = bySku.putIfAbsent(l.sku(), at);
      if (other != null && !other.equals(at)) {
        throw new PmartException(
            ErrorCode.VALIDATION_FAILED,
            "같은 상품은 한 반품 칸에 둡니다: " + l.sku() + " (" + other + ", " + at + ").");
      }
    }
  }

  private static boolean blank(@Nullable String s) {
    return s == null || s.isBlank();
  }
}
