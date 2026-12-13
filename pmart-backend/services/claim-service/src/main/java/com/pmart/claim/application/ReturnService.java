package com.pmart.claim.application;

import com.pmart.claim.application.ClaimService.ClaimView;
import com.pmart.claim.domain.ClaimRules;
import com.pmart.claim.domain.ExchangeRules;
import com.pmart.claim.domain.ReturnRules;
import com.pmart.claim.infrastructure.ClaimStore;
import com.pmart.claim.infrastructure.ClaimStore.ClaimRow;
import com.pmart.claim.infrastructure.ClaimStore.FeeRow;
import com.pmart.claim.infrastructure.ClaimStore.LineRow;
import com.pmart.claim.infrastructure.ClaimStore.PickupRow;
import com.pmart.claim.infrastructure.ClaimStore.RefundRow;
import com.pmart.claim.infrastructure.ExchangeStore;
import com.pmart.claim.infrastructure.Upstreams;
import com.pmart.common.messaging.EventEnvelope;
import com.pmart.common.messaging.RequestIdempotency;
import com.pmart.common.messaging.RequestIdempotency.RequestKey;
import com.pmart.common.security.PmartPrincipal;
import com.pmart.common.web.ErrorCode;
import com.pmart.common.web.PmartException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.jspecify.annotations.Nullable;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.databind.JsonNode;

/**
 * 반품 — 라이더 인계 뒤 회수(CL-1, D-7·ADR-0060 결정 2, 2026-11-17), 고객 앱 반품(2026-12-12). 흐름 정본
 * docs/business/flows/return-exchange-refund.md §6.
 *
 * <ol>
 *   <li>접수: 고객 앱(본인 주문)·고객센터(CS_AGENT·OPERATOR_ADMIN). order 원장으로 전달 완료 수량 − 진행·완료 반품·교환 수량 심사. 회사
 *       잘못 사유가 있으면 회수비 면제 → 바로 회수 요청, 없으면 회수비(일부 4,500원·전체 9,000원, 주문당 합 9,000원까지) 결제 대기({@link
 *       ReturnFeeService}). 한도를 채워 0원이면 면제처럼 바로 회수 요청(0.22.0).
 *   <li>회수: {@code ReturnPickupRequested} → delivery 회수 배송. {@code ReturnPickedUp}·{@code
 *       ReturnDelivered}· {@code DeliveryFailed}(delivery.delivery.v1)로 진행. 첫 실패는 자동 재요청, 그다음 실패는
 *       RECOVERY_FAILED(상담원 재연락).
 *   <li>반입·검수: {@code ReturnItemReceived}(mfc.inbound.v1) 수령 수량, {@code
 *       ReturnInspected}(mfc.quality.v1) 검수 수량마다 원단가 × 수량 − 할인 안분 환불(RESALE·DISPOSE 모두) → payment
 *       부분 취소. 모든 행 검수·환불 완료면 CLOSED.
 * </ol>
 *
 * 추가 결정(2026-11-17 사용자 "추천대로" 1~9): 회수 시도 전체 3번(자동 2 + 상담원 1 — 넘으면 상담원은 취소만), 라이더·우리 잘못
 * (RIDER_INCIDENT)은 횟수에서 빼고 바로 다시 요청, 반품 전체 기한 접수 + 7일(지나면 자동 취소 — {@link #expireOverdue()}), 회수
 * 실패로 취소할 때 낸 회수비는 고객 사유면 그대로·우리 잘못이면 돌려줌·파손·기타는 상담원 판단, 상담원 "받은 만큼만 끝내기"(CLOSE_AS_RECEIVED).
 *
 * <p>0.18.0(2026-12-11): 교환 기존 상품 회수도 같은 회수 요청·사건 처리(수거·반납·실패·자동 재요청·RECOVERY_FAILED·상담원 다시 회수)를
 * 쓴다. 교환은 회수비·반품 기한(returnDeadlineAt — 교환은 없음, 자동 취소 없음)·환불이 없다: MFC 반납(모든 승인 수량)이나 상담원 회수
 * 종료(CLOSE_AS_RECEIVED)로 회수 끝 → {@link ExchangeReshipments#pickupFinished}, 반입·검수는 수량만 기록한다.
 *
 * <p>사건 반영은 inbox 트랜잭션 안. 같은 반입·검수는 업무 키(return_fact)로 한 번만.
 */
@Service
public class ReturnService {

  private static final Logger log = LoggerFactory.getLogger(ReturnService.class);

  /**
   * 반품 접수 명령(계약 CreateClaimRequest 의 RETURN 부분).
   *
   * @param evidenceRefs 0.21.0 고객 앱 — 상품·배달 문제 사유 사진(직원 접수는 비움)
   * @param pickupNote 0.21.0 고객 앱 — 회수 라이더 요청사항(50자)
   */
  public record CreateReturn(
      String orderId,
      List<ClaimRules.Requested> lines,
      String reason,
      @Nullable String reasonDetail,
      String channel,
      @Nullable String faultCode,
      @Nullable String identityMethod,
      @Nullable String identityNote,
      @Nullable String caseRef,
      List<String> evidenceRefs,
      @Nullable String pickupNote) {}

  /**
   * 상담원 후속 조치(멱등 비교용 — 경로의 claimId 포함).
   *
   * @param feeRefund CANCEL 만 — 낸 회수비를 돌려주나(파손·기타 실패일 때 상담원 판단, 없으면 규칙 기본). 정해진 규칙과 다르면 422
   */
  public record RecoveryAction(
      String claimId, String action, String note, @Nullable Boolean feeRefund) {}

  public static final String RETRY_PICKUP = "RETRY_PICKUP";
  public static final String CANCEL = "CANCEL";
  public static final String CLOSE_AS_RECEIVED = "CLOSE_AS_RECEIVED";

  private static final Set<String> SYSTEM_REASONS =
      Set.of("FULFILLMENT_REJECTED", ClaimService.OUT_OF_STOCK);

  private final ClaimStore store;
  private final Upstreams upstreams;
  private final RequestIdempotency idempotency;
  private final ClaimEvents events;
  private final ReturnPickups pickups;
  private final ReturnFeeService fees;
  private final RefundService refunds;
  private final ExchangeReshipments exchanges;
  private final ExchangeStore exchangeStore;
  private final EvidencePhotoService photos;
  private final TransactionTemplate tx;
  private final ClaimProperties props;
  private final Clock clock;

  public ReturnService(
      ClaimStore store,
      Upstreams upstreams,
      RequestIdempotency idempotency,
      ClaimEvents events,
      ReturnPickups pickups,
      ReturnFeeService fees,
      RefundService refunds,
      ExchangeReshipments exchanges,
      ExchangeStore exchangeStore,
      EvidencePhotoService photos,
      TransactionTemplate tx,
      ClaimProperties props,
      Clock clock) {
    this.store = store;
    this.upstreams = upstreams;
    this.idempotency = idempotency;
    this.events = events;
    this.pickups = pickups;
    this.fees = fees;
    this.refunds = refunds;
    this.exchanges = exchanges;
    this.exchangeStore = exchangeStore;
    this.photos = photos;
    this.tx = tx;
    this.props = props;
    this.clock = clock;
  }

  // ---------- 접수 ----------

  public ClaimView create(
      String idempotencyKey, String sourceSystem, PmartPrincipal who, CreateReturn in) {
    if (in.lines().isEmpty()) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "반품할 행(lines)이 필요합니다.");
    }
    if (who.type() == PmartPrincipal.PrincipalType.CUSTOMER) {
      return createByCustomer(idempotencyKey, sourceSystem, who, in);
    }
    requireStaff(who);
    String identity = ReturnRules.identityRejection(in.identityMethod(), in.identityNote());
    if (identity != null) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, identity);
    }
    if (!ReturnRules.STAFF_CHANNELS.contains(in.channel())) {
      throw new PmartException(
          ErrorCode.VALIDATION_FAILED, "반품은 고객센터 채널(CS·OPERATOR)로만 접수합니다: " + in.channel());
    }
    if (in.faultCode() != null && !ReturnRules.FAULT_CODES.contains(in.faultCode())) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "알 수 없는 면제 사유입니다: " + in.faultCode());
    }
    if (SYSTEM_REASONS.contains(in.reason())) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "시스템 전용 사유입니다: " + in.reason());
    }
    Duration deadline = props.returnDeadline();
    if (deadline == null) {
      throw PmartException.configRequired("pmart.claim.return-deadline");
    }
    JsonNode order = upstreams.order(in.orderId());
    if (order == null) {
      throw PmartException.notFound("ORDER_NOT_FOUND", "주문이 없습니다.");
    }
    List<ReturnRules.OrderLine> lines = orderLines(order);
    String claimId =
        idempotency
            .execute(
                new RequestKey(sourceSystem, idempotencyKey, "createReturnClaim", who.subject()),
                in,
                String.class,
                () -> open(who.subject(), in, in.faultCode(), order, lines, deadline, null))
            .value();
    return ClaimView.of(store, claimId);
  }

  /**
   * 고객 앱 반품(0.21.0, 2026-12-12) — 본인 주문(아니면 404), 사유 CHANGE_OF_MIND·ADDRESS_ERROR(회수비) 또는 상품·배달
   * 문제(면제 — reasonDetail·사진 1~3장 필수), 기한은 받은 날 + 7일(수령시각 기록이 없으면 주문일 + 7일 — 0.22.0), 냉장·냉동은 상품·배달
   * 문제만. 회수비 면제 사유는 서버가 사유로 정한다.
   */
  private ClaimView createByCustomer(
      String idempotencyKey, String sourceSystem, PmartPrincipal who, CreateReturn in) {
    if (!"CUSTOMER_APP".equals(in.channel())) {
      throw new PmartException(
          ErrorCode.VALIDATION_FAILED, "고객 반품은 고객 앱 채널(CUSTOMER_APP)입니다: " + in.channel());
    }
    if (in.faultCode() != null || in.identityMethod() != null || in.caseRef() != null) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "면제 사유·본인 확인·사건 연결은 고객센터 접수에만 씁니다.");
    }
    if (!ReturnRules.CUSTOMER_RETURN_REASONS.contains(in.reason())) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "앱 반품 사유가 아닙니다: " + in.reason());
    }
    if (in.pickupNote() != null && in.pickupNote().length() > ExchangeRules.MAX_NOTE) {
      throw new PmartException(
          ErrorCode.VALIDATION_FAILED, "회수 요청사항은 " + ExchangeRules.MAX_NOTE + "자까지입니다.");
    }
    // 남의 주문은 다른 검사보다 먼저 404(있는지조차 알리지 않는다)
    JsonNode order = upstreams.order(in.orderId());
    if (order == null || !who.subject().equals(order.path("accountId").asString())) {
      throw PmartException.notFound("ORDER_NOT_FOUND", "주문이 없습니다.");
    }
    List<ReturnRules.OrderLine> lines = orderLines(order);
    try {
      ExchangeRules.checkEvidence(in.reason(), in.reasonDetail(), in.evidenceRefs());
    } catch (ClaimRules.Rejection r) {
      throw new PmartException(
          r.code(), HttpStatus.UNPROCESSABLE_CONTENT, r.getMessage(), false, List.of());
    }
    String faultCode = ReturnRules.customerFaultCode(in.reason());
    Duration deadline = props.returnDeadline();
    if (deadline == null) {
      throw PmartException.configRequired("pmart.claim.return-deadline");
    }
    try {
      // 먼저 거르기(받은 상품 없음·줄 없음 — 온도대 조회 전). 잠금 뒤 open 에서 점유까지 다시 본다
      ReturnRules.checkReturnable(
          lines,
          in.lines().stream()
              .map(r -> new ReturnRules.Requested(r.orderLineId(), r.qty()))
              .toList(),
          Map.of());
    } catch (ClaimRules.Rejection r) {
      throw new PmartException(
          r.code(), HttpStatus.UNPROCESSABLE_CONTENT, r.getMessage(), false, List.of());
    }
    Map<String, String> skuOf = new HashMap<>();
    lines.forEach(l -> skuOf.put(l.orderLineId(), l.sku()));
    List<String> skus =
        in.lines().stream()
            .map(r -> skuOf.get(r.orderLineId()))
            .filter(java.util.Objects::nonNull)
            .distinct()
            .toList();
    Map<String, String> storage = skus.isEmpty() ? Map.of() : upstreams.storageTypes(skus);
    Instant orderedAt = ExchangeService.orderedAt(order);
    String claimId =
        idempotency
            .execute(
                new RequestKey(
                    sourceSystem, idempotencyKey, "createCustomerReturnClaim", who.subject()),
                in,
                String.class,
                () -> {
                  Map<String, Instant> received = exchangeStore.receivedAt(in.orderId());
                  ExchangeService.checkWindow(
                      "반품",
                      "받으신 날부터 7일, 받은 기록이 없으면 주문하신 날부터 7일",
                      in.reason(),
                      in.lines().stream()
                          .filter(r -> skuOf.containsKey(r.orderLineId()))
                          .map(
                              r ->
                                  new ExchangeRules.WindowLine(
                                      r.orderLineId(),
                                      ExchangeRules.returnBasis(
                                          received.get(r.orderLineId()), orderedAt),
                                      storage.get(skuOf.get(r.orderLineId()))))
                          .toList(),
                      clock.instant());
                  String id = open(who.subject(), in, faultCode, order, lines, deadline, who);
                  photos.attach(id, who.subject(), in.evidenceRefs());
                  return id;
                })
            .value();
    return ClaimView.of(store, claimId);
  }

  private static @Nullable String blankToNull(@Nullable String s) {
    return s == null || s.isBlank() ? null : s;
  }

  private static List<ReturnRules.OrderLine> orderLines(JsonNode order) {
    List<ReturnRules.OrderLine> lines = new ArrayList<>();
    for (JsonNode l : order.path("lines")) {
      lines.add(
          new ReturnRules.OrderLine(
              l.path("orderLineId").asString(),
              l.path("sku").asString(),
              l.path("unitPrice").asLong(),
              l.path("originalQty").asInt(),
              l.path("deliveredQty").asInt(0), // 전달 완료 수량(2026-11-17 — 배달 중 반품 불가)
              l.path("discountShare").asLong(0),
              l.path("freeQuantity").asInt(0))); // ADR-0090 A4 묶음 단위
    }
    return lines;
  }

  /**
   * @param customer 고객 앱 접수면 그 고객(created_by 를 비운다), 직원이면 null
   */
  private String open(
      String actorId,
      CreateReturn in,
      @Nullable String faultCode,
      JsonNode order,
      List<ReturnRules.OrderLine> orderLines,
      Duration deadline,
      @Nullable PmartPrincipal customer) {
    store.lockOrderForReturn(in.orderId());
    List<ReturnRules.Requested> requested =
        in.lines().stream().map(r -> new ReturnRules.Requested(r.orderLineId(), r.qty())).toList();
    Map<String, Integer> occupied = store.returnOccupied(in.orderId());
    try {
      ReturnRules.checkReturnable(orderLines, requested, occupied);
    } catch (ClaimRules.Rejection r) {
      throw new PmartException(
          r.code(), HttpStatus.UNPROCESSABLE_CONTENT, r.getMessage(), false, List.of());
    }
    // 일부 4,500 / 전체 9,000, 주문당 합 9,000 까지(0.22.0) — 잠금 뒤 점유·이미 물린 회수비로 판정
    long fee =
        ReturnRules.returnFee(
            faultCode, orderLines, requested, occupied, store.returnFeesCharged(in.orderId()));
    Duration wait = props.returnFeePaymentWait();
    if (fee > 0 && wait == null) {
      throw PmartException.configRequired("pmart.claim.return-fee-payment-wait");
    }
    Map<String, ReturnRules.OrderLine> byLine = new HashMap<>();
    orderLines.forEach(l -> byLine.put(l.orderLineId(), l));
    Map<String, JsonNode> orderLineNodes = new HashMap<>(); // BR-92 — 품목 상품 사본
    for (JsonNode l : order.path("lines")) {
      orderLineNodes.put(l.path("orderLineId").asString(), l);
    }
    Instant now = clock.instant();
    String claimId = "CLM-" + UUID.randomUUID();
    long items = 0;
    List<LineRow> rows = new ArrayList<>();
    int n = 1;
    for (ReturnRules.Requested r : requested) {
      ReturnRules.OrderLine l = byLine.get(r.orderLineId());
      items += l.unitPrice() * r.qty();
      rows.add(
          new LineRow(
                  claimId + "-L" + n++,
                  claimId,
                  r.orderLineId(),
                  l.sku(),
                  r.qty(),
                  r.qty(),
                  "APPROVED",
                  l.unitPrice() * r.qty(),
                  l.unitPrice(),
                  l.originalQty(),
                  l.discountShare(),
                  0,
                  0,
                  0,
                  0)
              .withProduct(orderLineNodes.get(r.orderLineId())));
    }
    ClaimRow c =
        new ClaimRow(
            claimId,
            in.orderId(),
            order.path("accountId").asString(),
            "RETURN",
            fee > 0 ? ReturnRules.FEE_PENDING : ReturnRules.IN_PROGRESS,
            in.reason(),
            in.reasonDetail(),
            in.channel(),
            null,
            1,
            order.path("paymentAttemptId").asString(),
            order.path("approvedAmount").asLong(),
            items,
            0,
            0,
            null,
            now,
            now,
            null,
            now,
            faultCode,
            in.identityMethod(),
            in.identityNote(),
            in.caseRef(),
            customer == null ? actorId : null,
            order.path("mfcId").asString(null),
            null,
            now.plus(deadline));
    store.insert(c, rows);
    if (customer != null) {
      // 회수 요청(면제면 바로 아래)보다 먼저 — ReturnPickups 가 이 요청사항을 읽는다
      store.insertReturnNote(claimId, blankToNull(in.pickupNote()), now);
    }
    events.claimOpened(c, rows, fee);
    if (fee > 0 && wait != null) {
      fees.open(c, fee, now.plus(wait), now);
      log.info("반품 {} 주문 {} 접수 — 회수비 {}원 결제 대기", claimId, in.orderId(), fee);
    } else {
      pickups.request(c, "SYSTEM", now);
      log.info(
          "반품 {} 주문 {} 접수 — 회수비 없음({}), 회수 요청",
          claimId,
          in.orderId(),
          faultCode == null ? "주문당 한도를 채움" : faultCode);
    }
    return claimId;
  }

  // ---------- 고객: 회수비 다시 결제 ----------

  public ClaimView retryFee(
      String idempotencyKey, String sourceSystem, PmartPrincipal who, String claimId) {
    if (who.type() != PmartPrincipal.PrincipalType.CUSTOMER) {
      throw new PmartException(ErrorCode.FORBIDDEN, "고객 본인만 회수비를 결제할 수 있습니다.");
    }
    idempotency.execute(
        new RequestKey(sourceSystem, idempotencyKey, "retryReturnFee", who.subject()),
        claimId,
        String.class,
        () -> {
          fees.retry(claimId, who.subject());
          return claimId;
        });
    return ClaimView.of(store, claimId);
  }

  // ---------- 상담원: 회수 후속 조치 ----------

  public ClaimView recoveryAction(
      String idempotencyKey,
      String sourceSystem,
      PmartPrincipal who,
      RecoveryAction in,
      @Nullable Integer expectedVersion) {
    requireStaff(who);
    if (in.note() == null || in.note().isBlank() || in.note().length() > 500) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "조치 사유(note, 1~500자)가 필요합니다.");
    }
    idempotency.execute(
        new RequestKey(sourceSystem, idempotencyKey, "returnRecoveryAction", who.subject()),
        in,
        String.class,
        () -> {
          ClaimRow c =
              store
                  .lock(in.claimId())
                  .orElseThrow(() -> PmartException.notFound("CLAIM_NOT_FOUND", "클레임이 없습니다."));
          boolean exchange = ExchangeRules.EXCHANGE.equals(c.type());
          // 0.18.0 교환 기존 상품 회수: 다시 회수·회수 종료만(교환 취소는 없다 — 재발송이 이미 나갔다)
          if (!"RETURN".equals(c.type())
              && !(exchange
                  && (RETRY_PICKUP.equals(in.action()) || CLOSE_AS_RECEIVED.equals(in.action())))) {
            throw new PmartException(
                "UNSUPPORTED_ACTION",
                HttpStatus.UNPROCESSABLE_CONTENT,
                exchange
                    ? "교환은 다시 회수(RETRY_PICKUP)·회수 종료(CLOSE_AS_RECEIVED)만 할 수 있습니다."
                    : "반품(RETURN)·교환(EXCHANGE) 클레임만 회수 조치를 할 수 있습니다.",
                false,
                List.of());
          }
          if (expectedVersion != null && expectedVersion != c.version()) {
            throw PmartException.versionConflict(
                "클레임이 이미 바뀌었습니다(기대 버전 " + expectedVersion + ", 현재 " + c.version() + ").");
          }
          Instant now = clock.instant();
          if (in.feeRefund() != null && !CANCEL.equals(in.action())) {
            throw new PmartException(
                ErrorCode.VALIDATION_FAILED, "feeRefund 는 반품 취소(CANCEL)에만 씁니다.");
          }
          switch (in.action()) {
            case RETRY_PICKUP -> {
              if (!ReturnRules.RECOVERY_FAILED.equals(c.state())) {
                throw PmartException.invalidState("회수 실패(RECOVERY_FAILED) 상태에서만 다시 회수를 요청합니다.");
              }
              if (ReturnRules.pastDeadline(c.returnDeadlineAt(), now)) {
                throw conflict(
                    "RETURN_DEADLINE_PASSED",
                    "반품 기한(" + c.returnDeadlineAt() + ")이 지나 다시 회수를 요청할 수 없습니다 — 반품 취소만 할 수 있습니다.");
              }
              if (!ReturnRules.csRetryAllowed(countedFailures(c.claimId()))) {
                throw conflict(
                    "PICKUP_ATTEMPTS_EXHAUSTED",
                    "회수 시도 "
                        + ReturnRules.MAX_PICKUP_ATTEMPTS
                        + "번(자동 2 + 상담원 1)을 모두 썼습니다 — 반품 취소만 할 수 있습니다.");
              }
              store.updateState(c.claimId(), ReturnRules.IN_PROGRESS, null, null, null, now);
              pickups.request(store.lock(c.claimId()).orElseThrow(), who.subject(), now);
            }
            case CANCEL -> {
              if (!ReturnRules.FEE_PENDING.equals(c.state())
                  && !ReturnRules.RECOVERY_FAILED.equals(c.state())) {
                throw PmartException.invalidState(
                    "회수비 결제 대기·회수 실패 상태에서만 반품을 취소합니다(지금 " + c.state() + ").");
              }
              if (anythingCollected(c.claimId())) {
                throw PmartException.invalidState(
                    "이미 수거·반입된 회수품이 있어 반품을 취소할 수 없습니다 — 받은 만큼만 끝내기(CLOSE_AS_RECEIVED)를 쓰세요.");
              }
              try {
                cancelReturn(c, "CS_CANCELLED", "RETURN_CANCELLED", in.feeRefund(), now);
              } catch (ClaimRules.Rejection r) {
                throw new PmartException(
                    r.code(), HttpStatus.UNPROCESSABLE_CONTENT, r.getMessage(), false, List.of());
              }
            }
            case CLOSE_AS_RECEIVED -> {
              if (exchange) {
                closeExchangePickup(c, who.subject(), now);
              } else {
                closeAsReceived(c, now);
              }
            }
            default ->
                throw new PmartException(
                    ErrorCode.VALIDATION_FAILED, "알 수 없는 조치입니다: " + in.action());
          }
          store.insertAction(
              "CLA-" + UUID.randomUUID(), c.claimId(), in.action(), who.subject(), in.note(), now);
          log.info("반품 {} 상담원 조치 {} by {}", c.claimId(), in.action(), who.subject());
          return c.claimId();
        });
    return ClaimView.of(store, in.claimId());
  }

  // ---------- 사건 반영(inbox 트랜잭션 안) ----------

  /** delivery.delivery.v1 — 고객 반품 회수 배송(purpose CLAIM_RETURN·claimId)의 생성·수거·반납·실패. 그 밖은 지나간다. */
  public void onDeliveryEvent(EventEnvelope e) {
    JsonNode p = e.payload();
    switch (e.eventType()) {
      case "DeliveryCreated" -> {
        if ("CLAIM_RETURN".equals(p.path("purpose").asString(null))) {
          linkDelivery(p);
        }
      }
      case "ReturnPickedUp", "ReturnDelivered" -> {
        String purpose = p.path("purpose").asString(null);
        if (purpose == null || "CLAIM_RETURN".equals(purpose)) {
          pickupProgress(e.eventType(), p);
        }
      }
      // 회수 실패: delivery 는 고객 반품 회수 실패를 ReturnPickupFailed 로 낸다(DD-3, PC 5 2026-11-17 —
      // claimId·reason·contactAttempts).
      // DeliveryFailed 는 claimId 가 실린 경우만 받는다(같은 처리, 두 번 와도 회수 줄 상태로 한 번만)
      case "ReturnPickupFailed", "DeliveryFailed" -> pickupFailed(p);
      // 재배차 없는 배차 취소(dispatch reassign=false) — 그 회수 배송은 끝났다. 회수 실패와 같은 길(2026-12-13)
      case "DeliveryCancelledBeforePickup" -> pickupCancelled(p);
      default -> {}
    }
  }

  private void linkDelivery(JsonNode p) {
    String claimId = p.path("claimId").asString(null);
    String deliveryId = p.path("deliveryId").asString(null);
    if (claimId == null || deliveryId == null) {
      return;
    }
    String requestId = p.path("pickupRequestId").asString(null);
    PickupRow pickup =
        requestId != null
            ? store.pickup(requestId).orElse(null)
            : store
                .lastPickup(claimId)
                .filter(x -> x.deliveryId() == null && "REQUESTED".equals(x.state()))
                .orElse(null);
    if (pickup == null) {
      log.warn("반품 {} 회수 배송 {} — 이을 회수 요청이 없음", claimId, deliveryId);
      return;
    }
    store.linkPickupDelivery(pickup.pickupRequestId(), deliveryId, clock.instant());
  }

  private @Nullable PickupRow pickupOf(@Nullable String claimId, @Nullable String deliveryId) {
    if (deliveryId != null) {
      PickupRow byDelivery = store.pickupByDelivery(deliveryId).orElse(null);
      if (byDelivery != null) {
        return byDelivery;
      }
    }
    return claimId == null ? null : store.lastPickup(claimId).orElse(null);
  }

  private void pickupProgress(String type, JsonNode p) {
    String claimId = p.path("claimId").asString(null);
    if (claimId == null) {
      return; // 오배송 회수 등 클레임 없는 회수
    }
    ClaimRow c = store.lock(claimId).orElse(null);
    if (c == null || !returnOrExchange(c)) {
      return;
    }
    boolean exchange = ExchangeRules.EXCHANGE.equals(c.type());
    String deliveryId = p.path("deliveryId").asString(null);
    PickupRow pickup = pickupOf(claimId, deliveryId);
    Instant now = clock.instant();
    boolean pickedUp = "ReturnPickedUp".equals(type);
    // 교환: 수거 사건 없이 반납이 먼저 오면 반납 줄을 받은 수량으로도 센다(종결 판정이 받은 수량을 본다)
    boolean countLines =
        pickedUp
            || (exchange
                && pickup != null
                && ("REQUESTED".equals(pickup.state()) || "FAILED".equals(pickup.state())));
    if (pickup != null) {
      if (pickedUp && !"REQUESTED".equals(pickup.state()) && !"FAILED".equals(pickup.state())) {
        return; // 이미 반영한 수거
      }
      if (!pickedUp && "DELIVERED".equals(pickup.state())) {
        return;
      }
      store.updatePickup(
          pickup.pickupRequestId(), pickedUp ? "PICKED_UP" : "DELIVERED", deliveryId, null, now);
    }
    if (countLines) {
      Map<String, Integer> room = new LinkedHashMap<>();
      List<LineRow> lines = store.lines(claimId);
      lines.forEach(l -> room.put(l.claimLineId(), target(c, l) - l.pickedUpQty()));
      for (JsonNode l : p.path("lines")) {
        Map<String, Integer> got =
            ReturnRules.allocate(
                slots(lines, room),
                l.path("orderLineId").asString(null),
                "",
                l.path("qty").asInt());
        got.forEach(
            (claimLineId, q) -> {
              store.addLineProgress(claimLineId, q, 0, 0, 0);
              room.merge(claimLineId, -q, Integer::sum);
            });
      }
    }
    String next = pickedUp ? "PICKED_UP" : "DELIVERED_TO_STORE";
    if (c.pickupState() == null
        || Set.of("REQUESTED", "PICKED_UP", "FAILED").contains(c.pickupState())) {
      store.updatePickupState(claimId, next, now);
    }
    if (ReturnRules.RECOVERY_FAILED.equals(c.state())) {
      // 실패로 본 뒤 실제로는 받았다(늦은 사건) — 진행으로 되돌린다
      store.updateState(claimId, ReturnRules.IN_PROGRESS, null, null, null, now);
    }
    log.info("{} {} 회수 {}", c.type(), claimId, next);
    if (exchange && !pickedUp) {
      // 0.18.0 — MFC 반납: 승인 수량을 모두 받았으면 회수 끝(재발송 결과도 있으면 닫힘). 덜 받았으면 상담원 회수 종료를 기다린다
      List<LineRow> lines = store.lines(claimId);
      if (ExchangeRules.pickupComplete(
          lines.stream()
              .map(l -> new ExchangeRules.PickupLine(RefundService.settleQty(l), l.pickedUpQty()))
              .toList())) {
        exchanges.pickupFinished(claimId, ExchangeReshipments.PICKUP_DONE_BY_DELIVERY, now);
      } else {
        log.warn("교환 {} 반납됐지만 승인 수량보다 적게 받음 — 상담원 회수 종료·다시 회수 대기", claimId);
      }
    }
  }

  private void pickupFailed(JsonNode p) {
    String claimId = p.path("claimId").asString(null);
    String deliveryId = p.path("deliveryId").asString(null);
    PickupRow pickup = null;
    if (deliveryId != null) {
      pickup = store.pickupByDelivery(deliveryId).orElse(null);
    }
    if (pickup == null && claimId != null) {
      pickup = store.lastPickup(claimId).orElse(null);
    }
    if (pickup == null) {
      return; // 고객 반품 회수 배송이 아니다(일반 배송 실패)
    }
    ClaimRow c = store.lock(pickup.claimId()).orElse(null);
    if (c == null) {
      return;
    }
    String reason = p.path("reason").asString(null);
    // 고객 사유인가(ReturnPickupFailed.customerReason — DeliveryFailed 에는 없어 사유 코드로)
    Boolean customerReason =
        p.hasNonNull("customerReason") ? p.path("customerReason").asBoolean() : null;
    String kind = ReturnRules.failureKind(reason, customerReason);
    if (!"REQUESTED".equals(pickup.state())) {
      // 이미 받은 뒤의 실패(반납 전 사고 등)는 회수 실패가 아니다 — 기록만, 사람이 본다
      log.warn(
          "반품 {} 회수 {} 가 {} 인데 배송 실패({}) — 자동 처리 없음",
          c.claimId(),
          pickup.pickupRequestId(),
          pickup.state(),
          reason);
      return;
    }
    recordPickupFailure(c, pickup, deliveryId, reason, kind);
  }

  /**
   * delivery-dispatch {@code DeliveryCancelledBeforePickup}(2026-12-13): 회수 배송이 픽업 전에 재배차 없이
   * 취소됐다(재배차하는 취소는 {@code DeliveryAssignmentChanged} 라 여기 오지 않는다). 사건에 claimId 가 없어 회수 배송 번호로 회수
   * 요청을 찾고, 그것이 클레임의 마지막 회수 요청이며 아직 진행 중일 때만 회수 실패와 같은 길(자동 재요청·RECOVERY_FAILED·기한 뒤 자동 취소)로 넘긴다 —
   * 그래야 진행 중 회수 요청(REQUESTED)이 남아 받은 만큼만 끝내기(409)·기한 자동 취소(건너뜀)를 막지 않는다. 고객 배송·오배송 회수 등 다른 목적, 이
   * 서비스가 모르는 배송, 옛 배송 번호의 늦은 사건, 이미 끝난 회수, 같은 취소가 다시 온 것은 무시한다({@link
   * ReturnRules#cancelledPickupCounts}).
   */
  private void pickupCancelled(JsonNode p) {
    String purpose = p.path("purpose").asString(null);
    String deliveryId = p.path("deliveryId").asString(null);
    if (deliveryId == null
        || (purpose != null && !ReturnRules.CLAIM_RETURN_PURPOSE.equals(purpose))) {
      return;
    }
    PickupRow pickup = store.pickupByDelivery(deliveryId).orElse(null);
    if (pickup == null) {
      return; // 이 서비스가 이은 회수 배송이 아니다(고객 배송 등)
    }
    ClaimRow c = store.lock(pickup.claimId()).orElse(null);
    if (c == null || !returnOrExchange(c)) {
      return;
    }
    String reason = p.path("reason").asString(null);
    String last = store.lastPickup(c.claimId()).map(PickupRow::pickupRequestId).orElse(null);
    if (!ReturnRules.cancelledPickupCounts(
        purpose, pickup.pickupRequestId(), pickup.state(), last)) {
      log.info(
          "{} {} 회수 배송 {} 픽업 전 취소({}) — 회수 요청 {} 이 {}(마지막 {}), 그대로 둔다",
          c.type(),
          c.claimId(),
          deliveryId,
          reason,
          pickup.pickupRequestId(),
          pickup.state(),
          last);
      return;
    }
    log.info(
        "{} {} 회수 배송 {} 이 픽업 전에 취소됨({}) — 회수 실패로 처리", c.type(), c.claimId(), deliveryId, reason);
    recordPickupFailure(
        c,
        pickup,
        deliveryId,
        ReturnRules.cancelledPickupReason(reason),
        ReturnRules.failureKind(reason, null));
  }

  /**
   * 진행 중(REQUESTED) 회수 요청 하나의 실패를 기록하고 다음을 정한다(호출자 트랜잭션·클레임 잠금 아래): 기한이 지났으면 자동 취소, 우리 잘못이면 횟수에 넣지
   * 않고 다시, 첫 실패면 자동 재요청, 그 밖은 RECOVERY_FAILED + {@code ReturnRecoveryFailed}. 클레임이 진행 중이 아니면 요청 줄만
   * 실패로 남긴다.
   */
  private void recordPickupFailure(
      ClaimRow c,
      PickupRow pickup,
      @Nullable String deliveryId,
      @Nullable String reason,
      String kind) {
    Instant now = clock.instant();
    store.failPickup(
        pickup.pickupRequestId(), deliveryId, reason == null ? null : trim(reason), kind, now);
    if (!ReturnRules.IN_PROGRESS.equals(c.state())) {
      return;
    }
    int counted = countedFailures(c.claimId()); // 방금 실패 포함(우리 잘못은 빼고)
    if (ReturnRules.pastDeadline(c.returnDeadlineAt(), now)) {
      // 반품 기한(접수 + 7일)이 지난 뒤의 실패 — 더 회수하지 않는다(추가 결정 5)
      if (!anythingCollected(c.claimId())) {
        log.info("반품 {} 기한이 지난 뒤 회수 실패({}) — 자동 취소", c.claimId(), reason);
        cancelReturn(c, "RETURN_DEADLINE", "RETURN_EXPIRED", null, now);
        return;
      }
    } else if (ReturnRules.FAIL_OURS.equals(kind)) {
      // 라이더·우리 잘못 — 횟수에서 빼고 바로 다시(추가 결정 4)
      log.info(
          "반품 {} 회수 {}번째 실패(우리 쪽 {}) — 횟수에 넣지 않고 바로 다시 요청",
          c.claimId(),
          pickup.attemptNo(),
          reason);
      pickups.request(c, "SYSTEM", now);
      return;
    } else if (ReturnRules.autoRetryAfterFailure(counted)) {
      log.info("반품 {} 회수 실패 {}번째({}) — 자동으로 다시 요청", c.claimId(), counted, reason);
      pickups.request(c, "SYSTEM", now);
      return;
    }
    boolean retryAllowed =
        ReturnRules.csRetryAllowed(counted) && !ReturnRules.pastDeadline(c.returnDeadlineAt(), now);
    store.updateState(c.claimId(), ReturnRules.RECOVERY_FAILED, null, null, null, now);
    store.updatePickupState(c.claimId(), "FAILED", now);
    events.returnRecoveryFailed(
        c, pickup.attemptNo(), counted, retryAllowed, deliveryId, reason, now);
    log.info(
        "반품 {} 회수 실패 {}번째({}) — 상담원 재연락(다시 회수 {})",
        c.claimId(),
        counted,
        reason,
        retryAllowed ? "가능" : "불가 — 취소만");
  }

  // ---------- 반품 기한(추가 결정 5) ----------

  /**
   * 반품 전체 기한(접수 + {@code pmart.claim.return-deadline})이 지났는데 회수가 하나도 안 된 반품을 자동 취소한다. 진행 중인 회수 요청이
   * 있으면 그 결과를 기다리고(실패하면 그때 취소 — {@link #onDeliveryEvent}), 무엇이든 수거·반입됐으면 상담원 "받은 만큼만 끝내기"로 둔다. 낸
   * 회수비는 회수 실패 종류 규칙대로(파손·기타는 상담원 판단이 없으니 돌려주지 않음).
   */
  @Scheduled(fixedDelayString = "${pmart.claim.return-deadline-sweep-interval:PT5M}")
  public void expireOverdue() {
    for (String claimId : store.overdueReturns(clock.instant())) {
      try {
        expire(claimId);
      } catch (RuntimeException ex) {
        log.warn("반품 {} 기한 취소 실패 — 다음에 다시: {}", claimId, ex.toString());
      }
    }
  }

  /** 한 반품의 기한 판정(잠금 아래에서 다시 확인). */
  public void expire(String claimId) {
    tx.executeWithoutResult(
        s -> {
          ClaimRow c = store.lock(claimId).orElse(null);
          if (c == null
              || !"RETURN".equals(c.type())
              || !Set.of(
                      ReturnRules.FEE_PENDING, ReturnRules.IN_PROGRESS, ReturnRules.RECOVERY_FAILED)
                  .contains(c.state())) {
            return;
          }
          Instant now = clock.instant();
          if (!ReturnRules.pastDeadline(c.returnDeadlineAt(), now)
              || anythingCollected(claimId)
              || store.pickups(claimId).stream().anyMatch(x -> "REQUESTED".equals(x.state()))) {
            return;
          }
          log.info("반품 {} 기한({})까지 회수 안 됨 — 자동 취소", claimId, c.returnDeadlineAt());
          cancelReturn(c, "RETURN_DEADLINE", "RETURN_EXPIRED", null, now);
        });
  }

  /**
   * 반품 취소(상담원 CANCEL·기한 자동 취소, 호출자 트랜잭션 안). 결제 대기 회수비는 더 받지 않고(그 뒤 승인되면 보상 취소), 낸 회수비는 회수 실패 종류
   * 규칙(추가 결정 2) — 돌려주면 회수비 결제의 전액 취소 의도를 만들고 커밋 뒤 실행.
   *
   * @param csFeeRefund 상담원 선택(파손·기타일 때만 쓰임). 규칙과 다르면 {@link ClaimRules.Rejection} — 아무것도 바꾸기 전에
   */
  private void cancelReturn(
      ClaimRow c, String rejectReason, String outcome, @Nullable Boolean csFeeRefund, Instant now) {
    FeeRow f = store.lockFee(c.claimId()).orElse(null);
    boolean paid = f != null && ReturnRules.FEE_PAID.equals(f.state());
    boolean refundFee = false;
    if (paid) {
      refundFee =
          ReturnRules.refundFee(ReturnRules.feeRefundRule(failureKinds(c.claimId())), csFeeRefund);
    } else if (Boolean.TRUE.equals(csFeeRefund)) {
      throw new ClaimRules.Rejection(
          "FEE_REFUND_NOT_ALLOWED", "돌려줄 회수비가 없습니다(회수비가 없는 반품이거나 아직 결제되지 않음).");
    }
    fees.stopWaiting(c.claimId(), now);
    if (paid) {
      if (refundFee) {
        RefundRow r = refunds.createFeeRefund(c, f, now);
        store.decideFeeRefund(c.claimId(), ReturnRules.FEE_REFUND, r.refundIntentId(), now);
        String refundId = r.refundIntentId();
        TransactionSynchronizationManager.registerSynchronization(
            new TransactionSynchronization() {
              @Override
              public void afterCommit() {
                refunds.executeAsync(refundId);
              }
            });
        log.info("반품 {} 취소 — 낸 회수비 {}원 돌려줌({})", c.claimId(), f.amount(), refundId);
      } else {
        store.decideFeeRefund(c.claimId(), ReturnRules.FEE_KEEP, null, now);
        log.info("반품 {} 취소 — 낸 회수비는 돌려주지 않음", c.claimId());
      }
    }
    store.updateState(c.claimId(), ReturnRules.CANCELLED, rejectReason, null, now, now);
    events.claimClosed(c, outcome, now);
  }

  // ---------- 받은 만큼만 끝내기(추가 결정 6) ----------

  /**
   * MFC 가 요청보다 적게 받았을 때 상담원이 끝낸다(호출자 트랜잭션 안, 클레임 잠금 뒤): 행마다 정산 수량 = 받은 수량, 남은 수량은 환불 없음. 받은 수량이 모두
   * 검수·환불되면 CLOSED(RETURN_SHORT_CLOSED), 아직이면 IN_PROGRESS 로 두고 검수·환불 뒤 끝난다. 진행 중인 회수 요청이 있으면 409.
   */
  private void closeAsReceived(ClaimRow c, Instant now) {
    if (!ReturnRules.IN_PROGRESS.equals(c.state())
        && !ReturnRules.RECOVERY_FAILED.equals(c.state())) {
      throw PmartException.invalidState("회수 진행·회수 실패 상태에서만 받은 만큼만 끝냅니다(지금 " + c.state() + ").");
    }
    if (store.pickups(c.claimId()).stream().anyMatch(x -> "REQUESTED".equals(x.state()))) {
      throw conflict("PICKUP_IN_PROGRESS", "진행 중인 회수 요청이 있습니다 — 결과(수거·실패)를 받은 뒤 끝내세요.");
    }
    List<LineRow> lines = store.lines(c.claimId());
    Map<String, Integer> settle;
    try {
      settle =
          ReturnRules.shortClose(
              lines.stream()
                  .map(
                      l ->
                          new ReturnRules.ShortLine(
                              l.claimLineId(), l.requestedQty(), l.receivedQty(), l.inspectedQty()))
                  .toList());
    } catch (ClaimRules.Rejection r) {
      throw conflict(r.code(), r.getMessage());
    }
    settle.forEach(store::settleLine);
    // 회수 실패에서 끝내도 검수·환불을 받도록 진행으로(버전 +1 — 상담원 조치)
    store.updateState(c.claimId(), ReturnRules.IN_PROGRESS, null, null, null, now);
    boolean allInspected =
        lines.stream().allMatch(l -> l.inspectedQty() >= settle.get(l.claimLineId()));
    if (allInspected) {
      store.updatePickupState(c.claimId(), "INSPECTED", now);
    }
    if (!refunds.closeReturnIfDone(c.claimId(), now)) {
      log.info("반품 {} 받은 만큼만 끝내기 — 남은 검수·환불 뒤 종결", c.claimId());
    }
  }

  /**
   * 교환 기존 상품 회수 종료(0.18.0, 상담원 CLOSE_AS_RECEIVED, 호출자 트랜잭션 안·클레임 잠금 뒤): 덜 받았거나(받은 것이 없어도) 회수를 더 하지
   * 않기로 했을 때. 진행 중인 회수(요청됨·수거됨 — 아직 MFC 에 안 들어옴)가 있으면 409 PICKUP_IN_PROGRESS. 회수 끝으로 기록하고 재발송 결과도
   * 있으면 닫는다. 교환비·상품 금액은 그대로(돌려주거나 더 받지 않는다).
   */
  private void closeExchangePickup(ClaimRow c, String staffId, Instant now) {
    if (!ReturnRules.IN_PROGRESS.equals(c.state())
        && !ReturnRules.RECOVERY_FAILED.equals(c.state())) {
      throw PmartException.invalidState("회수 진행·회수 실패 상태에서만 회수를 끝냅니다(지금 " + c.state() + ").");
    }
    if (store.pickups(c.claimId()).stream()
        .anyMatch(x -> "REQUESTED".equals(x.state()) || "PICKED_UP".equals(x.state()))) {
      throw conflict("PICKUP_IN_PROGRESS", "진행 중인 회수가 있습니다 — 결과(반납·실패)를 받은 뒤 끝내세요.");
    }
    if (ReturnRules.RECOVERY_FAILED.equals(c.state())) {
      store.updateState(c.claimId(), ReturnRules.IN_PROGRESS, null, null, null, now);
    }
    exchanges.pickupFinished(c.claimId(), staffId, now);
  }

  private static boolean returnOrExchange(ClaimRow c) {
    return "RETURN".equals(c.type()) || ExchangeRules.EXCHANGE.equals(c.type());
  }

  /** 회수·반입·검수 칸 — 반품은 요청 수량(0.2.0 그대로), 교환은 승인 수량(0.18.0 부분 승인). */
  private static int target(ClaimRow c, LineRow l) {
    return ExchangeRules.EXCHANGE.equals(c.type()) ? RefundService.settleQty(l) : l.requestedQty();
  }

  private List<String> failureKinds(String claimId) {
    return store.pickups(claimId).stream()
        .filter(PickupRow::failed)
        .map(x -> x.failureKind() == null ? ReturnRules.FAIL_OTHER : x.failureKind())
        .toList();
  }

  private int countedFailures(String claimId) {
    return ReturnRules.countedFailures(failureKinds(claimId));
  }

  /** 무엇이든 수거·반입·검수됐나(회수가 일부라도 된 반품 — 자동 취소·상담원 취소 대상이 아니다). */
  private boolean anythingCollected(String claimId) {
    return store.lines(claimId).stream()
        .anyMatch(l -> l.pickedUpQty() > 0 || l.receivedQty() > 0 || l.inspectedQty() > 0);
  }

  private static PmartException conflict(String code, String message) {
    return new PmartException(code, HttpStatus.CONFLICT, message, false, List.of());
  }

  /** mfc.inbound.v1 — ReturnItemReceived: 수령 수량(검수 대기). 환불은 검수 뒤. */
  public void onInboundEvent(EventEnvelope e) {
    if (!"ReturnItemReceived".equals(e.eventType())) {
      return;
    }
    JsonNode p = e.payload();
    String claimId = p.path("claimId").asString(null);
    if (claimId == null) {
      return;
    }
    ClaimRow c = store.lock(claimId).orElse(null);
    if (c == null || !returnOrExchange(c)) {
      return;
    }
    boolean exchange = ExchangeRules.EXCHANGE.equals(c.type());
    Instant now = clock.instant();
    String receiptId = p.path("returnReceiptId").asString(e.eventId().toString());
    if (!store.markFact("RECEIPT", receiptId, claimId, now)) {
      return;
    }
    List<LineRow> lines = store.lines(claimId);
    Map<String, Integer> room = new LinkedHashMap<>();
    lines.forEach(l -> room.put(l.claimLineId(), target(c, l) - l.receivedQty()));
    for (JsonNode l : p.path("lines")) {
      int qty = l.path("qty").asInt();
      Map<String, Integer> got =
          ReturnRules.allocate(
              slots(lines, room),
              l.path("orderLineId").asString(null),
              l.path("sku").asString(""),
              qty);
      int taken = got.values().stream().mapToInt(Integer::intValue).sum();
      if (taken < qty) {
        log.warn("반품 {} 반입 {} — 요청보다 {}개 더 들어옴(기록하지 않음)", claimId, receiptId, qty - taken);
      }
      got.forEach(
          (claimLineId, q) -> {
            store.addLineProgress(claimLineId, 0, q, 0, 0);
            room.merge(claimLineId, -q, Integer::sum);
          });
    }
    if (!"INSPECTED".equals(c.pickupState())) {
      store.updatePickupState(claimId, "RECEIVED", now);
    }
    if (ReturnRules.RECOVERY_FAILED.equals(c.state())) {
      store.updateState(claimId, ReturnRules.IN_PROGRESS, null, null, null, now);
    } else if (exchange && !ReturnRules.IN_PROGRESS.equals(c.state())) {
      // 교환은 MFC 반납(ReturnDelivered)에서 닫히므로 반입은 보통 닫힌 뒤에 온다 — 수량만 기록
      log.info("교환 {} ({}) 회수품 MFC 반입 {} — 수량만 기록", claimId, c.state(), receiptId);
    } else if (!ReturnRules.IN_PROGRESS.equals(c.state())) {
      log.warn("반품 {} 가 {} 인데 회수품이 MFC 에 들어옴({}) — 수량만 기록", claimId, c.state(), receiptId);
    }
    log.info("{} {} MFC 반입 {}", c.type(), claimId, receiptId);
    if (exchange) {
      // 반납 사건을 놓쳤어도 MFC 가 승인 수량을 모두 받았으면 회수 끝(0.18.0)
      List<LineRow> after = store.lines(claimId);
      if (after.stream().allMatch(l -> l.receivedQty() >= RefundService.settleQty(l))
          && after.stream().anyMatch(l -> RefundService.settleQty(l) > 0)) {
        exchanges.pickupFinished(claimId, ExchangeReshipments.PICKUP_DONE_BY_DELIVERY, now);
      }
    }
  }

  /** mfc.quality.v1 — ReturnInspected: 검수 수량 원단가 환불(RESALE·DISPOSE 모두, 1차 감액 없음). */
  public void onQualityEvent(EventEnvelope e) {
    if (!"ReturnInspected".equals(e.eventType())) {
      return;
    }
    JsonNode p = e.payload();
    String claimId = p.path("claimId").asString(null);
    if (claimId == null) {
      return;
    }
    ClaimRow c = store.lock(claimId).orElse(null);
    if (c == null || !returnOrExchange(c)) {
      return;
    }
    String inspectionId = p.path("inspectionId").asString(e.eventId().toString());
    if (ExchangeRules.EXCHANGE.equals(c.type())) {
      exchangeInspected(c, inspectionId, p);
      return;
    }
    if (!ReturnRules.IN_PROGRESS.equals(c.state())
        && !ReturnRules.RECOVERY_FAILED.equals(c.state())) {
      log.error(
          "반품 {} 가 {} 인데 검수 {} 가 들어옴 — 자동 환불하지 않는다(운영자 확인)", claimId, c.state(), inspectionId);
      return;
    }
    Instant now = clock.instant();
    if (!store.markFact("INSPECTION", inspectionId, claimId, now)) {
      return;
    }
    if (ReturnRules.RECOVERY_FAILED.equals(c.state())) {
      store.updateState(claimId, ReturnRules.IN_PROGRESS, null, null, null, now);
      c = store.lock(claimId).orElseThrow();
    }
    List<LineRow> lines = store.lines(claimId);
    Map<String, LineRow> byId = new HashMap<>();
    lines.forEach(l -> byId.put(l.claimLineId(), l));
    Map<String, Integer> room = new LinkedHashMap<>();
    Map<String, Integer> inspected = new HashMap<>();
    // 남은 칸 = 정산 수량(접수 = 요청 수량, 받은 만큼만 끝내기 뒤 = 받은 수량) − 검수됨. 넘는 검수는 환불하지 않는다
    lines.forEach(
        l -> {
          room.put(l.claimLineId(), RefundService.settleQty(l) - l.inspectedQty());
          inspected.put(l.claimLineId(), l.inspectedQty());
        });
    long items = 0;
    long refund = 0;
    List<Map<String, Object>> basis = new ArrayList<>();
    for (JsonNode l : p.path("lines")) {
      int qty = l.path("qty").asInt();
      boolean resale = "RESALE".equals(l.path("disposition").asString());
      Map<String, Integer> got =
          ReturnRules.allocate(
              slots(lines, room),
              l.path("orderLineId").asString(null),
              l.path("sku").asString(""),
              qty);
      int taken = got.values().stream().mapToInt(Integer::intValue).sum();
      if (taken < qty) {
        log.warn("반품 {} 검수 {} — 요청보다 {}개 더 검수됨(환불하지 않음)", claimId, inspectionId, qty - taken);
      }
      for (Map.Entry<String, Integer> g : got.entrySet()) {
        LineRow line = byId.get(g.getKey());
        int q = g.getValue();
        long unit = line.unitPrice() == null ? 0 : line.unitPrice();
        int original = line.originalQty() == null ? 0 : line.originalQty();
        long amount =
            ReturnRules.refundAmount(
                unit, original, line.discountShare(), inspected.get(g.getKey()), q);
        items += unit * q;
        refund += amount;
        inspected.merge(g.getKey(), q, Integer::sum);
        room.merge(g.getKey(), -q, Integer::sum);
        store.addLineProgress(g.getKey(), 0, 0, resale ? q : 0, resale ? 0 : q);
        Map<String, Object> b = new LinkedHashMap<>();
        b.put("orderLineId", line.orderLineId());
        b.put("qty", q);
        b.put("amount", amount);
        b.put("disposition", resale ? "RESALE" : "DISPOSE");
        basis.add(b);
      }
    }
    boolean all = room.values().stream().allMatch(v -> v <= 0);
    store.updatePickupState(claimId, all ? "INSPECTED" : "RECEIVED", now);
    if (refund > 0) {
      RefundRow r = refunds.createReturnRefund(c, inspectionId, items, items - refund, basis, now);
      String refundId = r.refundIntentId();
      TransactionSynchronizationManager.registerSynchronization(
          new TransactionSynchronization() {
            @Override
            public void afterCommit() {
              refunds.executeAsync(refundId);
            }
          });
      log.info("반품 {} 검수 {} — 환불 {} {}원", claimId, inspectionId, refundId, refund);
    }
    refunds.closeReturnIfDone(claimId, now);
  }

  /**
   * 교환 회수품 검수(0.18.0) — 재판매·폐기 수량만 기록한다. 환불은 없다(교환은 같은 상품을 다시 보냈고, 재고 없어 취소된 품목의 상품 금액은 재발송 사가가
   * shortage-refunds 로 따로). 클레임 상태는 바꾸지 않는다(보통 이미 닫힘).
   */
  private void exchangeInspected(ClaimRow c, String inspectionId, JsonNode p) {
    Instant now = clock.instant();
    if (!store.markFact("INSPECTION", inspectionId, c.claimId(), now)) {
      return;
    }
    List<LineRow> lines = store.lines(c.claimId());
    Map<String, Integer> room = new LinkedHashMap<>();
    lines.forEach(l -> room.put(l.claimLineId(), RefundService.settleQty(l) - l.inspectedQty()));
    for (JsonNode l : p.path("lines")) {
      boolean resale = "RESALE".equals(l.path("disposition").asString());
      Map<String, Integer> got =
          ReturnRules.allocate(
              slots(lines, room),
              l.path("orderLineId").asString(null),
              l.path("sku").asString(""),
              l.path("qty").asInt());
      got.forEach(
          (claimLineId, q) -> {
            store.addLineProgress(claimLineId, 0, 0, resale ? q : 0, resale ? 0 : q);
            room.merge(claimLineId, -q, Integer::sum);
          });
    }
    if (room.values().stream().allMatch(v -> v <= 0)) {
      store.updatePickupState(c.claimId(), "INSPECTED", now);
    }
    log.info("교환 {} 회수품 검수 {} — 수량만 기록(환불 없음)", c.claimId(), inspectionId);
  }

  // ---------- 공통 ----------

  private static List<ReturnRules.ClaimLineSlot> slots(
      List<LineRow> lines, Map<String, Integer> room) {
    List<ReturnRules.ClaimLineSlot> out = new ArrayList<>();
    for (LineRow l : lines) {
      out.add(
          new ReturnRules.ClaimLineSlot(
              l.claimLineId(), l.orderLineId(), l.sku(), room.getOrDefault(l.claimLineId(), 0)));
    }
    return out;
  }

  private static void requireStaff(PmartPrincipal who) {
    if (who.type() != PmartPrincipal.PrincipalType.OPERATOR
        || ReturnRules.STAFF_ROLES.stream().noneMatch(who::hasRole)) {
      throw new PmartException(ErrorCode.FORBIDDEN, "반품(회수) 접수·조치는 고객센터 상담원·운영 관리자만 할 수 있습니다.");
    }
  }

  private static String trim(String s) {
    return s.length() <= 64 ? s : s.substring(0, 64);
  }
}
