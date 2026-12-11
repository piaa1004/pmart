package com.pmart.claim.application;

import java.io.InputStream;

/** 교환 증빙 사진 본문 저장소(S3 호환 — case 문의 사진과 같은 방식, 0.17.0). 실패는 503 DEPENDENCY_UNAVAILABLE. */
public interface EvidencePhotoStorage {

  void put(String key, byte[] bytes, String contentType);

  /** 본문. 없으면 404 PHOTO_NOT_FOUND. */
  InputStream get(String key);

  /** 지우기. 실패하면 false(버킷에 참조 없이 남음). */
  boolean delete(String key);
}
