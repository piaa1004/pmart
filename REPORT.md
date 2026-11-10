# PMart 네이티브 이미지 전환 검증 결과 (2026-11-06)

기준: pmart-backend `3b97707`. JVM = 현재 방식(Jib, eclipse-temurin:21-jdk), 원본 빌드 설정 그대로.
네이티브 = GraalVM CE 25.0.2, musl 완전 정적 링크, `FROM scratch`(실행 파일 + /tmp + 최소 passwd).
실행 환경: 이 PC Docker Desktop(VM 15.9GB), local 프로필, 앱 힙 상한 -Xmx256m. 원본 저장소 수정·커밋·푸시·업로드 없음.

## 1. 빌드·기동
- 36/36 네이티브 빌드 성공. 35/36 정상 기동(UP). eureka-server 는 기동하지만 등록 API(/eureka/apps) 404 → 미지원.
- 네이티브 전환에 필요했던 것
  - 공통(빌드 설정): AOT 에 local 프로필 + config-server 연결, `spring.cloud.refresh.enabled=false`
  - 코드: 7개 서비스 설정 클래스 9곳 `@RefreshScope` 제거(RefreshScope 네이티브 미지원 — 켜면 AOT 실패, 끄면 기동 실패). ADR-0033 실행 중 갱신 → 재시작 반영으로 바뀜
  - config-server: `-H:-AddAllFileSystemProviders`, BouncyCastle 빌드 시점 초기화(DRBG 2개는 실행 시점)
  - eureka-server: 리플렉션 설정 + 트레이싱 에이전트 메타데이터 + 실행 시 `-Djava.home`. 그래도 Jersey 리소스 스캔 불가로 기능 미동작
  - 빌드 메모리: native-image 힙 10GB 필요(7GB 에서 S3 SDK·Redis 사용 앱 등 OOM). 빌드 피크 RSS 6.5~11.7GB, 앱당 3~6분

## 2. 이미지 크기 (logs/sizes.csv)
| | JVM | 네이티브 | 감소 |
|---|---|---|---|
| 앱당 평균 압축(레지스트리 전송) | 317MB | 84MB | -73% |
| 앱당 평균 내용(압축 해제) | 593MB | 242MB | -59% |
| 36개 단순 합계 압축 | 11.4GB | 3.0GB | -73% |
| 36개 실제 저장(공유 레이어 1회) 압축 | **1.09GB** | **3.03GB** | **+178% (네이티브가 더 큼)** |
- JVM 은 베이스 476MB(JDK+Ubuntu)를 36개가 공유, 앱 고유 레이어는 122MB. 네이티브는 공유 레이어가 없어 앱마다 실행 파일 180~290MB.
- 서버 한 대가 서비스 1개를 처음 받을 때: JVM 317MB vs 네이티브 84MB. 같은 서버에 여러 서비스가 모이면 JVM 이 유리해진다.

## 3. 실행 메모리 (logs/mem-*.csv, Docker Desktop 표시값 / 프로세스 anon)
| 시나리오 | JVM | 네이티브 | 감소 |
|---|---|---|---|
| claim profile 앱 18개 합계 | 7,479MB | 2,595MB | -65% |
| 앱당 평균 | 416 / 401MB | 144 / 109MB | |
| claim profile 인프라 포함 전체 | 9,248MB | 4,424MB | -52% |
| 전체 35개 + 인프라 전체 | (미측정: 할당 초과 예상 ~17GB) | 6,229MB | |
- 네이티브 Docker 표시값에는 실행 파일 페이지 캐시(회수 가능)가 포함돼 측정 시점에 따라 앱당 60~270MB 로 흔들린다. 프로세스 메모리(anon)는 50~100MB 로 안정.

## 4. 기동 시간
- 단독: order-service JVM 6.9s → 네이티브 0.89s, config-server 4.3s → 0.41s
- 동시 기동(claim 18개): JVM 앱당 50~72s, 네이티브 1.0~3.0s

## 5. 16GB PC
- 네이티브: 전체(35개+인프라 전체) 6.2GB 측정 → Docker 기본 할당 8GB 에서도 가능, 여유 원하면 .wslconfig 10GB+. 흐름 profile(claim) 은 4.4GB.
- JVM: claim profile 만으로 9.2GB → 기본 8GB 불가, 전체는 16GB PC 에서 불가.
- 단, 네이티브 빌드는 앱당 피크 ~11GB 필요 → 16GB PC 에서 빌드는 빠듯(빌드는 CI/다른 PC 권장).
