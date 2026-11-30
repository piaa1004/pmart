// 앱 빌드가 시작될 때 생성 API 코드(packages/pmart_api/gen, git 에 넣지 않음)가 지금 백엔드 계약과 같은지 본다(2026-11-30).
// 다르면 무엇이 다른지와 다시 만들 명령을 찍는다. 빌드는 막지 않는다 — 앱이 쓰지 않는 부분만 바뀌었을 수도 있다.
// 비교는 tools/gen_api.dart --check 가 한다. 앱 android/app/build.gradle.kts 에서
//   extra["pmartApp"] = "mfc"; apply(from = "../../../../tools/gen_check.gradle.kts")
import java.util.Properties

val pmartApp = extra["pmartApp"] as String
// android/app → android → <앱> → apps → 저장소 루트
val repoRoot = project.projectDir.resolve("../../../..").canonicalFile
val flutterSdk = Properties()
    .apply { rootProject.file("local.properties").takeIf { it.exists() }?.reader()?.use { load(it) } }
    .getProperty("flutter.sdk")
val isWindows = System.getProperty("os.name").startsWith("Windows")
val dart = flutterSdk?.let { "$it/bin/dart" + if (isWindows) ".bat" else "" } ?: "dart"

runCatching {
    val r = providers.exec {
        workingDir = repoRoot
        commandLine(
            (if (isWindows) listOf("cmd", "/c") else emptyList()) +
                listOf(dart, "tools/gen_api.dart", "--check", "--app=$pmartApp"),
        )
        isIgnoreExitValue = true
    }
    if (r.result.get().exitValue != 0) {
        // flutter build 는 Gradle 을 -q 로 돌려 warn 이 숨는다 → quiet 로 찍는다
        logger.quiet("\n⚠ " + r.standardOutput.asText.get().trim() + "\n")
    }
}.onFailure { logger.quiet("⚠ 생성 API 코드 확인(gen_api --check)을 못 돌렸다: ${it.message}") }
