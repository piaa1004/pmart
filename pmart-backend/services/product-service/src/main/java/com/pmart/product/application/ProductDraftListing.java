package com.pmart.product.application;

import com.pmart.common.web.ErrorCode;
import com.pmart.common.web.PmartException;
import com.pmart.product.infrastructure.DraftStore;
import com.pmart.product.infrastructure.DraftStore.SummaryRow;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import org.jspecify.annotations.Nullable;
import org.springframework.stereotype.Service;

/**
 * 상품 초안 목록(0.8.0 — 백오피스 "등록 진행 중", 클라이언트 BR-26). 운영자만(초안 조회와 같은 권한). 최근 바뀐 순 (updatedAt·draftId
 * 내림차순) keyset 커서. 기본은 일괄 등록 배치에 속하지 않은 초안만.
 */
@Service
public class ProductDraftListing {

  /** 계약 순서 그대로. */
  public static final List<String> STATES = List.of("DRAFT", "SUBMITTED", "APPLIED", "REJECTED");

  public record Page(List<SummaryRow> rows, @Nullable String nextCursor) {}

  private final DraftStore store;

  public ProductDraftListing(DraftStore store) {
    this.store = store;
  }

  public Page list(
      @Nullable List<String> states, boolean includeBatch, int size, @Nullable String cursor) {
    Operator.require();
    List<String> wanted = new ArrayList<>();
    if (states != null) {
      for (String raw : states) {
        for (String s : raw.split(",")) {
          String v = s.strip();
          if (v.isEmpty()) {
            continue;
          }
          if (!STATES.contains(v)) {
            throw new PmartException(
                ErrorCode.VALIDATION_FAILED,
                "모르는 초안 상태입니다: " + v,
                List.of(
                    new PmartException.Detail("state", "DRAFT·SUBMITTED·APPLIED·REJECTED 중 하나")));
          }
          if (!wanted.contains(v)) {
            wanted.add(v);
          }
        }
      }
    }
    Instant afterAt = null;
    String afterId = null;
    if (cursor != null && !cursor.isBlank()) {
      try {
        String decoded = new String(Base64.getUrlDecoder().decode(cursor), StandardCharsets.UTF_8);
        int bar = decoded.indexOf('|');
        afterAt = Instant.parse(decoded.substring(0, bar));
        afterId = decoded.substring(bar + 1);
      } catch (RuntimeException e) {
        throw new PmartException(ErrorCode.VALIDATION_FAILED, "커서가 올바르지 않습니다.");
      }
    }
    int limit = Math.max(1, Math.min(size, 200));
    List<SummaryRow> rows = store.summaries(wanted, includeBatch, afterAt, afterId, limit + 1);
    String next = null;
    if (rows.size() > limit) {
      rows = rows.subList(0, limit);
      SummaryRow last = rows.get(limit - 1);
      next =
          Base64.getUrlEncoder()
              .withoutPadding()
              .encodeToString(
                  (last.updatedAt() + "|" + last.draftId()).getBytes(StandardCharsets.UTF_8));
    }
    return new Page(List.copyOf(rows), next);
  }
}
