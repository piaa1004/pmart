// 계약(../pmart-backend/contracts/openapi) → Dart API 클라이언트 생성.
//
// 실행: 저장소 루트에서 `dart tools/gen_api.dart` (pub get 전에도 돌도록 dart:io 만 쓴다)
//   --only=cart,order   일부 서비스만
//   --no-build          build_runner 생략
//   --check [--app=mfc] 만들지 않고, 이 PC 의 생성 코드가 지금 계약과 같은지만 본다(2026-11-30).
//                       다르거나 없으면 다시 만들 명령을 알려 주고 종료 코드 1. 앱 Gradle 빌드가 시작할 때 부른다.
//
// 결과: packages/pmart_api/gen/<service>/ (서비스마다 패키지 하나, .gitignore 대상)
//       gen/<service>/.pmart_contract.yaml·.pmart_common.yaml (만들 때 쓴 계약 사본 — --check 가 비교)
//       contracts.lock (생성에 쓴 백엔드 커밋, 서비스별은 dart.serviceCommits)
//
// 생성 코드는 git 에 넣지 않는다 → PR 을 받은 PC 는 자기 PC 에서 다시 만들어야 한다(--check 가 알려 줌).
//
// 외부 클라이언트가 부르지 않는 경로(/internal, /webhooks, /actuator)는 생성 전에 걸러낸다.
import 'dart:convert';
import 'dart:io';

const generatorVersion = '7.26.0';
// Maven Central 의 openapi-generator-cli-7.26.0.jar.sha1
const generatorSha1 = 'b96b148fcf482808037f68fbad99cb4d7e65d40b';

const backendDir = '../pmart-backend';
// 백엔드 작업 폴더가 다른 커밋에 있을 때(웹 gen-api.mjs 와 같다): `git -C ../pmart-backend archive origin/main contracts` 를 푼
// 폴더를 PMART_CONTRACTS_DIR, 그 커밋을 PMART_CONTRACTS_SHA 로. 백엔드 작업 폴더는 읽기만 한다.
final contractsDir =
    Platform.environment['PMART_CONTRACTS_DIR'] ??
    '$backendDir/contracts/openapi';
const cacheDir = 'tools/.cache';
const genDir = 'packages/pmart_api/gen';

/// 앱이 쓰는 서비스. 새 서비스가 필요하면 여기에 추가한다(사유는 worklog).
const services = <String, List<String>>{
  'auth-service': ['customer', 'rider', 'mfc'],
  // 직원 로그인(ADR-0056 6단계, 백엔드 handoff 2026-11-13 mfc-app-employee-login)
  'employee-auth-service': ['mfc'],
  'customer-service': ['customer'],
  'cart-service': ['customer'],
  'product-service': ['customer', 'mfc'],
  'product-content-service': ['customer'],
  'pricing-service': ['customer'],
  'search-service': ['customer'],
  'storefront-service': ['customer'],
  'delivery-serviceability-service': ['customer'],
  'delivery-capacity-service': ['customer'],
  'order-service': ['customer'],
  // 쿠폰 받기·내 쿠폰함(promotion 0.2.0 — /internal·/promotions 은 쓰지 않는다). 백엔드 요청 2026-11-21 coupons-discounts(ADR-0082)
  'promotion-service': ['customer'],
  // 오배송 다시 배송비 결제(0.3.0 /redelivery-payments — 고객 경로 3개, /internal 은 빼고 생성). 백엔드 요청 2026-11-16
  'order-orchestration-service': ['customer'],
  'payment-service': ['customer'],
  'claim-service': ['customer'],
  'review-service': ['customer'],
  // 고객센터 문의(case 0.2.0 inquiries)·AI 상담(customer-assistant 0.1.0) — 백엔드 handoff 2026-11-09
  'case-service': ['customer', 'rider'],
  'customer-assistant-service': ['customer'],
  // AI 상담 → 새 RAG(rag-query 0.5.0 POST /rag-searches, 회원 고객 토큰) — 백엔드 요청 2026-11-30 customer-rag-migration(사용자 "고객앱도 새 RAG 로")
  // 2026-12-01 백엔드 이름 바꿈 rag-query-service → hybrid-query-service(계약 파일 이름만 — 공개 /rag-* 경로 그대로).
  // 생성 패키지·폴더 이름은 _genAlias 로 rag-query 그대로 둔다(앱 import·pubspec 을 안 바꿈, 지시서 1011 §3.1-4)
  'hybrid-query-service': ['customer'],
  'notification-service': ['customer', 'rider'],
  'delivery-tracking-service': ['customer', 'rider', 'mfc'],
  'delivery-dispatch-service': ['rider'],
  'delivery-execution-service': ['rider', 'customer'],
  'rider-service': ['rider', 'mfc'],
  // 라이더 Google 로그인·지점 목록(PC 5 rider-app, 2026-11-17 사용자 지시 — PC 1 알림 handoff rider-app/2026-11-17-pc1-gen-rider-auth-center-master.md)
  'rider-auth-service': ['rider'],
  'center-master-service': ['rider'],
  'mfc-fulfillment-service': ['mfc'],
  'mfc-capacity-service': ['mfc'],
  'mfc-inbound-service': ['mfc'],
  'mfc-quality-service': ['mfc'],
  'mfc-inventory-service': ['mfc'],
  // DC 작업자 PDA 피킹(다음 작업 받기·착수·피킹 결과, cdc-outbound 0.21.0) — 사용자 2026-11-26 "피킹부터 붙여줘"
  'cdc-outbound-service': ['mfc'],
  // DC 상차완료·MFC 하차 인계(운행 — transport-execution 0.3.0) — DC 시뮬레이터 요청 C-01(사용자 2026-11-26)
  'transport-execution-service': ['mfc'],
};

const excludedPathPrefixes = ['/internal', '/webhooks', '/actuator'];

Future<void> main(List<String> args) async {
  final only = args
      .where((a) => a.startsWith('--only='))
      .expand((a) => a.substring('--only='.length).split(','))
      .map((s) => s.endsWith('-service') ? s : '$s-service')
      .toSet();
  final build = !args.contains('--no-build');

  _ensureRoot();
  if (args.contains('--check')) {
    final app = args
        .where((a) => a.startsWith('--app='))
        .map((a) => a.substring('--app='.length))
        .firstOrNull;
    exit(_check(app: app, only: only));
  }
  final sha =
      Platform.environment['PMART_CONTRACTS_SHA'] ??
      _git(['rev-parse', 'HEAD']);
  final dirty = _git(['status', '--porcelain', '--', 'contracts']).isNotEmpty;
  if (dirty) {
    stderr.writeln(
      '경고: 백엔드 contracts/ 에 커밋되지 않은 변경이 있다. 생성 결과가 커밋 $sha 와 다를 수 있다.',
    );
  }

  final jar = await _ensureGenerator();
  final targets = services.keys
      .where((s) => only.isEmpty || only.contains(s))
      .toList();
  if (targets.isEmpty) _fail('대상 서비스가 없다: $only');

  final specsDir = Directory('$cacheDir/specs')..createSync(recursive: true);
  File('$contractsDir/_common.yaml').copySync('${specsDir.path}/_common.yaml');
  // 계약끼리 $ref 로 가리킨다(예: hybrid-query → search-service, 2026-12-01) — --only 로 일부만 만들어도 가리키는 계약이 캐시에
  // 있어야 한다. 목록의 계약을 먼저 모두 캐시에 쓴다(웹 gen-api.mjs 와 같은 고침).
  for (final service in services.keys) {
    final src = File('$contractsDir/$service.yaml');
    if (src.existsSync()) {
      File('${specsDir.path}/$service.yaml')
          .writeAsStringSync(stripPaths(src.readAsStringSync(), excludedPathPrefixes));
    }
  }

  for (final service in targets) {
    stdout.writeln('== $service');
    final source = File('$contractsDir/$service.yaml');
    if (!source.existsSync()) _fail('계약 파일 없음: ${source.path}');
    final filtered = stripPaths(
      source.readAsStringSync(),
      excludedPathPrefixes,
    );
    final spec = File('${specsDir.path}/$service.yaml')
      ..writeAsStringSync(filtered);

    final pkgName = packageName(service);
    final out = Directory('$genDir/${genName(service)}');
    if (out.existsSync()) out.deleteSync(recursive: true);

    _run('java', [
      '-jar',
      jar.path,
      'generate',
      '-g',
      'dart-dio',
      '-i',
      spec.path,
      '-o',
      out.path,
      '--additional-properties=pubName=$pkgName,serializationLibrary=json_serializable,pubDescription=Generated from pmart-backend $service ($sha)',
      '--global-property=apiTests=false,modelTests=false,apiDocs=false,modelDocs=false',
      // format: date(Asia/Seoul 날짜)는 문자열 YYYY-MM-DD 로 둔다. DateTime 으로 두면 본문은
      // 2026-10-24T00:00:00.000, 쿼리는 2026-10-24 00:00:00.000 으로 나가서 계약과 다르다.
      '--type-mappings=date=String',
    ]);
    _patchGeneratedPackage(out, pkgName);
    _fixEnumDefaults(out);
    // --check 가 비교할 계약 사본(걸러내기 전 원본 그대로)
    source.copySync('${out.path}/$_stampContract');
    File('$contractsDir/_common.yaml').copySync('${out.path}/$_stampCommon');
  }

  // contracts.lock 은 Dart("dart")·웹("web", tools/web-tools/gen-api.mjs) 생성이 함께 쓴다.
  final lockFile = File('contracts.lock');
  final lock = lockFile.existsSync()
      ? (jsonDecode(lockFile.readAsStringSync()) as Map<String, dynamic>)
      : <String, dynamic>{};
  lock['dart'] = {
    'backendCommit': sha,
    'backendContractsDirty': dirty,
    'generatedAt': DateTime.now().toUtc().toIso8601String(),
    'generator':
        'openapi-generator-cli $generatorVersion (dart-dio, json_serializable)',
    // --only 로 일부만 다시 만들었으면 나머지는 이전 커밋 기준일 수 있다.
    'regenerated': targets,
    // 서비스마다 마지막으로 만든 백엔드 커밋(--only 로 일부만 만들어도 나머지는 앞 기록을 둔다)
    'serviceCommits': {
      for (final s in services.keys)
        if (targets.contains(s))
          s: sha
        else if ((lock['dart'] as Map?)?['serviceCommits'] case final Map prev
            when prev[s] != null)
          s: prev[s],
    },
    'services': {for (final s in services.keys) s: services[s]},
  };
  lockFile.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(lock)}\n',
  );
  stdout.writeln('contracts.lock(dart) 갱신: $sha');

  if (!build) return;
  _run(_flutter, ['pub', 'get']);
  for (final service in targets) {
    final dir = '$genDir/${genName(service)}';
    stdout.writeln('== build_runner $dir');
    _run('dart', [
      'run',
      'build_runner',
      'build',
      '--delete-conflicting-outputs',
    ], cwd: dir);
  }
}

/// `paths:` 아래에서 [prefixes] 로 시작하는 경로 블록을 지운다.
///
/// 계약은 경로를 2칸 들여쓰기(`  /path:`)로 쓴다는 형식에 기댄다. 형식이 다르면 실패시킨다.
String stripPaths(String yaml, List<String> prefixes) {
  final lines = const LineSplitter().convert(yaml);
  final out = <String>[];
  var inPaths = false;
  var skipping = false;
  var sawPathsKey = false;
  for (final line in lines) {
    if (RegExp(r'^\S').hasMatch(line)) {
      inPaths = line.startsWith('paths:');
      sawPathsKey |= inPaths;
      skipping = false;
    } else if (inPaths && RegExp(r'^  [^\s#]').hasMatch(line)) {
      final key = line.trim();
      if (!key.startsWith('/')) _fail('paths 아래에 예상하지 못한 줄: $line');
      skipping = prefixes.any(key.startsWith);
    }
    if (!skipping) out.add(line);
  }
  if (!sawPathsKey) _fail('paths: 가 없다');
  return '${out.join('\n')}\n';
}

/// 계약 파일 이름이 바뀌어도 생성 패키지·폴더 이름은 그대로 둘 서비스(2026-12-01 hybrid-query-service = 옛 rag-query).
const _genAlias = {'hybrid-query-service': 'rag-query'};

/// 생성 폴더·패키지에 쓰는 이름 — 별칭이 있으면 별칭.
String genName(String service) => _genAlias[service] ?? shortName(service);

String packageName(String service) =>
    'pmart_api_${genName(service).replaceAll('-', '_')}';

/// `delivery-serviceability-service` → `delivery-serviceability` (끝의 -service 만 뗀다).
String shortName(String service) => service.endsWith('-service')
    ? service.substring(0, service.length - '-service'.length)
    : service;

void _patchGeneratedPackage(Directory out, String pkgName) {
  // 워크스페이스 멤버로 만들고 SDK 를 루트와 맞춘다.
  final pubspec = File('${out.path}/pubspec.yaml');
  final original = pubspec.readAsStringSync();
  final deps = RegExp(
    r'^dependencies:[\s\S]*',
    multiLine: true,
  ).firstMatch(original)?.group(0);
  if (deps == null) _fail('생성된 pubspec 형식이 예상과 다르다: ${pubspec.path}');
  pubspec.writeAsStringSync(
    [
      '# 생성물. 직접 고치지 않는다(tools/gen_api.dart).',
      'name: $pkgName',
      'publish_to: none',
      'version: 0.0.0',
      'resolution: workspace',
      '',
      'environment:',
      '  sdk: ^3.13.4',
      '',
      deps.replaceAll(RegExp(r"^  test: .*\n?", multiLine: true), ''),
    ].join('\n'),
  );
  for (final name in [
    'test',
    'doc',
    '.travis.yml',
    'git_push.sh',
    'README.md',
  ]) {
    final entity = FileSystemEntity.typeSync('${out.path}/$name');
    if (entity == FileSystemEntityType.directory) {
      Directory('${out.path}/$name').deleteSync(recursive: true);
    } else if (entity == FileSystemEntityType.file) {
      File('${out.path}/$name').deleteSync();
    }
  }
  // lint 규칙 없이 컴파일 오류·경고만 본다(생성물 스타일은 고치지 않는다).
  File('${out.path}/analysis_options.yaml')
      .writeAsStringSync('# 생성물: lint 없음\n');
  _hideDuplicateEnumExports(out, pkgName);
}

/// openapi-generator 7.26.0 보정: 두 스키마의 인라인 enum 이 같은 이름이 되면(예 case 0.x 의
/// `Inquiry.misdeliveryState` 와 `InquiryMisdelivery.state` → 둘 다 `InquiryMisdeliveryStateEnum`)
/// 패키지 대표 파일이 둘 다 export 해 컴파일이 깨진다(2026-11-30 customer_app 시험 컴파일 실패).
/// 값이 같으면 뒤 파일 export 에 `hide` 를 붙인다. 값이 다르면 어느 쪽을 써야 할지 모르니 실패시킨다.
void _hideDuplicateEnumExports(Directory out, String pkgName) {
  final modelDir = Directory('${out.path}/lib/src/model');
  if (!modelDir.existsSync()) return;
  final enumRe = RegExp(r'^enum (\w+) \{([\s\S]*?)^\}', multiLine: true);
  final firstFile = <String, String>{};
  final firstValues = <String, String>{};
  final hides = <String, List<String>>{}; // 파일 → 숨길 enum 이름
  final files = modelDir.listSync().whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final f in files) {
    final name = f.uri.pathSegments.last;
    for (final m in enumRe.allMatches(f.readAsStringSync())) {
      final e = m.group(1)!;
      final values = RegExp(r"@JsonValue\(r'([^']*)'\)")
          .allMatches(m.group(2)!)
          .map((v) => v.group(1))
          .join(',');
      if (!firstFile.containsKey(e)) {
        firstFile[e] = name;
        firstValues[e] = values;
      } else if (firstValues[e] == values) {
        (hides[name] ??= []).add(e);
      } else {
        _fail('enum $e 이 ${firstFile[e]}·$name 에서 값이 다르다 — 계약 확인 필요');
      }
    }
  }
  if (hides.isEmpty) return;
  final barrel = File('${out.path}/lib/$pkgName.dart');
  var text = barrel.readAsStringSync();
  for (final e in hides.entries) {
    final line = "export 'package:$pkgName/src/model/${e.key}';";
    if (!text.contains(line)) _fail('대표 파일에 export 줄이 없다: $line');
    text = text.replaceFirst(
      line,
      "export 'package:$pkgName/src/model/${e.key}' hide ${e.value.join(', ')};",
    );
    stdout.writeln('  같은 이름 enum 숨김: ${e.key} hide ${e.value.join(', ')}');
  }
  barrel.writeAsStringSync(text);
}

/// openapi-generator 7.26.0 dart-dio(json_serializable) 버그 보정:
/// 인라인 enum 필드에 default 가 있으면 `const XEnum._('V')` 와 문자열 defaultValue 를 만들어
/// 컴파일되지 않는다. 같은 값의 enum 상수로 바꾼다.
void _fixEnumDefaults(Directory out) {
  final models = Directory('${out.path}/lib/src/model');
  if (!models.existsSync()) return;
  for (final file in models.listSync().whereType<File>()) {
    if (!file.path.endsWith('.dart')) continue;
    final src = file.readAsStringSync();
    var fixed = src.replaceAllMapped(
      RegExp(r"const (\w+Enum)\._\('(\w+)'\)"),
      (m) => '${m[1]}.${m[2]}',
    );
    fixed = fixed.replaceAllMapped(
      RegExp(
        r"defaultValue: '(\w+)',(\s+name: r'\w+',[^)]*\)\s+final (\w+Enum)\? )",
      ),
      (m) => 'defaultValue: ${m[3]}.${m[1]},${m[2]}',
    );
    if (fixed != src) {
      file.writeAsStringSync(fixed);
      stdout.writeln('  enum default 보정: ${file.uri.pathSegments.last}');
    }
  }
}

Future<File> _ensureGenerator() async {
  final jar = File('$cacheDir/openapi-generator-cli-$generatorVersion.jar');
  if (!jar.existsSync() || _sha1(jar) != generatorSha1) {
    jar.parent.createSync(recursive: true);
    final url =
        'https://repo1.maven.org/maven2/org/openapitools/openapi-generator-cli/$generatorVersion/openapi-generator-cli-$generatorVersion.jar';
    stdout.writeln('생성기 내려받기: $url');
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(Uri.parse(url))).close();
      if (response.statusCode != 200) _fail('내려받기 실패: ${response.statusCode}');
      await response.pipe(jar.openWrite());
    } finally {
      client.close();
    }
    if (_sha1(jar) != generatorSha1) {
      jar.deleteSync();
      _fail('생성기 jar 체크섬이 맞지 않는다');
    }
  }
  return jar;
}

String _sha1(File f) {
  // dart:io 에는 해시가 없어서 OS 도구를 쓴다(Git Bash 의 sha1sum, 없으면 Windows certutil).
  for (final cmd in [
    ['sha1sum', f.path],
    ['certutil', '-hashfile', f.path, 'SHA1'],
  ]) {
    try {
      final p = Process.runSync(cmd.first, cmd.sublist(1));
      if (p.exitCode != 0) continue;
      final m = RegExp(r'\b[0-9a-fA-F]{40}\b').firstMatch(p.stdout as String);
      if (m != null) return m.group(0)!.toLowerCase();
    } on ProcessException {
      continue;
    }
  }
  _fail('SHA-1 도구(sha1sum 또는 certutil)를 찾지 못했다');
}

String get _flutter => Platform.isWindows ? 'flutter.bat' : 'flutter';

const _stampContract = '.pmart_contract.yaml';
const _stampCommon = '.pmart_common.yaml';

/// 이 PC 의 생성 코드가 지금 계약 파일과 같은지 본다. 같으면 0, 아니면 1.
/// [app] 이 있으면 그 앱이 쓰는 서비스만(customer·rider·mfc).
int _check({String? app, required Set<String> only}) {
  final targets = services.entries
      .where((e) => app == null || e.value.contains(app))
      .where((e) => only.isEmpty || only.contains(e.key))
      .map((e) => e.key)
      .toList();
  final common = File('$contractsDir/_common.yaml').readAsStringSync();
  final stale = <String, String>{};
  for (final service in targets) {
    final out = '$genDir/${genName(service)}';
    final contract = File('$out/$_stampContract');
    final stampCommon = File('$out/$_stampCommon');
    if (!File('$out/pubspec.yaml').existsSync()) {
      stale[service] = '생성 코드 없음';
    } else if (!contract.existsSync() || !stampCommon.existsSync()) {
      stale[service] = '언제 만들었는지 기록 없음(2026-11-30 전에 만듦)';
    } else if (contract.readAsStringSync() !=
        File('$contractsDir/$service.yaml').readAsStringSync()) {
      stale[service] = '계약이 바뀜';
    } else if (stampCommon.readAsStringSync() != common) {
      stale[service] = '_common.yaml 이 바뀜';
    }
  }
  final who = app == null ? '' : ' ($app 앱)';
  if (stale.isEmpty) {
    stdout.writeln('gen_api --check$who: 생성 코드 ${targets.length}개가 지금 계약과 같다.');
    return 0;
  }
  stdout.writeln('gen_api --check$who: 생성 API 코드가 지금 계약과 다르다 — 빌드가 깨질 수 있다.');
  for (final e in stale.entries) {
    stdout.writeln('  - ${shortName(e.key)}: ${e.value}');
  }
  stdout
    ..writeln('  다시 만들기(저장소 루트에서):')
    ..writeln(
      '    dart tools/gen_api.dart --only=${stale.keys.map(shortName).join(',')}',
    );
  return 1;
}

void _ensureRoot() {
  if (!File('pubspec.yaml').existsSync() || !Directory('tools').existsSync()) {
    _fail('저장소 루트에서 실행한다: dart tools/gen_api.dart');
  }
  if (!Directory(contractsDir).existsSync()) _fail('계약 디렉터리 없음: $contractsDir');
}

String _git(List<String> args) {
  final r = Process.runSync('git', ['-C', backendDir, ...args]);
  if (r.exitCode != 0) _fail('git ${args.join(' ')} 실패: ${r.stderr}');
  return (r.stdout as String).trim();
}

void _run(String exe, List<String> args, {String? cwd}) {
  final r = Process.runSync(
    exe,
    args,
    workingDirectory: cwd,
    runInShell: Platform.isWindows,
  );
  if (r.exitCode != 0) {
    stderr
      ..writeln(r.stdout)
      ..writeln(r.stderr);
    _fail('$exe ${args.take(3).join(' ')} … 실패(${r.exitCode})');
  }
}

Never _fail(String message) {
  stderr.writeln('gen_api: $message');
  exit(1);
}
