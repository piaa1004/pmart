import 'package:dio/dio.dart';
import 'package:pmart_api_review/pmart_api_review.dart' as api;
import 'package:pmart_core/pmart_core.dart';

import '../../../shared/providers.dart' show sourceSystem;
import '../domain/reviews.dart';

/// 리뷰 자격·작성·조회(`review-service` 계약). 실패는 [PmartFailure] 로 던진다(빈 목록으로 바꾸지 않는다).
///
/// review-service 0.2.0(2026-11-16 LAN 배포). 자격은 배송 완료(라이더 전달 완료 사진) 뒤에 생긴다.
abstract interface class ReviewsRepository {
  /// `GET /me/review-eligibilities`. [orderId]·[state] 로 좁힌다.
  Future<EligibilityPage> eligibilities({
    String? orderId,
    ReviewState? state,
    String? cursor,
  });

  /// `POST /reviews`. 같은 키·같은 본문 재전송은 같은 리뷰를 돌려줘야 한다(멱등).
  /// [photoIds] 는 [uploadPhoto] 가 돌려준 사진(리뷰당 5장).
  Future<ReviewView> create({
    required String orderLineId,
    required int rating,
    String? text,
    List<String> photoIds = const [],
    required IdempotencyKey key,
  });

  /// `POST /review-photos`(multipart `file`). 한 장씩. 같은 키 재전송은 같은 photoId.
  Future<UploadedReviewPhoto> uploadPhoto(
    ReviewPhotoFile photo, {
    required IdempotencyKey key,
  });

  /// `GET /reviews/{reviewId}`.
  Future<ReviewView> get(String reviewId);

  /// `PATCH /reviews/{reviewId}`(`X-Expected-Version`). 바꿀 것만 보낸다 — null 은 빼고 보낸다.
  /// [photoIds] 를 보내면 그 목록으로 바뀐다(사진을 그대로 두려면 null).
  Future<ReviewView> update(
    String reviewId, {
    required int expectedVersion,
    int? rating,
    String? text,
    List<String>? photoIds,
    required IdempotencyKey key,
  });

  /// `DELETE /reviews/{reviewId}`. 204(이미 삭제여도 204 — 멱등). 삭제 뒤 같은 품목은 다시 쓸 수 없다.
  Future<void> delete(String reviewId, {required IdempotencyKey key});

  /// `GET /products/{productId}/reviews`. [sku] 옵션 하나로 거르기·추천순(review 0.6.0, BR-76).
  Future<ProductReviewPage> productReviews(
    String productId, {
    String? cursor,
    ReviewSort sort = ReviewSort.newest,
    bool withPhotoOnly = false,
    String? sku,
  });

  /// 도움돼요 누르기([on] true — `PUT /reviews/{id}/helpful`)·취소(`DELETE`) — 회원만, 같은 [key] 는 같은 결과(review 0.6.0).
  /// 내 리뷰 422 `HELPFUL_OWN_REVIEW`, 삭제된 리뷰 409 `REVIEW_NOT_PUBLISHED`.
  Future<HelpfulResult> setHelpful(
    String reviewId, {
    required bool on,
    required IdempotencyKey key,
  });

  /// 리뷰 신고(`POST /reviews/{id}/reports`, review 0.7.0 BR-90) — 회원만, 같은 [key] 는 같은 결과.
  /// 서버가 바로 기록한다(APPLIED). 거절은 [ProblemFailure]: 409 `ALREADY_REPORTED`, 422 `REPORT_OWN_REVIEW`,
  /// 404 `REVIEW_NOT_FOUND`. 확정이 아니면 [UnknownResultFailure](같은 키로 다시).
  Future<void> report(
    String reviewId, {
    required ReviewReportReason reason,
    String? detail,
    required IdempotencyKey key,
  });
}

final class ApiReviewsRepository implements ReviewsRepository {
  ApiReviewsRepository(Dio dio)
    : _eligibilities = api.PmartApiReview(dio: dio).getEligibilitiesApi(),
      _reviews = api.PmartApiReview(dio: dio).getReviewsApi(),
      _photos = api.PmartApiReview(dio: dio).getPhotosApi();

  final api.EligibilitiesApi _eligibilities;
  final api.ReviewsApi _reviews;
  final api.PhotosApi _photos;

  @override
  Future<EligibilityPage> eligibilities({
    String? orderId,
    ReviewState? state,
    String? cursor,
  }) async {
    final res = await pmartGuard(
      () => _eligibilities.listMyReviewEligibilities(
        orderId: orderId,
        state: switch (state) {
          null => null,
          ReviewState.eligible => api.ReviewState.REV_ELIGIBLE,
          ReviewState.submitPending => api.ReviewState.SUBMIT_PENDING,
          ReviewState.published => api.ReviewState.PUBLISHED,
          ReviewState.locked => api.ReviewState.LOCKED,
          ReviewState.deleted => api.ReviewState.DELETED,
          ReviewState.expired => api.ReviewState.EXPIRED,
          ReviewState.blockedByClaim => api.ReviewState.REV_BLOCKED_CLAIM,
          ReviewState.unknown => null,
        },
        cursor: cursor,
      ),
    );
    final body =
        res.data ??
        (throw const ContractViolationFailure('Eligibility 목록 본문 없음'));
    return eligibilityPageFromContract(body);
  }

  @override
  Future<ReviewView> create({
    required String orderLineId,
    required int rating,
    String? text,
    List<String> photoIds = const [],
    required IdempotencyKey key,
  }) async {
    final res = await pmartGuard(
      () => _reviews.createReview(
        idempotencyKey: key.value,
        xSourceSystem: sourceSystem,
        createReviewRequest: api.CreateReviewRequest(
          orderLineId: orderLineId,
          rating: rating,
          text: text,
          photoIds: photoIds.isEmpty ? null : photoIds,
        ),
        extra: commandOptions(key).extra,
      ),
    );
    return reviewFromContract(
      res.data ?? (throw UnknownResultFailure(requestId: key.value)),
    );
  }

  @override
  Future<UploadedReviewPhoto> uploadPhoto(
    ReviewPhotoFile photo, {
    required IdempotencyKey key,
  }) async {
    final res = await pmartGuard(
      () => _photos.uploadReviewPhoto(
        idempotencyKey: key.value,
        xSourceSystem: sourceSystem,
        file: MultipartFile.fromBytes(photo.bytes, filename: photo.name),
        extra: commandOptions(key).extra,
      ),
    );
    final body = res.data ?? (throw UnknownResultFailure(requestId: key.value));
    return UploadedReviewPhoto(photoId: body.photoId, url: body.url);
  }

  @override
  Future<ReviewView> get(String reviewId) async {
    final res = await pmartGuard(() => _reviews.getReview(reviewId: reviewId));
    return reviewFromContract(
      res.data ?? (throw const ContractViolationFailure('Review 본문 없음')),
    );
  }

  @override
  Future<ReviewView> update(
    String reviewId, {
    required int expectedVersion,
    int? rating,
    String? text,
    List<String>? photoIds,
    required IdempotencyKey key,
  }) async {
    final res = await pmartGuard(
      () => _reviews.updateReview(
        reviewId: reviewId,
        idempotencyKey: key.value,
        xSourceSystem: sourceSystem,
        xExpectedVersion: expectedVersion,
        updateReviewRequest: api.UpdateReviewRequest(
          rating: rating,
          text: text,
          photoIds: photoIds,
        ),
        extra: commandOptions(key, expectedVersion: expectedVersion).extra,
      ),
    );
    return reviewFromContract(
      res.data ?? (throw UnknownResultFailure(requestId: key.value)),
    );
  }

  @override
  Future<void> delete(String reviewId, {required IdempotencyKey key}) async {
    await pmartGuard(
      () => _reviews.deleteReview(
        reviewId: reviewId,
        idempotencyKey: key.value,
        xSourceSystem: sourceSystem,
        extra: commandOptions(key).extra,
      ),
    );
  }

  @override
  Future<ProductReviewPage> productReviews(
    String productId, {
    String? cursor,
    ReviewSort sort = ReviewSort.newest,
    bool withPhotoOnly = false,
    String? sku,
  }) async {
    final res = await pmartGuard(
      () => _reviews.listProductReviews(
        productId: productId,
        cursor: cursor,
        sort: switch (sort) {
          ReviewSort.recommended => 'RECOMMENDED',
          ReviewSort.newest => 'NEWEST',
          ReviewSort.ratingDesc => 'RATING_DESC',
          ReviewSort.ratingAsc => 'RATING_ASC',
        },
        withPhotoOnly: withPhotoOnly,
        sku: sku,
      ),
    );
    final body =
        res.data ?? (throw const ContractViolationFailure('리뷰 목록 본문 없음'));
    return productReviewPageFromContract(body);
  }

  @override
  Future<HelpfulResult> setHelpful(
    String reviewId, {
    required bool on,
    required IdempotencyKey key,
  }) async {
    final res = await pmartGuard(
      () => on
          ? _reviews.markReviewHelpful(
              reviewId: reviewId,
              idempotencyKey: key.value,
              xSourceSystem: sourceSystem,
              extra: commandOptions(key).extra,
            )
          : _reviews.unmarkReviewHelpful(
              reviewId: reviewId,
              idempotencyKey: key.value,
              xSourceSystem: sourceSystem,
              extra: commandOptions(key).extra,
            ),
    );
    // 2xx 인데 본문이 없으면 반영됐는지 모른다 — 같은 키로 다시 보내 확인한다.
    final r = res.data ?? (throw UnknownResultFailure(requestId: key.value));
    return (count: r.helpfulCount, helped: r.helpedByMe);
  }

  @override
  Future<void> report(
    String reviewId, {
    required ReviewReportReason reason,
    String? detail,
    required IdempotencyKey key,
  }) async {
    final res = await pmartGuard(
      () => _reviews.reportReview(
        reviewId: reviewId,
        idempotencyKey: key.value,
        xSourceSystem: sourceSystem,
        extra: commandOptions(key).extra,
        reportReviewRequest: api.ReportReviewRequest(
          reason: api.ReportReason.values.firstWhere(
            (v) => v.value == reason.wire,
          ),
          detail: reason == ReviewReportReason.other ? detail : null,
        ),
      ),
    );
    // 서버가 확정(APPLIED)했을 때만 접수로 본다. 그 밖·본문 없음은 결과 모름 — 같은 키로 다시.
    if (res.data?.status.value != 'APPLIED') {
      throw UnknownResultFailure(requestId: key.value);
    }
  }
}

EligibilityPage eligibilityPageFromContract(
  api.ListMyReviewEligibilities200Response body,
) => EligibilityPage(
  items: [
    for (final e in body.items)
      // 주문·품목 식별이 없으면 작성 대상으로 쓸 수 없다. 추측해 채우지 않고 뺀다.
      if ((e.orderId, e.orderLineId) case (final String o, final String l))
        ReviewEligibility(
          orderId: o,
          orderLineId: l,
          sku: e.sku,
          productId: e.productId,
          productName: switch (e.productName) {
            final n? when n.trim().isNotEmpty => n,
            _ => null,
          },
          deliveredAt: e.deliveredAt,
          eligibleUntil: e.eligibleUntil,
          state: reviewStateFromWire(e.state?.value),
          reviewId: e.reviewId,
          orderedAt: e.orderedAt,
          mfcName: _text(e.mfcName),
          imageUrl: _text(e.imageUrl),
          optionLabel: _text(e.optionLabel),
          orderWritableCount: e.orderWritableCount,
        ),
  ],
  nextCursor: body.page.nextCursor,
  counts: ReviewCounts(
    writable: body.counts.writable,
    written: body.counts.written,
  ),
);

String? _text(String? v) => (v == null || v.trim().isEmpty) ? null : v;

ProductReviewPage productReviewPageFromContract(
  api.ListProductReviews200Response body,
) => ProductReviewPage(
  items: [
    for (final r in body.items ?? const <api.Review>[]) reviewFromContract(r),
  ],
  nextCursor: body.page?.nextCursor,
  averageRating: body.summary?.averageRating?.toDouble(),
  reviewCount: body.summary?.reviewCount,
);

ReviewView reviewFromContract(api.Review r) => ReviewView(
  reviewId: r.reviewId,
  productId: r.productId,
  sku: r.sku,
  authorMasked: r.authorMasked,
  rating: r.rating,
  text: r.text,
  photos: [
    for (final p in r.photos ?? const <api.ReviewPhotosInner>[])
      // photoId 가 없으면 수정 때 쓸 수 없다. 추측해 채우지 않고 뺀다.
      if (p.photoId case final id?) ReviewPhotoRef(photoId: id, url: p.url),
  ],
  state: reviewStateFromWire(r.state.value),
  version: r.version,
  createdAt: r.createdAt,
  editableUntil: r.editableUntil,
  updatedAt: r.updatedAt,
  // review 0.6.0(BR-76): 도움돼요 수·내가 눌렀는지(회원 토큰이 있을 때만 — 비회원은 null).
  helpfulCount: r.helpfulCount,
  repurchased: r.repurchased,
  helpedByMe: r.helpedByMe,
  reportedByMe: r.reportedByMe,
);
