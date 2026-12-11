// claim-service: docs/architecture/service-map.md 참조. 업무 규칙은 domain/application 패키지에.
plugins {
    id("pmart.spring-service")
}

pmartOpenApi {
    basePackage.set("com.pmart.claim")
}

dependencies {
    implementation(project(":libraries:common-web"))
    implementation(project(":libraries:common-observability"))
    implementation(project(":libraries:common-security"))
    implementation(project(":libraries:common-messaging"))
    implementation(libs.bundles.service.kafka)
    implementation(libs.bundles.service.data)
    implementation(libs.bundles.service.observability)
    // 교환 증빙 사진 저장소(0.17.0, ADR-0087): S3 호환(로컬·LAN SeaweedFS). case-service 문의 사진과 같은 방식 — 동기 클라이언트만 쓰므로 netty 는 뺀다
    implementation(platform(libs.aws.sdk.bom))
    implementation(libs.aws.sdk.s3) {
        exclude(group = "software.amazon.awssdk", module = "netty-nio-client")
    }

    testImplementation(project(":libraries:common-test"))
    "integrationTestImplementation"(project(":libraries:common-test"))
    "integrationTestImplementation"(libs.wiremock.spring.boot) // order·payment·auth 응답 고정
    "integrationTestImplementation"(libs.spring.boot.starter.jdbc) // 시험에서 Outbox·환불 행 확인
    "integrationTestImplementation"(libs.bundles.service.kafka) // 시험에서 OrderCancelled·RefundResult·WorkStopResult 를 토픽에 흘림
}
