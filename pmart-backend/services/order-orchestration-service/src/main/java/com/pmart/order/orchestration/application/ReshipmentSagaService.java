package com.pmart.order.orchestration.application;

import com.pmart.common.messaging.EventEnvelope;
import com.pmart.common.web.PmartException;
import com.pmart.order.orchestration.domain.CancellationRules;
import com.pmart.order.orchestration.domain.ReshipmentRules;
import com.pmart.order.orchestration.domain.ReshipmentRules.Line;
import com.pmart.order.orchestration.domain.ShortageRules;
import com.pmart.order.orchestration.infrastructure.Participants;
import com.pmart.order.orchestration.infrastructure.Participants.Ok;
import com.pmart.order.orchestration.infrastructure.Participants.Rejected;
import com.pmart.order.orchestration.infrastructure.Participants.Result;
import com.pmart.order.orchestration.infrastructure.ReshipmentStore;
import com.pmart.order.orchestration.infrastructure.ReshipmentStore.ReshipmentRow;
import java.time.Clock;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import org.jspecify.annotations.Nullable;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.client.HttpClientErrorException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

/**
 * 오배송 재발송 사가(2026-11-16 — ADR-0052 결정 4·5, 사용자 "새상품 재배차 서비스 넣어" → "전부 PR로"). 오배송 확인(case
 * MisdeliveryConfirmed, platform.case.v1)마다 하나 — 같은 상품·수량을 MFC 에서 다시 확보·피킹·포장해 원주소로(고객 비용 0원), 재고가
 * 모자란 품목은 그 품목만 부분 취소·환불. 회수(DD-2)는 delivery-dispatch 가 같은 사건으로 따로 한다.
 *
 * <ol>
 *   <li>RESOLVE_ORDER: 사건에 orderId 가 없으면 dispatch 배정 조회로. 주문 원장에서 보낼 줄(원수량 − 출고 전 취소 − 이미 재발송).
 *   <li>RECORD_RESHIPMENT: order 수량 원장 RESHIPMENT(미이행·재발송 +q — 같은 수량을 재발송과 환불로 겹치지 않게).
 *   <li>RESERVE_INVENTORY: 재고 예약. 부족(INSUFFICIENT_STOCK)이면 details 의 가용·적격 수량까지 줄여 다시(키는 시도마다).
 *   <li>CONFIRM_RESERVATION → REQUEST_WORK: mfc-fulfillment 재발송 작업 지시(kind RESHIPMENT, 출고 {@code
 *       <orderId>-RS-…}) — 점원이 피킹·포장·배차 요청하면 배송은 평소대로(delivery-dispatch 가 재발송 배송으로 표시).
 *   <li>APPLY_SHORTAGE → REQUEST_REFUND: 못 보내는 줄 order SHORTAGE + claim 부분 환불.
 * </ol>
 *
 * 하위 명령 키 {@code sagaId:단계}. 업무 거절은 상신(ESCALATED — 수동), 결과 모름·미전달은 같은 키로 sweep 이 다시.
 *
 * <p>교환 재발송(2026-12-11, ADR-0087 결정 2·5·6): claim ExchangeReshipmentApproved(order.claim.v1)로 같은
 * 사가(mode RESHIP, source EXCHANGE, case_id {@code EX-<claimId>})를 연다. 보낼 줄은 사건의 줄(같은 SKU·수량 — 배송 조회
 * 없음), 재고가 모자라면 주문 때 고른 품절 처리대로(CANCEL_ALL 이면 이번 교환 전부 취소·환불), 마지막에 REPORT_EXCHANGE_RESULT(claim
 * exchange-results). 라이더 요청사항은 작업 지시 계약에 칸이 없어 사가 행에만 둔다.
 */
@Service
public class ReshipmentSagaService {

  private static final Logger log = LoggerFactory.getLogger(ReshipmentSagaService.class);

  private final ReshipmentStore store;
  private final Participants participants;
  private final TransactionTemplate tx;
  private final ExecutorService executor;
  private final OrchestrationProperties props;
  private final ObjectMapper mapper;
  private final Clock clock;

  public ReshipmentSagaService(
      ReshipmentStore store,
      Participants participants,
      TransactionTemplate tx,
      ExecutorService sagaExecutor,
      OrchestrationProperties props,
      ObjectMapper mapper,
      Clock clock) {
    this.store = store;
    this.participants = participants;
    this.tx = tx;
    this.executor = sagaExecutor;
    this.props = props;
    this.mapper = mapper;
    this.clock = clock;
  }

  /** platform.case.v1 — MisdeliveryConfirmed 로 시작(inbox 트랜잭션 안). 다른 사건은 지나간다. 커밋 뒤 진행. */
  public void onCaseEvent(EventEnvelope e) {
    if (!"MisdeliveryConfirmed".equals(e.eventType())) {
      return;
    }
    JsonNode p = e.payload();
    Instant after = props.reshipment().startCasesConfirmedAfter();
    Instant confirmed = instant(p, "confirmedAt");
    if (after == null || (confirmed != null && confirmed.isBefore(after))) {
      return; // 전환 시각 전 사건(새 구독 그룹이 토픽 처음부터 읽을 때) — 설정이 없으면 시작하지 않는다
    }
    String caseId = p.path("caseId").asString("");
    String deliveryId = p.path("deliveryId").asString("");
    // ADR-0065(2026-11-16): 라이더·시스템 잘못(또는 귀책 없는 예전 사건) — 고객 선택 REFUND 면 전 품목 환불, 아니면 재발송.
    // 고객 잘못 — REFUND 면 회수 후 상품값 − 9,000원 환불(CUSTOMER_REFUND), 다시 배송(REDELIVER)은 이 사가가 아니다(배송·결제)
    boolean customer = "CUSTOMER".equals(p.path("fault").asString(""));
    boolean refund = "REFUND".equals(p.path("resolution").asString(""));
    if (customer && !refund) {
      log.info("오배송 확인 {} — 고객 잘못·다시 배송: 재발송 사가 아님", caseId);
      return;
    }
    String mode = customer ? "CUSTOMER_REFUND" : refund ? "REFUND" : "RESHIP";
    if (caseId.isBlank() || deliveryId.isBlank()) {
      log.warn("오배송 확인 사건 {} 에 caseId·deliveryId 가 없어 재발송 안 함", e.eventId());
      return;
    }
    String sagaId = "SAGA-R-" + UUID.randomUUID();
    if (!store.insert(
        sagaId,
        caseId,
        deliveryId,
        p.path("orderId").asString(null),
        confirmed,
        mode,
        ReshipmentRules.RESOLVE_ORDER,
        clock.instant())) {
      return;
    }
    log.info("오배송 재발송 사가 {} 시작({}) — 사건 {} 배송 {}", sagaId, mode, caseId, deliveryId);
    TransactionSynchronizationManager.registerSynchronization(
        new TransactionSynchronization() {
          @Override
          public void afterCommit() {
            kick(sagaId);
          }
        });
  }

  /**
   * delivery.delivery.v1 — 전달 실패 확정(execution DeliveryFailed) 중 사고·파손(2026-11-18 사용자 "사고나면 재배송해야지.
   * 음식이 어떤 상태일줄 알고", "파손도 재배송")이면 새 상품 재발송(RESHIP — 고객 비용 0원). 실패한 상품은 delivery 가 따로 반납한다. 근거 ID =
   * {@code DF-<deliveryId>}(실패한 배송마다 하나). 다른 사건은 지나간다.
   */
  public void onDeliveryEvent(EventEnvelope e) {
    if (!"DeliveryFailed".equals(e.eventType())) {
      return;
    }
    JsonNode p = e.payload();
    String deliveryId = p.path("deliveryId").asString("");
    String reason = p.path("reason").asString("");
    if (deliveryId.isBlank()
        || !ReshipmentRules.reshipsOnFailure(
            p.path("deliveryType").asString(""), p.path("purpose").asString(""), reason)) {
      return;
    }
    Instant after = props.reshipment().startCasesConfirmedAfter();
    Instant failedAt = instant(p, "failedAt");
    if (after == null || (failedAt != null && failedAt.isBefore(after))) {
      return; // 전환 시각 전 사건 — 설정이 없으면 시작하지 않는다(오배송 재발송과 같은 기준)
    }
    String ref = ReshipmentRules.failureRef(deliveryId);
    String sagaId = "SAGA-R-" + UUID.randomUUID();
    if (!store.insert(
        sagaId,
        ref,
        deliveryId,
        p.path("orderId").asString(null),
        failedAt,
        "RESHIP",
        ReshipmentRules.RESOLVE_ORDER,
        clock.instant())) {
      return;
    }
    log.info("전달 실패({}) 재발송 사가 {} 시작 — 배송 {}", reason, sagaId, deliveryId);
    TransactionSynchronizationManager.registerSynchronization(
        new TransactionSynchronization() {
          @Override
          public void afterCommit() {
            kick(sagaId);
          }
        });
  }

  /**
   * order.claim.v1 — ExchangeReshipmentApproved(교환 승인, 2026-12-11 ADR-0087 결정 2)로 교환 재발송 사가를
   * 연다(inbox 트랜잭션 안). 같은 교환은 사가 하나({@code EX-<claimId>}). 다른 사건은 지나간다. 커밋 뒤 진행.
   */
  public void onClaimEvent(EventEnvelope e) {
    if (!"ExchangeReshipmentApproved".equals(e.eventType())) {
      return;
    }
    JsonNode p = e.payload();
    String claimId = p.path("claimId").asString("");
    String orderId = p.path("orderId").asString("");
    List<Line> lines = new ArrayList<>();
    for (JsonNode l : p.path("lines")) {
      String lineId = l.path("orderLineId").asString("");
      int qty = l.path("qty").asInt(0);
      if (!lineId.isBlank() && qty > 0) {
        lines.add(new Line(lineId, l.path("sku").asString(""), qty, null));
      }
    }
    if (claimId.isBlank() || orderId.isBlank() || lines.isEmpty()) {
      log.warn("교환 승인 사건 {} 에 claimId·orderId·줄이 없어 재발송 안 함", e.eventId());
      return;
    }
    String ref = ReshipmentRules.exchangeRef(claimId);
    String sagaId = "SAGA-R-" + UUID.randomUUID();
    if (!store.insertExchange(
        sagaId,
        ref,
        claimId,
        orderId,
        json(lines),
        null, // 품절 처리는 RESOLVE_ORDER 가 주문 원장(order 0.29.0)에서 읽는다
        note(p, "pickupNote"),
        note(p, "redeliveryNote"),
        instant(p, "approvedAt"),
        ReshipmentRules.RESOLVE_ORDER,
        clock.instant())) {
      return;
    }
    log.info("교환 재발송 사가 {} 시작 — 클레임 {} 주문 {} {}줄", sagaId, claimId, orderId, lines.size());
    TransactionSynchronizationManager.registerSynchronization(
        new TransactionSynchronization() {
          @Override
          public void afterCommit() {
            kick(sagaId);
          }
        });
  }

  /** 라이더 요청사항(각 50자, 결정 6) — 비면 null. 개인정보가 섞일 수 있어 로그에 남기지 않는다. */
  private static @Nullable String note(JsonNode p, String field) {
    String v = p.path(field).asString(null);
    if (v == null || v.isBlank()) {
      return null;
    }
    v = v.strip();
    return v.length() > 50 ? v.substring(0, 50) : v;
  }

  void kick(String sagaId) {
    executor.execute(
        () -> {
          try {
            advance(sagaId);
          } catch (RuntimeException ex) {
            log.warn("오배송 재발송 사가 {} 진행 중 오류 — 재개 대기: {}", sagaId, ex.toString());
          }
        });
  }

  @Scheduled(fixedDelayString = "${pmart.orchestration.sweep-interval:PT10S}")
  public void sweep() {
    for (String sagaId : store.due(clock.instant().minus(props.stuckAfter()))) {
      try {
        advance(sagaId);
      } catch (RuntimeException ex) {
        log.warn("오배송 재발송 사가 {} 재개 실패: {}", sagaId, ex.toString());
      }
    }
  }

  public Optional<ReshipmentRow> find(String sagaId) {
    return store.find(sagaId);
  }

  public Optional<ReshipmentRow> byCase(String caseId) {
    return store.byCase(caseId);
  }

  public List<ReshipmentRow> byOrder(String orderId) {
    return store.byOrder(orderId);
  }

  /** 행 잠금 아래에서 끝까지(또는 기다릴 지점까지). */
  public void advance(String sagaId) {
    tx.executeWithoutResult(
        status -> {
          ReshipmentRow s = store.lock(sagaId).orElse(null);
          while (s != null && "RUNNING".equals(s.state())) {
            if (!step(s)) {
              return;
            }
            s = store.find(sagaId).orElse(null);
          }
        });
  }

  /** 한 단계. 다음 단계로 넘어가면 true. */
  private boolean step(ReshipmentRow s) {
    Instant now = clock.instant();
    String step = s.currentStep();
    String key = ReshipmentRules.requestId(s.sagaId(), step, s.reserveAttempt());
    List<Line> lines = lines(s.linesJson());
    List<Line> reserved = lines(s.reservedJson());
    List<Line> shortLines = lines(s.shortJson());
    return switch (step) {
      case ReshipmentRules.RESOLVE_ORDER -> resolve(s, now);
      case ReshipmentRules.RECORD_RESHIPMENT ->
          handle(
              s,
              step,
              participants.applyOrderCancel(
                  s.orderId(),
                  key,
                  Map.of(
                      "reason", "RESHIPMENT",
                      "sourceRef", s.caseId(),
                      "changes", changes(lines))),
              now,
              // 환불이면 재고 예약·작업 없이 못 보내는 줄(= 전부)을 SHORTAGE·환불로
              ok ->
                  store.step(
                      s.sagaId(),
                      !"RESHIP".equals(s.mode())
                          ? ReshipmentRules.APPLY_SHORTAGE
                          : next(step, true, false),
                      now));
      case ReshipmentRules.RESERVE_INVENTORY -> reserve(s, key, lines, shortLines, now);
      case ReshipmentRules.CONFIRM_RESERVATION ->
          handle(
              s,
              step,
              participants.confirmReservation(s.reservationId(), key, s.orderId()),
              now,
              ok -> store.step(s.sagaId(), next(step, true, !shortLines.isEmpty()), now));
      case ReshipmentRules.REQUEST_WORK -> requestWork(s, key, reserved, shortLines, now);
      case ReshipmentRules.APPLY_SHORTAGE ->
          handle(
              s,
              step,
              participants.applyOrderCancel(
                  s.orderId(),
                  key,
                  Map.of(
                      "reason",
                      "SHORTAGE",
                      "sourceRef",
                      s.caseId() + ":SHORTAGE",
                      "changes",
                      changes(shortLines))),
              now,
              ok -> store.step(s.sagaId(), ReshipmentRules.REQUEST_REFUND, now));
      case ReshipmentRules.REQUEST_REFUND ->
          handle(
              s,
              step,
              participants.shortageRefund(key, refundBody(s, shortLines)),
              now,
              ok -> {
                String refundClaimId = ok.body().path("claimId").asString(null);
                if (s.exchange()) {
                  store.refunded(
                      s.sagaId(), refundClaimId, ReshipmentRules.REPORT_EXCHANGE_RESULT, now);
                } else {
                  finish(s, refundClaimId, now);
                }
              });
      case ReshipmentRules.REPORT_EXCHANGE_RESULT ->
          reportExchange(s, key, reserved, shortLines, now);
      case ReshipmentRules.PICK_TAKE -> takePickShortages(s, reserved, now);
      case ReshipmentRules.PICK_STOP_WORK -> pickStopWork(s, now);
      case ReshipmentRules.PICK_RESOLVE_WORK -> pickResolveWork(s, now);
      case ReshipmentRules.PICK_RELEASE -> pickRelease(s, now);
      case ReshipmentRules.PICK_APPLY_SHORTAGE ->
          handle(
              s,
              step,
              participants.applyOrderCancel(
                  s.orderId(),
                  ReshipmentRules.pickRequestId(s.sagaId(), step, s.pickBatchNo()),
                  Map.of(
                      "reason",
                      "SHORTAGE",
                      "sourceRef",
                      s.caseId() + ":PICK_SHORTAGE:" + s.pickBatchNo(),
                      "changes",
                      changes(ReshipmentRules.perLine(batch(s.pickBatchJson()))))),
              now,
              ok -> store.step(s.sagaId(), ReshipmentRules.PICK_REFUND, now));
      case ReshipmentRules.PICK_REFUND -> pickRefund(s, now);
      case ReshipmentRules.PICK_REPORT -> pickReport(s, reserved, now);
      default -> throw new IllegalStateException("알 수 없는 단계 " + step);
    };
  }

  /** 환불 요청 — 고객 잘못이면 회수비 9,000원 공제(ADR-0065). */
  private Map<String, Object> refundBody(ReshipmentRow s, List<Line> shortLines) {
    Map<String, Object> m = new LinkedHashMap<>();
    m.put("orderId", s.orderId());
    m.put("lines", changes(shortLines));
    m.put("reasonDetail", reasonDetail(s));
    m.put("sourceRef", s.sagaId());
    if ("CUSTOMER_REFUND".equals(s.mode())) {
      m.put("feeDeduction", ReshipmentRules.CUSTOMER_FAULT_FEE);
    }
    if ("REFUND".equals(s.mode())) {
      // ADR-0086 결정 8(사용자 2026-11-24): 라이더·우리 잘못 오배송 환불은 배달팁·봉투값까지 전액
      m.put("refundOrderFees", true);
    }
    return m;
  }

  private static String reasonDetail(ReshipmentRow s) {
    if (s.exchange()) {
      return "교환 재발송 재고 없음 — 교환 취소(클레임 " + s.exchangeClaimId() + ")";
    }
    return switch (s.mode()) {
      case "CUSTOMER_REFUND" -> "오배송(고객 잘못) 회수 후 환불 — 회수비 공제(사건 " + s.caseId() + ")";
      case "REFUND" -> "오배송 환불(사건 " + s.caseId() + ")";
      default -> "오배송 재발송 재고 부족(사건 " + s.caseId() + ")";
    };
  }

  /** 배송 → 주문 → 보낼 줄. */
  private boolean resolve(ReshipmentRow s, Instant now) {
    if (s.exchange()) {
      return resolveExchange(s, now);
    }
    String orderId = s.orderId();
    String deliveryId = s.deliveryId();
    try {
      if ((orderId == null || orderId.isBlank()) && deliveryId != null) {
        orderId = participants.deliveryAssignment(deliveryId).path("orderId").asString(null);
      }
    } catch (HttpClientErrorException.NotFound e) {
      return escalate(s, ReshipmentRules.RESOLVE_ORDER, "DELIVERY_NOT_FOUND", "배송을 찾지 못했습니다", now);
    } catch (PmartException e) {
      store.touch(s.sagaId(), now); // 조회 실패 — sweep 이 다시
      return false;
    }
    if (orderId == null || orderId.isBlank()) {
      return escalate(
          s, ReshipmentRules.RESOLVE_ORDER, "ORDER_UNKNOWN", "배송의 주문 ID 를 알 수 없습니다", now);
    }
    JsonNode o = participants.orderLedger(orderId);
    if (o == null) {
      store.touch(s.sagaId(), now);
      return false;
    }
    if ("CANCELLED".equals(o.path("status").asString(""))) {
      return escalate(s, ReshipmentRules.RESOLVE_ORDER, "ORDER_CANCELLED", "취소된 주문입니다", now);
    }
    List<Line> resend = new ArrayList<>();
    boolean failure = ReshipmentRules.fromFailure(s.caseId());
    for (JsonNode l : o.path("lines")) {
      int q =
          failure
              ? ReshipmentRules.failedResendQty(
                  l.path("originalQty").asInt(0),
                  l.path("cancelledBeforeShipQty").asInt(0),
                  l.path("deliveredQty").asInt(0))
              : ReshipmentRules.resendQty(
                  l.path("originalQty").asInt(0),
                  l.path("cancelledBeforeShipQty").asInt(0),
                  l.path("reshippedQty").asInt(0));
      if (q > 0) {
        resend.add(
            new Line(
                l.path("orderLineId").asString(),
                l.path("sku").asString(),
                q,
                l.path("productName").asString(null)));
      }
    }
    if (resend.isEmpty()) {
      return escalate(s, ReshipmentRules.RESOLVE_ORDER, "NOTHING_TO_RESEND", "다시 보낼 수량이 없습니다", now);
    }
    store.resolved(
        s.sagaId(),
        orderId,
        o.path("mfcId").asString(),
        ReshipmentRules.shipmentId(orderId, s.caseId()),
        json(resend),
        "RESHIP".equals(s.mode()) ? "[]" : json(resend), // 환불 = 다시 보낼 줄 전부를 못 보내는 줄로
        ReshipmentRules.RECORD_RESHIPMENT,
        now);
    log.info("오배송 재발송 사가 {} — 주문 {} {}줄 다시 보냄", s.sagaId(), orderId, resend.size());
    return true;
  }

  /**
   * 교환(2026-12-11, ADR-0087) — 보낼 줄은 사건의 줄 그대로(같은 SKU·수량). 주문 원장에서 센터·상품명(SKU 가 비면 SKU)과 품절 처리(결정
   * 5)를 정한다. 품절 처리는 원장 → 사건 → 이 서비스의 OrderConfirmed 사본 순, 없으면 CANCEL_OOS_ONLY.
   */
  private boolean resolveExchange(ReshipmentRow s, Instant now) {
    String orderId = s.orderId();
    if (orderId == null || orderId.isBlank()) {
      return escalate(s, ReshipmentRules.RESOLVE_ORDER, "ORDER_UNKNOWN", "교환 주문 ID 가 없습니다", now);
    }
    JsonNode o = participants.orderLedger(orderId);
    if (o == null) {
      store.touch(s.sagaId(), now);
      return false;
    }
    if ("CANCELLED".equals(o.path("status").asString(""))) {
      return escalate(s, ReshipmentRules.RESOLVE_ORDER, "ORDER_CANCELLED", "취소된 주문입니다", now);
    }
    Map<String, JsonNode> byLine = new LinkedHashMap<>();
    for (JsonNode l : o.path("lines")) {
      byLine.put(l.path("orderLineId").asString(""), l);
    }
    List<Line> resend = new ArrayList<>();
    for (Line l : lines(s.linesJson())) {
      JsonNode ol = byLine.get(l.orderLineId());
      if (ol == null) {
        return escalate(
            s,
            ReshipmentRules.RESOLVE_ORDER,
            "ORDER_LINE_NOT_FOUND",
            "교환 품목 " + l.orderLineId() + " 이 주문에 없습니다",
            now);
      }
      String sku = l.sku().isBlank() ? ol.path("sku").asString("") : l.sku();
      resend.add(new Line(l.orderLineId(), sku, l.qty(), ol.path("productName").asString(null)));
    }
    // 주문 원장(order 0.29.0 InternalOrder.outOfStockPreference)이 정본. 값이 없는 옛 주문은 기본(CANCEL_OOS_ONLY)
    String preference = o.path("outOfStockPreference").asString(null);
    store.resolved(
        s.sagaId(),
        orderId,
        o.path("mfcId").asString(),
        ReshipmentRules.shipmentId(orderId, s.caseId()),
        json(resend),
        "[]",
        ReshipmentRules.RECORD_RESHIPMENT,
        now);
    store.preference(s.sagaId(), ReshipmentRules.preference(preference));
    log.info(
        "교환 재발송 사가 {} — 주문 {} {}줄, 품절 처리 {}",
        s.sagaId(),
        orderId,
        resend.size(),
        ReshipmentRules.preference(preference));
    return true;
  }

  /** 재고 예약 — 부족하면 가용·적격 수량까지 줄여 다음 시도(새 키). */
  private boolean reserve(
      ReshipmentRow s, String key, List<Line> lines, List<Line> shortLines, Instant now) {
    // 이미 줄인 만큼(못 보내는 줄)을 빼고 남은 줄을 예약한다
    List<Line> want = minus(lines, shortLines);
    if (want.isEmpty()) {
      store.reservation(
          s.sagaId(),
          null,
          "[]",
          json(shortLines),
          s.reserveAttempt(),
          ReshipmentRules.APPLY_SHORTAGE,
          now);
      return true;
    }
    Map<String, Object> body = new LinkedHashMap<>();
    body.put("orderId", s.orderId());
    body.put("mfcId", s.mfcId());
    Integer ttl = props.holdTtlMinutes();
    if (ttl != null) {
      body.put("ttlMinutes", ttl);
    }
    List<Map<String, Object>> ls = new ArrayList<>();
    for (Line l : want) {
      ls.add(Map.of("orderLineId", l.orderLineId(), "sku", l.sku(), "qty", l.qty()));
    }
    body.put("lines", ls);
    Result r = participants.reserveInventory(key, body);
    return switch (r) {
      case Ok ok -> {
        store.reservation(
            s.sagaId(),
            ok.resultId(),
            json(want),
            json(shortLines),
            s.reserveAttempt(),
            ReshipmentRules.CONFIRM_RESERVATION,
            now);
        yield true;
      }
      case Rejected rej
          when "INSUFFICIENT_STOCK".equals(rej.code())
              && s.reserveAttempt() + 1 < ReshipmentRules.MAX_RESERVE_ATTEMPTS -> {
        // 교환은 주문 때 고른 품절 처리대로 — CANCEL_ALL 이면 이번 교환 전부를 못 보내는 줄로(2026-12-11, ADR-0087 결정 5)
        List<List<Line>> cut =
            ReshipmentRules.cutForShortage(
                s.exchange() ? ReshipmentRules.preference(s.outOfStockPreference()) : null,
                want,
                details(rej.details()));
        if (cut == null) {
          yield escalate(s, ReshipmentRules.RESERVE_INVENTORY, rej.code(), rej.message(), now);
        }
        List<Line> nowShort = ReshipmentRules.merge(shortLines, cut.get(1));
        store.reservation(
            s.sagaId(),
            null,
            "[]",
            json(nowShort),
            s.reserveAttempt() + 1,
            ReshipmentRules.RESERVE_INVENTORY,
            now);
        log.info("오배송 재발송 사가 {} 재고 부족 — {}줄 줄여 다시 예약", s.sagaId(), cut.get(1).size());
        yield true;
      }
      case Rejected rej ->
          escalate(s, ReshipmentRules.RESERVE_INVENTORY, rej.code(), rej.message(), now);
      case Participants.Unknown u -> {
        store.touch(s.sagaId(), now);
        yield false;
      }
    };
  }

  /** MFC 재발송 작업 지시 — 업무 거절도 201 본문(decision REJECTED). */
  private boolean requestWork(
      ReshipmentRow s, String key, List<Line> reserved, List<Line> shortLines, Instant now) {
    List<Map<String, Object>> ls = new ArrayList<>();
    for (Line l : reserved) {
      Map<String, Object> m = new LinkedHashMap<>();
      m.put("orderLineId", l.orderLineId());
      m.put("sku", l.sku());
      m.put("qty", l.qty());
      if (l.productName() != null) {
        m.put("productName", l.productName());
      }
      ls.add(m);
    }
    Map<String, Object> body = new LinkedHashMap<>();
    body.put("orderId", s.orderId());
    body.put("workVersion", 1);
    body.put("sagaId", s.sagaId());
    body.put("mfcId", s.mfcId());
    body.put("reservationId", s.reservationId());
    body.put("kind", "RESHIPMENT");
    body.put("reshipmentRef", s.caseId());
    body.put("shipments", List.of(Map.of("shipmentId", s.shipmentId(), "lines", ls)));
    Result r = participants.confirmWork(key, body);
    if (r instanceof Ok ok && !"ACCEPTED".equals(ok.body().path("decision").asString(""))) {
      return escalate(
          s,
          ReshipmentRules.REQUEST_WORK,
          ok.body().path("rejectReason").asString("WORK_REJECTED"),
          ok.body().path("message").asString("MFC 가 재발송 작업을 거절했습니다"),
          now);
    }
    return handle(
        s,
        ReshipmentRules.REQUEST_WORK,
        r,
        now,
        ok -> {
          // 모자란 줄이 없으면 다음 단계 없음 → 완료(2026-11-18 고침: 예전에는 private next 가 null 을 같은 단계로 바꿔 작업 지시를 끝없이
          // 다시 불렀다)
          // 교환이면 끝 대신 결과 알리기(REPORT_EXCHANGE_RESULT)
          String next =
              ReshipmentRules.next(
                  ReshipmentRules.REQUEST_WORK, true, !shortLines.isEmpty(), s.exchange());
          store.work(
              s.sagaId(),
              ok.body().path("fulfillmentId").asString(""),
              next == null ? ReshipmentRules.REQUEST_WORK : next,
              now);
          if (next == null) {
            finish(s, null, now);
          }
        });
  }

  /**
   * 교환 결과를 claim exchange-results 에 알린다(2026-12-11, ADR-0087 결정 2·5). 결과는 예약해 보낸 줄·못 보낸 줄로 정한다. 키
   * sagaId:REPORT_EXCHANGE_RESULT(같은 sagaId 재전송은 claim 이 재생).
   */
  private boolean reportExchange(
      ReshipmentRow s, String key, List<Line> reserved, List<Line> shortLines, Instant now) {
    String claimId = s.exchangeClaimId();
    if (claimId == null || claimId.isBlank()) {
      return escalate(
          s, ReshipmentRules.REPORT_EXCHANGE_RESULT, "CLAIM_UNKNOWN", "교환 클레임 ID 가 없습니다", now);
    }
    String outcome = ReshipmentRules.exchangeOutcome(!reserved.isEmpty(), !shortLines.isEmpty());
    Map<String, Object> body = new LinkedHashMap<>();
    body.put("sagaId", s.sagaId());
    body.put("stage", ReshipmentRules.STAGE_WORK_REQUESTED); // claim 0.18.0 — 기본값이지만 분명히
    body.put("outcome", outcome);
    if (!ReshipmentRules.CANCELLED.equals(outcome) && s.shipmentId() != null) {
      body.put("shipmentRef", s.shipmentId());
    }
    if (!shortLines.isEmpty()) {
      List<Map<String, Object>> cancelled = new ArrayList<>();
      for (Line l : shortLines) {
        cancelled.add(Map.of("orderLineId", l.orderLineId(), "sku", l.sku(), "qty", l.qty()));
      }
      body.put("cancelledLines", cancelled);
    }
    return handle(
        s,
        ReshipmentRules.REPORT_EXCHANGE_RESULT,
        participants.exchangeResult(claimId, key, body),
        now,
        ok -> {
          store.exchangeOutcome(s.sagaId(), outcome);
          afterPickWork(s.sagaId(), now); // 그사이 받은 피킹 중 품절이 있으면 이어서
        });
  }

  // ---------- 교환 재발송 피킹 중 품절(2026-12-11, ADR-0087 보탬 — claim 0.18.0) ----------

  /**
   * mfc.fulfillment.v1 — 교환 재발송 작업({@code caseId = EX-…}, purpose MISDELIVERY_RESHIPMENT)의
   * LineShortageReported 를 이 사가가 받는다(inbox 트랜잭션 안). 사용자 2026-12-11 "피킹 중 품절 시 전체 취소 고르면 전체 취소되게 해".
   * PackingFinished 는 포장이 끝났다는 표시(그 뒤로 품절 없음 — 부분 취소를 claim 에 알릴 때).
   *
   * @return 이 사가가 맡았으면 true. false 면 일반 결품 사가가 그 품목만 처리한다(교환 사가가 없거나 상신된 경우).
   */
  public boolean onFulfillmentEvent(EventEnvelope e) {
    boolean shortage = "LineShortageReported".equals(e.eventType());
    boolean packed = "PackingFinished".equals(e.eventType());
    if (!shortage && !packed) {
      return false;
    }
    JsonNode p = e.payload();
    String caseId = p.path("caseId").asString(null);
    if (!"MISDELIVERY_RESHIPMENT".equals(p.path("purpose").asString(""))
        || !ReshipmentRules.exchangeCase(caseId)) {
      return false;
    }
    ReshipmentRow found = store.byCase(caseId).orElse(null);
    if (found == null || !found.exchange()) {
      if (shortage) {
        log.warn("교환 재발송 품절 사건 {} — 사가({}) 없음, 일반 결품 사가로", e.eventId(), caseId);
      }
      return false;
    }
    // 진행 중인 단계 트랜잭션이 끝나기를 기다린 뒤 본다 — 그 단계가 "받은 품절 없음"으로 끝낸 직후 넣은 품절을 놓치지 않게
    ReshipmentRow s = store.lockWait(found.sagaId()).orElse(null);
    if (s == null) {
      return false;
    }
    Instant now = clock.instant();
    if (packed) {
      Instant finished = instant(p, "finishedAt");
      store.pickFinished(s.sagaId(), finished == null ? now : finished);
      if ("COMPLETED".equals(s.state())
          && s.pickOutcome() == null
          && !lines(s.pickCancelledJson()).isEmpty()) {
        reopen(s, now); // 부분 취소한 줄이 있다 — 이제 알린다
      }
      return true;
    }
    if ("ESCALATED".equals(s.state())) {
      log.warn("교환 재발송 사가 {} 상신 중 — 품절 사건 {} 는 일반 결품 사가로", s.sagaId(), e.eventId());
      return false;
    }
    int qty = p.path("shortQty").asInt(0);
    String lineId = p.path("orderLineId").asString("");
    if (qty <= 0 || lineId.isBlank()) {
      log.warn("교환 재발송 품절 사건 {} 에 줄·수량이 없어 무시", e.eventId());
      return true;
    }
    boolean inserted =
        store.insertPickShortage(
            e.eventId().toString(),
            s.sagaId(),
            p.path("fulfillmentId").asString(null),
            lineId,
            p.path("sku").asString(null),
            qty,
            p.path("reason").asString(null),
            now);
    if (!inserted) {
      return true; // 같은 사건 재전달
    }
    log.info(
        "교환 재발송 사가 {} 피킹 중 품절 — 줄 {} {}개 {}, 품절 처리 {}",
        s.sagaId(),
        lineId,
        qty,
        p.path("reason").asString(""),
        s.outOfStockPreference());
    if (s.pickOutcome() != null) {
      log.warn("교환 재발송 사가 {} — 피킹 중 품절 결과를 이미 알렸다({}). 이번 품절은 취소·환불만", s.sagaId(), s.pickOutcome());
    }
    if ("COMPLETED".equals(s.state())) {
      reopen(s, now);
    }
    // RUNNING 이면 지금 단계가 끝난 뒤 afterPickWork 가 받은 품절을 가져간다
    return true;
  }

  private void reopen(ReshipmentRow s, Instant now) {
    store.reopen(s.sagaId(), ReshipmentRules.PICK_TAKE, now);
    String sagaId = s.sagaId();
    TransactionSynchronizationManager.registerSynchronization(
        new TransactionSynchronization() {
          @Override
          public void afterCommit() {
            kick(sagaId);
          }
        });
  }

  /**
   * 정상 흐름(작업 지시 결과 알림) 또는 품절 묶음 하나가 끝난 뒤: 받은 품절이 있으면 PICK_TAKE, claim 에 알릴 때면 PICK_REPORT, 아니면
   * 완료(다음 품절·포장 완료 사건이 다시 연다).
   */
  private void afterPickWork(String sagaId, Instant now) {
    ReshipmentRow s = store.find(sagaId).orElseThrow();
    boolean pending = !store.pendingPickShortages(sagaId).isEmpty();
    if (pending) {
      store.step(sagaId, ReshipmentRules.PICK_TAKE, now);
      return;
    }
    List<Line> reserved = lines(s.reservedJson());
    List<Line> cancelled = lines(s.pickCancelledJson());
    if (ReshipmentRules.pickReportDue(
        s.pickOutcome() != null,
        !cancelled.isEmpty(),
        false,
        ReshipmentRules.allCancelled(reserved, cancelled),
        s.pickFinishedAt() != null)) {
      store.step(sagaId, ReshipmentRules.PICK_REPORT, now);
      return;
    }
    finish(s, null, now);
  }

  /**
   * 받은 품절을 묶음으로 가져간다. 품절 처리 CANCEL_ALL 이면 남은 줄 전부(이번 교환 전체 취소) — 재발송 PICK 에 집은 양이 없으면 작업 행
   * 빼기(PICK_RESOLVE_WORK)·예약 해제(PICK_RELEASE)로, 집은 양이 있으면 작업 지시 단위 중지(PICK_STOP_WORK — 집은 상품 선반 복귀,
   * fulfillment 0.37.0)로. 그 밖은 그 품목만.
   */
  private boolean takePickShortages(ReshipmentRow s, List<Line> reserved, Instant now) {
    List<ReshipmentStore.PickShortageRow> rows = store.pendingPickShortages(s.sagaId());
    if (rows.isEmpty()) {
      afterPickWork(s.sagaId(), now);
      return store.find(s.sagaId()).map(x -> "RUNNING".equals(x.state())).orElse(false);
    }
    ReshipmentRules.PickCancel mode = ReshipmentRules.PickCancel.ITEMS_ONLY;
    if (ReshipmentRules.CANCEL_ALL.equals(ReshipmentRules.preference(s.outOfStockPreference()))) {
      String fid = s.fulfillmentId() != null ? s.fulfillmentId() : rows.get(0).fulfillmentId();
      JsonNode w = fid == null ? null : participants.workOrder(fid);
      if (w == null) {
        store.touch(s.sagaId(), now); // 조회 실패 — sweep 이 다시
        return false;
      }
      int picked = 0;
      for (JsonNode t : w.path("tasks")) {
        if ("PICK".equals(t.path("taskType").asString(""))) {
          picked += t.path("completedQty").asInt(0);
        }
      }
      mode = ReshipmentRules.pickCancel(s.outOfStockPreference(), picked);
      if (mode == ReshipmentRules.PickCancel.WHOLE_STOP) {
        log.info(
            "교환 재발송 사가 {} — CANCEL_ALL, 이미 {}개를 집어 재발송 작업 지시 전체 중지(집은 상품 선반 복귀)",
            s.sagaId(),
            picked);
      }
    }
    boolean wholeCancel = mode != ReshipmentRules.PickCancel.ITEMS_ONLY;
    List<ReshipmentRules.Shortage> pending = new ArrayList<>();
    for (ReshipmentStore.PickShortageRow r : rows) {
      pending.add(new ReshipmentRules.Shortage(r.orderLineId(), r.sku(), r.shortQty(), r.reason()));
    }
    List<ReshipmentRules.Cancel> batch =
        ReshipmentRules.pickBatch(wholeCancel, reserved, lines(s.pickCancelledJson()), pending);
    int batchNo = s.pickBatchNo() + 1;
    List<String> eventIds = rows.stream().map(ReshipmentStore.PickShortageRow::eventId).toList();
    if (batch.isEmpty()) {
      // 남은 양이 없는 줄의 품절(겹친 보고) — 가져간 것으로만 표시
      store.takePickBatch(s.sagaId(), eventIds, batchNo, "[]", ReshipmentRules.PICK_TAKE, now);
      return true;
    }
    store.takePickBatch(
        s.sagaId(),
        eventIds,
        batchNo,
        mapper.writeValueAsString(batch),
        mode == ReshipmentRules.PickCancel.WHOLE_STOP
            ? ReshipmentRules.PICK_STOP_WORK
            : ReshipmentRules.PICK_RESOLVE_WORK,
        now);
    log.info(
        "교환 재발송 사가 {} 품절 묶음 {} — {}{}",
        s.sagaId(),
        batchNo,
        ReshipmentRules.perLine(batch),
        wholeCancel ? " (이번 교환 전체 취소)" : "");
    return true;
  }

  /**
   * CANCEL_ALL 인데 이미 집은 양이 있을 때: 재발송 작업 지시 전체 중지(mfc-fulfillment 0.37.0, 요청 F-14). fulfillment 가 남은
   * 작업 종료·포장 무효·출고 취소·집은 상품 복귀(RETURN 작업)·예약 전부 해제(inventory cancel-returns)까지 하므로 다음은
   * PICK_APPLY_SHORTAGE (작업 행 빼기·예약 해제 단계 없음). 판정 대기(진행 중 실적·인계 확인 중·재고 결과 모름)는 같은 중지 요청으로
   * 다시(sweep) — 재고 거절로 멈춘 중지(lastError)도 fulfillment 운영자 재시도(처리 대기 목록) 뒤 이어지게 기다린다. 이미 인계된 포장이
   * 있으면(작업 그대로) 상신.
   */
  private boolean pickStopWork(ReshipmentRow s, Instant now) {
    if (s.fulfillmentId() == null || s.fulfillmentId().isBlank()) {
      return escalate(
          s, ReshipmentRules.PICK_STOP_WORK, "WORK_UNKNOWN", "재발송 작업 지시 ID 가 없습니다", now);
    }
    String stopRequestId =
        ReshipmentRules.pickRequestId(s.sagaId(), ReshipmentRules.PICK_STOP_WORK, s.pickBatchNo());
    Map<String, Object> body = new LinkedHashMap<>();
    body.put("stopRequestId", stopRequestId);
    body.put("orderId", s.orderId());
    body.put("scope", "FULL");
    Result r = participants.stopWorkOrder(s.fulfillmentId(), stopRequestId, body);
    if (!(r instanceof Ok ok)) {
      return handle(s, ReshipmentRules.PICK_STOP_WORK, r, now, x -> {});
    }
    return switch (CancellationRules.verdict(ok.body())) {
      case STOPPED -> {
        log.info("교환 재발송 사가 {} — 재발송 작업 지시 {} 전체 중지 확정", s.sagaId(), s.fulfillmentId());
        store.step(s.sagaId(), ReshipmentRules.PICK_APPLY_SHORTAGE, now);
        yield true;
      }
      case WAIT -> {
        String error = ok.body().path("lastError").asString(null);
        if (error != null) {
          log.warn(
              "교환 재발송 사가 {} — 작업 지시 {} 중지가 실패로 멈춤({}), fulfillment 운영자 재시도까지 대기",
              s.sagaId(),
              s.fulfillmentId(),
              error);
        }
        store.touch(s.sagaId(), now); // 같은 중지 요청으로 다시(sweep)
        yield false;
      }
      case HANDED_OVER ->
          escalate(
              s,
              ReshipmentRules.PICK_STOP_WORK,
              "HANDED_OVER",
              "재발송 포장이 이미 라이더에게 인계돼 교환 전체 취소(작업 지시 중지)를 할 수 없습니다 — 인계분 회수·환불은 수동 처리"
                  + "(작업 지시 "
                  + s.fulfillmentId()
                  + ")",
              now);
    };
  }

  /** 재발송 작업에서 취소 수량을 뺀다(줄마다 — 결품으로 막힌 PICK 은 다시 진행, 남은 집품이 0 이면 PICK 끝). */
  private boolean pickResolveWork(ReshipmentRow s, Instant now) {
    if (s.fulfillmentId() == null || s.fulfillmentId().isBlank()) {
      return escalate(
          s, ReshipmentRules.PICK_RESOLVE_WORK, "WORK_UNKNOWN", "재발송 작업 지시 ID 가 없습니다", now);
    }
    String base =
        ReshipmentRules.pickRequestId(
            s.sagaId(), ReshipmentRules.PICK_RESOLVE_WORK, s.pickBatchNo());
    List<Line> perLine = ReshipmentRules.perLine(batch(s.pickBatchJson()));
    for (int i = 0; i < perLine.size(); i++) {
      Line l = perLine.get(i);
      Result r =
          participants.resolveShortage(
              s.fulfillmentId(),
              base + ":" + i,
              Map.of("orderLineId", l.orderLineId(), "qty", l.qty(), "resolution", "CANCEL_ITEM"));
      if (!(r instanceof Ok)) {
        return handle(s, ReshipmentRules.PICK_RESOLVE_WORK, r, now, ok -> {});
      }
    }
    store.step(s.sagaId(), ReshipmentRules.PICK_RELEASE, now);
    return true;
  }

  /** 재고 예약 해제(항목마다 — 결품은 BLOCKED, 전체 취소의 나머지는 아직 집지 않은 예약). */
  private boolean pickRelease(ReshipmentRow s, Instant now) {
    if (s.reservationId() == null || s.reservationId().isBlank()) {
      return escalate(
          s, ReshipmentRules.PICK_RELEASE, "RESERVATION_UNKNOWN", "재발송 예약 ID 가 없습니다", now);
    }
    String base =
        ReshipmentRules.pickRequestId(s.sagaId(), ReshipmentRules.PICK_RELEASE, s.pickBatchNo());
    List<ReshipmentRules.Cancel> batch = batch(s.pickBatchJson());
    for (int i = 0; i < batch.size(); i++) {
      ReshipmentRules.Cancel c = batch.get(i);
      Result r =
          participants.releaseShortfall(
              s.reservationId(),
              base + ":" + i,
              Map.of("orderLineId", c.orderLineId(), "qty", c.qty(), "reason", c.releaseReason()));
      if (!(r instanceof Ok)) {
        return handle(s, ReshipmentRules.PICK_RELEASE, r, now, ok -> {});
      }
    }
    store.step(s.sagaId(), ReshipmentRules.PICK_APPLY_SHORTAGE, now);
    return true;
  }

  /** 취소한 줄 부분 환불(claim shortage-refunds) → 취소 누계에 더하고 다음(품절·알림·완료). */
  private boolean pickRefund(ReshipmentRow s, Instant now) {
    List<Line> batchLines = ReshipmentRules.perLine(batch(s.pickBatchJson()));
    Map<String, Object> body = new LinkedHashMap<>();
    body.put("orderId", s.orderId());
    body.put("lines", changes(batchLines));
    body.put("reasonDetail", "교환 재발송 피킹 중 품절 — 교환 취소(클레임 " + s.exchangeClaimId() + ")");
    body.put("sourceRef", s.sagaId());
    return handle(
        s,
        ReshipmentRules.PICK_REFUND,
        participants.shortageRefund(
            ReshipmentRules.pickRequestId(s.sagaId(), ReshipmentRules.PICK_REFUND, s.pickBatchNo()),
            body),
        now,
        ok -> {
          List<Line> cancelled = ReshipmentRules.merge(lines(s.pickCancelledJson()), batchLines);
          store.pickBatchDone(
              s.sagaId(),
              json(cancelled),
              ok.body().path("claimId").asString(null),
              ReshipmentRules.PICK_TAKE,
              now);
          afterPickWork(s.sagaId(), now);
        });
  }

  /**
   * claim exchange-results stage PICKING_SHORTAGE(사가당 한 번, 키 {@code
   * sagaId:REPORT_EXCHANGE_RESULT:PICKING_SHORTAGE}) — cancelledLines = 피킹 중 취소한 줄 전부(CANCEL_ALL 전체
   * 취소면 남은 줄 전부). 남은 것이 없으면 CANCELLED.
   */
  private boolean pickReport(ReshipmentRow s, List<Line> reserved, Instant now) {
    String claimId = s.exchangeClaimId();
    if (claimId == null || claimId.isBlank()) {
      return escalate(s, ReshipmentRules.PICK_REPORT, "CLAIM_UNKNOWN", "교환 클레임 ID 가 없습니다", now);
    }
    List<Line> cancelled = lines(s.pickCancelledJson());
    String outcome = ReshipmentRules.pickOutcome(reserved, cancelled);
    Map<String, Object> body = new LinkedHashMap<>();
    body.put("sagaId", s.sagaId());
    body.put("stage", ReshipmentRules.STAGE_PICKING_SHORTAGE);
    body.put("outcome", outcome);
    if (ReshipmentRules.PARTIALLY_CANCELLED.equals(outcome) && s.shipmentId() != null) {
      body.put("shipmentRef", s.shipmentId());
    }
    List<Map<String, Object>> cancelledLines = new ArrayList<>();
    for (Line l : cancelled) {
      cancelledLines.add(Map.of("orderLineId", l.orderLineId(), "sku", l.sku(), "qty", l.qty()));
    }
    body.put("cancelledLines", cancelledLines);
    return handle(
        s,
        ReshipmentRules.PICK_REPORT,
        participants.exchangeResult(claimId, ReshipmentRules.pickReportRequestId(s.sagaId()), body),
        now,
        ok -> {
          store.pickOutcome(s.sagaId(), outcome);
          log.info("교환 재발송 사가 {} 피킹 중 품절 결과 {} — {}", s.sagaId(), outcome, cancelled);
          afterPickWork(s.sagaId(), now);
        });
  }

  private List<ReshipmentRules.Cancel> batch(@Nullable String json) {
    List<ReshipmentRules.Cancel> out = new ArrayList<>();
    if (json == null || json.isBlank()) {
      return out;
    }
    for (JsonNode n : mapper.readTree(json)) {
      out.add(
          new ReshipmentRules.Cancel(
              n.path("orderLineId").asString(),
              n.path("sku").asString(""),
              n.path("qty").asInt(),
              n.path("releaseReason").asString(ShortageRules.releaseReason(null))));
    }
    return out;
  }

  // ---------- 공통 ----------

  private interface OnOk {
    void accept(Ok ok);
  }

  /** Ok → 진행(true, 단 끝났으면 false), 거절 → 상신, 모름 → 같은 키로 다시. */
  private boolean handle(ReshipmentRow s, String step, Result r, Instant now, OnOk onOk) {
    return switch (r) {
      case Ok ok -> {
        onOk.accept(ok);
        yield store.find(s.sagaId()).map(x -> "RUNNING".equals(x.state())).orElse(false);
      }
      case Rejected rej -> escalate(s, step, rej.code(), rej.message(), now);
      case Participants.Unknown u -> {
        store.touch(s.sagaId(), now); // 실패로 단정하지 않는다 — 같은 키로 다시(sweep)
        yield false;
      }
    };
  }

  private static String next(String step, boolean reserved, boolean short_) {
    String n = ReshipmentRules.next(step, reserved, short_);
    return n == null ? step : n;
  }

  private void finish(ReshipmentRow s, @Nullable String claimId, Instant now) {
    store.finish(s.sagaId(), "COMPLETED", claimId, null, null, null, now);
    log.info("오배송 재발송 사가 {} 완료 — 주문 {} 클레임 {}", s.sagaId(), s.orderId(), claimId);
  }

  private boolean escalate(ReshipmentRow s, String step, String code, String message, Instant now) {
    store.finish(s.sagaId(), "ESCALATED", null, step, code, message, now);
    log.warn("오배송 재발송 사가 {} 상신 — {} {} {}", s.sagaId(), step, code, message);
    return false;
  }

  private static List<Map<String, Object>> changes(List<Line> lines) {
    List<Map<String, Object>> out = new ArrayList<>();
    for (Line l : lines) {
      out.add(Map.of("orderLineId", l.orderLineId(), "qty", l.qty()));
    }
    return out;
  }

  /** 줄에서 못 보내는 수량을 뺀다. */
  private static List<Line> minus(List<Line> lines, List<Line> cut) {
    Map<String, Integer> c = new LinkedHashMap<>();
    cut.forEach(l -> c.merge(l.orderLineId(), l.qty(), Integer::sum));
    List<Line> out = new ArrayList<>();
    for (Line l : lines) {
      int q = l.qty() - c.getOrDefault(l.orderLineId(), 0);
      if (q > 0) {
        out.add(new Line(l.orderLineId(), l.sku(), q, l.productName()));
      }
    }
    return out;
  }

  private List<Map<String, String>> details(@Nullable JsonNode d) {
    List<Map<String, String>> out = new ArrayList<>();
    if (d == null) {
      return out;
    }
    for (JsonNode n : d) {
      Map<String, String> m = new LinkedHashMap<>();
      m.put("field", n.path("field").asString(""));
      m.put("reason", n.path("reason").asString(""));
      out.add(m);
    }
    return out;
  }

  private List<Line> lines(@Nullable String json) {
    List<Line> out = new ArrayList<>();
    if (json == null || json.isBlank()) {
      return out;
    }
    for (JsonNode n : mapper.readTree(json)) {
      out.add(
          new Line(
              n.path("orderLineId").asString(),
              n.path("sku").asString(),
              n.path("qty").asInt(),
              n.path("productName").asString(null)));
    }
    return out;
  }

  private String json(List<Line> lines) {
    return mapper.writeValueAsString(lines);
  }

  private static @Nullable Instant instant(JsonNode n, String field) {
    String v = n.path(field).asString(null);
    return v == null || v.isBlank() ? null : Instant.parse(v);
  }
}
