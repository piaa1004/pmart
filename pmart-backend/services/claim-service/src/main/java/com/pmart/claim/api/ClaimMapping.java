package com.pmart.claim.api;

import com.pmart.claim.api.generated.model.Claim;
import com.pmart.claim.api.generated.model.ClaimFees;
import com.pmart.claim.api.generated.model.ClaimLine;
import com.pmart.claim.api.generated.model.ClaimLineInspection;
import com.pmart.claim.api.generated.model.ClaimPickup;
import com.pmart.claim.api.generated.model.ClaimReason;
import com.pmart.claim.api.generated.model.ClaimReshipment;
import com.pmart.claim.api.generated.model.ClaimReshipmentLateDiscovery;
import com.pmart.claim.api.generated.model.ClaimState;
import com.pmart.claim.api.generated.model.ClaimSummary;
import com.pmart.claim.api.generated.model.ClaimType;
import com.pmart.claim.api.generated.model.ExchangeResultRequestCancelledLinesInner;
import com.pmart.claim.api.generated.model.PickupState;
import com.pmart.claim.api.generated.model.Refund;
import com.pmart.claim.api.generated.model.RefundBreakdown;
import com.pmart.claim.api.generated.model.RefundState;
import com.pmart.claim.api.generated.model.ReturnFaultCode;
import com.pmart.claim.api.generated.model.ReturnFeePayment;
import com.pmart.claim.application.ClaimService.ClaimView;
import com.pmart.claim.application.ReturnFeeService;
import com.pmart.claim.domain.ExchangeRules;
import com.pmart.claim.domain.ReturnRules;
import com.pmart.claim.infrastructure.ClaimStore.ClaimRow;
import com.pmart.claim.infrastructure.ClaimStore.FeeRow;
import com.pmart.claim.infrastructure.ClaimStore.LineRow;
import com.pmart.claim.infrastructure.ClaimStore.PickupRow;
import com.pmart.claim.infrastructure.ClaimStore.RefundRow;
import com.pmart.claim.infrastructure.ExchangeStore;
import com.pmart.common.security.PmartPrincipal;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import org.jspecify.annotations.Nullable;

/** 원장 → 계약 DTO. 업무 판단은 하지 않는다. */
final class ClaimMapping {

  private ClaimMapping() {}

  /** 지금 요청한 사람이 직원(OPERATOR)이면 직원용 칸까지(0.19.0 lateDiscovery.note·recordedBy). */
  static Claim claim(ClaimView v) {
    return claim(
        v,
        PmartPrincipal.current()
            .map(p -> p.type() == PmartPrincipal.PrincipalType.OPERATOR)
            .orElse(false));
  }

  static Claim claim(ClaimView v, boolean staffView) {
    ClaimRow c = v.claim();
    boolean isReturn = "RETURN".equals(c.type());
    boolean isExchange = ExchangeRules.EXCHANGE.equals(c.type());
    Claim out =
        new Claim()
            .claimId(c.claimId())
            .claimSeq(v.claimSeq())
            .version(c.version())
            .orderId(c.orderId())
            .type(ClaimType.fromValue(c.type()))
            .state(ClaimState.fromValue(c.state()))
            .reason(ClaimReason.fromValue(c.reason()))
            .reasonDetail(c.reasonDetail())
            .channel(Claim.ChannelEnum.fromValue(c.channel()))
            .stopRequestId(c.stopRequestId())
            .returnDeadlineAt(odt(c.returnDeadlineAt()))
            .openedAt(odt(c.openedAt()))
            .decidedAt(odt(c.decidedAt()))
            .closedAt(odt(c.closedAt()));
    for (LineRow l : v.lines()) {
      ClaimLine line =
          new ClaimLine()
              .claimLineId(l.claimLineId())
              .orderLineId(l.orderLineId())
              .sku(l.sku())
              .productName(l.productName()) // BR-92 — 접수 때 사본
              .optionLabel(l.optionLabel())
              .imageUrl(l.imageUrl())
              .requestedQty(l.requestedQty())
              .approvedQty(l.approvedQty())
              .decision(ClaimLine.DecisionEnum.fromValue(l.decision()))
              .rejectReason(rejectReason(v, l))
              .pickupRequired(isReturn || isExchange) // 교환도 라이더가 기존 상품을 회수한다(ADR-0087 결정 2)
              .refundAmount(Math.toIntExact(l.lineAmount()));
      if (isExchange) {
        // 0.18.0 접수 기한 근거(수령시각을 모르면 null)
        ExchangeStore.ExchangeLineRow e = v.exchangeLines().get(l.claimLineId());
        if (e != null) {
          line.deliveredAt(odt(e.receivedAt()))
              .windowDeadline(odt(e.windowDeadlineAt()))
              .windowRule(
                  e.windowRule() == null
                      ? null
                      : ClaimLine.WindowRuleEnum.fromValue(e.windowRule()));
        }
      }
      if (isReturn || isExchange) {
        line.pickedUpQty(l.pickedUpQty()).receivedQty(l.receivedQty());
        if (l.inspectedQty() > 0) {
          line.inspection(
              new ClaimLineInspection().resaleQty(l.resaleQty()).disposeQty(l.disposeQty()));
        }
      }
      out.addLinesItem(line);
    }
    for (RefundRow r : v.refunds()) {
      out.addRefundsItem(refund(r, v.refundSeqs().get(r.refundIntentId())));
    }
    FeeRow f = v.fee();
    if (f != null) {
      // 반품 회수비·교환비(0.17.0) — 같은 결제 모양, 주문명만 다르다
      out.feePayment(
          new ReturnFeePayment()
              .amount(Math.toIntExact(f.amount()))
              .state(ReturnFeePayment.StateEnum.fromValue(f.state()))
              .paymentAttemptId(f.paymentAttemptId())
              .orderName(ReturnFeeService.orderName(c.type()))
              .deadlineAt(odt(f.deadlineAt()))
              .paidAt(odt(f.paidAt()))
              .refundDecision(
                  f.refundDecision() == null
                      ? null
                      : ReturnFeePayment.RefundDecisionEnum.fromValue(f.refundDecision()))
              .refundIntentId(f.refundIntentId()));
    }
    if (isExchange) {
      exchange(out, v, staffView);
    }
    if (isExchange && !v.pickups().isEmpty()) {
      out.pickup(pickup(v, c)); // 0.18.0 기존 상품 회수(회수비 없음 — feeRefundOnCancel 없음)
    }
    if (isReturn) {
      if (c.faultCode() != null) {
        out.faultCode(ReturnFaultCode.fromValue(c.faultCode()));
      }
      out.fees(new ClaimFees().returnPickupFee(Math.toIntExact(ReturnRules.fee(c.faultCode()))));
      out.pickup(pickup(v, c));
    }
    return out;
  }

  /** 줄 거절 사유 — 교환 부분 승인(0.18.0)은 줄마다, 그 밖은 거절된 클레임의 사유. */
  private static @Nullable String rejectReason(ClaimView v, LineRow l) {
    ExchangeStore.ExchangeLineRow e = v.exchangeLines().get(l.claimLineId());
    if (e != null && e.rejectReason() != null) {
      return e.rejectReason();
    }
    return "REJECTED".equals(v.claim().state()) ? v.claim().rejectReason() : null;
  }

  /** 회수(반품 0.2.0·교환 0.18.0). 낸 회수비가 없으면(교환 포함) feeRefundOnCancel 은 null. */
  private static ClaimPickup pickup(ClaimView v, ClaimRow c) {
    PickupRow last = v.pickups().isEmpty() ? null : v.pickups().get(v.pickups().size() - 1);
    int counted =
        ReturnRules.countedFailures(
            v.pickups().stream()
                .filter(PickupRow::failed)
                .map(p -> p.failureKind() == null ? ReturnRules.FAIL_OTHER : p.failureKind())
                .toList());
    return new ClaimPickup()
        .state(c.pickupState() == null ? null : PickupState.fromValue(c.pickupState()))
        .deliveryId(last == null ? null : last.deliveryId())
        .addressFixedToOrder(true)
        .attempts(v.pickups().size())
        .failedAttempts((int) v.pickups().stream().filter(PickupRow::failed).count())
        .countedFailures(counted)
        .retryAllowed(ReturnRules.csRetryAllowed(counted))
        // CL-2(0.12.0) — 지금 취소하면 낸 회수비를 어떻게 하나(취소 때 쓰는 같은 규칙). 낸 회수비가 없으면 null
        .feeRefundOnCancel(
            !"RETURN".equals(c.type())
                    || v.fee() == null
                    || !ReturnRules.FEE_PAID.equals(v.fee().state())
                ? null
                : switch (ReturnRules.feeRefundRule(
                    v.pickups().stream()
                        .filter(PickupRow::failed)
                        .map(
                            p -> p.failureKind() == null ? ReturnRules.FAIL_OTHER : p.failureKind())
                        .toList())) {
                  case REFUND -> ClaimPickup.FeeRefundOnCancelEnum.REFUND;
                  case KEEP -> ClaimPickup.FeeRefundOnCancelEnum.NO_REFUND;
                  case CS_DECIDES -> ClaimPickup.FeeRefundOnCancelEnum.AGENT_CHOOSES;
                });
  }

  /** 교환(0.17.0 ADR-0087): 교환비·재발송·증빙 사진. */
  private static void exchange(Claim out, ClaimView v, boolean staffView) {
    ClaimRow c = v.claim();
    out.fees(new ClaimFees().exchangeRoundTripFee(Math.toIntExact(ExchangeRules.fee(c.reason()))));
    out.evidenceRefs(new java.util.ArrayList<>(v.evidenceRefs()));
    ExchangeStore.ExchangeRow x = v.exchange();
    if (x == null) {
      return;
    }
    ClaimReshipment r =
        new ClaimReshipment()
            .state(
                x.reshipmentState() == null
                    ? null
                    : ClaimReshipment.StateEnum.fromValue(x.reshipmentState()))
            .shipmentId(x.shipmentRef())
            .approvalRequired(x.approvalRequired())
            .pickupNote(x.pickupNote())
            .redeliveryNote(x.redeliveryNote());
    if (x.discoveredAt() != null) {
      // 0.19.0 — 안 날은 모두에게, 근거 메모·접수 직원은 직원 응답에만
      r.lateDiscovery(
          new ClaimReshipmentLateDiscovery()
              .discoveredAt(x.discoveredAt())
              .note(staffView ? x.lateNote() : null)
              .recordedBy(staffView ? x.lateRecordedBy() : null));
    }
    for (LineRow l : v.lines()) {
      ExchangeStore.ExchangeLineRow e = v.exchangeLines().get(l.claimLineId());
      if (e != null && e.cancelledQty() > 0) {
        r.addCancelledLinesItem(
            new ExchangeResultRequestCancelledLinesInner()
                .orderLineId(l.orderLineId())
                .sku(l.sku())
                .qty(e.cancelledQty()));
      }
    }
    out.reshipment(r);
  }

  static ClaimSummary summary(
      ClaimRow c,
      java.util.List<com.pmart.claim.infrastructure.ClaimStore.RefundBrief> refunds,
      @org.jspecify.annotations.Nullable Integer claimSeq) {
    long requested = 0;
    long refunded = 0;
    java.time.Instant last = null;
    for (com.pmart.claim.infrastructure.ClaimStore.RefundBrief r : refunds) {
      requested += r.amount();
      if ("COMPLETED".equals(r.state())) {
        refunded += r.amount();
        if (r.completedAt() != null && (last == null || r.completedAt().isAfter(last))) {
          last = r.completedAt();
        }
      }
    }
    String state =
        com.pmart.claim.domain.ClaimListRules.refundState(
            refunds.stream()
                .map(com.pmart.claim.infrastructure.ClaimStore.RefundBrief::state)
                .toList());
    return new ClaimSummary()
        .claimId(c.claimId())
        .claimSeq(claimSeq)
        .orderId(c.orderId())
        .type(ClaimType.fromValue(c.type()))
        .state(ClaimState.fromValue(c.state()))
        .openedAt(odt(c.openedAt()))
        .reason(com.pmart.claim.api.generated.model.ClaimReason.fromValue(c.reason()))
        .channel(ClaimSummary.ChannelEnum.fromValue(c.channel()))
        .closedAt(c.closedAt() == null ? null : odt(c.closedAt()))
        .refund(
            new com.pmart.claim.api.generated.model.ClaimRefundSummary()
                .state(
                    com.pmart.claim.api.generated.model.ClaimRefundSummary.StateEnum.fromValue(
                        state))
                .requestedAmount(Math.toIntExact(requested))
                .refundedAmount(Math.toIntExact(refunded))
                .completedAt(last == null ? null : odt(last)));
  }

  static Refund refund(RefundRow r, @org.jspecify.annotations.Nullable Integer refundSeq) {
    Refund out =
        new Refund()
            .refundIntentId(r.refundIntentId())
            .refundSeq(refundSeq)
            .claimId(r.claimId())
            .kind(
                ReturnRules.RETURN_FEE_REFUND_REASON.equals(r.reason())
                    ? Refund.KindEnum.RETURN_FEE
                    : Refund.KindEnum.ITEMS)
            .state(RefundState.fromValue(r.state()))
            .amount(Math.toIntExact(r.amount()))
            .breakdown(
                new RefundBreakdown()
                    .itemAmount(Math.toIntExact(r.itemAmount()))
                    .discountShare(
                        "RETURN".equals(r.reason())
                            ? Math.toIntExact(r.itemAmount() - r.amount())
                            : 0)
                    .bagFee(Math.toIntExact(r.bagFee()))
                    .deliveryTip(Math.toIntExact(r.deliveryTip()))
                    .feeDeduction(0))
            .paymentAttemptId(r.paymentAttemptId())
            .cancellationRequestId(r.cancellationRequestId())
            .requestedAt(odt(r.requestedAt()))
            .completedAt(odt(r.completedAt()));
    if (r.pgResult() != null) {
      out.pgResult(Refund.PgResultEnum.fromValue(r.pgResult()));
    }
    return out;
  }

  static @Nullable OffsetDateTime odt(@Nullable Instant i) {
    return i == null ? null : OffsetDateTime.ofInstant(i, ZoneOffset.UTC);
  }
}
