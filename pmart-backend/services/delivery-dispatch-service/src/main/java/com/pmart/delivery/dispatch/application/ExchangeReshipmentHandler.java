package com.pmart.delivery.dispatch.application;

import com.pmart.common.messaging.EventEnvelope;
import com.pmart.delivery.dispatch.infrastructure.DispatchStore;
import java.time.Clock;
import java.util.Set;
import org.jspecify.annotations.Nullable;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;
import tools.jackson.databind.node.ArrayNode;

/**
 * 교환 재발송 표시(ADR-0087 결정 2·6, 2026-12-11). claim {@code ExchangeReshipmentApproved}(order.claim.v1)
 * 한 건 → {@code exchange_reshipment} 한 줄(재발송 번호 {@code EX-<claimId>}·회수할 줄·고객 회수/재배달 요청사항).
 *
 * <p>재발송 배송 자체는 지금처럼 MFC 재발송 출고(DispatchRequested·ShipmentReady purpose MISDELIVERY_RESHIPMENT,
 * caseId = 재발송 번호)로 만들어진다. 이 사건과 출고 사건은 순서가 정해져 있지 않아 배송 행에 옮겨 적지 않는다 — 조회({@code
 * DispatchViews.exchange})가 배송 case_id 로 이 줄을 찾으므로 어느 쪽이 먼저 와도 같다. 사건이 아직 없으면 "교환 상품 배달" 표시만 하고
 * 줄·요청사항은 비운다.
 *
 * <p>2026-12-11 사용자 "회수한 기존 상품을 MFC 로 돌려보내는 건 새 배송건으로 잡아야지": 재발송 라이더는 새 상품만 건넨다 — 기존 상품은 claim
 * {@code ReturnPickupRequested}(claimType EXCHANGE)로 따로 만든 회수 배송({@link ClaimReturnHandler})이 받는다.
 * 그래서 재발송 조회는 lines(= 건넬 새 상품, 같은 SKU·같은 수량)·redeliveryNote 만 쓴다. pickup_note 는 사건에 실려 오면 적어 두기만
 * 한다(회수 배송 표시는 회수 요청의 pickupNote).
 */
@Component
public class ExchangeReshipmentHandler {

  public static final Set<String> TYPES = Set.of("ExchangeReshipmentApproved");

  /** 고객 요청사항 길이(ADR-0087 결정 6 — 각 50자, 사건 스키마 maxLength 와 같다). */
  static final int NOTE_MAX = 50;

  private static final Logger log = LoggerFactory.getLogger(ExchangeReshipmentHandler.class);

  private final DispatchStore store;
  private final ObjectMapper mapper;
  private final Clock clock;

  public ExchangeReshipmentHandler(DispatchStore store, ObjectMapper mapper, Clock clock) {
    this.store = store;
    this.mapper = mapper;
    this.clock = clock;
  }

  public void on(EventEnvelope e) {
    JsonNode p = e.payload();
    String claimId = p.path("claimId").asString("");
    String orderId = p.path("orderId").asString("");
    JsonNode lines = p.path("lines");
    if (claimId.isBlank() || orderId.isBlank() || !lines.isArray() || lines.isEmpty()) {
      log.warn("교환 재발송 승인 {} — claimId·orderId·lines 없음, 교환 표시 안 함", e.eventId());
      return;
    }
    String caseRef = p.path("newShipmentRef").asString("");
    if (caseRef.isBlank()) {
      caseRef = DispatchStore.EXCHANGE_CASE_PREFIX + claimId;
    }
    ArrayNode kept = mapper.createArrayNode();
    for (JsonNode l : lines) {
      if (l.path("qty").asInt(0) < 1) {
        continue;
      }
      var n = mapper.createObjectNode();
      if (l.path("orderLineId").isString()) {
        n.put("orderLineId", l.path("orderLineId").asString());
      }
      if (l.path("sku").isString()) {
        n.put("sku", l.path("sku").asString());
      }
      n.put("qty", l.path("qty").asInt(0));
      kept.add(n);
    }
    boolean saved =
        store.saveExchangeReshipment(
            caseRef,
            claimId,
            orderId,
            mapper.writeValueAsString(kept),
            note(p.path("pickupNote")),
            note(p.path("redeliveryNote")),
            clock.instant());
    // 요청사항은 고객이 쓴 글이라 로그에 남기지 않는다
    log.info(
        "교환 재발송 {} — 클레임 {} 주문 {} 회수 {}줄 {}",
        caseRef,
        claimId,
        orderId,
        kept.size(),
        saved ? "기록" : "이미 있음");
  }

  /** 빈 값은 null, 50자 넘으면 자른다(스키마가 막지만 저장 칸을 넘지 않게). */
  static @Nullable String note(JsonNode n) {
    if (!n.isString()) {
      return null;
    }
    String s = n.asString().strip();
    if (s.isEmpty()) {
      return null;
    }
    return s.codePointCount(0, s.length()) <= NOTE_MAX
        ? s
        : s.substring(0, s.offsetByCodePoints(0, NOTE_MAX));
  }
}
