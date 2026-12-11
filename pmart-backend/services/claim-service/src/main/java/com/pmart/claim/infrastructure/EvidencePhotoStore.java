package com.pmart.claim.infrastructure;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.time.Instant;
import java.util.List;
import java.util.Optional;
import org.jspecify.annotations.Nullable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

/** 교환 증빙 사진 메타(V9 {@code claim_evidence_photo}, 0.17.0 — case 문의 사진과 같은 꼴). 본문은 저장소. */
@Repository
public class EvidencePhotoStore {

  public record PhotoRow(
      String photoId,
      String ownerId,
      String objectKey,
      String contentType,
      long sizeBytes,
      String sha256,
      Instant uploadedAt,
      @Nullable String claimId) {}

  private static final String COLS =
      "photo_id, owner_id, object_key, content_type, size_bytes, sha256, uploaded_at, claim_id";

  private final JdbcTemplate jdbc;

  public EvidencePhotoStore(JdbcTemplate jdbc) {
    this.jdbc = jdbc;
  }

  public void insert(PhotoRow r) {
    jdbc.update(
        "INSERT INTO claim_evidence_photo ("
            + COLS
            + ", sort_order) VALUES (?, ?, ?, ?, ?, ?, ?, NULL, NULL)",
        r.photoId(),
        r.ownerId(),
        r.objectKey(),
        r.contentType(),
        r.sizeBytes(),
        r.sha256(),
        Timestamp.from(r.uploadedAt()));
  }

  public Optional<PhotoRow> find(String photoId) {
    return jdbc
        .query(
            "SELECT " + COLS + " FROM claim_evidence_photo WHERE photo_id = ?", this::row, photoId)
        .stream()
        .findFirst();
  }

  /** 클레임에 붙은 사진 ID(붙인 순서). */
  public List<String> ofClaim(String claimId) {
    return jdbc.queryForList(
        "SELECT photo_id FROM claim_evidence_photo WHERE claim_id = ? ORDER BY sort_order",
        String.class,
        claimId);
  }

  /** 내가 올리고 아직 붙지 않은 사진만 붙인다. 붙인 장수(요청 수와 다르면 호출 쪽이 트랜잭션째 되돌린다). */
  public int attach(String claimId, String ownerId, List<String> photoIds) {
    int n = 0;
    for (int i = 0; i < photoIds.size(); i++) {
      n +=
          jdbc.update(
              "UPDATE claim_evidence_photo SET claim_id = ?, sort_order = ?"
                  + " WHERE photo_id = ? AND owner_id = ? AND claim_id IS NULL",
              claimId,
              i,
              photoIds.get(i),
              ownerId);
    }
    return n;
  }

  /** 붙지 않은 채 before 보다 먼저 올린 사진. */
  public List<PhotoRow> orphans(Instant before, int limit) {
    return jdbc.query(
        "SELECT "
            + COLS
            + " FROM claim_evidence_photo WHERE claim_id IS NULL AND uploaded_at < ?"
            + " ORDER BY uploaded_at LIMIT ?",
        this::row,
        Timestamp.from(before),
        limit);
  }

  /** 아직 안 붙은 사진 행만 지운다 — 지웠으면 true. */
  public boolean delete(String photoId) {
    return jdbc.update(
            "DELETE FROM claim_evidence_photo WHERE photo_id = ? AND claim_id IS NULL", photoId)
        == 1;
  }

  private PhotoRow row(ResultSet rs, int n) throws SQLException {
    return new PhotoRow(
        rs.getString("photo_id"),
        rs.getString("owner_id"),
        rs.getString("object_key"),
        rs.getString("content_type"),
        rs.getLong("size_bytes"),
        rs.getString("sha256"),
        rs.getTimestamp("uploaded_at").toInstant(),
        rs.getString("claim_id"));
  }
}
