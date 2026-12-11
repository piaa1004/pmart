# pmart-native-check

GraalVM Native 이미지로 바꿨을 때 크기와 기동이 어떻게 달라지는지 잰 기록입니다(2026-11-06). `pmart-native` 의 빌더·패치는 이 결과에서 출발했습니다.

| 파일 | 내용 |
|---|---|
| `REPORT.md` | 측정 결과(크기·기동 시간·실패 원인) |
| `GUIDE-16GB-native-build-and-run.md` | 16GB 노트북에서 빌드·실행하는 순서 |
| `scripts/native-build.sh <앱>` | GraalVM 25 + musl 정적 빌드 → `FROM scratch` 이미지 |
| `scripts/jvm-build.sh <앱>` | 비교용 JVM 이미지(Jib, Temurin 21) |
| `runtime/` | 측정용 compose(키는 실행할 때 환경변수로만 넣음) |

- 원본 코드는 고치지 않고, 복사본에서만 `@RefreshScope` 를 뺐습니다(7개 서비스 설정 클래스 9곳 — Native 에서 지원하지 않아 AOT·기동이 실패).
