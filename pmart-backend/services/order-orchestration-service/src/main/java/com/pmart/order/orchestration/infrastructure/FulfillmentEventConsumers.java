package com.pmart.order.orchestration.infrastructure;

import com.pmart.common.messaging.EventConsumers;
import com.pmart.common.messaging.PmartEventConsumer;
import com.pmart.order.orchestration.application.ReshipmentSagaService;
import com.pmart.order.orchestration.application.ShortageSagaService;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * mfc-fulfillment 사건 구독(mfc.fulfillment.v1, IV-09 2부 ADR-0045). LineShortageReported 로 결품 사가를 시작하고
 * 나머지는 inbox 에만 남는다. 바인딩 {@code fulfillmentEvents-in-0}(설정 저장소).
 *
 * <p>2026-12-11(ADR-0087 보탬): 교환 재발송 작업({@code caseId = EX-…})의
 * LineShortageReported·PackingFinished 는 먼저 교환 재발송 사가가 받는다 — 주문 때 고른 품절 처리대로(CANCEL_ALL 이면 이번 교환 전체
 * 취소) 처리하고 claim 에 stage PICKING_SHORTAGE 로 알린다. 그 사가가 맡지 않으면(없음·상신) 일반 결품 사가가 그 품목만.
 */
@Configuration(proxyBeanMethods = false)
class FulfillmentEventConsumers {

  @Bean
  PmartEventConsumer fulfillmentEvents(
      EventConsumers consumers, ShortageSagaService sagas, ReshipmentSagaService reshipments) {
    return consumers.of(
        e -> {
          if (!reshipments.onFulfillmentEvent(e)) {
            sagas.onFulfillmentEvent(e);
          }
        });
  }
}
