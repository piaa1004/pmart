package com.pmart.claim.application;

import com.pmart.claim.application.ClaimService.ClaimView;
import com.pmart.claim.domain.ClaimRules;
import com.pmart.claim.domain.ExchangeRules;
import com.pmart.claim.domain.ReturnRules;
import com.pmart.claim.infrastructure.ClaimStore;
import com.pmart.claim.infrastructure.ClaimStore.ClaimRow;
import com.pmart.claim.infrastructure.ClaimStore.FeeRow;
import com.pmart.claim.infrastructure.ClaimStore.LineRow;
import com.pmart.claim.infrastructure.ClaimStore.RefundRow;
import com.pmart.claim.infrastructure.ExchangeStore;
import com.pmart.claim.infrastructure.ExchangeStore.ExchangeLineRow;
import com.pmart.claim.infrastructure.ExchangeStore.ExchangeRow;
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
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.jspecify.annotations.Nullable;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import tools.jackson.databind.JsonNode;

/**
 * 교환 — ADR-0087 고객 앱 교환 접수(2026-11-25 사용자 결정, 계약 0.17.0 2026-12-11). 흐름 정본
 * docs/business/flows/return-exchange-refund.md §7.
 *
 * <ol>
 *   <li>자격 조회: 품목별 신청 가능 수량 = 전달 완료 − 진행·완료 반품·교환, SKU 온도대(product)로 상담원 승인 필요 여부.
 *   <li>접수: 고객 앱(본인 주문)·고객센터(CS_AGENT·OPERATOR_ADMIN, 본인 확인). 같은 SKU·같은 수량. 고객 사유면 교환비 9,000원
 *       결제({@link ReturnFeeService}) 뒤, 회사 잘못이면 상세 이유·사진 필수. 모두 상온이면 바로
 *       재발송(ExchangeReshipmentApproved), 냉장·냉동·온도대 모름이면 UNDER_REVIEW(상담원 승인).
 *   <li>상담원 결정: 승인(0.18.0 줄별 부분 승인) → 재발송, 모두 거절 → REJECTED + 낸 교환비 돌려줌.
 *   <li>진행(IN_PROGRESS)이 되면 재발송과 함께 기존 상품 회수 배송을 따로 요청한다(0.18.0 — {@link ExchangeReshipments}).
 *   <li>재발송 결과(orchestration, 단계 WORK_REQUESTED·PICKING_SHORTAGE — 취소 품목은 쌓인다): 전체 취소(재고 없음)면 낸 교환비
 *       돌려줌(한 번). 재발송 결과와 회수(MFC 반납) 둘 다 끝나면 CLOSED(보냄·일부 취소)·CANCELLED(전체 취소). 취소 품목 상품 금액 환불은 사가가
 *       shortage-refunds 로 따로.
 *   <li>접수 기한(0.18.0): 품목 실제 수령시각(DeliveryCompleted 를 받아 둔 것) 기준 — {@link ExchangeRules#deadline}.
 * </ol>
 */
@Service
public class ExchangeService {

  private static final Logger log = LoggerFactory.getLogger(ExchangeService.class);

  /** 교환 접수 명령(계약 CreateClaimRequest 의 EXCHANGE 부분). */
  public record CreateExchange(
      String orderId,
      List<ExchangeRules.Requested> lines,
      String reason,
      @Nullable String reasonDetail,
      String channel,
      List<String> evidenceRefs,
      @Nullable String pickupNote,
      @Nullable String redeliveryNote,
      @Nullable String faultCode,
      @Nullable String identityMethod,
      @Nullable String identityNote,
      @Nullable String caseRef,
      @Nullable LocalDate discoveredAt,
      @Nullable String lateNote) {

    /** 0.17.0·0.18.0 모양(안 날 없음). */
    public CreateExchange(
        String orderId,
        List<ExchangeRules.Requested> lines,
        String reason,
        @Nullable String reasonDetail,
        String channel,
        List<String> evidenceRefs,
        @Nullable String pickupNote,
        @Nullable String redeliveryNote,
        @Nullable String faultCode,
        @Nullable String identityMethod,
        @Nullable String identityNote,
        @Nullable String caseRef) {
      this(
          orderId,
          lines,
          reason,
          reasonDetail,
          channel,
          evidenceRefs,
          pickupNote,
          redeliveryNote,
          faultCode,
          identityMethod,
          identityNote,
          caseRef,
          null,
          null);
    }

    /** 0.19.0 직원이 "늦게 안 경우"를 적었나. */
    boolean lateDiscovery() {
      return discoveredAt != null || lateNote != null;
    }
  }

  /** 자격 조회 한 줄(계약 ExchangeEligibility lines·unavailable). */
  public record EligibilityLine(
      String orderLineId,
      String sku,
      @Nullable String productId,
      @Nullable String productName,
      @Nullable String optionLabel,
      @Nullable String imageUrl,
      @Nullable Long unitPrice,
      @Nullable Long lineAmount,
      int originalQty,
      int deliveredQty,
      int requestableQty,
      int bundleSize,
      @Nullable String storageType,
      boolean approvalRequired,
      @Nullable String unavailableReason,
      @Nullable Instant receivedAt,
      @Nullable Instant changeOfMindDeadlineAt,
      @Nullable Instant faultDeadlineAt) {}

  public record Eligibility(
      String orderId,
      boolean exchangeAllowed,
      @Nullable String notAllowedReason,
      long changeOfMindFee,
      List<EligibilityLine> lines) {}

  /** 멱등 비교용(경로의 claimId 포함). 줄은 계약 ClaimDecisionRequest.lines(0.18.0 부분 승인 — approvedQty). */
  public record Decision(
      String claimId, List<ExchangeRules.LineDecision> lines, @Nullable String note) {}

  /** 결정 반영 결과(계약 CommandResponse APPLIED). */
  public record DecisionResult(String claimId, int version, Instant at) {}

  /** 재발송 결과(계약 ExchangeResultRequest, 멱등 비교용 — 경로의 claimId 포함). */
  public record ExchangeResult(
      String claimId,
      String sagaId,
      String stage,
      String outcome,
      @Nullable String shipmentRef,
      List<ExchangeRules.CancelledLine> cancelledLines) {}

  private final ClaimStore store;
  private final ExchangeStore exchanges;
  private final Upstreams upstreams;
  private final RequestIdempotency idempotency;
  private final ClaimEvents events;
  private final ExchangeReshipments reshipments;
  private final ReturnFeeService fees;
  private final RefundService refunds;
  private final EvidencePhotoService photos;
  private final ClaimProperties props;
  private final Clock clock;

  public ExchangeService(
      ClaimStore store,
      ExchangeStore exchanges,
      Upstreams upstreams,
      RequestIdempotency idempotency,
      ClaimEvents events,
      ExchangeReshipments reshipments,
      ReturnFeeService fees,
      RefundService refunds,
      EvidencePhotoService photos,
      ClaimProperties props,
      Clock clock) {
    this.store = store;
    this.exchanges = exchanges;
    this.upstreams = upstreams;
    this.idempotency = idempotency;
    this.events = events;
    this.reshipments = reshipments;
    this.fees = fees;
    this.refunds = refunds;
    this.photos = photos;
    this.props = props;
    this.clock = clock;
  }

  // ---------- 자격 조회 ----------

  /** 고객 본인 주문만(남의·없는 주문 404). 온도대 조회 실패는 503. */
  public Eligibility eligibility(PmartPrincipal who, String orderId) {
    if (who.type() != PmartPrincipal.PrincipalType.CUSTOMER) {
      throw new PmartException(ErrorCode.FORBIDDEN, "교환 자격 조회는 고객 본인만 합니다.");
    }
    JsonNode order = upstreams.order(orderId);
    if (order == null || !who.subject().equals(order.path("accountId").asString())) {
      throw PmartException.notFound("ORDER_NOT_FOUND", "주문이 없습니다.");
    }
    List<ReturnRules.OrderLine> lines = orderLines(order);
    List<String> skus =
        lines.stream()
            .filter(l -> l.deliveredQty() > 0)
            .map(ReturnRules.OrderLine::sku)
            .distinct()
            .toList();
    Map<String, String> storage = skus.isEmpty() ? Map.of() : upstreams.storageTypes(skus);
    ExchangeRules.Eligibility e =
        ExchangeRules.eligibility(
            lines,
            store.returnOccupied(orderId),
            storage,
            exchanges.receivedAt(orderId),
            store.activeExchange(orderId).isPresent(),
            clock.instant());
    Map<String, JsonNode> nodes = lineNodes(order);
    List<EligibilityLine> out = new ArrayList<>();
    for (ExchangeRules.EligibleLine l : e.lines()) {
      JsonNode n = nodes.get(l.line().orderLineId());
      out.add(
          new EligibilityLine(
              l.line().orderLineId(),
              l.line().sku(),
              text(n, "productId"),
              text(n, "productName"),
              text(n, "optionLabel"),
              text(n, "imageUrl"),
              number(n, "unitPrice"),
              number(n, "lineAmount"),
              l.line().originalQty(),
              l.line().deliveredQty(),
              l.requestableQty(),
              l.bundleSize(),
              l.storageType(),
              ExchangeRules.approvalRequired(l.storageType()),
              l.unavailableReason(),
              l.receivedAt(),
              l.changeOfMindDeadline(),
              l.faultDeadline()));
    }
    return new Eligibility(
        orderId,
        e.notAllowedReason() == null,
        e.notAllowedReason(),
        ExchangeRules.fee("CHANGE_OF_MIND"),
        out);
  }

  // ---------- 접수 ----------

  public ClaimView create(
      String idempotencyKey, String sourceSystem, PmartPrincipal who, CreateExchange in) {
    if (in.lines().isEmpty()) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "교환할 행(lines)이 필요합니다.");
    }
    boolean staff = who.type() == PmartPrincipal.PrincipalType.OPERATOR;
    if (staff) {
      if (ReturnRules.STAFF_ROLES.stream().noneMatch(who::hasRole)) {
        throw new PmartException(ErrorCode.FORBIDDEN, "교환 대신 접수는 고객센터 상담원·운영 관리자만 할 수 있습니다.");
      }
      String identity = ReturnRules.identityRejection(in.identityMethod(), in.identityNote());
      if (identity != null) {
        throw new PmartException(ErrorCode.VALIDATION_FAILED, identity);
      }
      if (!ReturnRules.STAFF_CHANNELS.contains(in.channel())) {
        throw new PmartException(
            ErrorCode.VALIDATION_FAILED, "고객센터 교환 접수는 채널 CS·OPERATOR 로 합니다: " + in.channel());
      }
    } else if (who.type() == PmartPrincipal.PrincipalType.CUSTOMER) {
      if (!"CUSTOMER_APP".equals(in.channel())) {
        throw new PmartException(
            ErrorCode.VALIDATION_FAILED, "고객 교환 접수는 채널 CUSTOMER_APP 입니다: " + in.channel());
      }
    } else {
      throw new PmartException(ErrorCode.FORBIDDEN, "교환은 고객·고객센터만 접수합니다.");
    }
    if (in.faultCode() != null) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "회수비 면제 사유(faultCode)는 반품 접수에만 씁니다.");
    }
    String reasonProblem = ExchangeRules.reasonRejection(in.reason());
    if (reasonProblem != null) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, reasonProblem);
    }
    if (in.lateDiscovery()) {
      // 0.19.0 — 안 날부터 30일은 고객센터 접수만(고객 앱 400). 수령일 검사는 수령시각을 읽은 뒤(open)
      if (!staff) {
        throw new PmartException(
            ErrorCode.VALIDATION_FAILED, "안 날부터 30일(lateDiscovery)은 고객센터 접수에서만 씁니다.");
      }
      String late =
          ExchangeRules.lateDiscoveryRejection(
              in.reason(), in.discoveredAt(), in.lateNote(), List.of(), clock.instant());
      if (late != null) {
        throw new PmartException(ErrorCode.VALIDATION_FAILED, late);
      }
    }
    if (tooLong(in.pickupNote()) || tooLong(in.redeliveryNote())) {
      throw new PmartException(
          ErrorCode.VALIDATION_FAILED, "회수·재배달 요청사항은 각 " + ExchangeRules.MAX_NOTE + "자까지입니다.");
    }
    try {
      ExchangeRules.checkEvidence(in.reason(), in.reasonDetail(), in.evidenceRefs());
    } catch (ClaimRules.Rejection r) {
      throw unprocessable(r.code(), r.getMessage());
    }
    long fee = ExchangeRules.fee(in.reason());
    Duration wait = props.returnFeePaymentWait();
    if (fee > 0 && wait == null) {
      throw PmartException.configRequired("pmart.claim.return-fee-payment-wait");
    }
    JsonNode order = upstreams.order(in.orderId());
    if (order == null || (!staff && !who.subject().equals(order.path("accountId").asString()))) {
      throw PmartException.notFound("ORDER_NOT_FOUND", "주문이 없습니다.");
    }
    List<ReturnRules.OrderLine> lines = orderLines(order);
    Map<String, String> skuOf = new HashMap<>();
    lines.forEach(l -> skuOf.put(l.orderLineId(), l.sku()));
    List<String> skus =
        in.lines().stream()
            .map(r -> skuOf.get(r.orderLineId()))
            .filter(s -> s != null && !s.isBlank())
            .distinct()
            .toList();
    // 결정 3 — 온도대는 접수 때 product 정본으로 정해 클레임에 남긴다(조회 실패 503, 지어내지 않는다)
    Map<String, String> storage = skus.isEmpty() ? Map.of() : upstreams.storageTypes(skus);
    String claimId =
        idempotency
            .execute(
                new RequestKey(sourceSystem, idempotencyKey, "createExchangeClaim", who.subject()),
                in,
                String.class,
                () -> open(who, staff, in, order, lines, storage, fee, wait))
            .value();
    return ClaimView.of(store, claimId);
  }

  private String open(
      PmartPrincipal who,
      boolean staff,
      CreateExchange in,
      JsonNode order,
      List<ReturnRules.OrderLine> orderLines,
      Map<String, String> storage,
      long fee,
      @Nullable Duration wait) {
    store.lockOrderForReturn(in.orderId()); // 반품과 같은 줄 세우기(교환 가능 수량 경합)
    if (store.activeExchange(in.orderId()).isPresent()) {
      throw unprocessable("DUPLICATE_CLAIM", "이 주문에 진행 중인 교환이 있습니다.");
    }
    try {
      ExchangeRules.checkExchangeable(orderLines, in.lines(), store.returnOccupied(in.orderId()));
    } catch (ClaimRules.Rejection r) {
      if ("SAME_SKU_ONLY".equals(r.code())) {
        throw new PmartException(ErrorCode.VALIDATION_FAILED, r.getMessage());
      }
      throw unprocessable(r.code(), r.getMessage());
    }
    Map<String, ReturnRules.OrderLine> byLine = new HashMap<>();
    orderLines.forEach(l -> byLine.put(l.orderLineId(), l));
    Map<String, JsonNode> nodes = lineNodes(order);
    Instant now = clock.instant();
    // 0.18.0 접수 기한 — 품목 실제 수령시각(모르면 기한 없이 받는다 — 지어내지 않음, 상담원·백오피스가 receivedAt 빈 칸으로 본다)
    Map<String, Instant> received = exchanges.receivedAt(in.orderId());
    LocalDate discoveredAt = staff ? in.discoveredAt() : null;
    if (staff && in.lateDiscovery()) {
      // 0.19.0 — 안 날은 신청 품목의 수령일(한국 날짜) 이후여야 한다(수령시각 모르는 품목은 빼고)
      String late =
          ExchangeRules.lateDiscoveryRejection(
              in.reason(),
              in.discoveredAt(),
              in.lateNote(),
              in.lines().stream()
                  .map(r -> received.get(r.orderLineId()))
                  .filter(java.util.Objects::nonNull)
                  .toList(),
              now);
      if (late != null) {
        throw new PmartException(ErrorCode.VALIDATION_FAILED, late);
      }
    }
    List<ExchangeRules.Expired> expired =
        ExchangeRules.expiredLines(
            in.reason(),
            in.lines().stream()
                .map(
                    r ->
                        new ExchangeRules.WindowLine(
                            r.orderLineId(),
                            received.get(r.orderLineId()),
                            storage.get(byLine.get(r.orderLineId()).sku())))
                .toList(),
            discoveredAt,
            now);
    if (!expired.isEmpty()) {
      throw new PmartException(
          "CLAIM_WINDOW_EXPIRED",
          HttpStatus.UNPROCESSABLE_CONTENT,
          "교환 신청 기한이 지난 상품이 있습니다("
              + (ExchangeRules.FAULT_WINDOW_REASONS.contains(in.reason())
                  ? discoveredAt != null
                      ? "상품·배달 문제는 받으신 뒤 3개월 또는 안 날부터 30일"
                      : "상품·배달 문제는 받으신 뒤 3개월"
                  : "받으신 뒤 7일, 냉장·냉동은 24시간")
              + ").",
          false,
          expired.stream()
              .map(
                  x ->
                      new PmartException.Detail(
                          "lines[" + x.orderLineId() + "]",
                          x.rule() + " — 받은 시각 " + x.receivedAt() + ", 기한 " + x.deadline()))
              .toList());
    }
    String claimId = "CLM-" + UUID.randomUUID();
    List<String> types = new ArrayList<>();
    List<LineRow> rows = new ArrayList<>();
    List<ExchangeLineRow> extra = new ArrayList<>();
    long items = 0;
    int n = 1;
    for (ExchangeRules.Requested r : in.lines()) {
      ReturnRules.OrderLine l = byLine.get(r.orderLineId());
      String lineId = claimId + "-L" + n++;
      items += l.unitPrice() * r.qty();
      rows.add(
          new LineRow(
                  lineId,
                  claimId,
                  r.orderLineId(),
                  l.sku(),
                  r.qty(),
                  null,
                  "PENDING",
                  l.unitPrice() * r.qty(),
                  l.unitPrice(),
                  l.originalQty(),
                  l.discountShare(),
                  0,
                  0,
                  0,
                  0)
              .withProduct(nodes.get(r.orderLineId())));
      String t = storage.get(l.sku());
      types.add(t);
      Instant got = received.get(r.orderLineId());
      ExchangeRules.LineWindow w = ExchangeRules.lineWindow(in.reason(), got, t, discoveredAt, now);
      extra.add(
          new ExchangeLineRow(
              lineId,
              t,
              0,
              ReturnRules.bundleSize(l.originalQty(), l.freeQuantity()),
              null,
              got,
              w.deadline(),
              w.rule()));
    }
    boolean approval = ExchangeRules.approvalRequired(types);
    String state =
        fee > 0
            ? ReturnRules.FEE_PENDING
            : approval ? ExchangeRules.UNDER_REVIEW : ReturnRules.IN_PROGRESS;
    ClaimRow c =
        new ClaimRow(
            claimId,
            in.orderId(),
            order.path("accountId").asString(),
            ExchangeRules.EXCHANGE,
            state,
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
            ReturnRules.IN_PROGRESS.equals(state) ? now : null,
            null,
            now,
            null,
            staff ? in.identityMethod() : null,
            staff ? in.identityNote() : null,
            staff ? in.caseRef() : null,
            staff ? who.subject() : null,
            order.path("mfcId").asString(null),
            null,
            null);
    store.insert(c, rows);
    ExchangeRow x =
        new ExchangeRow(
                claimId,
                approval,
                blankToNull(in.pickupNote()),
                blankToNull(in.redeliveryNote()),
                null,
                null,
                null,
                null,
                null)
            .withLateDiscovery(
                discoveredAt,
                discoveredAt == null ? null : in.lateNote(),
                discoveredAt == null ? null : who.subject());
    exchanges.insert(x, extra, claimId, now);
    photos.attach(claimId, who.subject(), in.evidenceRefs());
    events.claimOpened(c, rows);
    if (fee > 0 && wait != null) {
      fees.open(c, fee, now.plus(wait), now);
      log.info("교환 {} 주문 {} 접수 — 교환비 {}원 결제 대기", claimId, in.orderId(), fee);
    } else if (approval) {
      log.info("교환 {} 주문 {} 접수 — 냉장·냉동(또는 온도대 모름) 품목이라 상담원 승인 대기", claimId, in.orderId());
    } else {
      reshipments.start(c, x, ExchangeReshipments.SYSTEM, null, null, null, c.version(), now);
      log.info("교환 {} 주문 {} 접수 — 모두 상온, 바로 재발송·회수", claimId, in.orderId());
    }
    return claimId;
  }

  // ---------- 상담원 결정 ----------

  public DecisionResult decide(
      String idempotencyKey,
      String sourceSystem,
      PmartPrincipal who,
      Decision in,
      @Nullable Integer expectedVersion) {
    if (who.type() != PmartPrincipal.PrincipalType.OPERATOR
        || ReturnRules.STAFF_ROLES.stream().noneMatch(who::hasRole)) {
      throw new PmartException(ErrorCode.FORBIDDEN, "교환 승인·거절은 고객센터 상담원·운영 관리자만 할 수 있습니다.");
    }
    if (in.lines().isEmpty()) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "결정할 줄(lines)이 필요합니다.");
    }
    String done =
        idempotency
            .execute(
                new RequestKey(sourceSystem, idempotencyKey, "exchangeDecision", who.subject()),
                in,
                String.class,
                () -> {
                  ClaimRow c =
                      store
                          .lock(in.claimId())
                          .orElseThrow(
                              () -> PmartException.notFound("CLAIM_NOT_FOUND", "클레임이 없습니다."));
                  if (!ExchangeRules.EXCHANGE.equals(c.type())) {
                    throw unprocessable(
                        "UNSUPPORTED_ACTION", "상담원 결정은 지금 교환(EXCHANGE) 승인 대기만 받습니다.");
                  }
                  if (expectedVersion != null && expectedVersion != c.version()) {
                    throw PmartException.versionConflict(
                        "클레임이 이미 바뀌었습니다(기대 버전 " + expectedVersion + ", 현재 " + c.version() + ").");
                  }
                  if (!ExchangeRules.UNDER_REVIEW.equals(c.state())) {
                    throw PmartException.invalidState(
                        "상담원 승인 대기(UNDER_REVIEW) 교환만 결정합니다(지금 " + c.state() + ").");
                  }
                  List<LineRow> lines = store.lines(c.claimId());
                  Map<String, ExchangeLineRow> extra = exchanges.lines(c.claimId());
                  List<ExchangeRules.DecidedLine> decided;
                  try {
                    decided =
                        ExchangeRules.decide(
                            lines.stream()
                                .map(
                                    l ->
                                        new ExchangeRules.ClaimLineToDecide(
                                            l.claimLineId(),
                                            l.requestedQty(),
                                            extra.get(l.claimLineId()) == null
                                                ? 1
                                                : extra.get(l.claimLineId()).bundleSize()))
                                .toList(),
                            in.lines());
                  } catch (ClaimRules.Rejection r) {
                    throw new PmartException(ErrorCode.VALIDATION_FAILED, r.getMessage());
                  }
                  Map<String, String> orderLineOf = new HashMap<>();
                  Map<String, Integer> requestedOf = new HashMap<>();
                  lines.forEach(
                      l -> {
                        orderLineOf.put(l.claimLineId(), l.orderLineId());
                        requestedOf.put(l.claimLineId(), l.requestedQty());
                      });
                  boolean partial =
                      decided.stream()
                          .anyMatch(d -> d.approvedQty() < requestedOf.get(d.claimLineId()));
                  Map<String, Integer> approved = new LinkedHashMap<>();
                  String firstReject = null;
                  for (ExchangeRules.DecidedLine d : decided) {
                    if (d.approved()) {
                      approved.put(d.claimLineId(), d.approvedQty());
                    } else {
                      store.decideLine(
                          c.claimId(), orderLineOf.get(d.claimLineId()), 0, "REJECTED");
                      exchanges.rejectLine(d.claimLineId(), d.rejectReason());
                      firstReject = firstReject == null ? d.rejectReason() : firstReject;
                    }
                  }
                  Instant now = clock.instant();
                  if (!approved.isEmpty()) {
                    reshipments.approve(c, approved, who.subject(), idempotencyKey, now);
                    store.insertAction(
                        "CLA-" + UUID.randomUUID(),
                        c.claimId(),
                        "EXCHANGE_APPROVE",
                        who.subject(),
                        note(in.note(), partial ? "교환 부분 승인" : "교환 승인"),
                        now);
                  } else {
                    reject(c, firstReject, who.subject(), now);
                    store.insertAction(
                        "CLA-" + UUID.randomUUID(),
                        c.claimId(),
                        "EXCHANGE_REJECT",
                        who.subject(),
                        note(firstReject, "교환 거절"),
                        now);
                  }
                  log.info(
                      "교환 {} 상담원 결정 — 승인 {}줄·거절 {}줄 by {}",
                      c.claimId(),
                      approved.size(),
                      decided.size() - approved.size(),
                      who.subject());
                  return c.claimId();
                })
            .value();
    ClaimRow after = store.find(done).orElseThrow();
    return new DecisionResult(done, after.version(), clock.instant());
  }

  /** 모든 줄 거절(줄 상태는 호출자가 이미 REJECTED 로) → REJECTED + 낸 교환비 돌려줌. */
  private void reject(ClaimRow c, @Nullable String reason, String staffId, Instant now) {
    store.updateState(c.claimId(), ExchangeRules.REJECTED, trim64(reason), now, now, now);
    exchanges.reject(c.claimId(), staffId, now);
    refundPaidFee(c, now);
    events.claimClosed(c, ExchangeRules.OUTCOME_REJECTED, now);
  }

  // ---------- 재발송 결과(orchestration) ----------

  public ClaimView recordResult(String idempotencyKey, String sourceSystem, ExchangeResult in) {
    String claimId =
        idempotency
            .execute(
                new RequestKey(sourceSystem, idempotencyKey, "recordExchangeResult", actor()),
                in,
                String.class,
                () -> applyResult(in))
            .value();
    return ClaimView.of(store, claimId);
  }

  /**
   * 재발송 결과 한 단계(0.18.0). 같은 사가·단계 재전송은 그대로(멱등), 다른 사가는 409. 작업 지시(WORK_REQUESTED)는 진행 중
   * (IN_PROGRESS·RECOVERY_FAILED)일 때만, 피킹 중 품절(PICKING_SHORTAGE)은 작업 지시 결과 뒤 — 회수가 먼저 끝나 이미 CLOSED
   * 여도 받는다(취소 품목·교환비 돌려주기만 기록, 클레임은 CLOSED 그대로). 취소 품목은 쌓이고, 전체 취소면 낸 교환비를 한 번 돌려준다. 회수까지 끝났으면 닫는다.
   */
  private String applyResult(ExchangeResult in) {
    ClaimRow c =
        store
            .lock(in.claimId())
            .orElseThrow(() -> PmartException.notFound("CLAIM_NOT_FOUND", "클레임이 없습니다."));
    if (!ExchangeRules.EXCHANGE.equals(c.type())) {
      throw PmartException.invalidState("교환(EXCHANGE) 클레임이 아닙니다.");
    }
    ExchangeRow x = exchanges.find(c.claimId()).orElseThrow();
    ExchangeStore.ResultRow same = exchanges.result(c.claimId(), in.stage()).orElse(null);
    if (same != null) {
      if (same.sagaId().equals(in.sagaId())) {
        return c.claimId(); // 같은 사가·단계의 재전송 — 이미 반영한 결과
      }
      throw PmartException.invalidState(
          "이미 다른 재발송 사가(" + same.sagaId() + ")의 " + in.stage() + " 결과가 있습니다.");
    }
    if (x.sagaId() != null && !x.sagaId().equals(in.sagaId())) {
      throw PmartException.invalidState("이미 다른 재발송 사가(" + x.sagaId() + ")의 결과가 있습니다.");
    }
    boolean shortage = ExchangeRules.STAGE_PICKING_SHORTAGE.equals(in.stage());
    boolean active =
        ReturnRules.IN_PROGRESS.equals(c.state()) || ReturnRules.RECOVERY_FAILED.equals(c.state());
    boolean closedAfterPickup = shortage && ReturnRules.CLOSED.equals(c.state());
    if (!active && !closedAfterPickup) {
      throw PmartException.invalidState(
          "재발송 중(IN_PROGRESS·RECOVERY_FAILED)인 교환이 아닙니다(지금 " + c.state() + ").");
    }
    try {
      ExchangeRules.checkStage(in.stage(), in.outcome(), x.resultOutcome());
    } catch (ClaimRules.Rejection r) {
      if ("INVALID_STATE".equals(r.code())) {
        throw PmartException.invalidState(r.getMessage());
      }
      throw new PmartException(ErrorCode.VALIDATION_FAILED, r.getMessage());
    }
    List<LineRow> lines = store.lines(c.claimId());
    Map<String, ExchangeLineRow> extra = exchanges.lines(c.claimId());
    Map<String, Integer> approved = new LinkedHashMap<>();
    Map<String, Integer> remaining = new LinkedHashMap<>();
    Map<String, Integer> cancelledBefore = new LinkedHashMap<>();
    for (LineRow l : lines) {
      int a = RefundService.settleQty(l);
      int done = extra.get(l.claimLineId()) == null ? 0 : extra.get(l.claimLineId()).cancelledQty();
      approved.put(l.orderLineId(), a);
      cancelledBefore.put(l.orderLineId(), done);
      if (a > 0) {
        remaining.put(l.orderLineId(), Math.max(0, a - done));
      }
    }
    Map<String, Integer> cancelled;
    try {
      cancelled = ExchangeRules.cancelledQty(in.outcome(), in.cancelledLines(), remaining);
    } catch (ClaimRules.Rejection r) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, r.getMessage());
    }
    Instant now = clock.instant();
    Map<String, Integer> cancelledTotal = new LinkedHashMap<>(cancelledBefore);
    for (LineRow l : lines) {
      Integer q = cancelled.get(l.orderLineId());
      if (q != null && q > 0) {
        exchanges.addCancelled(l.claimLineId(), q);
        cancelledTotal.merge(l.orderLineId(), q, Integer::sum);
      }
    }
    String outcome = ExchangeRules.effectiveOutcome(in.outcome(), approved, cancelledTotal);
    ExchangeRules.ResultEffect effect = ExchangeRules.resultEffect(outcome);
    exchanges.insertResult(
        c.claimId(), in.stage(), in.sagaId(), in.outcome(), in.shipmentRef(), now);
    if (shortage) {
      exchanges.updateOutcome(c.claimId(), outcome, effect.reshipmentState(), now);
    } else {
      exchanges.result(
          c.claimId(), in.sagaId(), outcome, effect.reshipmentState(), in.shipmentRef(), now);
    }
    if (ExchangeRules.CANCELLED.equals(outcome)) {
      refundPaidFee(c, now); // 결정 5 — 취소된 교환의 교환비는 돌려준다(한 번)
    }
    log.info(
        "교환 {} 재발송 결과 {} {}(사가 {}) → {}",
        c.claimId(),
        in.stage(),
        in.outcome(),
        in.sagaId(),
        outcome);
    if (active) {
      reshipments.closeIfDone(c.claimId(), now); // 회수까지 끝났으면 닫는다(아니면 회수를 기다린다)
    } else {
      log.info("교환 {} 은 회수가 먼저 끝나 이미 CLOSED — 피킹 중 품절 결과만 기록", c.claimId());
    }
    return c.claimId();
  }

  // ---------- 품목 실제 수령시각(0.18.0, inbox 트랜잭션 안) ----------

  /**
   * delivery.delivery.v1 DeliveryCompleted — 주문 줄마다 실제 전달 시각을 받아 둔다(교환 접수 기한의 근거). 배송·줄마다 한 번. 회수
   * 배송 등 주문 줄이 없는 사건은 지나간다.
   */
  public void onDeliveryEvent(EventEnvelope e) {
    if (!"DeliveryCompleted".equals(e.eventType())) {
      return;
    }
    JsonNode p = e.payload();
    String deliveryId = p.path("deliveryId").asString(null);
    String orderId = p.path("orderId").asString(null);
    String at = p.path("deliveredAt").asString(null);
    if (deliveryId == null || orderId == null || at == null) {
      return;
    }
    Instant deliveredAt;
    try {
      deliveredAt = Instant.parse(at);
    } catch (java.time.format.DateTimeParseException ex) {
      log.warn("배송 {} 전달 시각을 읽지 못함({}) — 수령시각 기록 안 함", deliveryId, at);
      return;
    }
    Instant now = clock.instant();
    for (JsonNode l : p.path("lines")) {
      String orderLineId = l.path("orderLineId").asString(null);
      if (orderLineId != null && l.path("qty").asInt(0) > 0) {
        exchanges.recordReceipt(
            deliveryId, orderLineId, orderId, l.path("qty").asInt(), deliveredAt, now);
      }
    }
  }

  // ---------- 공통 ----------

  /** 낸 교환비(PAID)가 있으면 전액 돌려준다(환불 의도 RETURN_FEE → 커밋 뒤 실행). 결제 대기면 더 받지 않는다. */
  private void refundPaidFee(ClaimRow c, Instant now) {
    fees.stopWaiting(c.claimId(), now);
    FeeRow f = store.lockFee(c.claimId()).orElse(null);
    if (f == null || !ReturnRules.FEE_PAID.equals(f.state()) || f.refundIntentId() != null) {
      return; // 낸 교환비 없음, 또는 이미 돌려줌(0.18.0 — 작업 지시·피킹 중 품절 두 번 와도 한 번)
    }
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
    log.info("교환 {} — 낸 교환비 {}원 돌려줌({})", c.claimId(), f.amount(), refundId);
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
              l.path("deliveredQty").asInt(0), // 전달 완료 수량(결정 8 — 반품과 같은 기준)
              l.path("discountShare").asLong(0),
              l.path("freeQuantity").asInt(0)));
    }
    return lines;
  }

  private static Map<String, JsonNode> lineNodes(JsonNode order) {
    Map<String, JsonNode> out = new HashMap<>();
    for (JsonNode l : order.path("lines")) {
      out.put(l.path("orderLineId").asString(), l);
    }
    return out;
  }

  private static @Nullable String text(@Nullable JsonNode n, String field) {
    if (n == null) {
      return null;
    }
    JsonNode v = n.path(field);
    if (v.isNull() || v.isMissingNode()) {
      return null;
    }
    String t = v.asString();
    return t.isBlank() ? null : t;
  }

  private static @Nullable Long number(@Nullable JsonNode n, String field) {
    if (n == null || !n.path(field).isNumber()) {
      return null;
    }
    return n.path(field).asLong();
  }

  private static boolean tooLong(@Nullable String s) {
    return s != null && s.length() > ExchangeRules.MAX_NOTE;
  }

  private static @Nullable String blankToNull(@Nullable String s) {
    return s == null || s.isBlank() ? null : s;
  }

  private static @Nullable String trim64(@Nullable String s) {
    return s == null || s.length() <= 64 ? s : s.substring(0, 64);
  }

  private static String note(@Nullable String s, String fallback) {
    String v = s == null || s.isBlank() ? fallback : s;
    return v.length() <= 500 ? v : v.substring(0, 500);
  }

  private static String actor() {
    return PmartPrincipal.current()
        .map(PmartPrincipal::subject)
        .orElse(RequestIdempotency.ANONYMOUS);
  }

  private static PmartException unprocessable(String code, String message) {
    return new PmartException(code, HttpStatus.UNPROCESSABLE_CONTENT, message, false, List.of());
  }
}
