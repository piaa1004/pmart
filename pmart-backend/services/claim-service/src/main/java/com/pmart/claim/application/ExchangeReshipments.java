package com.pmart.claim.application;

import com.pmart.claim.domain.ExchangeRules;
import com.pmart.claim.domain.ReturnRules;
import com.pmart.claim.infrastructure.ClaimStore;
import com.pmart.claim.infrastructure.ClaimStore.ClaimRow;
import com.pmart.claim.infrastructure.ClaimStore.LineRow;
import com.pmart.claim.infrastructure.ExchangeStore;
import com.pmart.claim.infrastructure.ExchangeStore.ExchangeRow;
import java.time.Instant;
import java.util.List;
import org.jspecify.annotations.Nullable;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

/**
 * 교환 진행(ADR-0087 결정 2·3) — 접수·교환비 결제·상담원 승인 뒤 같은 길: 상담원 승인이 필요하면 UNDER_REVIEW, 아니면 IN_PROGRESS +
 * {@code ExchangeReshipmentApproved}(order-orchestration 재발송 사가). 호출자 트랜잭션 안, 클레임 잠금 뒤.
 */
@Component
class ExchangeReshipments {

  private static final Logger log = LoggerFactory.getLogger(ExchangeReshipments.class);

  static final String SYSTEM = "SYSTEM";

  private final ClaimStore store;
  private final ExchangeStore exchanges;
  private final ClaimEvents events;

  ExchangeReshipments(ClaimStore store, ExchangeStore exchanges, ClaimEvents events) {
    this.store = store;
    this.exchanges = exchanges;
    this.events = events;
  }

  /** 교환비 결제 뒤(클레임 FEE_PENDING): 승인 대기 또는 바로 재발송. */
  void afterFee(ClaimRow c, Instant now) {
    ExchangeRow x = exchanges.find(c.claimId()).orElseThrow();
    if (x.approvalRequired()) {
      store.updateState(c.claimId(), ExchangeRules.UNDER_REVIEW, null, null, null, now);
      log.info("교환 {} 교환비 결제됨 — 냉장·냉동 품목이라 상담원 승인 대기", c.claimId());
      return;
    }
    store.updateState(c.claimId(), ReturnRules.IN_PROGRESS, null, now, null, now);
    start(c, x, SYSTEM, null, null, c.version() + 1, now);
    log.info("교환 {} 교환비 결제됨 — 재발송 시작", c.claimId());
  }

  /** 상담원 승인(클레임 UNDER_REVIEW): IN_PROGRESS + 재발송. */
  void approve(ClaimRow c, String staffId, String approvalId, Instant now) {
    ExchangeRow x = exchanges.find(c.claimId()).orElseThrow();
    store.updateState(c.claimId(), ReturnRules.IN_PROGRESS, null, now, null, now);
    start(c, x, staffId, approvalId, staffId, c.version() + 1, now);
    log.info("교환 {} 상담원 승인 — 재발송 시작", c.claimId());
  }

  /**
   * 재발송 시작(상태는 호출자가 이미 IN_PROGRESS 로): 품목 승인(요청 수량 그대로), 재발송 번호 {@code EX-<claimId>}, 사건.
   *
   * @param version 사건의 aggregateVersion(클레임의 지금 버전)
   */
  void start(
      ClaimRow c,
      ExchangeRow x,
      String decidedBy,
      @Nullable String approvalId,
      @Nullable String approverId,
      int version,
      Instant now) {
    List<LineRow> lines = store.lines(c.claimId());
    for (LineRow l : lines) {
      store.decideLine(c.claimId(), l.orderLineId(), l.requestedQty(), "APPROVED");
    }
    String ref = ExchangeRules.reshipmentRef(c.claimId());
    exchanges.approve(c.claimId(), ref, decidedBy, now);
    events.exchangeReshipmentApproved(
        c, lines, ref, x.pickupNote(), x.redeliveryNote(), approvalId, approverId, version, now);
  }
}
