# PMart 네이티브 빌더(pmart-native-check 에서 가져옴): GraalVM CE 25(native-image) + Temurin 21(Gradle 툴체인) + musl 툴체인·zlib(완전 정적 링크 → FROM scratch)
FROM eclipse-temurin:21-jdk AS t21
FROM ghcr.io/graalvm/native-image-community:25
RUN microdnf install -y findutils tar gzip make && microdnf clean all
COPY --from=t21 /opt/java/openjdk /opt/jdk21
RUN curl -fsSL https://more.musl.cc/10.2.1/x86_64-linux-musl/x86_64-linux-musl-native.tgz | tar -xz -C /opt \
 && curl -fsSL https://zlib.net/fossils/zlib-1.3.1.tar.gz | tar -xz -C /tmp \
 && cd /tmp/zlib-1.3.1 && CC=/opt/x86_64-linux-musl-native/bin/gcc ./configure --prefix=/opt/x86_64-linux-musl-native --static \
 && make -j8 && make install && rm -rf /tmp/zlib-1.3.1
ENV PATH=/opt/x86_64-linux-musl-native/bin:$PATH
RUN printf 'org.gradle.java.installations.paths=/opt/jdk21\norg.gradle.java.installations.auto-download=false\n' > /etc/gradle-init.properties
ENTRYPOINT ["bash"]
