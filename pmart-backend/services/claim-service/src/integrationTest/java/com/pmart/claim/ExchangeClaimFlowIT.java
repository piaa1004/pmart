package com.pmart.claim;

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
import com.pmart.common.test.TestJwt;
import com.pmart.common.test.TestJwtConfiguration;
import java.sql.Timestamp;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.function.BooleanSupplier;
import java.util.function.Predicate;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.context.annotation.Import;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.web.client.RestClient;
import org.wiremock.spring.ConfigureWireMock;
import org.wiremock.spring.EnableWireMock;
import org.wiremock.spring.InjectWireMock;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

/**
 * 교환(ADR-0087, 계약 0.17.0 — 2026-12-11): 자격 조회 → 고객 앱 접수(상온이면 바로 재발송 사건, 냉장이면 상담원 승인 대기) → 상담원 승인 →
 * ExchangeReshipmentApproved. 고객 사유는 교환비 9,000원(EXF-) 결제 뒤 진행, 재고 없음 취소면 낸 교환비를 돌려준다.
 * order·payment· product·auth 는 한 WireMock. 사진 저장소(S3)는 시험에서 꺼져 있어 증빙 사진 행은 DB 에 바로 넣는다.
 */
@SpringBootTest(
    webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT,
    properties = {
      "spring.main.banner-mode=off",
      "spring.security.oauth2.resourceserver.jwt.jwk-set-uri=http://localhost:1/jwks",
      "pmart.messaging.outbox.delete-after-insert=false",
      "pmart.security.service-token.client-secret=it-secret",
      "pmart.security.service-token.token-uri=${deps.url}/api/v1/internal/service-tokens",
      "pmart.claim.order-base-url=${deps.url}",
      "pmart.claim.payment-base-url=${deps.url}",
      "pmart.claim.product-base-url=${deps.url}",
      "pmart.claim.refund-sweep-interval=PT1H",
      "pmart.claim.return-deadline-sweep-interval=PT1H",
      "pmart.test.context=exchange-flow"
    })
@Import(TestJwtConfiguration.class)
@EnableWireMock(@ConfigureWireMock(name = "deps", baseUrlProperties = "deps.url"))
class ExchangeClaimFlowIT extends PostgresKafkaContainerSupport {

  static final String AMBIENT_SKU = "E-00000001";
  static final String CHILLED_SKU = "E-00000002";

  @LocalServerPort int port;
  @Autowired ObjectMapper mapper;
  @Autowired JdbcTemplate jdbc;
  @Autowired KafkaTemplate<String, String> kafka;

  @InjectWireMock("deps")
  WireMockServer deps;

  RestClient http;

  record Res(int status, JsonNode body) {}

  final String cs = TestJwt.operator("STAFF-CS-1", List.of("CS_AGENT"), List.of());
  final String orchestration = TestJwt.service("order-orchestration-service");

  @BeforeEach
  void setUp() {
    http =
        RestClient.builder()
            .baseUrl("http://localhost:" + port + "/api/v1")
            .defaultStatusHandler(HttpStatusCode::isError, (q, r) -> {})
            .build();
    deps.resetAll();
    deps.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/service-tokens"))
            .willReturn(
                json(
                    201,
                    Map.of(
                        "access_token",
                        TestJwt.service("claim-service"),
                        "token_type",
                        "Bearer",
                        "expires_in",
                        300))));
    // product 정본: 두부(상온 — 시험용), 우유(냉장)
    deps.stubFor(
        WireMock.get(urlPathEqualTo("/api/v1/internal/skus"))
            .willReturn(
                json(
                    200,
                    Map.of(
                        "items",
                        List.of(
                            Map.of(
                                "sku", AMBIENT_SKU, "logistics", Map.of("storageType", "AMBIENT")),
                            Map.of(
                                "sku", CHILLED_SKU, "logistics", Map.of("storageType", "CHILLED"))),
                        "missing",
                        List.of(),
                        "asOf",
                        "2026-12-11T00:00:00Z"))));
  }

  ResponseDefinitionBuilder json(int status, Object body) {
    return aResponse()
        .withStatus(status)
        .withHeader("Content-Type", "application/json")
        .withBody(mapper.writeValueAsString(body));
  }

  /** order 원장: 한 줄 1,900원 × 3개, 모두 전달 완료. */
  void order(String orderId, String accountId, String sku) {
    Map<String, Object> o = new LinkedHashMap<>();
    o.put("orderId", orderId);
    o.put("accountId", accountId);
    o.put("status", "COMPLETED");
    o.put("version", 3);
    o.put("mfcId", "MFC-1");
    o.put("paymentAttemptId", "PAY-" + orderId);
    o.put("approvedAmount", 5_800);
    o.put("itemAmount", 5_700);
    o.put("deliveryTip", 0);
    o.put("bagFee", 100);
    o.put("totalAmount", 5_800);
    o.put("confirmedAt", "2026-12-10T01:00:00Z");
    Map<String, Object> line = new LinkedHashMap<>();
    line.put("orderLineId", orderId + "-L1");
    line.put("sku", sku);
    line.put("quantity", 3);
    line.put("unitPrice", 1_900);
    line.put("lineAmount", 5_700);
    line.put("discountShare", 0);
    line.put("originalQty", 3);
    line.put("unfulfilledQty", 0);
    line.put("handedOverQty", 3);
    line.put("deliveredQty", 3);
    line.put("cancelledBeforeShipQty", 0);
    line.put("productName", "국산콩 두부");
    o.put("lines", List.of(line));
    deps.stubFor(
        WireMock.get(urlPathEqualTo("/api/v1/internal/orders/" + orderId))
            .willReturn(json(200, o)));
  }

  Res call(String method, String token, String path, Map<String, Object> body, String key) {
    var spec =
        "POST".equals(method)
            ? http.post().uri(path).contentType(MediaType.APPLICATION_JSON).body(body)
            : http.get().uri(path);
    var e =
        spec.headers(
                h -> {
                  h.setBearerAuth(token);
                  h.set("Idempotency-Key", key);
                  h.set("X-Source-System", "customer-app");
                })
            .retrieve()
            .toEntity(String.class);
    return new Res(
        e.getStatusCode().value(), mapper.readTree(e.getBody() == null ? "{}" : e.getBody()));
  }

  Res post(String token, String path, Map<String, Object> body) {
    return call("POST", token, path, body, UUID.randomUUID().toString());
  }

  Res get(String token, String path) {
    return call("GET", token, path, Map.of(), "-");
  }

  static Map<String, Object> exchangeBody(String orderId, int qty, String reason) {
    Map<String, Object> b = new LinkedHashMap<>();
    b.put("orderId", orderId);
    b.put("type", "EXCHANGE");
    b.put("reason", reason);
    b.put("channel", "CUSTOMER_APP");
    b.put("lines", List.of(Map.of("orderLineId", orderId + "-L1", "qty", qty)));
    b.put("pickupNote", "문 앞에 둘게요");
    return b;
  }

  /** 증빙 사진(시험은 저장소가 꺼져 있어 행만). */
  String photo(String owner) {
    String id = "CEP-" + UUID.randomUUID();
    jdbc.update(
        "INSERT INTO claim_evidence_photo (photo_id, owner_id, object_key, content_type,"
            + " size_bytes, sha256, uploaded_at) VALUES (?, ?, ?, 'image/jpeg', 10, ?, ?)",
        id,
        owner,
        "claim-evidence/" + owner + "/" + id,
        "0".repeat(64),
        Timestamp.from(Instant.now()));
    return id;
  }

  void send(String topic, String type, String aggregateType, String id, Map<String, Object> p) {
    String json =
        EventEnvelopeFixtures.envelope(type)
            .from("it")
            .aggregate(aggregateType, id, 2)
            .payload(p)
            .buildJson();
    kafka.send(topic, id, json).join();
  }

  Res await(String token, String path, Predicate<JsonNode> done) throws InterruptedException {
    Res r = get(token, path);
    for (int i = 0; i < 150 && !done.test(r.body()); i++) {
      Thread.sleep(100);
      r = get(token, path);
    }
    return r;
  }

  static void until(BooleanSupplier done) throws InterruptedException {
    for (int i = 0; i < 150 && !done.getAsBoolean(); i++) {
      Thread.sleep(100);
    }
  }

  int outbox(String type, String aggregateId) {
    return jdbc.queryForObject(
        "SELECT COUNT(*) FROM outbox_event WHERE type = ? AND aggregateid = ?",
        Integer.class,
        type,
        aggregateId);
  }

  List<JsonNode> outboxPayloads(String type, String aggregateId) {
    List<JsonNode> out = new ArrayList<>();
    for (String raw :
        jdbc.queryForList(
            "SELECT payload::text FROM outbox_event WHERE type = ? AND aggregateid = ?"
                + " ORDER BY created_at",
            String.class,
            type,
            aggregateId)) {
      out.add(mapper.readTree(raw).path("payload"));
    }
    return out;
  }

  @Test
  void eligibilityShowsRequestableQtyAndStorage() {
    String orderId = "ORD-EXE-" + UUID.randomUUID();
    String account = "CU-EXE-" + UUID.randomUUID();
    order(orderId, account, CHILLED_SKU);
    Res e = get(TestJwt.customer(account), "/claims/exchange-eligibility?orderId=" + orderId);
    assertThat(e.status()).isEqualTo(200);
    assertThat(e.body().path("exchangeAllowed").asBoolean()).isTrue();
    assertThat(e.body().path("changeOfMindFee").asInt()).isEqualTo(9_000);
    JsonNode line = e.body().path("lines").path(0);
    assertThat(line.path("requestableQty").asInt()).isEqualTo(3);
    assertThat(line.path("storageType").asString()).isEqualTo("CHILLED");
    assertThat(line.path("approvalRequired").asBoolean()).isTrue();
    // 남의 주문 404
    assertThat(
            get(TestJwt.customer("CU-OTHER"), "/claims/exchange-eligibility?orderId=" + orderId)
                .status())
        .isEqualTo(404);
  }

  @Test
  void ambientDefectExchangeShipsRightAway() throws InterruptedException {
    String orderId = "ORD-EXA-" + UUID.randomUUID();
    String account = "CU-EXA-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    order(orderId, account, AMBIENT_SKU);

    // 회사 잘못 사유는 상세 이유·사진 필수
    Res noPhoto = post(customer, "/claims", exchangeBody(orderId, 1, "DEFECT"));
    assertThat(noPhoto.status()).isEqualTo(422);
    assertThat(noPhoto.body().path("code").asString()).isEqualTo("EVIDENCE_REQUIRED");
    // MISSING_ITEM 은 교환 사유가 아니다
    assertThat(post(customer, "/claims", exchangeBody(orderId, 1, "MISSING_ITEM")).status())
        .isEqualTo(400);
    // 남의 사진 422
    Map<String, Object> others = exchangeBody(orderId, 1, "DEFECT");
    others.put("reasonDetail", "포장이 터져 왔어요");
    others.put("evidenceRefs", List.of(photo("CU-SOMEONE")));
    assertThat(post(customer, "/claims", others).body().path("code").asString())
        .isEqualTo("PHOTO_NOT_FOUND");

    String photoId = photo(account);
    Map<String, Object> body = exchangeBody(orderId, 2, "DEFECT");
    body.put("reasonDetail", "포장이 터져 왔어요");
    body.put("evidenceRefs", List.of(photoId));
    Res created = post(customer, "/claims", body);
    assertThat(created.status()).isEqualTo(201);
    String claimId = created.body().path("claimId").asString();
    assertThat(created.body().path("state").asString()).isEqualTo("IN_PROGRESS");
    assertThat(created.body().path("evidenceRefs").path(0).asString()).isEqualTo(photoId);
    assertThat(created.body().path("fees").path("exchangeRoundTripFee").asInt()).isZero();
    JsonNode reship = created.body().path("reshipment");
    assertThat(reship.path("approvalRequired").asBoolean()).isFalse();
    assertThat(reship.path("state").asString()).isEqualTo("APPROVED");
    assertThat(reship.path("shipmentId").asString()).isEqualTo("EX-" + claimId);
    assertThat(reship.path("pickupNote").asString()).isEqualTo("문 앞에 둘게요");

    assertThat(outbox("ClaimOpened", claimId)).isEqualTo(1);
    JsonNode ev = outboxPayloads("ExchangeReshipmentApproved", claimId).get(0);
    assertThat(ev.path("newShipmentRef").asString()).isEqualTo("EX-" + claimId);
    assertThat(ev.path("accountId").asString()).isEqualTo(account);
    assertThat(ev.path("lines").path(0).path("sku").asString()).isEqualTo(AMBIENT_SKU);
    assertThat(ev.path("lines").path(0).path("qty").asInt()).isEqualTo(2);
    assertThat(ev.path("pickupNote").asString()).isEqualTo("문 앞에 둘게요");

    // 진행 중 교환이 있으면 새 교환 422, 자격 조회도 막힘
    Map<String, Object> again = exchangeBody(orderId, 1, "CHANGE_OF_MIND");
    assertThat(post(customer, "/claims", again).body().path("code").asString())
        .isEqualTo("DUPLICATE_CLAIM");
    assertThat(
            get(customer, "/claims/exchange-eligibility?orderId=" + orderId)
                .body()
                .path("notAllowedReason")
                .asString())
        .isEqualTo("EXCHANGE_IN_PROGRESS");

    // 재발송 결과 SHIPPED → CLOSED, 같은 사가 재전송은 같은 결과
    Map<String, Object> result =
        Map.of("sagaId", "SAGA-" + claimId, "outcome", "SHIPPED", "shipmentRef", "FUL-1");
    Res shipped = post(orchestration, "/internal/claims/" + claimId + "/exchange-results", result);
    assertThat(shipped.status()).isEqualTo(200);
    assertThat(shipped.body().path("state").asString()).isEqualTo("CLOSED");
    assertThat(shipped.body().path("reshipment").path("state").asString())
        .isEqualTo("FULFILLMENT_CREATED");
    assertThat(
            post(orchestration, "/internal/claims/" + claimId + "/exchange-results", result)
                .status())
        .isEqualTo(200);
    assertThat(outboxPayloads("ClaimClosed", claimId)).hasSize(1);
    assertThat(outboxPayloads("ClaimClosed", claimId).get(0).path("outcome").asString())
        .isEqualTo("EXCHANGE_SHIPPED");
    // 고객 반품은 여전히 고객센터로
    Map<String, Object> ret = exchangeBody(orderId, 1, "CHANGE_OF_MIND");
    ret.put("type", "RETURN");
    assertThat(post(customer, "/claims", ret).body().path("code").asString())
        .isEqualTo("UNSUPPORTED_ACTION");
  }

  @Test
  void chilledExchangeWaitsForAgentApproval() {
    String orderId = "ORD-EXC-" + UUID.randomUUID();
    String account = "CU-EXC-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    order(orderId, account, CHILLED_SKU);
    Map<String, Object> body = exchangeBody(orderId, 1, "WRONG_ITEM");
    body.put("reasonDetail", "다른 우유가 왔어요");
    body.put("evidenceRefs", List.of(photo(account)));
    Res created = post(customer, "/claims", body);
    assertThat(created.status()).isEqualTo(201);
    String claimId = created.body().path("claimId").asString();
    assertThat(created.body().path("state").asString()).isEqualTo("UNDER_REVIEW");
    assertThat(created.body().path("reshipment").path("approvalRequired").asBoolean()).isTrue();
    assertThat(outbox("ExchangeReshipmentApproved", claimId)).isZero();

    String lineId = created.body().path("lines").path(0).path("claimLineId").asString();
    // 고객은 결정할 수 없다
    Map<String, Object> approve =
        Map.of("lines", List.of(Map.of("claimLineId", lineId, "decision", "APPROVED")));
    assertThat(post(customer, "/claims/" + claimId + "/decisions", approve).status())
        .isEqualTo(403);
    Res decided = post(cs, "/claims/" + claimId + "/decisions", approve);
    assertThat(decided.status()).isEqualTo(202);
    assertThat(decided.body().path("status").asString()).isEqualTo("APPLIED");
    Res after = get(customer, "/claims/" + claimId);
    assertThat(after.body().path("state").asString()).isEqualTo("IN_PROGRESS");
    JsonNode ev = outboxPayloads("ExchangeReshipmentApproved", claimId).get(0);
    assertThat(ev.path("approvalRef").path("approverId").asString()).isEqualTo("STAFF-CS-1");
    // 이미 결정됨 — 409
    assertThat(post(cs, "/claims/" + claimId + "/decisions", approve).status()).isEqualTo(409);
  }

  @Test
  void changeOfMindPaysFeeThenOutOfStockRefundsIt() throws InterruptedException {
    String orderId = "ORD-EXF-" + UUID.randomUUID();
    String account = "CU-EXF-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    String feeAttempt = "PAY-EXF-" + UUID.randomUUID();
    order(orderId, account, AMBIENT_SKU);
    deps.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/payments"))
            .willReturn(
                json(
                    201,
                    Map.of(
                        "paymentAttemptId",
                        feeAttempt,
                        "state",
                        "CREATED",
                        "amount",
                        9000,
                        "checkout",
                        Map.of("provider", "TOSS_PAYMENTS")))));

    Res created = post(customer, "/claims", exchangeBody(orderId, 1, "CHANGE_OF_MIND"));
    assertThat(created.status()).isEqualTo(201);
    String claimId = created.body().path("claimId").asString();
    assertThat(created.body().path("state").asString()).isEqualTo("FEE_PENDING");
    assertThat(created.body().path("fees").path("exchangeRoundTripFee").asInt()).isEqualTo(9_000);
    Res waiting =
        await(
            customer,
            "/claims/" + claimId,
            b -> feeAttempt.equals(b.path("feePayment").path("paymentAttemptId").asString(null)));
    assertThat(waiting.body().path("feePayment").path("orderName").asString()).isEqualTo("교환비");
    deps.verify(
        postRequestedFor(urlPathEqualTo("/api/v1/internal/payments"))
            .withRequestBody(matchingJsonPath("$.orderId", WireMock.equalTo("EXF-" + claimId))));
    assertThat(outbox("ExchangeReshipmentApproved", claimId)).isZero();

    send(
        "order.payment.v1",
        "PaymentApproved",
        "PaymentAttempt",
        feeAttempt,
        Map.of(
            "paymentAttemptId",
            feeAttempt,
            "pgTransactionId",
            "tx-exf",
            "orderRef",
            "EXF-" + claimId,
            "amount",
            9000,
            "currency",
            "KRW",
            "approvedAt",
            "2026-12-11T02:00:00Z"));
    Res paid =
        await(
            customer, "/claims/" + claimId, b -> "IN_PROGRESS".equals(b.path("state").asString()));
    assertThat(paid.body().path("state").asString()).isEqualTo("IN_PROGRESS");
    assertThat(paid.body().path("feePayment").path("state").asString()).isEqualTo("PAID");
    until(() -> outbox("ExchangeReshipmentApproved", claimId) == 1);
    assertThat(outbox("ExchangeReshipmentApproved", claimId)).isEqualTo(1);

    // 재고 없어 전부 취소 → CANCELLED, 낸 교환비 돌려줌
    deps.stubFor(
        WireMock.post(urlPathEqualTo("/api/v1/internal/payments/" + feeAttempt + "/cancellations"))
            .willReturn(
                json(202, Map.of("status", "ACCEPTED", "requestId", "z", "resultId", "C-EX"))));
    Res cancelled =
        post(
            orchestration,
            "/internal/claims/" + claimId + "/exchange-results",
            Map.of("sagaId", "SAGA-" + claimId, "outcome", "CANCELLED"));
    assertThat(cancelled.status()).isEqualTo(200);
    assertThat(cancelled.body().path("state").asString()).isEqualTo("CANCELLED");
    assertThat(cancelled.body().path("reshipment").path("state").asString())
        .isEqualTo("OUT_OF_STOCK");
    assertThat(
            cancelled.body().path("reshipment").path("cancelledLines").path(0).path("qty").asInt())
        .isEqualTo(1);
    assertThat(cancelled.body().path("feePayment").path("refundDecision").asString())
        .isEqualTo("REFUND");
    assertThat(outboxPayloads("ClaimClosed", claimId).get(0).path("outcome").asString())
        .isEqualTo("EXCHANGE_OUT_OF_STOCK");
    until(
        () ->
            !deps.findAll(
                    postRequestedFor(
                        urlPathEqualTo(
                            "/api/v1/internal/payments/" + feeAttempt + "/cancellations")))
                .isEmpty());
    deps.verify(
        1,
        postRequestedFor(
                urlPathEqualTo("/api/v1/internal/payments/" + feeAttempt + "/cancellations"))
            .withRequestBody(matchingJsonPath("$.amount", WireMock.equalTo("9000"))));
  }
}
