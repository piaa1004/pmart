package com.pmart.claim.infrastructure;

import com.pmart.claim.application.EvidencePhotoStorage;
import com.pmart.common.web.PmartException;
import java.io.InputStream;
import java.net.URI;
import java.util.concurrent.atomic.AtomicBoolean;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnExpression;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import software.amazon.awssdk.auth.credentials.AwsBasicCredentials;
import software.amazon.awssdk.auth.credentials.StaticCredentialsProvider;
import software.amazon.awssdk.core.exception.SdkException;
import software.amazon.awssdk.core.sync.RequestBody;
import software.amazon.awssdk.regions.Region;
import software.amazon.awssdk.services.s3.S3Client;
import software.amazon.awssdk.services.s3.S3ClientBuilder;
import software.amazon.awssdk.services.s3.model.NoSuchKeyException;
import software.amazon.awssdk.services.s3.model.S3Exception;

/**
 * 교환 증빙 사진 저장소(case 문의 사진 {@code InquiryPhotoStorageConfig} 와 같은 방식 — ADR-0016, 0.17.0). 버킷({@code
 * pmart.storage.s3.bucket})이 있을 때만 S3 를 쓴다. 버킷이 없으면 사진 API 만 503(교환 접수 자체는 그대로 — 고객 사유 교환은 사진 없이
 * 된다). case 와 달리 버킷은 있는데 자격 증명이 없으면 기동을 멈추지 않고 사진만 503(경고) — 클레임 기능 전체가 사진 설정 하나로 멈추지 않게.
 */
@Configuration(proxyBeanMethods = false)
@EnableConfigurationProperties(S3Properties.class)
class EvidencePhotoStorageConfig {

  private static final Logger log = LoggerFactory.getLogger(EvidencePhotoStorageConfig.class);

  @Configuration(proxyBeanMethods = false)
  @ConditionalOnExpression("!'${pmart.storage.s3.bucket:}'.isBlank()")
  static class Enabled {

    @Bean
    EvidencePhotoStorage evidencePhotoStorage(S3Properties p) {
      if (blank(p.accessKey()) || blank(p.secretKey())) {
        log.warn("교환 사진 저장소 자격 증명(pmart.storage.s3.access-key·secret-key)이 없습니다 — 사진 API 만 503");
        return unavailable("pmart.storage.s3.access-key·secret-key 없음");
      }
      S3ClientBuilder b =
          S3Client.builder()
              .region(Region.of(p.region()))
              .credentialsProvider(
                  StaticCredentialsProvider.create(
                      AwsBasicCredentials.create(p.accessKey(), p.secretKey())))
              .forcePathStyle(p.pathStyle());
      if (!blank(p.endpoint())) {
        b.endpointOverride(URI.create(p.endpoint()));
      }
      S3Client client = b.build();
      String bucket = p.bucket();
      // 저장소가 안 닿으면(꺼짐·네트워크) 기동은 계속한다 — 사진만 503, 첫 올리기 때 다시 확인한다.
      // 닿았는데 버킷을 못 쓰면(권한·버킷 없음 + 만들기 꺼짐) 설정 오류라 기동 실패(case 와 같음).
      AtomicBoolean ready = new AtomicBoolean(false);
      try {
        ensureBucket(client, p);
        ready.set(true);
      } catch (S3Exception e) {
        client.close();
        throw new IllegalStateException(
            "교환 사진 버킷 '" + bucket + "' 을 쓸 수 없습니다(HTTP " + e.statusCode() + ")", e);
      } catch (SdkException e) {
        log.warn("교환 사진 저장소에 닿지 않습니다 — 사진만 503, 첫 올리기 때 다시 확인: {}", e.toString());
      }
      return new EvidencePhotoStorage() {
        @Override
        public void put(String key, byte[] bytes, String contentType) {
          try {
            if (!ready.get()) {
              ensureBucket(client, p);
              ready.set(true);
            }
            client.putObject(
                r ->
                    r.bucket(bucket)
                        .key(key)
                        .contentType(contentType)
                        .contentLength((long) bytes.length),
                RequestBody.fromBytes(bytes));
          } catch (SdkException e) {
            throw PmartException.dependencyUnavailable("사진 저장소에 연결할 수 없습니다.", e);
          }
        }

        @Override
        public InputStream get(String key) {
          try {
            return client.getObject(r -> r.bucket(bucket).key(key));
          } catch (NoSuchKeyException e) {
            throw PmartException.notFound("PHOTO_NOT_FOUND", "사진이 없습니다.");
          } catch (SdkException e) {
            throw PmartException.dependencyUnavailable("사진 저장소에 연결할 수 없습니다.", e);
          }
        }

        @Override
        public boolean delete(String key) {
          try {
            client.deleteObject(r -> r.bucket(bucket).key(key));
            return true;
          } catch (SdkException e) {
            // key 에 고객·직원 ID 가 있어 남기지 않는다
            log.warn("교환 사진 객체 지우기 실패 — 버킷에 참조 없이 남음: {}", e.getClass().getSimpleName());
            return false;
          }
        }
      };
    }
  }

  /** 버킷 미설정: 사진만 503. */
  @Configuration(proxyBeanMethods = false)
  @ConditionalOnExpression("'${pmart.storage.s3.bucket:}'.isBlank()")
  static class Disabled {
    @Bean
    EvidencePhotoStorage unavailableEvidencePhotoStorage() {
      return unavailable("pmart.storage.s3.bucket 없음");
    }
  }

  static EvidencePhotoStorage unavailable(String why) {
    return new EvidencePhotoStorage() {
      @Override
      public void put(String key, byte[] bytes, String contentType) {
        throw down();
      }

      @Override
      public InputStream get(String key) {
        throw down();
      }

      @Override
      public boolean delete(String key) {
        return false;
      }

      private PmartException down() {
        return PmartException.dependencyUnavailable(
            "사진 저장소가 설정되지 않았습니다.", new IllegalStateException(why));
      }
    };
  }

  /** 버킷이 있는지 보고, 없으면(404) 만들기가 켜졌을 때만 만든다. */
  static void ensureBucket(S3Client client, S3Properties p) {
    try {
      client.headBucket(b -> b.bucket(p.bucket()));
    } catch (S3Exception e) {
      if (e.statusCode() != 404 || !p.createBucket()) {
        throw e;
      }
      client.createBucket(b -> b.bucket(p.bucket()));
    }
  }

  private static boolean blank(String s) {
    return s == null || s.isBlank();
  }
}
