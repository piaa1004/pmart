package com.pmart.claim.application;

import com.pmart.claim.domain.ReturnRules;
import com.pmart.claim.infrastructure.ClaimStore.ClaimRow;
import com.pmart.claim.infrastructure.ClaimStore.LineRow;
import com.pmart.claim.infrastructure.ClaimStore.RefundRow;
import com.pmart.common.messaging.EventEnvelope;
import com.pmart.common.messaging.EventEnvelopeCodec;
import com.pmart.common.messaging.EventPublisher;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.jspecify.annotations.Nullable;
import org.springframework.stereotype.Component;

/**
 * claim-service 발행 사건(Outbox, 토픽 order.claim.v1). 호출자 트랜잭션 안에서 업무 변경과 함께 쓴다. 반품(CL-1, 2026-11-17):
 * ReturnPickupRequested·ReturnFeePaymentRequested·ReturnRecoveryFailed.
 */
@Component
public class ClaimEvents {

  private final EventPublisher events;
  private final EventEnvelopeCodec codec;

  public ClaimEvents(EventPublisher events, EventEnvelopeCodec codec) {
    this.events = events;
    this.codec = codec;
  }

  /** 반품 밖(취소·교환)의 접수 — 반품은 회수비를 함께 넘긴다. */
  public void claimOpened(ClaimRow c, List<LineRow> lines) {
    claimOpened(c, lines, 0);
  }

  /**
   * @param returnFee 반품 회수비(일부 4,500·전체 9,000·면제 0, 0.22.0 주문당 한도까지). 반품 밖은 쓰지 않는다.
   */
  public void claimOpened(ClaimRow c, List<LineRow> lines, long returnFee) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("claimId", c.claimId());
    p.put("orderId", c.orderId());
    p.put("type", c.type());
    List<Map<String, Object>> ls = new ArrayList<>();
    for (LineRow l : lines) {
      ls.add(
          Map.of(
              "claimLineId",
              l.claimLineId(),
              "orderLineId",
              l.orderLineId(),
              "qty",
              l.requestedQty()));
    }
    p.put("lines", ls);
    p.put("reason", c.reason());
    p.put("openedAt", c.openedAt().toString());
    if ("RETURN".equals(c.type())) {
      // 반품(CL-1): 채널·면제 사유·회수비 — 알림·사건함 표시용(필드 추가)
      p.put("channel", c.channel());
      p.put("accountId", c.accountId());
      if (c.faultCode() != null) {
        p.put("faultCode", c.faultCode());
      }
      p.put("returnFee", returnFee);
    }
    if (com.pmart.claim.domain.ExchangeRules.EXCHANGE.equals(c.type())) {
      // 교환(ADR-0087, 2026-12-11): 채널·계정·교환비 — 알림·사건함 표시용(필드 추가)
      p.put("channel", c.channel());
      p.put("accountId", c.accountId());
      p.put("exchangeFee", com.pmart.claim.domain.ExchangeRules.fee(c.reason()));
    }
    publish("ClaimOpened", c.claimId(), c.version(), p);
  }

  /**
   * 회수 요청(CL-1) — delivery-dispatch 가 고객 반품 회수 배송(purpose CLAIM_RETURN)을 만든다. 0.18.0(2026-12-11):
   * 교환 기존 상품 회수도 이 사건(claimType EXCHANGE, pickupNote — 회수 대상은 승인 수량, 거절 줄은 빠진다).
   *
   * @param pickupNote 교환 — 고객 회수 요청사항(라이더 표시), 반품은 null
   */
  public void returnPickupRequested(
      ClaimRow c,
      List<LineRow> lines,
      String pickupRequestId,
      int attempt,
      @Nullable String pickupNote,
      Instant at) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("claimId", c.claimId());
    p.put("orderId", c.orderId());
    if (c.mfcId() != null) {
      p.put("mfcId", c.mfcId());
    }
    p.put("pickupRequestId", pickupRequestId);
    p.put("attempt", attempt);
    p.put("purpose", "CLAIM_RETURN"); // 교환도 같은 배차·반납·검수 길(0.18.0)
    p.put("feeWaived", ReturnRules.feeWaived(c.faultCode()));
    p.put("claimType", c.type());
    if (pickupNote != null) {
      p.put("pickupNote", pickupNote);
    }
    // 회수할 수량 = 대상(정산·승인 수량 — 반품은 접수 = 요청 수량) − 이미 받은(앞 시도에서 일부 받았으면 남은 것만). 다 받았는데 다시
    // 요청하면 대상 그대로
    boolean anyLeft = lines.stream().anyMatch(l -> RefundService.settleQty(l) > l.pickedUpQty());
    List<Map<String, Object>> ls = new ArrayList<>();
    for (LineRow l : lines) {
      int target = RefundService.settleQty(l);
      int qty = anyLeft ? target - l.pickedUpQty() : target;
      if (qty <= 0) {
        continue;
      }
      Map<String, Object> m = new LinkedHashMap<>();
      m.put("orderLineId", l.orderLineId());
      m.put("qty", qty);
      m.put("claimLineId", l.claimLineId());
      m.put("sku", l.sku());
      ls.add(m);
    }
    p.put("lines", ls);
    p.put("pickupAddressRef", "order:" + c.orderId()); // 원주문 주소 고정(원문 없음)
    p.put("requestedAt", at.toString());
    publish("ReturnPickupRequested", c.claimId(), c.version(), p);
  }

  /** 회수비 결제 필요(CL-1) — 첫 결제 시도를 만든 뒤 한 번. */
  public void returnFeePaymentRequested(
      ClaimRow c, long amount, String paymentAttemptId, Instant deadlineAt, Instant at) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("claimId", c.claimId());
    p.put("orderId", c.orderId());
    p.put("accountId", c.accountId());
    p.put("amount", amount);
    p.put("paymentAttemptId", paymentAttemptId);
    p.put("deadlineAt", deadlineAt.toString());
    p.put("requestedAt", at.toString());
    p.put("claimType", c.type()); // 2026-12-11 — RETURN(회수비)·EXCHANGE(교환비) 구분(필드 추가)
    publish("ReturnFeePaymentRequested", c.claimId(), c.version(), p);
  }

  /**
   * 교환 승인 → 재발송(ADR-0087 결정 2 — 같은 SKU·같은 수량). order-orchestration 재발송 사가가 newShipmentRef 로 멱등.
   *
   * @param approverId 상담원 승인이면 그 직원(approvalRef), 바로 진행이면 null
   */
  public void exchangeReshipmentApproved(
      ClaimRow c,
      List<LineRow> lines,
      String newShipmentRef,
      @Nullable String pickupNote,
      @Nullable String redeliveryNote,
      @Nullable String approvalId,
      @Nullable String approverId,
      int version,
      Instant at) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("claimId", c.claimId());
    p.put("orderId", c.orderId());
    p.put("accountId", c.accountId());
    List<Map<String, Object>> ls = new ArrayList<>();
    for (LineRow l : lines) {
      // 0.18.0 부분 승인 — 승인 수량만(거절 줄은 빠진다)
      int qty = RefundService.settleQty(l);
      if (qty <= 0) {
        continue;
      }
      Map<String, Object> m = new LinkedHashMap<>();
      m.put("orderLineId", l.orderLineId());
      m.put("sku", l.sku());
      m.put("qty", qty);
      ls.add(m);
    }
    p.put("lines", ls);
    p.put("newShipmentRef", newShipmentRef);
    if (approvalId != null) {
      Map<String, Object> a = new LinkedHashMap<>();
      a.put("approvalId", approvalId);
      if (approverId != null) {
        a.put("approverId", approverId);
      }
      p.put("approvalRef", a);
    }
    if (pickupNote != null) {
      p.put("pickupNote", pickupNote);
    }
    if (redeliveryNote != null) {
      p.put("redeliveryNote", redeliveryNote);
    }
    p.put("approvedAt", at.toString());
    publish("ExchangeReshipmentApproved", c.claimId(), version, p);
  }

  /**
   * 회수 실패 — 상담원 재연락(CL-1 ③).
   *
   * @param countedAttempts 횟수에 드는 실패 수(라이더·우리 잘못 RIDER_INCIDENT 는 빼고 — 추가 결정 3·4)
   * @param retryAllowed 상담원이 다시 회수를 요청할 수 있나(전체 3번 안, 아니면 반품 취소만)
   */
  public void returnRecoveryFailed(
      ClaimRow c,
      int attempts,
      int countedAttempts,
      boolean retryAllowed,
      @Nullable String lastDeliveryId,
      @Nullable String lastFailureReason,
      Instant at) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("claimId", c.claimId());
    p.put("orderId", c.orderId());
    p.put("accountId", c.accountId());
    if (c.mfcId() != null) {
      p.put("mfcId", c.mfcId());
    }
    p.put("attempts", attempts);
    p.put("countedAttempts", countedAttempts);
    p.put("retryAllowed", retryAllowed);
    if (c.returnDeadlineAt() != null) {
      p.put("returnDeadlineAt", c.returnDeadlineAt().toString());
    }
    if (lastDeliveryId != null) {
      p.put("lastDeliveryId", lastDeliveryId);
    }
    if (lastFailureReason != null) {
      p.put("lastFailureReason", lastFailureReason);
    }
    p.put("failedAt", at.toString());
    publish("ReturnRecoveryFailed", c.claimId(), c.version() + 1, p);
  }

  /** S3 시작 신호(orchestration 구독). stopRequestId 가 S3 멱등 단위. */
  public void cancellationRequested(ClaimRow c, List<LineRow> lines) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("claimId", c.claimId());
    p.put("orderId", c.orderId());
    p.put("stopRequestId", c.stopRequestId());
    p.put("scope", "FULL");
    List<Map<String, Object>> ls = new ArrayList<>();
    for (LineRow l : lines) {
      ls.add(Map.of("orderLineId", l.orderLineId(), "qty", l.requestedQty()));
    }
    p.put("lines", ls);
    // S3 취소 사유: 시스템 자동 취소는 그 사유(FULFILLMENT_REJECTED D6-4, OUT_OF_STOCK 결품 전체 취소 ADR-0046),
    // 배차 불가 직원 취소(DISPATCH_UNAVAILABLE, CL-5 2026-11-19)도 그대로 — 주문 취소 사건의 cancelReason 으로 알림 문구가
    // 갈린다.
    // 관리자 판단 취소(OPERATOR_DECISION, 2026-11-20 ADR-0076)도 그대로. 그 밖(고객 접수)은 CUSTOMER_REQUEST
    p.put(
        "reason",
        "FULFILLMENT_REJECTED".equals(c.reason())
                || "OUT_OF_STOCK".equals(c.reason())
                || "DISPATCH_UNAVAILABLE".equals(c.reason())
                || "OPERATOR_DECISION".equals(c.reason())
            ? c.reason()
            : "CUSTOMER_REQUEST");
    p.put("channel", c.channel());
    p.put("requestedAt", c.openedAt().toString());
    publish("CancellationRequested", c.claimId(), c.version(), p);
  }

  public void refundIntentCreated(RefundRow r) {
    refundIntentCreated(r, 0, List.of());
  }

  /**
   * @param discountShare 할인 안분 합(반품 — 상품값에서 뺀 몫)
   * @param lines 반품 환불 근거 행(orderLineId·qty·amount), 없으면 빈 목록
   */
  public void refundIntentCreated(
      RefundRow r, long discountShare, List<Map<String, Object>> lines) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("refundIntentId", r.refundIntentId());
    p.put("claimId", r.claimId());
    p.put("orderId", r.orderId());
    p.put("paymentAttemptId", r.paymentAttemptId());
    p.put("amount", r.amount());
    // 반품 회수비 돌려주기(CL-1 추가 결정 2)는 상품 환불이 아니다 — 회수비 결제 시도의 취소
    p.put("kind", ReturnRules.RETURN_FEE_REFUND_REASON.equals(r.reason()) ? "RETURN_FEE" : "ITEMS");
    Map<String, Object> basis = new LinkedHashMap<>();
    basis.put("itemAmount", r.itemAmount());
    basis.put("discountShare", discountShare);
    basis.put("bagFee", r.bagFee());
    basis.put("deliveryTip", r.deliveryTip());
    if (!lines.isEmpty()) {
      basis.put("lines", lines);
    }
    p.put("basis", basis);
    p.put("createdAt", r.createdAt().toString());
    publish("RefundIntentCreated", r.claimId(), 1, p);
  }

  public void claimClosed(ClaimRow c, String outcome, Instant at) {
    claimClosed(c, outcome, at, List.of());
  }

  /**
   * @param returnedLines 반품 종결(RETURN_REFUNDED·RETURN_SHORT_CLOSED) — 행별 반품
   *     수량(orderLineId·qty·resaleQty· disposeQty). order 가 반품 수량(returnedQty)으로 기록한다(O-7, 추가 결정 9)
   */
  public void claimClosed(
      ClaimRow c, String outcome, Instant at, List<Map<String, Object>> returnedLines) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("claimId", c.claimId());
    p.put("orderId", c.orderId());
    p.put("outcome", outcome);
    p.put("type", c.type());
    if (!returnedLines.isEmpty()) {
      p.put("returnedLines", returnedLines);
    }
    p.put("closedAt", at.toString());
    publish("ClaimClosed", c.claimId(), c.version() + 1, p);
  }

  private void publish(String type, String claimId, int version, Map<String, Object> payload) {
    EventEnvelope e =
        codec.create(
            events.sourceSystem(),
            type,
            1,
            "Claim",
            claimId,
            version,
            new EventEnvelope.Actor(EventEnvelope.ActorType.SYSTEM, events.sourceSystem()),
            EventEnvelope.EventSource.REAL,
            payload);
    events.publish(e, ClaimService.TOPIC);
  }
}
