package com.pmart.integration.application;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;

class DocsPropertiesTest {

  @Test
  void defaultsAndIncludedFiles() {
    var p =
        new DocsProperties(
            "code-and-pick/pmart-all-docs",
            null,
            null,
            null,
            null,
            null,
            null,
            0,
            null,
            null,
            -1,
            null);
    assertThat(p.branch()).isEqualTo("main");
    assertThat(p.githubApiUrl()).isEqualTo("https://api.github.com");
    assertThat(p.retries()).isZero();
    assertThat(p.included("operator/mfc/01-a.md")).isTrue();
    assertThat(p.included("operator/mfc/README.md")).isFalse();
    assertThat(p.included("README.md")).isFalse();
    assertThat(p.included(".gitattributes")).isFalse();
    assertThat(p.chunkingConfigured()).isFalse();
    assertThat(p.documentPath("operator/mfc/01-a.md")).isEqualTo("operator/mfc/01-a.md");
  }

  /** 한 저장소(piaa1004/pmart): 문서는 pmart-all-docs/ 폴더 안 — 그 밖 파일은 건너뛰고, 문서 식별자는 접두어를 뗀 경로. */
  @Test
  void pathPrefixLimitsFilesAndStripsDocumentPath() {
    var p =
        new DocsProperties(
            "piaa1004/pmart",
            null,
            null,
            null,
            null,
            null,
            null,
            0,
            null,
            null,
            0,
            "/pmart-all-docs");
    assertThat(p.pathPrefix()).isEqualTo("pmart-all-docs/");
    assertThat(p.included("pmart-all-docs/operator/mfc/01-a.md")).isTrue();
    assertThat(p.included("pmart-all-docs/customer/faq/01-q.md")).isTrue();
    assertThat(p.included("pmart-all-docs/operator/mfc/README.md")).isFalse();
    assertThat(p.included("pmart-backend/docs/adr/0095-x.md")).isFalse();
    assertThat(p.included("operator/mfc/01-a.md")).isFalse();
    assertThat(p.documentPath("pmart-all-docs/operator/mfc/01-a.md"))
        .isEqualTo("operator/mfc/01-a.md");
    assertThat(p.documentPath("pmart-all-docs/customer/customer_app/01.md"))
        .isEqualTo("customer/customer_app/01.md");
  }
}
