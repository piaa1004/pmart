package com.pmart.claim.application;

import com.pmart.claim.domain.ClaimRules;
import com.pmart.claim.domain.ReturnRules;
import com.pmart.claim.infrastructure.ClaimStore;
import com.pmart.claim.infrastructure.ClaimStore.ClaimRow;
import com.pmart.claim.infrastructure.ClaimStore.FeeRow;
import com.pmart.claim.infrastructure.ClaimStore.LineRow;
import com.pmart.claim.infrastructure.ClaimStore.RefundRow;
import com.pmart.claim.infrastructure.Upstreams;
import com.pmart.common.messaging.EventEnvelope;
import java.time.Clock;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import org.jspecify.annotations.Nullable;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.databind.JsonNode;

/**
 * 환불 의도·실행·결과(OMS 10 — 접수 → 실행 대기 → PG 결과 확인 → 완료/실패/확인 중). PG 실행은 payment-service, 멱등키는 의도마다 고정
 * ({@code REFUND-<refundIntentId>}) — 재전송·재실행이 새 금액 취소를 만들지 않는다.
 *
 * <ul>
 *   <li>PENDING_EXECUTION: payment 취소 명령 전·미전달. 응답이 오면 PG_PENDING(결과 사건·원거래 조회 대기).
 *   <li>RefundResult(order.payment.v1) 또는 원거래 조회 SUCCEEDED → COMPLETED + 클레임 CLOSED. FAILED →
 *       FAILED(운영자 확인), 불명 → UNKNOWN(payment 가 원거래 조회로 해소, 이 서비스는 같은 요청을 다시 조회).
 *   <li>환불 금액은 원 승인액 전액(전체 취소). 금액 구성 합이 승인액과 다르면 실행하지 않고 FAILED(AMOUNT_MISMATCH).
 * </ul>
 */
@Service
public class RefundService {

  private static final Logger log = LoggerFactory.getLogger(RefundService.class);

  private final ClaimStore store;
  private final Upstreams upstreams;
  private final ClaimEvents events;
  private final TransactionTemplate tx;
  private final ExecutorService executor;
  private final ClaimProperties props;
  private final Clock clock;

  public RefundService(
      ClaimStore store,
      Upstreams upstreams,
      ClaimEvents events,
      TransactionTemplate tx,
      ExecutorService refundExecutor,
      ClaimProperties props,
      Clock clock) {
    this.store = store;
    this.upstreams = upstreams;
    this.events = events;
    this.tx = tx;
    this.executor = refundExecutor;
    this.props = props;
    this.clock = clock;
  }

  /** 전체 취소 환불 의도(호출자 트랜잭션 안). RefundIntentCreated 도 함께. */
  RefundRow createFullRefund(ClaimRow c, Instant now) {
    ClaimRules.RefundAmount a =
        ClaimRules.fullRefund(c.approvedAmount(), c.itemAmount(), c.bagFee(), c.deliveryTip());
    // 앞서 결품 부분 환불이 있었으면 남은 금액만(payment FULL 취소 = 남은 잔액, ADR-0046)
    long[] prior = store.refundedForOrder(c.orderId());
    if (a != null && prior[0] > 0) {
      a =
          new ClaimRules.RefundAmount(
              a.amount() - prior[0], a.itemAmount() - prior[1], a.bagFee(), a.deliveryTip());
      log.info("클레임 {} 전체 환불 — 앞선 환불 {}원을 빼고 {}원", c.claimId(), prior[0], a.amount());
    }
    String id = "RFI-" + UUID.randomUUID();
    RefundRow r =
        new RefundRow(
            id,
            c.claimId(),
            c.orderId(),
            c.paymentAttemptId(),
            "FULL",
            "CANCEL_BEFORE_SHIP",
            a == null ? c.approvedAmount() : a.amount(),
            a == null ? c.itemAmount() : a.itemAmount(),
            c.bagFee(),
            c.deliveryTip(),
            a == null ? "FAILED" : "PENDING_EXECUTION",
            "REFUND-" + id,
            null,
            null,
            a == null ? "AMOUNT_MISMATCH" : null,
            0,
            null,
            null,
            now,
            now);
    store.insertRefund(r);
    if (a == null) {
      log.error(
          "클레임 {} 환불 금액 구성({}+{}+{})이 승인액 {}과 다르다 — 자동 환불하지 않는다",
          c.claimId(),
          c.itemAmount(),
          c.bagFee(),
          c.deliveryTip(),
          c.approvedAmount());
    } else {
      events.refundIntentCreated(r);
    }
    return r;
  }

  /**
   * 결품 부분 환불 의도(ADR-0045, 호출자 트랜잭션 안). 금액 = 원주문 단가 × 수량 합, 봉투값·배달팁 없음(부분 취소). RefundIntentCreated 도
   * 함께.
   */
  /**
   * @param itemAmount 상품값(단가 × 수량)
   * @param bagFee 함께 돌려주는 봉투값(ADR-0086 결정 8, 아니면 0)
   * @param deliveryTip 함께 돌려주는 배달팁(같음)
   * @param amount 실제 환불액(상품값 − 공제 + 요금 — ADR-0065·0086)
   */
  RefundRow createShortageRefund(
      ClaimRow c, long itemAmount, long bagFee, long deliveryTip, long amount, Instant now) {
    String id = "RFI-" + UUID.randomUUID();
    RefundRow r =
        new RefundRow(
            id,
            c.claimId(),
            c.orderId(),
            c.paymentAttemptId(),
            "PARTIAL",
            "OUT_OF_STOCK",
            amount,
            itemAmount,
            bagFee,
            deliveryTip,
            "PENDING_EXECUTION",
            "REFUND-" + id,
            null,
            null,
            null,
            0,
            null,
            null,
            now,
            now);
    store.insertRefund(r);
    events.refundIntentCreated(r);
    return r;
  }

  /**
   * 반품 환불 의도(CL-1, 호출자 트랜잭션 안) — 검수(inspectionId)마다 하나. 금액 = 검수 수량 × 원단가 − 할인 안분(1차 감액 없음), 봉투값·배달팁
   * 없음(부분 취소). RefundIntentCreated(근거 행 포함)도 함께.
   *
   * @param itemAmount 단가 × 수량 합
   * @param discount 할인 안분 합
   * @param lines 근거 행(orderLineId·qty·amount)
   */
  RefundRow createReturnRefund(
      ClaimRow c,
      String inspectionId,
      long itemAmount,
      long discount,
      List<Map<String, Object>> lines,
      Instant now) {
    String id = "RFI-" + UUID.randomUUID();
    RefundRow r =
        new RefundRow(
            id,
            c.claimId(),
            c.orderId(),
            c.paymentAttemptId(),
            "PARTIAL",
            "RETURN",
            itemAmount - discount,
            itemAmount,
            0,
            0,
            "PENDING_EXECUTION",
            "REFUND-" + id,
            null,
            null,
            null,
            0,
            null,
            null,
            now,
            now,
            inspectionId);
    store.insertRefund(r);
    events.refundIntentCreated(r, discount, lines);
    return r;
  }

  /**
   * 반품 회수비 돌려주기 의도(CL-1 추가 결정 2, 호출자 트랜잭션 안) — 회수 실패로 반품을 취소할 때 돌려주기로 정한 회수비. 회수비 결제
   * 시도(RTF-<claimId>)의 전액 취소(scope FULL, payment 취소 사유 RETURN), 원주문 결제와 별개. 근거 RETURN_FEE(클레임당 하나).
   * RefundIntentCreated(kind RETURN_FEE)도 함께.
   */
  RefundRow createFeeRefund(ClaimRow c, FeeRow f, Instant now) {
    String id = "RFI-" + UUID.randomUUID();
    RefundRow r =
        new RefundRow(
            id,
            c.claimId(),
            c.orderId(),
            Objects.requireNonNull(f.paymentAttemptId()),
            "FULL",
            ReturnRules.RETURN_FEE_REFUND_REASON,
            f.amount(),
            0,
            0,
            0,
            "PENDING_EXECUTION",
            "REFUND-" + id,
            null,
            null,
            null,
            0,
            null,
            null,
            now,
            now,
            ReturnRules.RETURN_FEE_REFUND_REASON);
    store.insertRefund(r);
    events.refundIntentCreated(r);
    return r;
  }

  /**
   * 반품 종결 판정(호출자 트랜잭션 안, 클레임 잠금 뒤): 진행 중이고 모든 행이 정산 수량(접수 때 요청 수량, "받은 만큼만 끝내기" 뒤엔 받은 수량 — 추가 결정
   * 6)만큼 검수됐고 환불 의도가 모두 완료면 CLOSED + ClaimClosed(RETURN_REFUNDED, 받은 만큼만 끝냈으면 RETURN_SHORT_CLOSED —
   * 행별 반품 수량 returnedLines, order O-7 이 받는다). 아니면 그대로.
   */
  boolean closeReturnIfDone(String claimId, Instant now) {
    ClaimRow c = store.lock(claimId).orElse(null);
    if (c == null || !"RETURN".equals(c.type()) || !"IN_PROGRESS".equals(c.state())) {
      return false;
    }
    boolean shortClosed = false;
    List<Map<String, Object>> returned = new ArrayList<>();
    for (LineRow l : store.lines(claimId)) {
      int target = settleQty(l);
      if (l.inspectedQty() < target) {
        return false;
      }
      shortClosed |= target < l.requestedQty();
      int qty = Math.min(l.inspectedQty(), target);
      if (qty > 0) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("orderLineId", l.orderLineId());
        m.put("qty", qty);
        m.put("resaleQty", Math.min(l.resaleQty(), qty));
        m.put("disposeQty", qty - Math.min(l.resaleQty(), qty));
        returned.add(m);
      }
    }
    for (RefundRow r : store.refunds(claimId)) {
      if (!"COMPLETED".equals(r.state())) {
        return false;
      }
    }
    store.updateState(claimId, "CLOSED", null, null, now, now);
    events.claimClosed(c, shortClosed ? "RETURN_SHORT_CLOSED" : "RETURN_REFUNDED", now, returned);
    log.info("반품 {} 모든 행 검수·환불 완료 — 종결{}", claimId, shortClosed ? "(받은 만큼만)" : "");
    return true;
  }

  /** 반품 행의 정산 수량 — 정해 둔 approvedQty(접수 = 요청 수량, 받은 만큼만 끝내기 = 받은 수량), 없으면 요청 수량. */
  static int settleQty(LineRow l) {
    return l.approvedQty() == null ? l.requestedQty() : l.approvedQty();
  }

  void executeAsync(String refundIntentId) {
    executor.execute(
        () -> {
          try {
            execute(refundIntentId);
          } catch (RuntimeException e) {
            log.warn("환불 {} 실행 중 오류 — 재시도 대기: {}", refundIntentId, e.toString());
          }
        });
  }

  /** payment 취소 명령. 실행 대기 상태일 때만 보낸다(같은 멱등키 — 재전송 안전). */
  public void execute(String refundIntentId) {
    tx.executeWithoutResult(
        status -> {
          RefundRow r = store.lockRefund(refundIntentId).orElse(null);
          if (r == null || !"PENDING_EXECUTION".equals(r.state())) {
            return;
          }
          Map<String, Object> body = new LinkedHashMap<>();
          body.put("refundIntentId", r.refundIntentId());
          body.put("claimId", r.claimId());
          body.put("orderId", r.orderId());
          body.put("amount", r.amount());
          body.put("scope", r.scope());
          body.put("reason", ClaimRules.paymentReason(r.reason()));
          Upstreams.Result res =
              upstreams.cancelPayment(r.paymentAttemptId(), r.cancellationRequestId(), body);
          Instant now = clock.instant();
          switch (res) {
            case Upstreams.Ok ok ->
                store.updateRefund(
                    r.refundIntentId(), "PG_PENDING", null, null, null, true, null, now);
            case Upstreams.Rejected rej -> {
              store.updateRefund(
                  r.refundIntentId(), "FAILED", "FAILED", null, rej.code(), true, null, now);
              log.warn("환불 {} 거절 {} {}", r.refundIntentId(), rej.code(), rej.message());
            }
            case Upstreams.Unknown u -> {
              // 실패로 단정하지 않는다 — 같은 키로 다시 보내 원결과를 받는다(sweep)
              store.updateRefund(
                  r.refundIntentId(), "PENDING_EXECUTION", null, null, u.code(), true, null, now);
            }
          }
        });
  }

  /** RefundResult(order.payment.v1) — inbox 트랜잭션 안. */
  public void onPaymentEvent(EventEnvelope e) {
    if (!"RefundResult".equals(e.eventType())) {
      return;
    }
    JsonNode p = e.payload();
    String id = p.path("refundIntentId").asString(null);
    if (id == null) {
      return;
    }
    apply(
        id,
        p.path("result").asString(""),
        p.path("pgTransactionId").asString(null),
        p.path("failureCode").asString(null));
  }

  /** 실행 대기·PG 결과 대기·불명이 오래된 환불: 재실행 또는 원거래 조회. */
  @Scheduled(fixedDelayString = "${pmart.claim.refund-sweep-interval:PT15S}")
  public void sweep() {
    Instant before = clock.instant().minus(props.refundRetryAfter());
    for (String id : store.dueRefunds(before)) {
      try {
        resume(id);
      } catch (RuntimeException e) {
        log.warn("환불 {} 재개 실패: {}", id, e.toString());
      }
    }
  }

  public void resume(String refundIntentId) {
    RefundRow r = tx.execute(status -> store.lockRefund(refundIntentId).orElse(null));
    if (r == null) {
      return;
    }
    if ("PENDING_EXECUTION".equals(r.state())) {
      execute(refundIntentId);
      return;
    }
    JsonNode c = upstreams.cancellation(r.paymentAttemptId(), r.cancellationRequestId());
    String state = c == null ? null : c.path("state").asString(null);
    if (state == null) {
      tx.executeWithoutResult(
          s ->
              store.updateRefund(
                  r.refundIntentId(),
                  r.state(),
                  null,
                  null,
                  r.failureCode(),
                  false,
                  null,
                  clock.instant()));
      return;
    }
    String result =
        switch (state) {
          case "SUCCEEDED" -> "SUCCESS";
          case "FAILED", "REJECTED" -> "FAILED";
          case "UNKNOWN" -> "UNKNOWN";
          default -> "PENDING";
        };
    apply(
        refundIntentId,
        result,
        c.path("pgCancelTransactionId").asString(null),
        c.path("pgResultCode").asString(null));
  }

  /** PG 결과 반영. SUCCESS 면 환불 완료 + 클레임 CLOSED + ClaimClosed. 이미 완료면 무시. */
  private void apply(
      String refundIntentId,
      String result,
      @Nullable String pgTransactionId,
      @Nullable String failureCode) {
    tx.executeWithoutResult(
        status -> {
          RefundRow r = store.lockRefund(refundIntentId).orElse(null);
          if (r == null || "COMPLETED".equals(r.state())) {
            return;
          }
          Instant now = clock.instant();
          switch (result) {
            case "SUCCESS" -> {
              store.updateRefund(
                  r.refundIntentId(),
                  "COMPLETED",
                  "SUCCESS",
                  pgTransactionId,
                  null,
                  false,
                  now,
                  now);
              ClaimRow c = store.lock(r.claimId()).orElseThrow();
              if ("RETURN".equals(c.type())) {
                // 반품은 검수마다 환불이 하나씩 — 모든 행이 검수·환불됐을 때만 종결(CL-1)
                closeReturnIfDone(c.claimId(), now);
              } else if ("EXCHANGE".equals(c.type())) {
                // 교환의 환불은 낸 교환비 돌려주기뿐(거절·재고 없음 취소 — 클레임은 이미 끝났다, ADR-0087 결정 5)
                log.info("교환 {} 교환비 돌려주기 {} 완료", c.claimId(), r.refundIntentId());
              } else if (!"CLOSED".equals(c.state())) {
                store.updateState(c.claimId(), "CLOSED", null, null, now, now);
                events.claimClosed(c, "CANCELLED_REFUNDED", now);
              }
              log.info("환불 {} 완료 — 클레임 {} 종결", r.refundIntentId(), r.claimId());
            }
            case "FAILED" ->
                store.updateRefund(
                    r.refundIntentId(),
                    "FAILED",
                    "FAILED",
                    pgTransactionId,
                    failureCode,
                    false,
                    null,
                    now);
            case "UNKNOWN" ->
                store.updateRefund(
                    r.refundIntentId(),
                    "UNKNOWN",
                    "UNKNOWN",
                    pgTransactionId,
                    failureCode,
                    false,
                    null,
                    now);
            default ->
                store.updateRefund(
                    r.refundIntentId(), r.state(), null, null, r.failureCode(), false, null, now);
          }
        });
  }
}
