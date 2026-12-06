# pmart-native-check (네이티브 이미지 크기·실행 검증 전용, 두 저장소와 별개)
- 원본 pmart-backend·pmart-clients 는 읽기만 한다. 커밋·푸시·레지스트리 업로드 금지.
- 빌드 소스: Docker 볼륨 pmn-work (원본 HEAD 복사본, git remote 없음, build-logic 에 native 플러그인만 추가)
- scripts/native-build.sh <app>  : GraalVM 25 + musl 정적 → FROM scratch 이미지 pmn/<app>:native
- scripts/jvm-build.sh <app>     : 현재 방식(Jib, Temurin 21 JDK) → 로컬 tar → pmn/<app>:jvm (업로드 없음)
- runtime/ : compose(프로젝트 pmart-native). 키는 실행 시 ../pmart-backend/deploy/lan/.secrets 에서 환경변수로만 주입
- [코드 변경, 복사본 pmn-work 만] 2026-11-06: 7개 서비스 설정 클래스 9곳의 @RefreshScope 제거(네이티브 미지원 — AOT 실패 또는 refresh 스코프 없음으로 기동 실패).
  대상: auth(Customer/Guest/OperatorProperties), cart, claim, customer, delivery-capacity, mfc-capacity, order-orchestration 의 *Properties
