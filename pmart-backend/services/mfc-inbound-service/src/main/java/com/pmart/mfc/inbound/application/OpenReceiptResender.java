package com.pmart.mfc.inbound.application;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

/**
 * 재고 반영 결과를 모른 채 남은 수령·회수품 반입을 주기적으로 다시 보낸다.
 *
 * <p>작업자가 같은 요청 키로 다시 보내는 길만 있으면, 화면을 나가거나 앱이 꺼졌을 때 그 수령이 열린 채 남아 새 수령·검수·환불이 멈춘다. 재고는 receiptId 로
 * 한 번만 계상하므로 다시 보내도 두 번 들어가지 않는다. 막 보낸 것(작업자 요청이 아직 끝나지 않았을 수 있다)은 건드리지 않는다.
 */
@Service
public class OpenReceiptResender {

  private static final int BATCH = 20;

  private final InboundPromises promises;
  private final ReturnReceiptService returns;
  private final Clock clock;
  private final Duration wait;

  public OpenReceiptResender(
      InboundPromises promises,
      ReturnReceiptService returns,
      Clock clock,
      @Value("${pmart.inbound.open-receipt-resend-after:PT1M}") Duration wait) {
    this.promises = promises;
    this.returns = returns;
    this.clock = clock;
    this.wait = wait;
  }

  @Scheduled(
      fixedDelayString = "${pmart.inbound.open-receipt-resend-interval:PT30S}",
      initialDelayString = "${pmart.inbound.open-receipt-resend-initial-delay:PT40S}")
  public void resendDue() {
    Instant before = clock.instant().minus(wait);
    promises.resendOpen(before, BATCH);
    returns.resendOpen(before, BATCH);
  }
}
