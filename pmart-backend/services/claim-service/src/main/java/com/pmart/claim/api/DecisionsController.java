package com.pmart.claim.api;

import com.pmart.claim.api.generated.DecisionsApi;
import com.pmart.claim.api.generated.model.ClaimDecisionRequest;
import com.pmart.claim.api.generated.model.CreateClaimDecision202Response;
import com.pmart.claim.application.ExchangeService;
import java.time.ZoneOffset;
import org.jspecify.annotations.Nullable;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.RestController;

/**
 * 계약 DecisionsApi — 심사 결정은 지금 교환(EXCHANGE)의 상담원 승인 대기만(0.17.0, ADR-0087 결정 3 — {@link
 * ExchangeService}). 결정 결과 조회(GET …/decisions/{requestId})는 인터페이스 default 가 501 을 돌려준다. 업무 규칙은
 * application/domain 에 두고 여기서는 요청·응답 변환만 한다.
 */
@RestController
public class DecisionsController implements DecisionsApi {

  private final ExchangeService exchanges;

  public DecisionsController(ExchangeService exchanges) {
    this.exchanges = exchanges;
  }

  @Override
  public ResponseEntity<CreateClaimDecision202Response> createClaimDecision(
      String claimId,
      String idempotencyKey,
      String xSourceSystem,
      ClaimDecisionRequest body,
      @Nullable Integer xExpectedVersion) {
    ExchangeService.DecisionResult r =
        exchanges.decide(
            idempotencyKey,
            xSourceSystem,
            ClaimsController.principal(),
            new ExchangeService.Decision(
                claimId,
                body.getLines().stream()
                    .map(
                        l ->
                            new com.pmart.claim.domain.ExchangeRules.LineDecision(
                                l.getClaimLineId(),
                                l.getDecision().getValue(),
                                l.getApprovedQty(), // 0.18.0 부분 승인
                                l.getRejectReason()))
                    .toList(),
                body.getNote()),
            xExpectedVersion);
    return ResponseEntity.status(HttpStatus.ACCEPTED)
        .body(
            new CreateClaimDecision202Response()
                .status(CreateClaimDecision202Response.StatusEnum.APPLIED)
                .requestId(idempotencyKey)
                .resultId(r.claimId())
                .version(r.version())
                .occurredAt(r.at().atOffset(ZoneOffset.UTC)));
  }
}
