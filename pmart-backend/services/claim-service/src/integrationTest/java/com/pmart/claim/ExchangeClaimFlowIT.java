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
import java.time.temporal.ChronoUnit;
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
 * ExchangeReshipmentApproved. 고객 사유는 교환비 9,000원(EXF-) 결제 뒤 진행, 재고 없음 취소면 낸 교환비를 돌려준다. 0.18.0: 기존 상품
 * 회수(ReturnPickupRequested claimType EXCHANGE)가 따로 나가고 재발송 결과·회수 둘 다 끝나야 닫힘, 접수
 * 기한(DeliveryCompleted 수령시각), 부분 승인, 피킹 중 품절 단계. order·payment· product·auth 는 한 WireMock. 사진
 * 저장소(S3)는 시험에서 꺼져 있어 증빙 사진 행은 DB 에 바로 넣는다.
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

  /** order 원장: 한 줄 1,900원 × 3개, 모두 전달 완료, 방금 주문. */
  void order(String orderId, String accountId, String sku) {
    order(orderId, accountId, sku, Instant.now());
  }

  /** confirmedAt = 주문 시각(수령시각이 없는 앱 반품의 기한 기준 — 0.22.0). */
  void order(String orderId, String accountId, String sku, Instant confirmedAt) {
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
    o.put("confirmedAt", confirmedAt.toString());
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

  static Map<String, Object> customerReturnBody(String orderId, int qty) {
    Map<String, Object> b = exchangeBody(orderId, qty, "CHANGE_OF_MIND");
    b.put("type", "RETURN");
    return b;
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

  /** 기존 상품 회수: 수거 → MFC 반납(0.18.0). */
  void pickupArrives(String claimId, String orderId, int qty) {
    String deliveryId = "DLV-XR-" + UUID.randomUUID();
    Map<String, Object> picked = new LinkedHashMap<>();
    picked.put("returnPickupId", deliveryId);
    picked.put("claimId", claimId);
    picked.put("deliveryId", deliveryId);
    picked.put("purpose", "CLAIM_RETURN");
    picked.put("lines", List.of(Map.of("orderLineId", orderId + "-L1", "qty", qty)));
    picked.put("pickedUpAt", "2026-12-11T03:00:00Z");
    send("delivery.delivery.v1", "ReturnPickedUp", "Delivery", deliveryId, picked);
    Map<String, Object> delivered = new LinkedHashMap<>(picked);
    delivered.remove("pickedUpAt");
    delivered.put("deliveredAt", "2026-12-11T03:30:00Z");
    send("delivery.delivery.v1", "ReturnDelivered", "Delivery", deliveryId, delivered);
  }

  void pickupFailed(String claimId) {
    String deliveryId = "DLV-XF-" + UUID.randomUUID();
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("deliveryId", deliveryId);
    p.put("claimId", claimId);
    p.put("reason", "CUSTOMER_ABSENT");
    p.put("customerReason", true);
    p.put("contactAttempts", 2);
    p.put("failedAt", "2026-12-11T05:00:00Z");
    send("delivery.delivery.v1", "ReturnPickupFailed", "Delivery", deliveryId, p);
  }

  /** 고객 배송 전달 완료(품목 실제 수령시각 — 교환 접수 기한 근거). */
  void deliveryCompleted(String orderId, Instant deliveredAt) {
    String deliveryId = "DLV-C-" + UUID.randomUUID();
    Map<String, Object> p = new LinkedHashMap<>();
    p.put("deliveryId", deliveryId);
    p.put("orderId", orderId);
    p.put("lines", List.of(Map.of("orderLineId", orderId + "-L1", "qty", 3)));
    p.put("method", "FACE");
    p.put("evidenceRef", Map.of("kind", "PHOTO", "ref", "ev-1"));
    p.put("deliveredAt", deliveredAt.toString());
    send("delivery.delivery.v1", "DeliveryCompleted", "Delivery", deliveryId, p);
  }

  int pickupRequests(String claimId) {
    return outbox("ReturnPickupRequested", claimId);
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

    // 0.18.0 — 기존 상품 회수 배송을 따로 요청(원주문 센터·승인 수량·고객 회수 요청사항)
    JsonNode pickup = outboxPayloads("ReturnPickupRequested", claimId).get(0);
    assertThat(pickup.path("claimType").asString()).isEqualTo("EXCHANGE");
    assertThat(pickup.path("purpose").asString()).isEqualTo("CLAIM_RETURN");
    assertThat(pickup.path("pickupRequestId").asString()).isEqualTo(claimId + "-P1");
    assertThat(pickup.path("mfcId").asString()).isEqualTo("MFC-1");
    assertThat(pickup.path("pickupNote").asString()).isEqualTo("문 앞에 둘게요");
    assertThat(pickup.path("lines").path(0).path("qty").asInt()).isEqualTo(2);
    assertThat(created.body().path("pickup").path("state").asString()).isEqualTo("REQUESTED");

    // 재발송 결과 SHIPPED → 회수 전이라 IN_PROGRESS, 같은 사가 재전송은 같은 결과
    Map<String, Object> result =
        Map.of("sagaId", "SAGA-" + claimId, "outcome", "SHIPPED", "shipmentRef", "FUL-1");
    Res shipped = post(orchestration, "/internal/claims/" + claimId + "/exchange-results", result);
    assertThat(shipped.status()).isEqualTo(200);
    assertThat(shipped.body().path("state").asString()).isEqualTo("IN_PROGRESS");
    assertThat(shipped.body().path("reshipment").path("state").asString())
        .isEqualTo("FULFILLMENT_CREATED");
    assertThat(
            post(orchestration, "/internal/claims/" + claimId + "/exchange-results", result)
                .status())
        .isEqualTo(200);
    assertThat(outboxPayloads("ClaimClosed", claimId)).isEmpty();
    // 회수가 MFC 에 들어오면(늦게 온 쪽) CLOSED
    pickupArrives(claimId, orderId, 2);
    Res closed =
        await(customer, "/claims/" + claimId, b -> "CLOSED".equals(b.path("state").asString()));
    assertThat(closed.body().path("state").asString()).isEqualTo("CLOSED");
    assertThat(closed.body().path("lines").path(0).path("pickedUpQty").asInt()).isEqualTo(2);
    assertThat(closed.body().path("pickup").path("state").asString())
        .isEqualTo("DELIVERED_TO_STORE");
    assertThat(outboxPayloads("ClaimClosed", claimId)).hasSize(1);
    assertThat(outboxPayloads("ClaimClosed", claimId).get(0).path("outcome").asString())
        .isEqualTo("EXCHANGE_SHIPPED");
  }

  /**
   * 0.21.0 고객 앱 반품 — 상품 문제는 사진·상세 이유와 함께 회수비 없이 바로 회수 요청(요청사항 라이더에게), 변심 전체 반품은 9,000원, 냉장·냉동은
   * 상품·배달 문제만.
   */
  @Test
  void customerAppReturnFollowsReasonFreshnessAndFeeTier() throws Exception {
    String account = "CU-EXR-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    String orderId = "ORD-EXR-" + UUID.randomUUID();
    order(orderId, account, AMBIENT_SKU);

    Res e = get(customer, "/claims/exchange-eligibility?orderId=" + orderId);
    assertThat(e.body().path("returnAllowed").asBoolean()).isTrue();
    assertThat(e.body().path("returnFeePartial").asInt()).isEqualTo(4_500);
    assertThat(e.body().path("returnFeeFull").asInt()).isEqualTo(9_000);
    assertThat(e.body().path("lines").path(0).path("changeOfMindAllowed").asBoolean()).isTrue();

    Map<String, Object> defect = exchangeBody(orderId, 1, "DEFECT");
    defect.put("type", "RETURN");
    assertThat(post(customer, "/claims", defect).body().path("code").asString())
        .isEqualTo("EVIDENCE_REQUIRED");
    Map<String, Object> staffOnly = new LinkedHashMap<>(defect);
    staffOnly.put("faultCode", "DEFECTIVE");
    assertThat(post(customer, "/claims", staffOnly).status()).isEqualTo(400);
    assertThat(post(TestJwt.customer("CU-OTHER"), "/claims", defect).status()).isEqualTo(404);
    defect.put("reasonDetail", "포장이 터져 왔어요");
    defect.put("evidenceRefs", List.of(photo(account)));
    Res created = post(customer, "/claims", defect);
    assertThat(created.status()).as(created.body().toString()).isEqualTo(201);
    String claimId = created.body().path("claimId").asString();
    assertThat(created.body().path("type").asString()).isEqualTo("RETURN");
    assertThat(created.body().path("channel").asString()).isEqualTo("CUSTOMER_APP");
    assertThat(created.body().path("state").asString()).isEqualTo("IN_PROGRESS");
    assertThat(created.body().path("faultCode").asString()).isEqualTo("DEFECTIVE");
    assertThat(created.body().path("fees").path("returnPickupFee").asInt()).isZero();
    assertThat(created.body().path("evidenceRefs")).hasSize(1);
    until(() -> pickupRequests(claimId) == 1);
    assertThat(
            outboxPayloads("ReturnPickupRequested", claimId).get(0).path("pickupNote").asString())
        .isEqualTo("문 앞에 둘게요");

    // 나머지 2개 변심 반품 → 남는 것이 없으니 전체 9,000원
    Map<String, Object> rest = exchangeBody(orderId, 2, "CHANGE_OF_MIND");
    rest.put("type", "RETURN");
    Res full = post(customer, "/claims", rest);
    assertThat(full.status()).as(full.body().toString()).isEqualTo(201);
    assertThat(full.body().path("state").asString()).isEqualTo("FEE_PENDING");
    assertThat(full.body().path("fees").path("returnPickupFee").asInt()).isEqualTo(9_000);

    // 냉장 변심 반품·교환은 422 FRESH_FAULT_ONLY, 자격 줄도 변심 불가
    String chilled = "ORD-EXRC-" + UUID.randomUUID();
    order(chilled, account, CHILLED_SKU);
    Map<String, Object> mind = exchangeBody(chilled, 1, "CHANGE_OF_MIND");
    mind.put("type", "RETURN");
    assertThat(post(customer, "/claims", mind).body().path("code").asString())
        .isEqualTo("FRESH_FAULT_ONLY");
    assertThat(
            post(customer, "/claims", exchangeBody(chilled, 1, "CHANGE_OF_MIND"))
                .body()
                .path("code")
                .asString())
        .isEqualTo("FRESH_FAULT_ONLY");
    JsonNode chilledLine =
        get(customer, "/claims/exchange-eligibility?orderId=" + chilled)
            .body()
            .path("lines")
            .path(0);
    assertThat(chilledLine.path("changeOfMindAllowed").asBoolean()).isFalse();
    assertThat(chilledLine.path("changeOfMindDeadlineAt").isNull()).isTrue();
  }

  /** 0.22.0 — 빈 행 반품은 400(주문 조회 전, 클레임을 만들지 않음). */
  @Test
  void returnWithoutLinesIsRejected() {
    String account = "CU-EXN-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    String orderId = "ORD-EXN-" + UUID.randomUUID();
    order(orderId, account, AMBIENT_SKU);
    Map<String, Object> empty = customerReturnBody(orderId, 1);
    empty.put("lines", List.of());
    Map<String, Object> missing = customerReturnBody(orderId, 1);
    missing.remove("lines");
    for (Map<String, Object> body : List.of(empty, missing)) {
      Res r = post(customer, "/claims", body);
      assertThat(r.status()).as(r.body().toString()).isEqualTo(400);
      assertThat(r.body().path("code").asString()).isEqualTo("VALIDATION_FAILED");
    }
    assertThat(
            jdbc.queryForObject(
                "SELECT COUNT(*) FROM claim WHERE order_id = ?", Integer.class, orderId))
        .isZero();
  }

  /** 0.22.0 — 한 주문의 반품 회수비 합 9,000원까지: 4,500 → 4,500 → 0(결제 없이 바로 회수). 자격 조회도 같은 값. */
  @Test
  void returnFeesOfOneOrderStopAtCap() {
    String account = "CU-EXF-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    String orderId = "ORD-EXF-" + UUID.randomUUID();
    order(orderId, account, AMBIENT_SKU);

    assertReturnFees(customer, orderId, 4_500, 9_000);
    Res first = post(customer, "/claims", customerReturnBody(orderId, 1));
    assertThat(first.status()).as(first.body().toString()).isEqualTo(201);
    assertThat(first.body().path("state").asString()).isEqualTo("FEE_PENDING");
    assertThat(first.body().path("fees").path("returnPickupFee").asInt()).isEqualTo(4_500);

    assertReturnFees(customer, orderId, 4_500, 4_500);
    Res second = post(customer, "/claims", customerReturnBody(orderId, 1));
    assertThat(second.status()).as(second.body().toString()).isEqualTo(201);
    assertThat(second.body().path("state").asString()).isEqualTo("FEE_PENDING");
    assertThat(second.body().path("fees").path("returnPickupFee").asInt()).isEqualTo(4_500);

    assertReturnFees(customer, orderId, 0, 0);
    Res third = post(customer, "/claims", customerReturnBody(orderId, 1));
    assertThat(third.status()).as(third.body().toString()).isEqualTo(201);
    String claimId = third.body().path("claimId").asString();
    assertThat(third.body().path("state").asString()).isEqualTo("IN_PROGRESS");
    assertThat(third.body().path("fees").path("returnPickupFee").asInt(-1)).isZero();
    assertThat(third.body().path("feePayment").path("state").asString(null)).isNull();
    assertThat(third.body().path("faultCode").asString(null)).isNull(); // 면제 사유를 지어내지 않는다
    assertThat(pickupRequests(claimId)).isEqualTo(1);
    assertThat(outbox("ReturnFeePaymentRequested", claimId)).isZero();
    assertThat(
            jdbc.queryForObject(
                "SELECT COUNT(*) FROM return_fee WHERE claim_id = ?", Integer.class, claimId))
        .isZero();
    assertThat(outboxPayloads("ClaimOpened", claimId).get(0).path("returnFee").asInt(-1)).isZero();
    // 낼 회수비가 없으니 결제 시도도 409
    assertThat(post(customer, "/claims/" + claimId + "/fee-payment-attempts", Map.of()).status())
        .isEqualTo(409);
  }

  void assertReturnFees(String customer, String orderId, int partial, int full) {
    JsonNode e = get(customer, "/claims/exchange-eligibility?orderId=" + orderId).body();
    assertThat(e.path("returnAllowed").asBoolean()).as(e.toString()).isTrue();
    assertThat(e.path("returnFeePartial").asInt(-1)).isEqualTo(partial);
    assertThat(e.path("returnFeeFull").asInt(-1)).isEqualTo(full);
  }

  /** 0.22.0 — 수령시각 기록이 없는 주문: 앱 반품은 주문일 + 7일, 교환은 그대로 기한 없이. */
  @Test
  void customerReturnWithoutReceiptUsesOrderDate() {
    String account = "CU-EXO-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    String orderId = "ORD-EXO-" + UUID.randomUUID();
    order(orderId, account, AMBIENT_SKU, Instant.now().minus(10, ChronoUnit.DAYS));

    JsonNode e = get(customer, "/claims/exchange-eligibility?orderId=" + orderId).body();
    assertThat(e.path("returnAllowed").asBoolean()).isFalse();
    assertThat(e.path("returnNotAllowedReason").asString()).isEqualTo("WINDOW_EXPIRED");
    assertThat(e.path("exchangeAllowed").asBoolean()).isTrue();
    assertThat(e.path("lines")).hasSize(1);

    Res rejected = post(customer, "/claims", customerReturnBody(orderId, 1));
    assertThat(rejected.status()).as(rejected.body().toString()).isEqualTo(422);
    assertThat(rejected.body().path("code").asString()).isEqualTo("CLAIM_WINDOW_EXPIRED");
    Res exchange = post(customer, "/claims", exchangeBody(orderId, 1, "CHANGE_OF_MIND"));
    assertThat(exchange.status()).as(exchange.body().toString()).isEqualTo(201);

    String recent = "ORD-EXO2-" + UUID.randomUUID();
    order(recent, account, AMBIENT_SKU, Instant.now().minus(6, ChronoUnit.DAYS));
    assertThat(post(customer, "/claims", customerReturnBody(recent, 1)).status()).isEqualTo(201);
  }

  @Test
  void chilledExchangeWaitsForAgentApproval() {
    String orderId = "ORD-EXC-" + UUID.randomUUID();
    String account = "CU-EXC-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    order(orderId, account, CHILLED_SKU);
    Map<String, Object> body = exchangeBody(orderId, 2, "WRONG_ITEM");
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
        Map.of(
            "lines",
            List.of(Map.of("claimLineId", lineId, "decision", "APPROVED", "approvedQty", 1)));
    assertThat(post(customer, "/claims/" + claimId + "/decisions", approve).status())
        .isEqualTo(403);
    // 0.18.0 부분 승인 — 신청 수량보다 많이·줄 빠짐은 400
    assertThat(
            post(
                    cs,
                    "/claims/" + claimId + "/decisions",
                    Map.of(
                        "lines",
                        List.of(
                            Map.of(
                                "claimLineId", lineId, "decision", "APPROVED", "approvedQty", 3))))
                .status())
        .isEqualTo(400);
    Res decided = post(cs, "/claims/" + claimId + "/decisions", approve);
    assertThat(decided.status()).isEqualTo(202);
    assertThat(decided.body().path("status").asString()).isEqualTo("APPLIED");
    Res after = get(customer, "/claims/" + claimId);
    assertThat(after.body().path("state").asString()).isEqualTo("IN_PROGRESS");
    assertThat(after.body().path("lines").path(0).path("approvedQty").asInt()).isEqualTo(1);
    assertThat(after.body().path("lines").path(0).path("decision").asString())
        .isEqualTo("APPROVED");
    JsonNode ev = outboxPayloads("ExchangeReshipmentApproved", claimId).get(0);
    assertThat(ev.path("approvalRef").path("approverId").asString()).isEqualTo("STAFF-CS-1");
    assertThat(ev.path("lines").path(0).path("qty").asInt()).isEqualTo(1);
    // 회수도 승인 수량만
    assertThat(
            outboxPayloads("ReturnPickupRequested", claimId)
                .get(0)
                .path("lines")
                .path(0)
                .path("qty")
                .asInt())
        .isEqualTo(1);
    // 거절된 1개는 점유하지 않는다 — 진행 중이라 새 교환은 막히지만 반품 가능 수량 계산은 승인 수량(1) 기준
    assertThat(
            jdbc.queryForObject(
                "SELECT approved_qty FROM claim_line WHERE claim_line_id = ?",
                Integer.class,
                lineId))
        .isEqualTo(1);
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
    // 0.18.0 — 회수(상품 금액을 환불하므로 그대로 한다)가 끝나야 CANCELLED
    assertThat(cancelled.body().path("state").asString()).isEqualTo("IN_PROGRESS");
    assertThat(cancelled.body().path("reshipment").path("state").asString())
        .isEqualTo("OUT_OF_STOCK");
    assertThat(
            cancelled.body().path("reshipment").path("cancelledLines").path(0).path("qty").asInt())
        .isEqualTo(1);
    assertThat(cancelled.body().path("feePayment").path("refundDecision").asString())
        .isEqualTo("REFUND");
    assertThat(outboxPayloads("ClaimClosed", claimId)).isEmpty();
    pickupArrives(claimId, orderId, 1);
    Res done =
        await(customer, "/claims/" + claimId, b -> "CANCELLED".equals(b.path("state").asString()));
    assertThat(done.body().path("state").asString()).isEqualTo("CANCELLED");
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

  /**
   * 0.20.0 접수 기한(DeliveryCompleted 수령시각 — 받은 한국 날짜 + 7일 그날 끝, 사유와 관계없이) → 회수가 먼저 끝나고 작업 지시 결과로
   * CLOSED → 그 뒤 피킹 중 품절은 기록만.
   */
  @Test
  void windowFromDeliveryThenShortageAfterClose() throws InterruptedException {
    // 10일 전에 받은 주문 — 변심도 회사 잘못도 7일이 지나 422(3개월 없음, 0.20.0)
    String oldOrder = "ORD-EXW-" + UUID.randomUUID();
    String account = "CU-EXW-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    order(oldOrder, account, AMBIENT_SKU);
    deliveryCompleted(oldOrder, Instant.now().minus(java.time.Duration.ofDays(10)));
    until(
        () ->
            jdbc.queryForObject(
                    "SELECT COUNT(*) FROM claim_line_receipt WHERE order_id = ?",
                    Integer.class,
                    oldOrder)
                == 1);
    Res late = post(customer, "/claims", exchangeBody(oldOrder, 2, "CHANGE_OF_MIND"));
    assertThat(late.status()).isEqualTo(422);
    assertThat(late.body().path("code").asString()).isEqualTo("CLAIM_WINDOW_EXPIRED");
    Map<String, Object> lateFault = exchangeBody(oldOrder, 2, "DAMAGED_IN_DELIVERY");
    lateFault.put("reasonDetail", "찌그러져 왔어요");
    lateFault.put("evidenceRefs", List.of(photo(account)));
    Res lateFaultRes = post(customer, "/claims", lateFault);
    assertThat(lateFaultRes.status()).isEqualTo(422);
    assertThat(lateFaultRes.body().path("code").asString()).isEqualTo("CLAIM_WINDOW_EXPIRED");
    assertThat(
            get(customer, "/claims/exchange-eligibility?orderId=" + oldOrder)
                .body()
                .path("notAllowedReason")
                .asString())
        .isEqualTo("WINDOW_EXPIRED");

    // 3일 전에 받은 주문 — 기한 = 받은 날 + 7일 그날 밤 12시(KST)
    String orderId = "ORD-EXW-" + UUID.randomUUID();
    order(orderId, account, AMBIENT_SKU);
    // DB 는 마이크로초까지 — 비교가 나노초에서 어긋나지 않게 자른다
    Instant got = Instant.now().minus(java.time.Duration.ofDays(3)).truncatedTo(ChronoUnit.MICROS);
    deliveryCompleted(orderId, got);
    until(
        () ->
            jdbc.queryForObject(
                    "SELECT COUNT(*) FROM claim_line_receipt WHERE order_id = ?",
                    Integer.class,
                    orderId)
                == 1);
    JsonNode line =
        get(customer, "/claims/exchange-eligibility?orderId=" + orderId)
            .body()
            .path("lines")
            .path(0);
    java.time.ZoneId seoul = java.time.ZoneId.of("Asia/Seoul");
    Instant endOfSeventh =
        java.time.LocalDate.ofInstant(got, seoul)
            .plusDays(8)
            .atStartOfDay(seoul)
            .toInstant()
            .minusMillis(1);
    assertThat(Instant.parse(line.path("receivedAt").asString())).isEqualTo(got);
    assertThat(Instant.parse(line.path("changeOfMindDeadlineAt").asString()))
        .isEqualTo(endOfSeventh);
    assertThat(Instant.parse(line.path("faultDeadlineAt").asString())).isEqualTo(endOfSeventh);

    Map<String, Object> body = exchangeBody(orderId, 2, "DAMAGED_IN_DELIVERY");
    body.put("reasonDetail", "찌그러져 왔어요");
    body.put("evidenceRefs", List.of(photo(account)));
    Res created = post(customer, "/claims", body);
    assertThat(created.status()).isEqualTo(201);
    String claimId = created.body().path("claimId").asString();
    assertThat(created.body().path("lines").path(0).path("windowRule").asString())
        .isEqualTo("GENERAL_7D");
    assertThat(Instant.parse(created.body().path("lines").path(0).path("deliveredAt").asString()))
        .isEqualTo(got);

    // 회수가 먼저 끝남 → 결과 없으니 IN_PROGRESS
    pickupArrives(claimId, orderId, 2);
    await(
        customer,
        "/claims/" + claimId,
        b -> "DELIVERED_TO_STORE".equals(b.path("pickup").path("state").asString()));
    assertThat(get(customer, "/claims/" + claimId).body().path("state").asString())
        .isEqualTo("IN_PROGRESS");
    // 작업 지시 결과(늦게 온 쪽)가 닫는다
    Res shipped =
        post(
            orchestration,
            "/internal/claims/" + claimId + "/exchange-results",
            Map.of("sagaId", "SAGA-" + claimId, "stage", "WORK_REQUESTED", "outcome", "SHIPPED"));
    assertThat(shipped.body().path("state").asString()).isEqualTo("CLOSED");
    // 피킹 중 품절 — 순서 잘못(다른 사가) 409, 결과는 기록만(클레임 CLOSED 그대로)
    Map<String, Object> shortage =
        Map.of(
            "sagaId",
            "SAGA-" + claimId,
            "stage",
            "PICKING_SHORTAGE",
            "outcome",
            "PARTIALLY_CANCELLED",
            "cancelledLines",
            List.of(Map.of("orderLineId", orderId + "-L1", "qty", 1)));
    Map<String, Object> otherSaga = new LinkedHashMap<>(shortage);
    otherSaga.put("sagaId", "SAGA-OTHER");
    assertThat(
            post(orchestration, "/internal/claims/" + claimId + "/exchange-results", otherSaga)
                .status())
        .isEqualTo(409);
    Res short1 = post(orchestration, "/internal/claims/" + claimId + "/exchange-results", shortage);
    assertThat(short1.status()).isEqualTo(200);
    assertThat(short1.body().path("state").asString()).isEqualTo("CLOSED");
    assertThat(short1.body().path("reshipment").path("cancelledLines").path(0).path("qty").asInt())
        .isEqualTo(1);
    // 같은 사가·단계 재전송은 같은 결과(누적되지 않음)
    Res again = post(orchestration, "/internal/claims/" + claimId + "/exchange-results", shortage);
    assertThat(again.status()).isEqualTo(200);
    assertThat(again.body().path("reshipment").path("cancelledLines").path(0).path("qty").asInt())
        .isEqualTo(1);
    assertThat(outboxPayloads("ClaimClosed", claimId)).hasSize(1);
    assertThat(outboxPayloads("ClaimClosed", claimId).get(0).path("outcome").asString())
        .isEqualTo("EXCHANGE_SHIPPED");
  }

  /** 0.18.0 교환 회수 실패: 1번째 자동 재요청 → 2번째 RECOVERY_FAILED → 상담원 회수 종료로 닫힘(교환 취소는 없음). */
  @Test
  void exchangePickupFailuresThenAgentClosesPickup() throws InterruptedException {
    String orderId = "ORD-EXR-" + UUID.randomUUID();
    String account = "CU-EXR-" + UUID.randomUUID();
    String customer = TestJwt.customer(account);
    order(orderId, account, AMBIENT_SKU);
    Map<String, Object> body = exchangeBody(orderId, 1, "DEFECT");
    body.put("reasonDetail", "곰팡이");
    body.put("evidenceRefs", List.of(photo(account)));
    String claimId = post(customer, "/claims", body).body().path("claimId").asString();
    assertThat(pickupRequests(claimId)).isEqualTo(1);

    pickupFailed(claimId);
    until(() -> pickupRequests(claimId) == 2);
    assertThat(outboxPayloads("ReturnPickupRequested", claimId).get(1).path("attempt").asInt())
        .isEqualTo(2);
    pickupFailed(claimId);
    Res failed =
        await(
            customer,
            "/claims/" + claimId,
            b -> "RECOVERY_FAILED".equals(b.path("state").asString()));
    assertThat(failed.body().path("state").asString()).isEqualTo("RECOVERY_FAILED");
    assertThat(failed.body().path("pickup").path("countedFailures").asInt()).isEqualTo(2);
    assertThat(outbox("ReturnRecoveryFailed", claimId)).isEqualTo(1);
    // 회수 실패도 진행 중인 교환
    assertThat(
            get(customer, "/claims/exchange-eligibility?orderId=" + orderId)
                .body()
                .path("notAllowedReason")
                .asString())
        .isEqualTo("EXCHANGE_IN_PROGRESS");
    // 재발송 결과는 회수 실패 중에도 받는다
    Res shipped =
        post(
            orchestration,
            "/internal/claims/" + claimId + "/exchange-results",
            Map.of("sagaId", "SAGA-" + claimId, "outcome", "SHIPPED"));
    assertThat(shipped.body().path("state").asString()).isEqualTo("RECOVERY_FAILED");
    // 교환 취소는 없다
    Res cancel =
        post(
            cs,
            "/claims/" + claimId + "/recovery-actions",
            Map.of("action", "CANCEL", "note", "고객이 취소 원함"));
    assertThat(cancel.status()).isEqualTo(422);
    assertThat(cancel.body().path("code").asString()).isEqualTo("UNSUPPORTED_ACTION");
    // 상담원 회수 종료 → 재발송 결과가 있으니 CLOSED
    Res closed =
        post(
            cs,
            "/claims/" + claimId + "/recovery-actions",
            Map.of("action", "CLOSE_AS_RECEIVED", "note", "고객이 이미 버림 — 회수 안 함"));
    assertThat(closed.status()).isEqualTo(200);
    assertThat(closed.body().path("state").asString()).isEqualTo("CLOSED");
    assertThat(outboxPayloads("ClaimClosed", claimId).get(0).path("outcome").asString())
        .isEqualTo("EXCHANGE_SHIPPED");
  }
}
