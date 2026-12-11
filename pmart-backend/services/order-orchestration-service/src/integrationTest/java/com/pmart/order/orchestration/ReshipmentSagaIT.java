package com.pmart.order.orchestration;

import static com.github.tomakehurst.wiremock.client.WireMock.aResponse;
import static com.github.tomakehurst.wiremock.client.WireMock.matchingJsonPath;
import static com.github.tomakehurst.wiremock.client.WireMock.postRequestedFor;
import static com.github.tomakehurst.wiremock.client.WireMock.urlPathEqualTo;
import static org.assertj.core.api.Assertions.assertThat;

import com.github.tomakehurst.wiremock.WireMockServer;
import com.github.tomakehurst.wiremock.client.ResponseDefinitionBuilder;
import com.github.tomakehurst.wiremock.client.WireMock;
import com.pmart.common.test.EventEnvelopeFixtures;
import com.pmart.common.test.PostgresKafkaContainerSupport;
import com.pmart.common.test.TestJwtConfiguration;
import com.pmart.order.orchestration.application.ReshipmentSagaService;
import com.pmart.order.orchestration.application.ShortageSagaService;
import com.pmart.order.orchestration.infrastructure.ReshipmentStore.ReshipmentRow;
import java.time.Instant;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.context.annotation.Import;
import org.springframework.kafka.core.KafkaTemplate;
import org.wiremock.spring.ConfigureWireMock;
import org.wiremock.spring.EnableWireMock;
import org.wiremock.spring.InjectWireMock;
import tools.jackson.databind.ObjectMapper;

/**
 * 오배송 재발송 사가(2026-11-16, ADR-0052 결정 4·5): MisdeliveryConfirmed → 배송으로 주문 찾기(dispatch) → 주문 원장의 보낼
 * 줄 → 원장 RESHIPMENT → 재고 예약(부족하면 가용까지 줄여 다시) → 예약 확정 → MFC 재발송 작업 지시(kind RESHIPMENT) → 못 보내는 줄
 * SHORTAGE → 부분 환불 → 완료. 같은 사건은 사가 하나, 전환 시각 전 사건은 시작 안 함. 재발송 작업의 결품은 주문 전체 취소 판정 없이 그 품목만. 참여 정본은
 * 한 WireMock.
 */
@SpringBootTest(
    webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT,
    properties = {
      "spring.main.banner-mode=off",
      "spring.security.oauth2.resourceserver.jwt.jwk-set-uri=http://localhost:1/jwks",
      "pmart.orchestration.mfc-inventory-base-url=${parts.url}",
      "pmart.orchestration.mfc-fulfillment-base-url=${parts.url}",
      "pmart.orchestration.claim-base-url=${parts.url}",
      "pmart.orchestration.order-base-url=${parts.url}",
      "pmart.orchestration.delivery-dispatch-base-url=${parts.url}",
      "pmart.orchestration.sweep-interval=PT1H",
      "pmart.orchestration.fulfillment.start-orders-confirmed-after=2026-11-01T00:00:00Z",
      "pmart.orchestration.reshipment.start-cases-confirmed-after=2026-11-16T00:00:00Z"
    })
@Import(TestJwtConfiguration.class)
@EnableWireMock(@ConfigureWireMock(name = "parts", baseUrlProperties = "parts.url"))
class ReshipmentSagaIT extends PostgresKafkaContainerSupport {

  @Autowired ObjectMapper mapper;
  @Autowired ReshipmentSagaService sagas;
  @Autowired ShortageSagaService shortages;
  @Autowired KafkaTemplate<String, String> kafka;

  @InjectWireMock("parts")
  WireMockServer parts;

  @BeforeEach
  void setUp() {
    parts.resetAll();
  }

  ResponseDefinitionBuilder json(int status, Object body) {
    return aResponse()
        .withStatus(status)
        .withHeader("Content-Type", "application/json")
        .withBody(mapper.writeValueAsString(body));
  }

  void confirmed(String caseId, String deliveryId, Instant at, String fault, String resolution) {
    String json =
        EventEnvelopeFixtures.envelope("MisdeliveryConfirmed")
            .from("case-service")
            .aggregate("Case", caseId, 1)
            .payload(
                Map.of(
                    "caseId",
                    caseId,
                    "deliveryId",
                    deliveryId,
                    "riderId",
                    "RD-1",
                    "confirmedBy",
                    "OP-CS",
                    "confirmedAt",
                    at.toString(),
                    "fault",
                    fault,
                    "resolution",
                    resolution))
            .buildJson();
    kafka.send("platform.case.v1", caseId, json).join();
  }

  /** ADR-0065: 라이더 잘못 + 고객 환불 선택 → 재고·작업 없이 전 품목 SHORTAGE·환불. 고객 잘못은 이 사가가 아니다. */
  @Test
  void riderFaultRefundSkipsReservationAndRefundsAllLines() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String deliveryId = "DLV-" + UUID.randomUUID();
    String caseId = "CASE-" + UUID.randomUUID();
    orderOf(deliveryId, o);
    participants(o);
    String customerCase = "CASE-" + UUID.randomUUID();
    confirmed(customerCase, deliveryId, Instant.now(), "CUSTOMER", "REDELIVER");
    confirmed(caseId, deliveryId, Instant.now(), "RIDER", "REFUND");
    ReshipmentRow s = await(caseId, "COMPLETED");
    assertThat(s.mode()).isEqualTo("REFUND");
    assertThat(s.claimId()).isEqualTo("CLM-RS-" + o);
    assertThat(sagas.byCase(customerCase)).isEmpty();
    parts.verify(0, postRequestedFor(urlPathEqualTo("/api/v1/internal/reservations")));
    parts.verify(0, postRequestedFor(urlPathEqualTo("/api/v1/internal/work-orders")));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .withRequestBody(matchingJsonPath("$.reason", WireMock.equalTo("SHORTAGE")))
            .withRequestBody(
                matchingJsonPath("$.changes[1].orderLineId", WireMock.equalTo(o + "-L2"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds"))
            .withRequestBody(matchingJsonPath("$.lines[0].qty", WireMock.equalTo("2")))
            .withRequestBody(matchingJsonPath("$.lines[1].qty", WireMock.equalTo("1")))
            // ADR-0086 결정 8: 라이더 잘못 환불은 배달팁·봉투값까지
            .withRequestBody(matchingJsonPath("$.refundOrderFees", WireMock.equalTo("true"))));
  }

  /** ADR-0065: 고객 잘못 + 환불 → 재고·작업 없이 전 줄 SHORTAGE, 환불에 회수비 9,000원 공제. */
  @Test
  void customerFaultRefundDeductsRecoveryFee() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String deliveryId = "DLV-" + UUID.randomUUID();
    String caseId = "CASE-" + UUID.randomUUID();
    orderOf(deliveryId, o);
    participants(o);
    confirmed(caseId, deliveryId, Instant.now(), "CUSTOMER", "REFUND");
    ReshipmentRow s = await(caseId, "COMPLETED");
    assertThat(s.mode()).isEqualTo("CUSTOMER_REFUND");
    parts.verify(0, postRequestedFor(urlPathEqualTo("/api/v1/internal/reservations")));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds"))
            .withRequestBody(matchingJsonPath("$.feeDeduction", WireMock.equalTo("9000")))
            .withRequestBody(matchingJsonPath("$.lines[1].qty", WireMock.equalTo("1")))
            .withRequestBody(WireMock.notContaining("refundOrderFees")));
  }

  void confirmed(String caseId, String deliveryId, Instant at) {
    String json =
        EventEnvelopeFixtures.envelope("MisdeliveryConfirmed")
            .from("case-service")
            .aggregate("Case", caseId, 1)
            .payload(
                Map.of(
                    "caseId",
                    caseId,
                    "deliveryId",
                    deliveryId,
                    "riderId",
                    "RD-1",
                    "confirmedBy",
                    "OP-CS",
                    "confirmedAt",
                    at.toString()))
            .buildJson();
    kafka.send("platform.case.v1", caseId, json).join();
  }

  /** 배송 → 주문, 주문 원장: L1(SKU A) 2개 전달, L2(SKU B) 1개 전달. */
  void orderOf(String deliveryId, String o) {
    parts.stubFor(
        WireMock.get(urlPathEqualTo("/api/v1/internal/deliveries/" + deliveryId + "/assignment"))
            .willReturn(
                json(200, Map.of("deliveryId", deliveryId, "orderId", o, "riderId", "RD-1"))));
    parts.stubFor(
        WireMock.get(urlPathEqualTo("/api/v1/internal/orders/" + o))
            .willReturn(
                json(
                    200,
                    Map.of(
                        "orderId",
                        o,
                        "status",
                        "COMPLETED",
                        "mfcId",
                        "MFC-T1",
                        "lines",
                        List.of(
                            line(o + "-L1", "E-0000000A", 2, "두부"),
                            line(o + "-L2", "E-0000000B", 1, "우유"))))));
  }

  static Map<String, Object> line(String id, String sku, int qty, String name) {
    Map<String, Object> m = new LinkedHashMap<>();
    m.put("orderLineId", id);
    m.put("sku", sku);
    m.put("originalQty", qty);
    m.put("unfulfilledQty", 0);
    m.put("handedOverQty", qty);
    m.put("cancelledBeforeShipQty", 0);
    m.put("deliveredQty", qty);
    m.put("reshippedQty", 0);
    m.put("productName", name);
    return m;
  }

  /** 참여 정본: 두 줄 예약은 B 재고 0 으로 422, 한 줄(A)은 성공. */
  void participants(String o) {
    Map<String, Object> ok = Map.of("status", "APPLIED", "resultId", "x");
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .willReturn(json(200, ok)));
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/reservations"))
            .atPriority(1)
            .withRequestBody(matchingJsonPath("$.lines[1]"))
            .willReturn(
                json(
                    422,
                    Map.of(
                        "type",
                        "about:blank",
                        "title",
                        "재고 부족",
                        "status",
                        422,
                        "code",
                        "INSUFFICIENT_STOCK",
                        "traceId",
                        "t",
                        "detail",
                        "1개 SKU 의 가용 재고가 부족합니다.",
                        "details",
                        List.of(
                            Map.of(
                                "field",
                                "E-0000000B",
                                "reason",
                                "requestedQty=1;availableQty=0"))))));
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/reservations"))
            .atPriority(5)
            .willReturn(json(201, Map.of("status", "APPLIED", "resultId", "RSV-RS-" + o))));
    parts.stubFor(
        WireMock.get(urlPathEqualTo("/api/v1/internal/reservations/RSV-RS-" + o))
            .willReturn(json(200, Map.of("reservationId", "RSV-RS-" + o, "state", "HELD"))));
    parts.stubFor(
        WireMock.post(
                urlPathEqualTo("/api/v1/internal/reservations/RSV-RS-" + o + "/confirmations"))
            .willReturn(json(200, ok)));
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/work-orders"))
            .willReturn(
                json(
                    201,
                    Map.of(
                        "fulfillmentId",
                        "FUL-RS-" + o,
                        "orderId",
                        o,
                        "workVersion",
                        1,
                        "decision",
                        "ACCEPTED"))));
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds"))
            .withRequestBody(matchingJsonPath("$.orderId", WireMock.equalTo(o)))
            .willReturn(json(201, Map.of("claimId", "CLM-RS-" + o, "state", "IN_PROGRESS"))));
  }

  ReshipmentRow await(String caseId, String state) throws InterruptedException {
    long until = System.currentTimeMillis() + 20_000;
    while (System.currentTimeMillis() < until) {
      var row = sagas.byCase(caseId);
      if (row.isPresent()) {
        if (state.equals(row.get().state())) {
          return row.get();
        }
        sagas.advance(row.get().sagaId());
      }
      Thread.sleep(200);
    }
    throw new AssertionError("사가 상태 " + state + " 안 됨: " + sagas.byCase(caseId));
  }

  @Test
  void resendsWhatIsInStockAndRefundsTheRest() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String deliveryId = "DLV-" + UUID.randomUUID();
    String caseId = "CASE-" + UUID.randomUUID();
    orderOf(deliveryId, o);
    participants(o);
    confirmed(caseId, deliveryId, Instant.now());
    confirmed(caseId, deliveryId, Instant.now()); // 같은 사건 다시 → 사가 하나
    ReshipmentRow s = await(caseId, "COMPLETED");
    assertThat(s.orderId()).isEqualTo(o);
    assertThat(s.claimId()).isEqualTo("CLM-RS-" + o);
    assertThat(s.fulfillmentId()).isEqualTo("FUL-RS-" + o);
    assertThat(s.shipmentId()).startsWith(o + "-RS-");
    assertThat(sagas.byOrder(o)).hasSize(1);

    // 원장 RESHIPMENT — 두 줄 모두(같은 수량을 재발송과 환불로 겹치지 않게, 못 보내는 줄은 이어서 SHORTAGE)
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .withHeader("Idempotency-Key", WireMock.equalTo(s.sagaId() + ":RECORD_RESHIPMENT"))
            .withRequestBody(matchingJsonPath("$.reason", WireMock.equalTo("RESHIPMENT")))
            .withRequestBody(matchingJsonPath("$.changes[1].qty", WireMock.equalTo("1"))));
    // 예약: 두 줄 → 422 → B 빼고 한 줄(키가 다르다)
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/reservations"))
            .withHeader("Idempotency-Key", WireMock.equalTo(s.sagaId() + ":RESERVE_INVENTORY:1"))
            .withRequestBody(matchingJsonPath("$.lines[0].sku", WireMock.equalTo("E-0000000A")))
            .withRequestBody(matchingJsonPath("$.lines[0].qty", WireMock.equalTo("2"))));
    // 확정은 결제 없이, 작업 지시는 재발송
    parts.verify(
        postRequestedFor(
                urlPathEqualTo("/api/v1/internal/reservations/RSV-RS-" + o + "/confirmations"))
            .withRequestBody(matchingJsonPath("$.orderId", WireMock.equalTo(o))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/work-orders"))
            .withRequestBody(matchingJsonPath("$.kind", WireMock.equalTo("RESHIPMENT")))
            .withRequestBody(matchingJsonPath("$.reshipmentRef", WireMock.equalTo(caseId)))
            .withRequestBody(matchingJsonPath("$.reservationId", WireMock.equalTo("RSV-RS-" + o)))
            .withRequestBody(
                matchingJsonPath("$.shipments[0].shipmentId", WireMock.equalTo(s.shipmentId())))
            .withRequestBody(
                matchingJsonPath("$.shipments[0].lines[0].productName", WireMock.equalTo("두부"))));
    parts.verify(
        0,
        postRequestedFor(urlPathEqualTo("/api/v1/internal/work-orders"))
            .withRequestBody(matchingJsonPath("$.shipments[0].lines[1]")));
    // 못 보내는 B 만 SHORTAGE·환불
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .withRequestBody(matchingJsonPath("$.reason", WireMock.equalTo("SHORTAGE")))
            .withRequestBody(
                matchingJsonPath("$.changes[0].orderLineId", WireMock.equalTo(o + "-L2"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds"))
            .withRequestBody(
                matchingJsonPath("$.lines[0].orderLineId", WireMock.equalTo(o + "-L2")))
            .withRequestBody(matchingJsonPath("$.lines[0].qty", WireMock.equalTo("1"))));
  }

  void deliveryFailed(String deliveryId, String o, String type, String reason) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("deliveryId", deliveryId);
    p.put("orderId", o);
    p.put("riderId", "RD-1");
    p.put("deliveryType", type);
    p.put("reason", reason);
    p.put("custody", "RIDER");
    p.put("returnBy", "OTHER_RIDER");
    p.put("failedAt", Instant.now().toString());
    String json =
        EventEnvelopeFixtures.envelope("DeliveryFailed")
            .from("delivery-execution-service")
            .aggregate("Delivery", deliveryId, 7)
            .payload(p)
            .buildJson();
    kafka.send("delivery.delivery.v1", deliveryId, json).join();
  }

  /**
   * 사고·파손 전달 실패(2026-11-18 사용자 "사고나면 재배송해야지", "파손도 재배송") → 새 상품 재발송(고객 비용 0원). 보낼 수량 = 원수량 − 출고 전
   * 취소 − 전달됨(실패는 전달 0). 회수·반납 배송의 실패, 그 밖 사유는 시작하지 않는다.
   */
  @Test
  void incidentFailureReshipsNewGoods() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String deliveryId = "DLV-" + UUID.randomUUID();
    Map<String, Object> l1 = line(o + "-L1", "E-0000000A", 2, "두부");
    l1.put("deliveredQty", 0);
    l1.put("handedOverQty", 2);
    parts.stubFor(
        WireMock.get(urlPathEqualTo("/api/v1/internal/orders/" + o))
            .willReturn(
                json(
                    200,
                    Map.of(
                        "orderId",
                        o,
                        "status",
                        "IN_DELIVERY",
                        "mfcId",
                        "MFC-T1",
                        "lines",
                        List.of(l1)))));
    participants(o);
    deliveryFailed(deliveryId, o, "FORWARD", "RIDER_INCIDENT");
    deliveryFailed(deliveryId, o, "FORWARD", "RIDER_INCIDENT"); // 같은 실패 다시 → 사가 하나
    String ref = "DF-" + deliveryId;
    ReshipmentRow s = await(ref, "COMPLETED");
    assertThat(s.mode()).isEqualTo("RESHIP");
    assertThat(sagas.byOrder(o)).hasSize(1);
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/work-orders"))
            .withRequestBody(matchingJsonPath("$.kind", WireMock.equalTo("RESHIPMENT")))
            .withRequestBody(matchingJsonPath("$.reshipmentRef", WireMock.equalTo(ref)))
            .withRequestBody(
                matchingJsonPath("$.shipments[0].lines[0].qty", WireMock.equalTo("2"))));
    parts.verify(0, postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds")));

    // 파손도 재발송, 반납 배송·고객 사유 실패는 아님
    String damaged = "DLV-" + UUID.randomUUID();
    String back = "DLV-" + UUID.randomUUID();
    String absent = "DLV-" + UUID.randomUUID();
    deliveryFailed(back, o, "RETURN", "DAMAGED");
    deliveryFailed(absent, o, "FORWARD", "CUSTOMER_ABSENT");
    deliveryFailed(damaged, o, "FORWARD", "DAMAGED");
    long until = System.currentTimeMillis() + 20_000;
    while (sagas.byCase("DF-" + damaged).isEmpty() && System.currentTimeMillis() < until) {
      Thread.sleep(200);
    }
    assertThat(sagas.byCase("DF-" + damaged)).isPresent();
    assertThat(sagas.byCase("DF-" + back)).isEmpty();
    assertThat(sagas.byCase("DF-" + absent)).isEmpty();
  }

  @Test
  void caseBeforeSwitchTimeDoesNotStart() throws Exception {
    String caseId = "CASE-" + UUID.randomUUID();
    confirmed(caseId, "DLV-old", Instant.parse("2026-11-15T00:00:00Z"));
    String marker = "CASE-" + UUID.randomUUID();
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    orderOf("DLV-m", o);
    participants(o);
    confirmed(marker, "DLV-m", Instant.now()); // 같은 파티션 순서 표지 — 이것이 생기면 앞 사건은 처리됐다
    await(marker, "COMPLETED");
    assertThat(sagas.byCase(caseId)).isEmpty();
  }

  @Test
  void shortageInReshipmentWorkSkipsWholeOrderCheck() throws Exception {
    // 재발송 작업의 결품(purpose MISDELIVERY_RESHIPMENT) → 주문 원장 조회(전체 취소 판정) 없이 그 품목만
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    Map<String, Object> ok = Map.of("status", "APPLIED", "resultId", "x");
    parts.stubFor(
        WireMock.post(
                urlPathEqualTo(
                    "/api/v1/internal/work-orders/FUL-RS-" + o + "/shortage-resolutions"))
            .willReturn(json(200, ok)));
    parts.stubFor(
        WireMock.post(
                urlPathEqualTo("/api/v1/internal/reservations/RSV-RS-" + o + "/shortfall-releases"))
            .willReturn(json(200, ok)));
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .willReturn(json(200, ok)));
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds"))
            .willReturn(json(201, Map.of("claimId", "CLM-S-" + o))));
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("orderId", o);
    p.put("fulfillmentId", "FUL-RS-" + o);
    p.put("orderLineId", o + "-L1");
    p.put("sku", "E-0000000A");
    p.put("shortQty", 2);
    p.put("reason", "SHORT");
    p.put("mfcId", "MFC-T1");
    p.put("reservationId", "RSV-RS-" + o);
    p.put("purpose", "MISDELIVERY_RESHIPMENT");
    p.put("caseId", "CASE-X");
    p.put("reportedAt", Instant.now().toString());
    kafka
        .send(
            "mfc.fulfillment.v1",
            o,
            EventEnvelopeFixtures.envelope("LineShortageReported")
                .from("mfc-fulfillment-service")
                .aggregate("Fulfillment", o, 7)
                .payload(p)
                .buildJson())
        .join();
    long until = System.currentTimeMillis() + 20_000;
    String state = null;
    while (System.currentTimeMillis() < until) {
      var rows = shortages.byOrder(o);
      if (!rows.isEmpty()) {
        state = rows.get(0).state();
        if ("COMPLETED".equals(state)) {
          break;
        }
        shortages.advance(rows.get(0).sagaId());
      }
      Thread.sleep(200);
    }
    assertThat(state).isEqualTo("COMPLETED");
    parts.verify(0, WireMock.getRequestedFor(urlPathEqualTo("/api/v1/internal/orders/" + o)));
    parts.verify(
        0, postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/system-cancellations")));
  }

  // ---------- 교환 재발송(2026-12-11, ADR-0087 결정 2·5) ----------

  void exchangeApproved(String claimId, String o) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("claimId", claimId);
    p.put("orderId", o);
    p.put("accountId", "ACC-1");
    p.put(
        "lines",
        List.of(
            Map.of("orderLineId", o + "-L1", "sku", "E-0000000A", "qty", 2),
            Map.of("orderLineId", o + "-L2", "sku", "E-0000000B", "qty", 1)));
    p.put("newShipmentRef", "EX-" + claimId);
    p.put("approvedAt", Instant.now().toString());
    p.put("pickupNote", "문 앞 상자에 두었어요");
    p.put("redeliveryNote", "벨 누르지 마세요");
    String json =
        EventEnvelopeFixtures.envelope("ExchangeReshipmentApproved")
            .from("claim-service")
            .aggregate("Claim", claimId, 3)
            .payload(p)
            .buildJson();
    kafka.send("order.claim.v1", o, json).join();
  }

  /** 주문 원장(전달 완료) + 주문 때 고른 품절 처리, claim 교환 결과 받기. */
  void exchangeParticipants(String o, String claimId, String preference) {
    Map<String, Object> order = new LinkedHashMap<>();
    order.put("orderId", o);
    order.put("status", "COMPLETED");
    order.put("mfcId", "MFC-T1");
    order.put("outOfStockPreference", preference);
    order.put(
        "lines",
        List.of(line(o + "-L1", "E-0000000A", 2, "두부"), line(o + "-L2", "E-0000000B", 1, "우유")));
    parts.stubFor(
        WireMock.get(urlPathEqualTo("/api/v1/internal/orders/" + o)).willReturn(json(200, order)));
    participants(o);
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/claims/" + claimId + "/exchange-results"))
            .willReturn(json(200, Map.of("claimId", claimId, "type", "EXCHANGE"))));
  }

  /**
   * 교환 승인 → 같은 SKU·수량 재발송(배송 조회 없음). 품절 처리 CANCEL_OOS_ONLY — 재고 없는 B 만 교환 취소·환불, A 는 재발송 작업. 끝에
   * claim 에 PARTIALLY_CANCELLED. 같은 교환 사건 다시 → 사가 하나.
   */
  @Test
  void exchangeShipsInStockLinesAndCancelsOnlyShortOnes() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String claimId = "CLM-" + UUID.randomUUID();
    exchangeParticipants(o, claimId, "CANCEL_OOS_ONLY");
    exchangeApproved(claimId, o);
    exchangeApproved(claimId, o);
    ReshipmentRow s = await("EX-" + claimId, "COMPLETED");
    assertThat(s.source()).isEqualTo("EXCHANGE");
    assertThat(s.mode()).isEqualTo("RESHIP");
    assertThat(s.exchangeClaimId()).isEqualTo(claimId);
    assertThat(s.deliveryId()).isNull();
    assertThat(s.outOfStockPreference()).isEqualTo("CANCEL_OOS_ONLY");
    assertThat(s.exchangeOutcome()).isEqualTo("PARTIALLY_CANCELLED");
    assertThat(s.pickupNote()).isEqualTo("문 앞 상자에 두었어요");
    assertThat(s.redeliveryNote()).isEqualTo("벨 누르지 마세요");
    assertThat(s.claimId()).isEqualTo("CLM-RS-" + o);
    assertThat(sagas.byOrder(o)).hasSize(1);

    parts.verify(
        0, WireMock.getRequestedFor(WireMock.urlPathMatching("/api/v1/internal/deliveries/.*")));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .withRequestBody(matchingJsonPath("$.reason", WireMock.equalTo("RESHIPMENT")))
            .withRequestBody(matchingJsonPath("$.sourceRef", WireMock.equalTo("EX-" + claimId))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/work-orders"))
            .withRequestBody(matchingJsonPath("$.kind", WireMock.equalTo("RESHIPMENT")))
            .withRequestBody(matchingJsonPath("$.reshipmentRef", WireMock.equalTo("EX-" + claimId)))
            .withRequestBody(
                matchingJsonPath("$.shipments[0].lines[0].productName", WireMock.equalTo("두부"))));
    parts.verify(
        0,
        postRequestedFor(urlPathEqualTo("/api/v1/internal/work-orders"))
            .withRequestBody(matchingJsonPath("$.shipments[0].lines[1]")));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds"))
            .withRequestBody(
                matchingJsonPath("$.lines[0].orderLineId", WireMock.equalTo(o + "-L2")))
            .withRequestBody(WireMock.notContaining("refundOrderFees")));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/" + claimId + "/exchange-results"))
            .withHeader("Idempotency-Key", WireMock.equalTo(s.sagaId() + ":REPORT_EXCHANGE_RESULT"))
            .withRequestBody(matchingJsonPath("$.sagaId", WireMock.equalTo(s.sagaId())))
            .withRequestBody(matchingJsonPath("$.outcome", WireMock.equalTo("PARTIALLY_CANCELLED")))
            .withRequestBody(matchingJsonPath("$.shipmentRef", WireMock.equalTo(s.shipmentId())))
            .withRequestBody(
                matchingJsonPath("$.cancelledLines[0].orderLineId", WireMock.equalTo(o + "-L2")))
            .withRequestBody(matchingJsonPath("$.cancelledLines[0].qty", WireMock.equalTo("1"))));
  }

  /**
   * 품절 처리 CANCEL_ALL — 하나라도 재고가 없으면 이번 교환 전체 취소: 작업 지시·예약 확정 없이 전 품목 SHORTAGE·환불, claim 에
   * CANCELLED(출고 번호 없음).
   */
  @Test
  void exchangeWithCancelAllCancelsWholeExchangeWhenAnyLineIsShort() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String claimId = "CLM-" + UUID.randomUUID();
    exchangeParticipants(o, claimId, "CANCEL_ALL");
    exchangeApproved(claimId, o);
    ReshipmentRow s = await("EX-" + claimId, "COMPLETED");
    assertThat(s.outOfStockPreference()).isEqualTo("CANCEL_ALL");
    assertThat(s.exchangeOutcome()).isEqualTo("CANCELLED");
    assertThat(s.reservationId()).isNull();

    parts.verify(0, postRequestedFor(urlPathEqualTo("/api/v1/internal/work-orders")));
    parts.verify(
        0,
        postRequestedFor(urlPathEqualTo("/api/v1/internal/reservations"))
            .withHeader("Idempotency-Key", WireMock.equalTo(s.sagaId() + ":RESERVE_INVENTORY:1")));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .withRequestBody(matchingJsonPath("$.reason", WireMock.equalTo("SHORTAGE")))
            .withRequestBody(
                matchingJsonPath("$.changes[1].orderLineId", WireMock.equalTo(o + "-L2"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds"))
            .withRequestBody(matchingJsonPath("$.lines[0].qty", WireMock.equalTo("2")))
            .withRequestBody(matchingJsonPath("$.lines[1].qty", WireMock.equalTo("1"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/" + claimId + "/exchange-results"))
            .withRequestBody(matchingJsonPath("$.outcome", WireMock.equalTo("CANCELLED")))
            .withRequestBody(WireMock.notContaining("shipmentRef"))
            .withRequestBody(
                matchingJsonPath("$.cancelledLines[1].orderLineId", WireMock.equalTo(o + "-L2"))));
  }

  // ---------- 교환 재발송 피킹 중 품절(2026-12-11, claim 0.18.0 stage PICKING_SHORTAGE) ----------

  /** 재발송 작업의 품절 처리에 쓰는 정본: 작업 조회(PICK 에 집은 양), 결품 해결, 이행부족 해제. */
  void pickParticipants(String o, int pickedQty) {
    Map<String, Object> ok = Map.of("status", "APPLIED", "resultId", "x");
    parts.stubFor(
        WireMock.get(urlPathEqualTo("/api/v1/internal/work-orders/FUL-RS-" + o))
            .willReturn(
                json(
                    200,
                    Map.of(
                        "fulfillmentId",
                        "FUL-RS-" + o,
                        "orderId",
                        o,
                        "acceptance",
                        "ACCEPTED",
                        "tasks",
                        List.of(
                            Map.of(
                                "taskId",
                                "T-PICK",
                                "taskType",
                                "PICK",
                                "state",
                                "BLOCKED",
                                "completedQty",
                                pickedQty),
                            Map.of(
                                "taskId",
                                "T-PACK",
                                "taskType",
                                "PACK",
                                "state",
                                "WAITING",
                                "completedQty",
                                0))))));
    parts.stubFor(
        WireMock.post(
                urlPathEqualTo(
                    "/api/v1/internal/work-orders/FUL-RS-" + o + "/shortage-resolutions"))
            .willReturn(json(200, ok)));
    parts.stubFor(
        WireMock.post(
                urlPathEqualTo("/api/v1/internal/reservations/RSV-RS-" + o + "/shortfall-releases"))
            .willReturn(json(200, ok)));
  }

  void pickShortage(String o, String caseId, String lineId, String sku, int qty) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("orderId", o);
    p.put("fulfillmentId", "FUL-RS-" + o);
    p.put("orderLineId", lineId);
    p.put("sku", sku);
    p.put("shortQty", qty);
    p.put("reason", "SHORT");
    p.put("alreadyHandedOverQty", 0);
    p.put("mfcId", "MFC-T1");
    p.put("reservationId", "RSV-RS-" + o);
    p.put("purpose", "MISDELIVERY_RESHIPMENT");
    p.put("caseId", caseId);
    p.put("reportedAt", Instant.now().toString());
    kafka
        .send(
            "mfc.fulfillment.v1",
            o,
            EventEnvelopeFixtures.envelope("LineShortageReported")
                .from("mfc-fulfillment-service")
                .aggregate("Fulfillment", o, 9)
                .payload(p)
                .buildJson())
        .join();
  }

  void packed(String o, String caseId, String shipmentId) {
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("orderId", o);
    p.put("fulfillmentId", "FUL-RS-" + o);
    p.put("shipmentId", shipmentId);
    p.put("mfcId", "MFC-T1");
    p.put("packages", List.of());
    p.put("finishedAt", Instant.now().toString());
    p.put("purpose", "MISDELIVERY_RESHIPMENT");
    p.put("caseId", caseId);
    kafka
        .send(
            "mfc.fulfillment.v1",
            shipmentId,
            EventEnvelopeFixtures.envelope("PackingFinished")
                .from("mfc-fulfillment-service")
                .aggregate("Shipment", shipmentId, 3)
                .payload(p)
                .buildJson())
        .join();
  }

  /** 피킹 중 품절 묶음이 처리되고(취소 누계가 생기고) 사가가 다시 끝날 때까지. */
  ReshipmentRow awaitPick(String caseId, boolean reported) throws InterruptedException {
    long until = System.currentTimeMillis() + 20_000;
    while (System.currentTimeMillis() < until) {
      var row = sagas.byCase(caseId).orElseThrow();
      boolean cancelled = !"[]".equals(row.pickCancelledJson().replace(" ", ""));
      if ("COMPLETED".equals(row.state()) && cancelled && (row.pickOutcome() != null) == reported) {
        return row;
      }
      sagas.advance(row.sagaId());
      Thread.sleep(200);
    }
    throw new AssertionError("피킹 중 품절 처리 안 됨: " + sagas.byCase(caseId));
  }

  /**
   * 사용자 2026-12-11 "피킹 중 품절 시 전체 취소 고르면 전체 취소되게 해": CANCEL_ALL 교환을 다 보내려고 작업 지시까지 했는데(claim 에
   * WORK_REQUESTED·SHIPPED) 피킹 중 B 가 품절 — 아직 집은 것이 없으므로 남은 줄 전부 작업에서 빼고·예약 해제·SHORTAGE·환불, claim 에
   * PICKING_SHORTAGE·CANCELLED(전 줄). 일반 결품 사가는 만들지 않는다.
   */
  @Test
  void exchangeCancelAllPickingShortageCancelsWholeExchange() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String claimId = "CLM-" + UUID.randomUUID();
    String caseId = "EX-" + claimId;
    exchangeParticipants(o, claimId, "CANCEL_ALL");
    // 두 줄 모두 재고 있음
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/reservations"))
            .atPriority(0)
            .willReturn(json(201, Map.of("status", "APPLIED", "resultId", "RSV-RS-" + o))));
    pickParticipants(o, 0);
    exchangeApproved(claimId, o);
    ReshipmentRow s = await(caseId, "COMPLETED");
    assertThat(s.exchangeOutcome()).isEqualTo("SHIPPED");
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/" + claimId + "/exchange-results"))
            .withHeader("Idempotency-Key", WireMock.equalTo(s.sagaId() + ":REPORT_EXCHANGE_RESULT"))
            .withRequestBody(matchingJsonPath("$.stage", WireMock.equalTo("WORK_REQUESTED")))
            .withRequestBody(matchingJsonPath("$.outcome", WireMock.equalTo("SHIPPED"))));

    pickShortage(o, caseId, o + "-L2", "E-0000000B", 1);
    pickShortage(o, caseId, o + "-L2", "E-0000000B", 1); // 다른 사건 ID — 남은 양을 넘지 않는다
    s = awaitPick(caseId, true);
    assertThat(s.pickOutcome()).isEqualTo("CANCELLED");
    assertThat(shortages.byOrder(o)).isEmpty();

    String resolve = "/api/v1/internal/work-orders/FUL-RS-" + o + "/shortage-resolutions";
    parts.verify(
        postRequestedFor(urlPathEqualTo(resolve))
            .withRequestBody(matchingJsonPath("$.orderLineId", WireMock.equalTo(o + "-L1")))
            .withRequestBody(matchingJsonPath("$.qty", WireMock.equalTo("2"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo(resolve))
            .withRequestBody(matchingJsonPath("$.orderLineId", WireMock.equalTo(o + "-L2")))
            .withRequestBody(matchingJsonPath("$.qty", WireMock.equalTo("1"))));
    String release = "/api/v1/internal/reservations/RSV-RS-" + o + "/shortfall-releases";
    parts.verify(
        postRequestedFor(urlPathEqualTo(release))
            .withRequestBody(matchingJsonPath("$.orderLineId", WireMock.equalTo(o + "-L1")))
            .withRequestBody(
                matchingJsonPath("$.reason", WireMock.equalTo("PARTIAL_CLOSE_CANCELLED"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo(release))
            .withRequestBody(matchingJsonPath("$.orderLineId", WireMock.equalTo(o + "-L2")))
            .withRequestBody(
                matchingJsonPath("$.reason", WireMock.equalTo("OUT_OF_STOCK_CANCELLED"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .withHeader("Idempotency-Key", WireMock.equalTo(s.sagaId() + ":PICK_APPLY_SHORTAGE:1"))
            .withRequestBody(matchingJsonPath("$.reason", WireMock.equalTo("SHORTAGE")))
            .withRequestBody(matchingJsonPath("$.changes[1].qty", WireMock.equalTo("1"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds"))
            .withHeader("Idempotency-Key", WireMock.equalTo(s.sagaId() + ":PICK_REFUND:1"))
            .withRequestBody(matchingJsonPath("$.lines[0].qty", WireMock.equalTo("2")))
            .withRequestBody(matchingJsonPath("$.lines[1].qty", WireMock.equalTo("1"))));
    parts.verify(
        1,
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/" + claimId + "/exchange-results"))
            .withHeader(
                "Idempotency-Key",
                WireMock.equalTo(s.sagaId() + ":REPORT_EXCHANGE_RESULT:PICKING_SHORTAGE")));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/" + claimId + "/exchange-results"))
            .withHeader(
                "Idempotency-Key",
                WireMock.equalTo(s.sagaId() + ":REPORT_EXCHANGE_RESULT:PICKING_SHORTAGE"))
            .withRequestBody(matchingJsonPath("$.stage", WireMock.equalTo("PICKING_SHORTAGE")))
            .withRequestBody(matchingJsonPath("$.outcome", WireMock.equalTo("CANCELLED")))
            .withRequestBody(WireMock.notContaining("shipmentRef"))
            .withRequestBody(
                matchingJsonPath("$.cancelledLines[0].orderLineId", WireMock.equalTo(o + "-L1")))
            .withRequestBody(matchingJsonPath("$.cancelledLines[0].qty", WireMock.equalTo("2")))
            .withRequestBody(
                matchingJsonPath("$.cancelledLines[1].orderLineId", WireMock.equalTo(o + "-L2"))));
  }

  /** 재발송 작업 지시 단위 중지(mfc-fulfillment 0.37.0) 응답 — 출고 판정 하나. */
  void workOrderStop(String o, String verdict) {
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/work-orders/FUL-RS-" + o + "/stop-requests"))
            .willReturn(
                json(
                    200,
                    Map.of(
                        "stopRequestId",
                        "x",
                        "fulfillmentId",
                        "FUL-RS-" + o,
                        "orderId",
                        o,
                        "state",
                        "RESOLVED",
                        "notStartedLines",
                        List.of(),
                        "packages",
                        List.of(
                            Map.of(
                                "packageId",
                                "PKG-RS-" + o,
                                "shipmentId",
                                o + "-RS1",
                                "verdict",
                                verdict,
                                "stoppedLines",
                                List.of()))))));
  }

  /**
   * 사용자 2026-12-11 "피킹 중 품절 시 전체 취소 고르면 전체 취소되게 해" — 이미 집은 양이 있어도(요청 F-14): CANCEL_ALL 교환의 피킹 중
   * 품절이면 재발송 작업 지시 전체 중지(fulfillment 가 집은 상품 복귀·예약 전부 해제) → 작업 행 빼기·예약 해제 없이 전 줄 SHORTAGE·환불, claim
   * 에 PICKING_SHORTAGE·CANCELLED.
   */
  @Test
  void exchangeCancelAllPickingShortageAfterPickStopsWholeWorkOrder() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String claimId = "CLM-" + UUID.randomUUID();
    String caseId = "EX-" + claimId;
    exchangeParticipants(o, claimId, "CANCEL_ALL");
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/reservations"))
            .atPriority(0)
            .willReturn(json(201, Map.of("status", "APPLIED", "resultId", "RSV-RS-" + o))));
    pickParticipants(o, 1); // L1 하나를 이미 집음
    workOrderStop(o, "STOPPED");
    exchangeApproved(claimId, o);
    ReshipmentRow s = await(caseId, "COMPLETED");
    assertThat(s.exchangeOutcome()).isEqualTo("SHIPPED");

    pickShortage(o, caseId, o + "-L2", "E-0000000B", 1);
    s = awaitPick(caseId, true);
    assertThat(s.pickOutcome()).isEqualTo("CANCELLED");
    assertThat(shortages.byOrder(o)).isEmpty();

    String stop = "/api/v1/internal/work-orders/FUL-RS-" + o + "/stop-requests";
    String stopId = s.sagaId() + ":PICK_STOP_WORK:1";
    parts.verify(
        postRequestedFor(urlPathEqualTo(stop))
            .withHeader("Idempotency-Key", WireMock.equalTo(stopId))
            .withRequestBody(matchingJsonPath("$.stopRequestId", WireMock.equalTo(stopId)))
            .withRequestBody(matchingJsonPath("$.orderId", WireMock.equalTo(o)))
            .withRequestBody(matchingJsonPath("$.scope", WireMock.equalTo("FULL"))));
    // 집은 상품 복귀·예약 해제는 fulfillment 몫 — 작업 행 빼기·이행부족 해제는 부르지 않는다
    parts.verify(
        0,
        postRequestedFor(
            urlPathEqualTo("/api/v1/internal/work-orders/FUL-RS-" + o + "/shortage-resolutions")));
    parts.verify(
        0,
        postRequestedFor(
            urlPathEqualTo("/api/v1/internal/reservations/RSV-RS-" + o + "/shortfall-releases")));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .withHeader("Idempotency-Key", WireMock.equalTo(s.sagaId() + ":PICK_APPLY_SHORTAGE:1"))
            .withRequestBody(matchingJsonPath("$.reason", WireMock.equalTo("SHORTAGE")))
            .withRequestBody(matchingJsonPath("$.changes[0].qty", WireMock.equalTo("2")))
            .withRequestBody(matchingJsonPath("$.changes[1].qty", WireMock.equalTo("1"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds"))
            .withHeader("Idempotency-Key", WireMock.equalTo(s.sagaId() + ":PICK_REFUND:1"))
            .withRequestBody(matchingJsonPath("$.lines[0].qty", WireMock.equalTo("2")))
            .withRequestBody(matchingJsonPath("$.lines[1].qty", WireMock.equalTo("1"))));
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/" + claimId + "/exchange-results"))
            .withHeader(
                "Idempotency-Key",
                WireMock.equalTo(s.sagaId() + ":REPORT_EXCHANGE_RESULT:PICKING_SHORTAGE"))
            .withRequestBody(matchingJsonPath("$.stage", WireMock.equalTo("PICKING_SHORTAGE")))
            .withRequestBody(matchingJsonPath("$.outcome", WireMock.equalTo("CANCELLED")))
            .withRequestBody(
                matchingJsonPath("$.cancelledLines[0].orderLineId", WireMock.equalTo(o + "-L1")))
            .withRequestBody(matchingJsonPath("$.cancelledLines[0].qty", WireMock.equalTo("2"))));
  }

  /** 재발송 포장이 이미 라이더에게 인계됐으면 작업 지시 중지가 거절된다(HANDED_OVER) — 상신, 취소·환불하지 않는다. */
  @Test
  void exchangeCancelAllPickingShortageEscalatesWhenAlreadyHandedOver() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String claimId = "CLM-" + UUID.randomUUID();
    String caseId = "EX-" + claimId;
    exchangeParticipants(o, claimId, "CANCEL_ALL");
    parts.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/reservations"))
            .atPriority(0)
            .willReturn(json(201, Map.of("status", "APPLIED", "resultId", "RSV-RS-" + o))));
    pickParticipants(o, 2);
    workOrderStop(o, "HANDED_OVER");
    exchangeApproved(claimId, o);
    ReshipmentRow s = await(caseId, "COMPLETED");

    pickShortage(o, caseId, o + "-L2", "E-0000000B", 1);
    s = await(caseId, "ESCALATED");
    assertThat(s.lastErrorStep()).isEqualTo("PICK_STOP_WORK");
    assertThat(s.lastErrorCode()).isEqualTo("HANDED_OVER");
    assertThat(s.lastErrorMessage()).contains("인계");
    parts.verify(
        0,
        postRequestedFor(urlPathEqualTo("/api/v1/internal/orders/" + o + "/line-quantity-changes"))
            .withRequestBody(matchingJsonPath("$.reason", WireMock.equalTo("SHORTAGE"))));
    parts.verify(0, postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/shortage-refunds")));
  }

  /**
   * CANCEL_OOS_ONLY 교환의 피킹 중 품절: 그 품목만 취소·환불하고, 더 품절이 나올 수 있으니 포장이 끝날 때(PackingFinished) claim 에 한
   * 번 PICKING_SHORTAGE·PARTIALLY_CANCELLED(그동안 취소한 줄 전부).
   */
  @Test
  void exchangeOosOnlyPickingShortageIsReportedOnceAfterPacking() throws Exception {
    String o = "ORD-" + UUID.randomUUID().toString().substring(0, 8);
    String claimId = "CLM-" + UUID.randomUUID();
    String caseId = "EX-" + claimId;
    exchangeParticipants(o, claimId, "CANCEL_OOS_ONLY"); // B 재고 없음 → A 2개만 재발송
    pickParticipants(o, 1);
    exchangeApproved(claimId, o);
    ReshipmentRow s = await(caseId, "COMPLETED");
    assertThat(s.exchangeOutcome()).isEqualTo("PARTIALLY_CANCELLED");

    pickShortage(o, caseId, o + "-L1", "E-0000000A", 1);
    s = awaitPick(caseId, false);
    assertThat(shortages.byOrder(o)).isEmpty();
    parts.verify(
        0, WireMock.getRequestedFor(urlPathEqualTo("/api/v1/internal/work-orders/FUL-RS-" + o)));
    parts.verify(
        postRequestedFor(
                urlPathEqualTo(
                    "/api/v1/internal/work-orders/FUL-RS-" + o + "/shortage-resolutions"))
            .withRequestBody(matchingJsonPath("$.qty", WireMock.equalTo("1"))));
    parts.verify(
        0,
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/" + claimId + "/exchange-results"))
            .withRequestBody(matchingJsonPath("$.stage", WireMock.equalTo("PICKING_SHORTAGE"))));

    packed(o, caseId, s.shipmentId());
    s = awaitPick(caseId, true);
    assertThat(s.pickOutcome()).isEqualTo("PARTIALLY_CANCELLED");
    parts.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/claims/" + claimId + "/exchange-results"))
            .withHeader(
                "Idempotency-Key",
                WireMock.equalTo(s.sagaId() + ":REPORT_EXCHANGE_RESULT:PICKING_SHORTAGE"))
            .withRequestBody(matchingJsonPath("$.stage", WireMock.equalTo("PICKING_SHORTAGE")))
            .withRequestBody(matchingJsonPath("$.outcome", WireMock.equalTo("PARTIALLY_CANCELLED")))
            .withRequestBody(matchingJsonPath("$.shipmentRef", WireMock.equalTo(s.shipmentId())))
            .withRequestBody(
                matchingJsonPath("$.cancelledLines[0].orderLineId", WireMock.equalTo(o + "-L1")))
            .withRequestBody(matchingJsonPath("$.cancelledLines[0].qty", WireMock.equalTo("1"))));
  }
}
