package com.pmart.claim.application;

import com.pmart.claim.domain.EvidencePhotoRules;
import com.pmart.claim.domain.ReturnRules;
import com.pmart.claim.infrastructure.ClaimStore;
import com.pmart.claim.infrastructure.EvidencePhotoStore;
import com.pmart.claim.infrastructure.EvidencePhotoStore.PhotoRow;
import com.pmart.common.messaging.RequestIdempotency;
import com.pmart.common.messaging.RequestIdempotency.RequestKey;
import com.pmart.common.security.PmartPrincipal;
import com.pmart.common.web.ErrorCode;
import com.pmart.common.web.PmartException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Clock;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

/**
 * 교환 증빙 사진(0.17.0 — ADR-0087 결정 8, case 문의 사진과 같은 규칙). 고객(또는 대신 접수하는 상담원)이 먼저 한 장씩 올리고 교환 접수의
 * evidenceRefs 로 붙인다. 붙인 사진은 그 클레임을 볼 수 있는 사람(고객 본인·CS_AGENT·OPERATOR_ADMIN), 안 붙은 사진은 올린 사람만. 하루
 * 지나도 붙지 않은 사진은 지운다. 사진 내용·파일 이름은 로그에 남기지 않는다.
 */
@Service
public class EvidencePhotoService {

  public record Photo(PhotoRow row, InputStream body) {}

  private final EvidencePhotoStore store;
  private final ClaimStore claims;
  private final EvidencePhotoStorage storage;
  private final RequestIdempotency idempotency;
  private final Clock clock;

  public EvidencePhotoService(
      EvidencePhotoStore store,
      ClaimStore claims,
      EvidencePhotoStorage storage,
      RequestIdempotency idempotency,
      Clock clock) {
    this.store = store;
    this.claims = claims;
    this.storage = storage;
    this.idempotency = idempotency;
    this.clock = clock;
  }

  /** 사진 한 장(고객·상담원). 같은 Idempotency-Key·같은 본문이면 같은 사진. */
  public PhotoRow upload(PmartPrincipal p, String requestId, String sourceSystem, byte[] bytes) {
    requireUploader(p);
    EvidencePhotoRules.photoProblem(bytes)
        .ifPresent(
            m -> {
              throw new PmartException(
                  "PHOTO_INVALID", HttpStatus.UNPROCESSABLE_CONTENT, m, false, List.of());
            });
    String type = EvidencePhotoRules.photoType(bytes).orElseThrow();
    String sha = sha256(bytes);
    String photoId =
        idempotency
            .execute(
                new RequestKey(sourceSystem, requestId, "uploadClaimEvidencePhoto", p.subject()),
                Map.of("sha256", sha, "size", bytes.length),
                String.class,
                () -> {
                  String id = "CEP-" + UUID.randomUUID();
                  String key = "claim-evidence/" + p.subject() + "/" + id;
                  // 행 먼저 — 본문 올리기가 실패하면 예외로 행도 되돌아간다(case 문의 사진과 같음)
                  store.insert(
                      new PhotoRow(id, p.subject(), key, type, bytes.length, sha, now(), null));
                  storage.put(key, bytes, type);
                  return id;
                })
            .value();
    // 같은 키 재전송인데 그사이 붙지 않은 사진이 정리됐으면 404 — 새 키로 다시 올린다
    return store.find(photoId).orElseThrow(() -> notFound(photoId));
  }

  /** 교환 접수에 사진을 붙인다(호출자 트랜잭션 안). 올린 사람의 아직 안 붙은 사진만 — 하나라도 아니면 422 PHOTO_NOT_FOUND(트랜잭션째 되돌림). */
  void attach(String claimId, String ownerId, List<String> photoIds) {
    if (photoIds.isEmpty()) {
      return;
    }
    if (store.attach(claimId, ownerId, photoIds) != photoIds.size()) {
      throw new PmartException(
          "PHOTO_NOT_FOUND",
          HttpStatus.UNPROCESSABLE_CONTENT,
          "붙일 수 없는 사진이 있습니다(없거나·남의 것이거나·이미 다른 클레임에 붙음).",
          false,
          List.of());
    }
  }

  /** 본문 — 붙은 사진은 그 클레임을 볼 수 있는 사람, 안 붙은 사진은 올린 사람만. 아니면 404. */
  public Photo body(PmartPrincipal p, String photoId) {
    PhotoRow row = store.find(photoId).orElseThrow(() -> notFound(photoId));
    boolean allowed;
    if (row.claimId() == null) {
      allowed = row.ownerId().equals(p.subject());
    } else {
      allowed =
          switch (p.type()) {
            case CUSTOMER ->
                claims
                    .find(row.claimId())
                    .map(c -> p.subject().equals(c.accountId()))
                    .orElse(false);
            case OPERATOR -> ReturnRules.STAFF_ROLES.stream().anyMatch(p::hasRole);
            default -> false;
          };
    }
    if (!allowed) {
      throw notFound(photoId);
    }
    return new Photo(row, storage.get(row.objectKey()));
  }

  /** 클레임에 붙은 사진 ID(붙인 순서) — Claim.evidenceRefs. */
  public List<String> ofClaim(String claimId) {
    return store.ofClaim(claimId);
  }

  /** 붙지 않은 지 하루 지난 사진 정리 — 행을 먼저(아직 안 붙었을 때만) 지우고 본문을 지운다. */
  public int sweepOrphans() {
    int n = 0;
    for (PhotoRow r : store.orphans(now().minus(EvidencePhotoRules.ORPHAN_PHOTO_TTL), 100)) {
      if (store.delete(r.photoId())) {
        storage.delete(r.objectKey());
        n++;
      }
    }
    return n;
  }

  /** 1시간마다(처음은 5분 뒤). 여러 인스턴스가 같이 돌아도 지우기는 멱등이다. */
  @Scheduled(
      initialDelayString = "${pmart.claim.photo-sweep-initial-delay:PT5M}",
      fixedDelayString = "${pmart.claim.photo-sweep-interval:PT1H}")
  public void sweep() {
    try {
      int n = sweepOrphans();
      if (n > 0) {
        org.slf4j.LoggerFactory.getLogger(EvidencePhotoService.class)
            .info("붙지 않은 교환 증빙 사진 {}장 정리", n);
      }
    } catch (RuntimeException e) {
      org.slf4j.LoggerFactory.getLogger(EvidencePhotoService.class)
          .warn("교환 증빙 사진 정리 실패 — 다음에 다시: {}", e.toString());
    }
  }

  private static void requireUploader(PmartPrincipal p) {
    boolean customer = p.type() == PmartPrincipal.PrincipalType.CUSTOMER;
    boolean staff =
        p.type() == PmartPrincipal.PrincipalType.OPERATOR
            && ReturnRules.STAFF_ROLES.stream().anyMatch(p::hasRole);
    if (!customer && !staff) {
      throw new PmartException(ErrorCode.FORBIDDEN, "교환 사진은 고객·고객센터 상담원만 올립니다.");
    }
  }

  private static PmartException notFound(String photoId) {
    return PmartException.notFound("PHOTO_NOT_FOUND", "사진이 없습니다: " + photoId);
  }

  private Instant now() {
    return clock.instant().truncatedTo(ChronoUnit.MICROS);
  }

  private static String sha256(byte[] b) {
    try {
      return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(b));
    } catch (NoSuchAlgorithmException e) {
      throw new IllegalStateException(e);
    }
  }
}
