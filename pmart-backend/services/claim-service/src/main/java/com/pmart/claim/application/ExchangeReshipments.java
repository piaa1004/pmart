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
import java.util.Map;
import org.jspecify.annotations.Nullable;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

/**
 * 교환 진행(ADR-0087 결정 2·3) — 접수·교환비 결제·상담원 승인 뒤 같은 길: 상담원 승인이 필요하면 UNDER_REVIEW, 아니면 IN_PROGRESS +
 * {@code ExchangeReshipmentApproved}(order-orchestration 재발송 사가). 0.18.0(2026-12-11): 같은 때 기존 상품 회수
 * 배송을 따로 요청하고({@link ReturnPickups} — ReturnPickupRequested claimType EXCHANGE), 재발송 결과와 회수(MFC
 * 반납)가 모두 끝나야 닫는다({@link #closeIfDone}). 호출자 트랜잭션 안, 클레임 잠금 뒤.
 */
@Component
class ExchangeReshipments {

  private static final Logger log = LoggerFactory.getLogger(ExchangeReshipments.class);

  static final String SYSTEM = "SYSTEM";

  /** 회수 끝 사유 — 사건(MFC 반납). 상담원 회수 종료는 그 직원 ID. */
  static final String PICKUP_DONE_BY_DELIVERY = "DELIVERY";

  private final ClaimStore store;
  private final ExchangeStore exchanges;
  private final ClaimEvents events;
  private final ReturnPickups pickups;

  ExchangeReshipments(
      ClaimStore store, ExchangeStore exchanges, ClaimEvents events, ReturnPickups pickups) {
    this.store = store;
    this.exchanges = exchanges;
    this.events = events;
    this.pickups = pickups;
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
    start(c, x, SYSTEM, null, null, null, c.version() + 1, now);
    log.info("교환 {} 교환비 결제됨 — 재발송 시작", c.claimId());
  }

  /**
   * 상담원 승인(클레임 UNDER_REVIEW): IN_PROGRESS + 재발송 + 회수.
   *
   * @param approved claimLineId → 승인 수량(0.18.0 부분 승인 — 거절 줄은 호출자가 이미 REJECTED 로)
   */
  void approve(
      ClaimRow c, Map<String, Integer> approved, String staffId, String approvalId, Instant now) {
    ExchangeRow x = exchanges.find(c.claimId()).orElseThrow();
    store.updateState(c.claimId(), ReturnRules.IN_PROGRESS, null, now, null, now);
    start(c, x, staffId, approved, approvalId, staffId, c.version() + 1, now);
    log.info("교환 {} 상담원 승인 — 재발송·회수 시작", c.claimId());
  }

  /**
   * 재발송 시작(상태는 호출자가 이미 IN_PROGRESS 로): 품목 승인, 재발송 번호 {@code EX-<claimId>}, 사건, 그리고 기존 상품 회수
   * 요청(0.18.0 — 승인 수량, 회수비 없음, 첫 시도 {@code <claimId>-P1}).
   *
   * @param approved claimLineId → 승인 수량. null 이면 모든 줄 신청 수량 그대로(바로 진행·교환비 결제 뒤)
   * @param version 사건의 aggregateVersion(클레임의 지금 버전)
   */
  void start(
      ClaimRow c,
      ExchangeRow x,
      String decidedBy,
      @Nullable Map<String, Integer> approved,
      @Nullable String approvalId,
      @Nullable String approverId,
      int version,
      Instant now) {
    for (LineRow l : store.lines(c.claimId())) {
      if (approved == null) {
        store.decideLine(c.claimId(), l.orderLineId(), l.requestedQty(), "APPROVED");
      } else if (approved.getOrDefault(l.claimLineId(), 0) > 0) {
        store.decideLine(c.claimId(), l.orderLineId(), approved.get(l.claimLineId()), "APPROVED");
      }
    }
    List<LineRow> lines = store.lines(c.claimId());
    String ref = ExchangeRules.reshipmentRef(c.claimId());
    exchanges.approve(c.claimId(), ref, decidedBy, now);
    events.exchangeReshipmentApproved(
        c, lines, ref, x.pickupNote(), x.redeliveryNote(), approvalId, approverId, version, now);
    pickups.request(store.find(c.claimId()).orElseThrow(), SYSTEM, now);
  }

  /**
   * 기존 상품 회수가 끝났다(MFC 반납 사건 또는 상담원 회수 종료) — 기록하고, 재발송 결과도 있으면 닫는다.
   *
   * @param by {@link #PICKUP_DONE_BY_DELIVERY} 또는 상담원 ID
   */
  void pickupFinished(String claimId, String by, Instant now) {
    if (exchanges.pickupDone(claimId, by, now)) {
      log.info("교환 {} 기존 상품 회수 끝({})", claimId, by);
    }
    closeIfDone(claimId, now);
  }

  /**
   * 재발송 결과와 회수가 모두 끝났으면 닫는다(둘 중 늦게 온 쪽이 부른다 — 0.18.0). SHIPPED·PARTIALLY_CANCELLED → CLOSED,
   * CANCELLED → CANCELLED(OUT_OF_STOCK). 진행 중(IN_PROGRESS)일 때만 — 회수 실패(RECOVERY_FAILED)는 상담원이 다시
   * 회수·회수 종료할 때까지 둔다.
   *
   * @return 닫았으면 true
   */
  boolean closeIfDone(String claimId, Instant now) {
    ClaimRow c = store.lock(claimId).orElse(null);
    if (c == null
        || !ExchangeRules.EXCHANGE.equals(c.type())
        || !ReturnRules.IN_PROGRESS.equals(c.state())) {
      return false;
    }
    ExchangeRow x = exchanges.find(claimId).orElse(null);
    if (x == null) {
      return false;
    }
    ExchangeRules.ResultEffect effect =
        ExchangeRules.closeEffect(x.resultOutcome(), x.pickupDoneAt() != null);
    if (effect == null) {
      return false;
    }
    boolean cancelled = ExchangeRules.CANCELLED.equals(x.resultOutcome());
    store.updateState(
        claimId, effect.claimState(), cancelled ? "OUT_OF_STOCK" : null, null, now, now);
    events.claimClosed(c, effect.outcome(), now);
    log.info("교환 {} 재발송 결과 {}·회수 끝 — {}", claimId, x.resultOutcome(), effect.claimState());
    return true;
  }
}
