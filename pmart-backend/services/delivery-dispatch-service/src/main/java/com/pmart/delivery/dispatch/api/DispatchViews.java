package com.pmart.delivery.dispatch.api;

import com.pmart.delivery.dispatch.api.generated.model.Assignment;
import com.pmart.delivery.dispatch.api.generated.model.CreateDeliveryRequestArrivalWindow;
import com.pmart.delivery.dispatch.api.generated.model.Delivery;
import com.pmart.delivery.dispatch.api.generated.model.DeliveryListItem;
import com.pmart.delivery.dispatch.api.generated.model.DeliveryPurpose;
import com.pmart.delivery.dispatch.api.generated.model.DeliveryType;
import com.pmart.delivery.dispatch.api.generated.model.DispatchAttempt;
import com.pmart.delivery.dispatch.api.generated.model.DispatchState;
import com.pmart.delivery.dispatch.api.generated.model.ExchangeInfo;
import com.pmart.delivery.dispatch.api.generated.model.ExchangeItem;
import com.pmart.delivery.dispatch.api.generated.model.Offer;
import com.pmart.delivery.dispatch.api.generated.model.OfferResponseResult;
import com.pmart.delivery.dispatch.api.generated.model.OfferSummary;
import com.pmart.delivery.dispatch.api.generated.model.PackageSpec;
import com.pmart.delivery.dispatch.api.generated.model.RecoveryInfo;
import com.pmart.delivery.dispatch.api.generated.model.RecoveryInfoPickup;
import com.pmart.delivery.dispatch.application.DispatchProperties;
import com.pmart.delivery.dispatch.application.OfferService;
import com.pmart.delivery.dispatch.domain.SearchRules;
import com.pmart.delivery.dispatch.infrastructure.DispatchStore.AttemptRow;
import com.pmart.delivery.dispatch.infrastructure.DispatchStore.DeliveryRow;
import com.pmart.delivery.dispatch.infrastructure.DispatchStore.OfferRow;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import org.jspecify.annotations.Nullable;
import org.springframework.stereotype.Component;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

/** 저장 행 → 계약 응답. 고객 주소는 동 이름까지만. */
@Component
class DispatchViews {

  /** 포장 합계(무게·봉투·주류). */
  record Packages(List<String> ids, @Nullable Integer weightG, int bags, boolean alcohol) {}

  private final ObjectMapper mapper;
  private final DispatchProperties props;
  private final com.pmart.delivery.dispatch.infrastructure.DispatchStore store;

  DispatchViews(
      ObjectMapper mapper,
      DispatchProperties props,
      com.pmart.delivery.dispatch.infrastructure.DispatchStore store) {
    this.mapper = mapper;
    this.props = props;
    this.store = store;
  }

  Packages packages(DeliveryRow d) {
    List<String> ids = new ArrayList<>();
    Integer weight = null;
    int bags = 0;
    boolean alcohol = false;
    for (JsonNode n : mapper.readTree(d.packagesJson())) {
      ids.add(n.path("packageId").asString());
      if (n.path("weightG").isNumber()) {
        weight = (weight == null ? 0 : weight) + n.path("weightG").asInt();
      }
      bags += n.path("bagCount").asInt(0);
      alcohol |= n.path("alcohol").asBoolean(false);
    }
    return new Packages(ids, weight, bags, alcohol);
  }

  Offer offer(OfferRow o, DeliveryRow d, Instant now) {
    Packages p = packages(d);
    long remaining =
        "SENT".equals(o.state())
            ? Math.max(0, o.expiresAt().getEpochSecond() - now.getEpochSecond())
            : 0;
    return new Offer()
        .offerId(o.offerId())
        .attemptId(o.attemptId())
        .deliveryId(o.deliveryId())
        .riderId(o.riderId())
        .radiusKm(BigDecimal.valueOf(o.radiusKm()))
        .sentAt(time(o.sentAt()))
        .expiresAt(time(o.expiresAt()))
        .remainingSec((int) remaining)
        .state(Offer.StateEnum.fromValue(o.state()))
        .viewedAt(time(o.viewedAt()))
        .source(Offer.SourceEnum.fromValue(o.source()))
        .bundleId(o.bundleId())
        .bundleSize(o.bundleSize())
        .stopSequence(o.stopSeq())
        .deliveryType(DeliveryType.fromValue(d.type()))
        .purpose(purpose(d))
        .summary(
            new OfferSummary()
                .mfcId(d.mfcId())
                .dropAreaLabel(d.dropAreaLabel())
                .distanceKm(km(d.dropDistanceM()))
                .pickupDistanceKm(km(o.pickupDistanceM()))
                .pickupEtaSeconds(o.pickupDurationS())
                .dropEtaSeconds(d.dropDurationS())
                .pickupPoint(pickupPoint(d))
                .dropAreaPoint(rounded(d.dropLat(), d.dropLng()))
                .order(orderInfo(d))
                .weightG(p.weightG())
                .bagCount(p.bags())
                .containsAlcohol(p.alcohol())
                .deliveryMode(
                    d.deliveryMode() == null
                        ? null
                        : OfferSummary.DeliveryModeEnum.fromValue(d.deliveryMode()))
                .estimatedFee(o.fee())
                .exchange(exchange(d))
                .pickupNote(d.claimPickupNote())); // 반품·교환 회수 요청사항(0.21.0)
  }

  /**
   * 교환 배송(ADR-0087, 0.19.0·0.20.0). 교환이 아니면 null. 교환 하나에 배송이 둘이다(사용자 2026-12-11 "회수배송을 위한 배차를
   * 잡아야지").
   *
   * <p>재발송(role RESHIPMENT — case_id {@code EX-<claimId>}): 건넬 새 상품(deliverItems)·재배달 요청사항만, 라이더는
   * 회수하지 않는다. claim 사건(V18 {@code exchange_reshipment})이 배송보다 늦으면 claimId 만(case_id 에서) 싣고 줄·요청사항은
   * 비운다.
   *
   * <p>교환 회수 배송(role PICKUP — CLAIM_RETURN 이고 claim_type EXCHANGE, V19): 회수할 기존 상품(return_lines)·회수
   * 요청사항.
   *
   * <p>상품명은 주문 요약 사본의 같은 orderLineId(회수 배송은 요약을 받지 않아 같은 주문 다른 배송의 사본).
   */
  @Nullable ExchangeInfo exchange(DeliveryRow d) {
    if (d.exchangePickup()) {
      ExchangeInfo out =
          new ExchangeInfo()
              .claimId(d.claimId() == null ? "" : d.claimId())
              .role(ExchangeInfo.RoleEnum.PICKUP)
              .recoverItems(new ArrayList<>())
              .deliverItems(new ArrayList<>())
              .pickupNote(d.pickupNote());
      if (d.returnLinesJson() != null) {
        out.recoverItems(items(d.returnLinesJson(), itemsByLine(d)));
      }
      return out;
    }
    String caseRef = d.caseId();
    if (!d.exchange() || caseRef == null) {
      return null;
    }
    var row = store.exchangeReshipment(caseRef).orElse(null);
    ExchangeInfo out =
        new ExchangeInfo()
            .claimId(
                row != null
                    ? row.claimId()
                    : caseRef.substring(
                        com.pmart.delivery.dispatch.infrastructure.DispatchStore
                            .EXCHANGE_CASE_PREFIX
                            .length()))
            .role(ExchangeInfo.RoleEnum.RESHIPMENT)
            .recoverItems(new ArrayList<>())
            .deliverItems(new ArrayList<>());
    if (row == null) {
      return out;
    }
    out.redeliveryNote(row.redeliveryNote());
    out.deliverItems(items(row.linesJson(), itemsByLine(d)));
    return out;
  }

  /** 주문 요약 사본의 품목(orderLineId → 품목). 이 배송에 없으면 같은 주문 다른 배송의 사본. */
  private java.util.Map<String, JsonNode> itemsByLine(DeliveryRow d) {
    java.util.Map<String, JsonNode> byLine = new java.util.HashMap<>();
    String summary = store.orderSummary(d.deliveryId());
    if (summary == null) {
      summary = store.orderSummaryOfOrder(d.orderId());
    }
    if (summary != null) {
      for (JsonNode i : mapper.readTree(summary).path("items")) {
        if (i.path("orderLineId").isString()) {
          byLine.put(i.path("orderLineId").asString(), i);
        }
      }
    }
    return byLine;
  }

  /** 교환 줄(사건 lines·회수 줄 — orderLineId·sku·qty) → 계약 줄(이름은 주문 요약에서). 수량 1 미만은 뺀다. */
  private List<ExchangeItem> items(String linesJson, java.util.Map<String, JsonNode> byLine) {
    List<ExchangeItem> out = new ArrayList<>();
    for (JsonNode l : mapper.readTree(linesJson)) {
      if (l.path("qty").asInt(0) < 1) {
        continue;
      }
      String lineId = l.path("orderLineId").isString() ? l.path("orderLineId").asString() : null;
      JsonNode item = lineId == null ? null : byLine.get(lineId);
      out.add(
          new ExchangeItem()
              .orderLineId(lineId)
              .sku(l.path("sku").isString() ? l.path("sku").asString() : null)
              .name(
                  item != null && item.path("name").isString()
                      ? item.path("name").asString()
                      : null)
              .optionLabel(
                  item != null && item.path("optionLabel").isString()
                      ? item.path("optionLabel").asString()
                      : null)
              .qty(l.path("qty").asInt(0)));
    }
    return out;
  }

  /** 픽업지 — MFC 는 정확히, 회수·다시 배송(고객이 있는 곳)은 대략(라이더 앱 요청 §3). */
  private static com.pmart.delivery.dispatch.api.generated.model.@org.jspecify.annotations.Nullable
      LatLng
      pickupPoint(DeliveryRow d) {
    if (d.pickupBased()) {
      return rounded(d.pickupLat(), d.pickupLng());
    }
    return d.mfcLat() == null || d.mfcLng() == null
        ? null
        : new com.pmart.delivery.dispatch.api.generated.model.LatLng()
            .lat(d.mfcLat())
            .lng(d.mfcLng());
  }

  /** 소수 둘째 자리(약 1km 격자) — 수락 전 전달지 대략 위치. */
  static com.pmart.delivery.dispatch.api.generated.model.@org.jspecify.annotations.Nullable LatLng
      rounded(
          @org.jspecify.annotations.Nullable Double lat,
          @org.jspecify.annotations.Nullable Double lng) {
    if (lat == null || lng == null) {
      return null;
    }
    return new com.pmart.delivery.dispatch.api.generated.model.LatLng()
        .lat(Math.round(lat * 100) / 100.0)
        .lng(Math.round(lng * 100) / 100.0);
  }

  /** 주문 요약 사본(라이더 앱 요청 §1). 없으면 null. */
  private com.pmart.delivery.dispatch.api.generated.model.@org.jspecify.annotations.Nullable
      OfferOrderInfo
      orderInfo(DeliveryRow d) {
    String json = store.orderSummary(d.deliveryId());
    return json == null
        ? null
        : mapper.readValue(
            json, com.pmart.delivery.dispatch.api.generated.model.OfferOrderInfo.class);
  }

  DeliveryListItem listItem(OfferService.ListItem i) {
    DeliveryRow d = i.delivery();
    Packages p = packages(d);
    return new DeliveryListItem()
        .deliveryId(d.deliveryId())
        .mfcId(d.mfcId())
        .dropAreaLabel(d.dropAreaLabel())
        .deliveryMode(
            d.deliveryMode() == null
                ? null
                : DeliveryListItem.DeliveryModeEnum.fromValue(d.deliveryMode()))
        .straightDistanceKm(BigDecimal.valueOf(i.straightKm()).setScale(2, RoundingMode.HALF_UP))
        .distanceKm(km(d.dropDistanceM()))
        .estimatedFee(i.fee())
        .weightG(p.weightG())
        .bagCount(p.bags())
        .containsAlcohol(p.alcohol())
        .readyAt(time(i.readyAt()));
  }

  OfferResponseResult result(OfferService.OfferResult r) {
    return new OfferResponseResult()
        .offerId(r.offerId())
        .outcome(OfferResponseResult.OutcomeEnum.fromValue(r.outcome()))
        .lateReason(
            r.lateReason() == null
                ? null
                : OfferResponseResult.LateReasonEnum.fromValue(r.lateReason()))
        .deliveryId(r.deliveryId())
        .assignmentId(r.assignmentId())
        .consecutiveRejections(r.consecutiveRejections())
        .rejectionNotice(r.rejectionNotice())
        .decidedAt(time(r.decidedAt()));
  }

  /** 목적 — 예전 행(목적 없음)은 일반 배송. */
  static DeliveryPurpose purpose(DeliveryRow d) {
    return d.purpose() == null ? DeliveryPurpose.DELIVERY : DeliveryPurpose.fromValue(d.purpose());
  }

  /** 오배송 회수 정보(DD-2). 회수지 좌표는 배정 라이더·직원에게만(showAssignment), 원래 라이더 ID 는 직원에게만. */
  static @Nullable RecoveryInfo recovery(DeliveryRow d, boolean showAssignment, boolean staff) {
    if (!d.pickupBased()) {
      return null;
    }
    RecoveryInfo r =
        new RecoveryInfo()
            .caseId(d.caseId())
            .claimId(d.claimId())
            .originDeliveryId(d.originDeliveryId());
    if (showAssignment && d.pickupLat() != null && d.pickupLng() != null) {
      r.pickup(
          new RecoveryInfoPickup()
              .lat(BigDecimal.valueOf(d.pickupLat()))
              .lng(BigDecimal.valueOf(d.pickupLng()))
              .source(
                  d.pickupSource() == null
                      ? null
                      : RecoveryInfoPickup.SourceEnum.fromValue(d.pickupSource()))
              .recordedAt(time(d.pickupRecordedAt())));
    }
    return r;
  }

  Delivery delivery(
      DeliveryRow d,
      List<AttemptRow> attempts,
      List<OfferRow> offers,
      boolean showAssignment,
      boolean staff,
      @Nullable String originRiderId,
      Instant now) {
    Packages p = packages(d);
    Delivery out =
        new Delivery()
            .deliveryId(d.deliveryId())
            .version(d.version())
            .type(DeliveryType.fromValue(d.type()))
            .orderId(d.orderId())
            .shipmentId(d.shipmentId())
            .mfcId(d.mfcId())
            .dropAreaLabel(d.dropAreaLabel()) // 동 이름까지(0.13.1, R-27)
            .state(DispatchState.fromValue(d.state()))
            .packageSpec(
                new PackageSpec()
                    .weightG(p.weightG())
                    .bagCount(p.bags())
                    .containsAlcohol(p.alcohol())
                    .packageIds(p.ids()))
            .assignment(d.riderId() == null || !showAssignment ? null : assignment(d))
            .delayAlertedAt(time(d.delayAlertedAt()))
            .createdAt(time(d.createdAt()))
            .updatedAt(time(d.updatedAt()))
            .purpose(purpose(d))
            .recovery(recovery(d, showAssignment, staff))
            .exchange(exchange(d)) // 교환 재발송·교환 회수(0.19.0·0.20.0, ADR-0087)
            .pickupNote(d.claimPickupNote()); // 반품·교환 회수 요청사항(0.21.0)
    if (staff && out.getRecovery() != null) {
      out.getRecovery().originRiderId(originRiderId);
    }
    if (d.arrivalDate() != null) {
      out.arrivalWindow(
          new CreateDeliveryRequestArrivalWindow()
              .date(d.arrivalDate())
              .start(d.arrivalStart())
              .end(d.arrivalEnd()));
    }
    for (AttemptRow a : attempts) {
      DispatchAttempt v =
          new DispatchAttempt()
              .attemptId(a.attemptId())
              .deliveryId(a.deliveryId())
              .trigger(
                  DispatchAttempt.TriggerEnum.fromValue(a.retryCount() > 0 ? "RETRY" : a.trigger()))
              .state(DispatchAttempt.StateEnum.fromValue(a.state()))
              .retryCount(a.retryCount())
              .startedAt(time(a.startedAt()))
              .deadlineAt(time(a.nextRunAt()))
              .failureReason(
                  a.failureReason() == null
                      ? null
                      : DispatchAttempt.FailureReasonEnum.fromValue(a.failureReason()));
      v.setCurrentRadiusKm(BigDecimal.valueOf(SearchRules.radiusKm(props.radiiKm(), a.stage())));
      for (OfferRow o : offers) {
        if (o.attemptId().equals(a.attemptId())) {
          v.addOffersItem(offer(o, d, now));
        }
      }
      out.addAttemptsItem(v);
    }
    return out;
  }

  Assignment assignment(DeliveryRow d) {
    Assignment.StateEnum state =
        switch (d.state()) {
          case "PICKED_UP" -> Assignment.StateEnum.PICKED_UP;
          case "CANCELLED_BEFORE_PICKUP" -> Assignment.StateEnum.CANCELLED;
          case "CLOSED" -> Assignment.StateEnum.COMPLETED;
          default -> Assignment.StateEnum.ASSIGNED;
        };
    return new Assignment()
        .assignmentId(d.assignmentId())
        .deliveryId(d.deliveryId())
        .riderId(d.riderId())
        .state(state)
        .assignedAt(time(d.assignedAt()))
        .bundleId(d.bundleId())
        .stopSequence(d.stopSeq())
        .pickedUpAt(time(d.pickedUpAt()))
        .cancelledAt(time(d.cancelledAt()))
        // 수락한 제안의 차종(2026-11-19 MFC 시뮬레이터 R-24 — 전에는 늘 null). 제안 없이 배정됐으면 null
        .vehicleType(
            d.acceptedOfferId() == null
                ? null
                : store
                    .offer(d.acceptedOfferId())
                    .map(
                        com.pmart.delivery.dispatch.infrastructure.DispatchStore.OfferRow
                            ::vehicleType)
                    .orElse(null))
        .version(d.assignmentVersion());
  }

  static @Nullable BigDecimal km(@Nullable Integer meters) {
    return meters == null
        ? null
        : BigDecimal.valueOf(meters).movePointLeft(3).setScale(2, RoundingMode.HALF_UP);
  }

  static @Nullable OffsetDateTime time(@Nullable Instant i) {
    return i == null ? null : OffsetDateTime.ofInstant(i, ZoneOffset.UTC);
  }
}
