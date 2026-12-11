package com.pmart.claim.api;

import com.pmart.claim.api.generated.ClaimsApi;
import com.pmart.claim.api.generated.model.Claim;
import com.pmart.claim.api.generated.model.ClaimEvidencePhoto;
import com.pmart.claim.api.generated.model.ClaimState;
import com.pmart.claim.api.generated.model.ClaimType;
import com.pmart.claim.api.generated.model.CreateClaimRequest;
import com.pmart.claim.api.generated.model.ExchangeEligibility;
import com.pmart.claim.api.generated.model.ExchangeEligibilityLinesInner;
import com.pmart.claim.api.generated.model.ExchangeEligibilityUnavailableInner;
import com.pmart.claim.api.generated.model.ListClaims200Response;
import com.pmart.claim.api.generated.model.ListClaims200ResponsePage;
import com.pmart.claim.api.generated.model.RecoveryActionRequest;
import com.pmart.claim.api.generated.model.StatusCounts;
import com.pmart.claim.api.generated.model.StatusCountsCountsInner;
import com.pmart.claim.application.ClaimService;
import com.pmart.claim.application.EvidencePhotoService;
import com.pmart.claim.application.ExchangeService;
import com.pmart.claim.application.ReturnService;
import com.pmart.claim.domain.ClaimRules;
import com.pmart.claim.domain.ExchangeRules;
import com.pmart.common.security.PmartPrincipal;
import com.pmart.common.web.ErrorCode;
import com.pmart.common.web.PmartException;
import org.jspecify.annotations.Nullable;
import org.springframework.core.io.InputStreamResource;
import org.springframework.core.io.Resource;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.multipart.MultipartFile;

/**
 * 계약 ClaimsApi — 접수(고객 전체 취소·고객센터 반품)·조회·목록, 반품 회수비 결제 시도(고객)·회수 후속 조치(상담원 — 다시 회수·취소·받은 만큼만 끝내기,
 * 0.3.0), 교환 접수·자격 조회·증빙 사진(0.17.0 ADR-0087). 철회는 인터페이스 default 가 501 을 돌려준다. 업무 규칙은
 * application/domain 에 두고 여기서는 요청·응답 변환만 한다.
 */
@RestController
public class ClaimsController implements ClaimsApi {

  private final ClaimService claims;
  private final ReturnService returns;
  private final ExchangeService exchanges;
  private final EvidencePhotoService photos;

  public ClaimsController(
      ClaimService claims,
      ReturnService returns,
      ExchangeService exchanges,
      EvidencePhotoService photos) {
    this.claims = claims;
    this.returns = returns;
    this.exchanges = exchanges;
    this.photos = photos;
  }

  @Override
  public ResponseEntity<Claim> createClaim(
      String idempotencyKey,
      String xSourceSystem,
      CreateClaimRequest body,
      @Nullable String traceparent) {
    PmartPrincipal who = principal();
    String channel =
        body.getChannel() != null
            ? body.getChannel().getValue()
            : who.type() == PmartPrincipal.PrincipalType.OPERATOR ? "CS" : "CUSTOMER_APP";
    if (body.getType() == ClaimType.EXCHANGE) {
      // 0.17.0 ADR-0087 — 교환은 고객·고객센터 모두 ExchangeService
      return ResponseEntity.status(HttpStatus.CREATED)
          .body(
              ClaimMapping.claim(
                  exchanges.create(idempotencyKey, xSourceSystem, who, exchange(body, channel))));
    }
    if (body.getType() == ClaimType.RETURN && who.type() == PmartPrincipal.PrincipalType.CUSTOMER) {
      // 0.21.0 — 고객 앱 반품은 ReturnService(직원 반품은 아래 ClaimService 를 거쳐 같은 곳)
      return ResponseEntity.status(HttpStatus.CREATED)
          .body(
              ClaimMapping.claim(
                  returns.create(
                      idempotencyKey, xSourceSystem, who, customerReturn(body, channel))));
    }
    ClaimService.ClaimView v =
        claims.create(
            idempotencyKey,
            xSourceSystem,
            who,
            new ClaimService.CreateCommand(
                body.getOrderId(),
                body.getType().getValue(),
                body.getLines() == null
                    ? java.util.List.<ClaimRules.Requested>of()
                    : body.getLines().stream()
                        .map(l -> new ClaimRules.Requested(l.getOrderLineId(), l.getQty()))
                        .toList(),
                body.getReason().getValue(),
                body.getReasonDetail(),
                channel),
            new ClaimService.ReturnExtras(
                body.getFaultCode() == null ? null : body.getFaultCode().getValue(),
                body.getIdentityCheck() == null
                    ? null
                    : body.getIdentityCheck().getMethod().getValue(),
                body.getIdentityCheck() == null ? null : body.getIdentityCheck().getNote(),
                body.getCaseRef()));
    return ResponseEntity.status(HttpStatus.CREATED).body(ClaimMapping.claim(v));
  }

  private static ReturnService.CreateReturn customerReturn(CreateClaimRequest b, String channel) {
    return new ReturnService.CreateReturn(
        b.getOrderId(),
        b.getLines() == null
            ? java.util.List.of()
            : b.getLines().stream()
                .map(l -> new ClaimRules.Requested(l.getOrderLineId(), l.getQty()))
                .toList(),
        b.getReason().getValue(),
        b.getReasonDetail(),
        channel,
        b.getFaultCode() == null ? null : b.getFaultCode().getValue(),
        b.getIdentityCheck() == null ? null : b.getIdentityCheck().getMethod().getValue(),
        b.getIdentityCheck() == null ? null : b.getIdentityCheck().getNote(),
        b.getCaseRef(),
        b.getEvidenceRefs() == null
            ? java.util.List.of()
            : java.util.List.copyOf(b.getEvidenceRefs()),
        b.getPickupNote());
  }

  private static ExchangeService.CreateExchange exchange(CreateClaimRequest b, String channel) {
    return new ExchangeService.CreateExchange(
        b.getOrderId(),
        b.getLines() == null
            ? java.util.List.of()
            : b.getLines().stream()
                .map(
                    l ->
                        new ExchangeRules.Requested(
                            l.getOrderLineId(), l.getQty(), l.getExchangeSku()))
                .toList(),
        b.getReason().getValue(),
        b.getReasonDetail(),
        channel,
        b.getEvidenceRefs() == null
            ? java.util.List.of()
            : java.util.List.copyOf(b.getEvidenceRefs()),
        b.getPickupNote(),
        b.getRedeliveryNote(),
        b.getFaultCode() == null ? null : b.getFaultCode().getValue(),
        b.getIdentityCheck() == null ? null : b.getIdentityCheck().getMethod().getValue(),
        b.getIdentityCheck() == null ? null : b.getIdentityCheck().getNote(),
        b.getCaseRef());
  }

  /** 0.17.0 ADR-0087: 교환 신청 자격(고객 본인 주문). */
  @Override
  public ResponseEntity<ExchangeEligibility> getExchangeEligibility(String orderId) {
    ExchangeService.Eligibility e = exchanges.eligibility(principal(), orderId);
    ExchangeEligibility out =
        new ExchangeEligibility()
            .orderId(e.orderId())
            .exchangeAllowed(e.exchangeAllowed())
            .notAllowedReason(
                e.notAllowedReason() == null
                    ? null
                    : ExchangeEligibility.NotAllowedReasonEnum.fromValue(e.notAllowedReason()))
            // 0.21.0 고객 앱 반품
            .returnAllowed(e.returnNotAllowedReason() == null)
            .returnNotAllowedReason(
                e.returnNotAllowedReason() == null
                    ? null
                    : ExchangeEligibility.ReturnNotAllowedReasonEnum.fromValue(
                        e.returnNotAllowedReason()))
            .returnFeePartial(Math.toIntExact(e.returnFeePartial()))
            .returnFeeFull(Math.toIntExact(e.returnFeeFull()))
            .changeOfMindFee(Math.toIntExact(e.changeOfMindFee()))
            .lines(new java.util.ArrayList<>())
            .unavailable(new java.util.ArrayList<>());
    for (ExchangeService.EligibilityLine l : e.lines()) {
      if (l.unavailableReason() == null) {
        out.addLinesItem(
            new ExchangeEligibilityLinesInner()
                .orderLineId(l.orderLineId())
                .sku(l.sku())
                .productId(l.productId())
                .productName(l.productName())
                .optionLabel(l.optionLabel())
                .imageUrl(l.imageUrl())
                .unitPrice(l.unitPrice())
                .lineAmount(l.lineAmount())
                .handedOverQty(l.deliveredQty())
                .requestableQty(l.requestableQty())
                .bundleSize(l.bundleSize())
                .storageType(
                    l.storageType() == null
                        ? null
                        : ExchangeEligibilityLinesInner.StorageTypeEnum.fromValue(l.storageType()))
                .approvalRequired(l.approvalRequired())
                // 0.18.0 접수 기한(수령시각을 모르면 셋 다 null)
                .receivedAt(ClaimMapping.odt(l.receivedAt()))
                .changeOfMindAllowed(l.changeOfMindAllowed())
                .changeOfMindDeadlineAt(ClaimMapping.odt(l.changeOfMindDeadlineAt()))
                .faultDeadlineAt(ClaimMapping.odt(l.faultDeadlineAt())));
      } else {
        out.addUnavailableItem(
            new ExchangeEligibilityUnavailableInner()
                .orderLineId(l.orderLineId())
                .sku(l.sku())
                .productName(l.productName())
                .optionLabel(l.optionLabel())
                .imageUrl(l.imageUrl())
                .unitPrice(l.unitPrice())
                .lineAmount(l.lineAmount())
                .qty(l.originalQty())
                .reason(
                    ExchangeEligibilityUnavailableInner.ReasonEnum.fromValue(
                        l.unavailableReason())));
      }
    }
    return ResponseEntity.ok(out);
  }

  /** 0.17.0: 교환 증빙 사진 올리기(한 장). */
  @Override
  public ResponseEntity<ClaimEvidencePhoto> uploadClaimEvidencePhoto(
      String idempotencyKey, String xSourceSystem, MultipartFile file) {
    byte[] bytes;
    try {
      bytes = file.getBytes();
    } catch (java.io.IOException e) {
      throw new PmartException(ErrorCode.VALIDATION_FAILED, "사진을 읽을 수 없습니다.");
    }
    var r = photos.upload(principal(), idempotencyKey, xSourceSystem, bytes);
    return ResponseEntity.status(HttpStatus.CREATED)
        .body(
            new ClaimEvidencePhoto()
                .photoId(r.photoId())
                .contentType(ClaimEvidencePhoto.ContentTypeEnum.fromValue(r.contentType()))
                .sizeBytes(r.sizeBytes())
                .uploadedAt(r.uploadedAt().atOffset(java.time.ZoneOffset.UTC)));
  }

  /** 0.17.0: 교환 증빙 사진 본문(공유 캐시 금지). */
  @Override
  public ResponseEntity<Resource> getClaimEvidencePhoto(String photoId) {
    var p = photos.body(principal(), photoId);
    return ResponseEntity.ok()
        .contentType(MediaType.parseMediaType(p.row().contentType()))
        .contentLength(p.row().sizeBytes())
        .eTag("\"" + p.row().sha256() + "\"")
        .cacheControl(CacheControl.maxAge(java.time.Duration.ofHours(1)).cachePrivate())
        .body(new InputStreamResource(p.body()));
  }

  /** 0.10.0 CL-6: 목록 숫자 띠 — 상태별(또는 종류별) 수, 모든 값 0 까지. */
  @Override
  public ResponseEntity<StatusCounts> countClaims(
      @Nullable String orderId,
      @Nullable String customerId,
      @Nullable ClaimType type,
      @Nullable String mfcId,
      String by) {
    boolean byType = "type".equals(by);
    java.util.Map<String, Long> counts =
        claims.counts(
            principal(),
            orderId,
            customerId,
            type == null ? null : type.getValue(),
            mfcId, // 0.13.0 CL-8
            byType);
    java.util.List<String> keys =
        byType
            ? java.util.Arrays.stream(ClaimType.values()).map(ClaimType::getValue).toList()
            : java.util.Arrays.stream(ClaimState.values()).map(ClaimState::getValue).toList();
    StatusCounts out =
        new StatusCounts().asOf(java.time.OffsetDateTime.now(java.time.ZoneOffset.UTC));
    for (String k : keys) {
      out.addCountsItem(
          new StatusCountsCountsInner().key(k).count(counts.getOrDefault(k, 0L)).capped(false));
    }
    return ResponseEntity.ok(out);
  }

  @Override
  public ResponseEntity<Claim> getClaim(String claimId) {
    return ResponseEntity.ok(ClaimMapping.claim(claims.get(principal(), claimId)));
  }

  @Override
  public ResponseEntity<ListClaims200Response> listClaims(
      @Nullable String orderId,
      @Nullable String customerId,
      @Nullable ClaimType type,
      @Nullable ClaimState state,
      @Nullable String mfcId,
      Integer size,
      @Nullable String cursor) {
    ClaimService.Page page =
        claims.list(
            principal(),
            orderId,
            customerId,
            type == null ? null : type.getValue(),
            state == null ? null : state.getValue(),
            mfcId, // 0.13.0 CL-8
            size == null ? 20 : size,
            cursor);
    ListClaims200Response out =
        new ListClaims200Response()
            .items(new java.util.ArrayList<>()) // 빈 목록도 [] (null 아님)
            .page(
                new ListClaims200ResponsePage()
                    .size(page.rows().size())
                    .nextCursor(page.nextCursor()));
    page.rows()
        .forEach(
            r ->
                out.addItemsItem(
                    ClaimMapping.summary(
                        r,
                        page.refunds().getOrDefault(r.claimId(), java.util.List.of()),
                        page.claimSeqs().get(r.claimId()))));
    return ResponseEntity.ok(out);
  }

  @Override
  public ResponseEntity<Claim> createReturnFeePaymentAttempt(
      String claimId, String idempotencyKey, String xSourceSystem) {
    return ResponseEntity.ok(
        ClaimMapping.claim(returns.retryFee(idempotencyKey, xSourceSystem, principal(), claimId)));
  }

  @Override
  public ResponseEntity<Claim> createReturnRecoveryAction(
      String claimId,
      String idempotencyKey,
      String xSourceSystem,
      RecoveryActionRequest body,
      @Nullable Integer xExpectedVersion) {
    return ResponseEntity.ok(
        ClaimMapping.claim(
            returns.recoveryAction(
                idempotencyKey,
                xSourceSystem,
                principal(),
                new ReturnService.RecoveryAction(
                    claimId, body.getAction().getValue(), body.getNote(), body.getFeeRefund()),
                xExpectedVersion)));
  }

  static PmartPrincipal principal() {
    return PmartPrincipal.current()
        .orElseThrow(() -> new PmartException(ErrorCode.FORBIDDEN, "로그인이 필요합니다."));
  }
}
