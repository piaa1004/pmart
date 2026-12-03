# git 이 막혀 GitHub API(gh)로 푸시한 기록 (2026-12-03, PC 1)

- 대상: PC 1(192.168.0.32) `pmart-clients`
- 결과: git 은 **아직 막혀 있다**. 커밋은 `gh` 로 GitHub 에 직접 만들어 main 에 올렸다(`902baea`, 부모 `e548483`, 강제 푸시 아님)

## 한 줄 요약
Windows 스마트 앱 컨트롤이 git 이 쓰는 서명 없는 DLL 을 막아 `git` 명령이 전부 실행되지 않는다. `gh`(GitHub CLI)는 막히지 않아, 바꾼 파일을 GitHub API 로 올려 커밋을 만들고 main 을 앞으로 옮겼다.

## 증상
- `git --version` 부터 출력 없이 끝남. 종료 코드 `-1058471934` = `0xC0E90002`.
- `C:\Program Files\Git\ucrt64\bin\git.exe`·`cmd\git.exe` 둘 다 같음(Git 2.56.0.windows.1).
- 처음엔 실패를 못 알아챘다 — `git grep`·`git ls-files` 가 빈 결과를 내서 "추적 파일 없음"으로 잘못 읽었다. **git 결과가 비면 먼저 `git --version` 과 종료 코드를 본다.**

## 원인 (확인한 것)
- 스마트 앱 컨트롤 켜짐: `HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy` `VerifiedAndReputablePolicyState = 1`.
- Code Integrity 로그 3077/3033: `git.exe` 가 `ucrt64\bin\libiconv-2.dll`(서명 없음, `Get-AuthenticodeSignature` = NotSigned)을 불러오다 막힘. 2026-12-03 18:35:44 부터 223건.
- 그날 오전까지는 커밋·푸시가 됐고, Git 파일은 10-27 설치 그대로 — **무엇이 바뀌어 막히기 시작했는지는 모른다.** 17:42 Defender 정의 업데이트가 있었지만 관련 근거 없음. 서명 없는 파일은 클라우드 평판으로 판단하므로 그 판단이 바뀐 것으로 추정.
- 11-30 에도 같은 이유로 Git Bash 의 `msys-*.dll` 이 막혔다(그때부터 명령은 PowerShell).

확인 명령:
```powershell
(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy').VerifiedAndReputablePolicyState
Get-WinEvent -LogName 'Microsoft-Windows-CodeIntegrity/Operational' -MaxEvents 50 |
  ? { $_.Id -eq 3077 -and $_.Message -match 'Git\\' } | Select TimeCreated, Message
```

## 우회: gh 로 커밋·푸시
git 없이 할 수 있는 것: 원격 main 확인, 파일 비교, 커밋 만들기·main 옮기기. **할 수 없는 것**: `git status`·`git diff`(로컬 변경 전체 목록) — 그래서 올릴 파일을 직접 정하고 원격과 비교한다.

1. 로컬 기준 확인 — `.git/refs/heads/main`·`.git/refs/remotes/origin/main` 을 파일로 읽고, 원격은 `gh api repos/code-and-pick/pmart-clients/git/ref/heads/main --jq .object.sha`.
2. 올릴 파일마다 원격 내용을 받아 로컬과 비교(`gh api "repos/<repo>/contents/<경로>?ref=<sha>" -H "Accept: application/vnd.github.raw"` → `Compare-Object`). **내가 바꾼 줄만 다른지** 확인.
3. 아래 스크립트로 blob → tree(`base_tree` = 원격 main 의 tree) → commit(부모 = 원격 main) → `PATCH refs/heads/main`(`force=false`). 올리기 직전 원격 main 이 1번 값과 같은지 다시 보고, 다르면 멈춘다.
4. 결과 커밋의 파일별 `+/-` 줄 수가 고친 양과 맞는지 확인(줄바꿈 CRLF 가 섞이면 파일 전체가 바뀐 것으로 나온다 — 스크립트가 LF 로 바꿔 올림).

```powershell
$repo='code-and-pick/pmart-clients'; $tmp='<스크래치 폴더>'
$expected='<1번에서 본 원격 main sha>'
$files='docs/backend-requests.md','docs/worklog/customer-app/2026-12-03.md'   # 올릴 파일만
$parent = gh api repos/$repo/git/ref/heads/main --jq .object.sha
if($parent -ne $expected){ throw "main moved: $parent" }
$baseTree = gh api repos/$repo/git/commits/$parent --jq .tree.sha
$entries=@()
foreach($f in $files){
  $text=[IO.File]::ReadAllText((Resolve-Path $f),[Text.Encoding]::UTF8) -replace "`r`n","`n"
  @{content=[Convert]::ToBase64String([Text.UTF8Encoding]::new($false).GetBytes($text)); encoding='base64'} |
    ConvertTo-Json | Set-Content "$tmp\blob.json" -Encoding utf8NoBOM
  $entries += @{path=$f; mode='100644'; type='blob'; sha=(gh api repos/$repo/git/blobs --input "$tmp\blob.json" --jq .sha)}
}
@{base_tree=$baseTree; tree=$entries} | ConvertTo-Json -Depth 5 | Set-Content "$tmp\tree.json" -Encoding utf8NoBOM
$tree = gh api repos/$repo/git/trees --input "$tmp\tree.json" --jq .sha
@{message='<커밋 메시지>'; tree=$tree; parents=@($parent)} | ConvertTo-Json | Set-Content "$tmp\commit.json" -Encoding utf8NoBOM
$commit = gh api repos/$repo/git/commits --input "$tmp\commit.json" --jq .sha
@{sha=$commit; force=$false} | ConvertTo-Json | Set-Content "$tmp\ref.json" -Encoding utf8NoBOM
gh api -X PATCH repos/$repo/git/refs/heads/main --input "$tmp\ref.json" --jq .object.sha
gh api repos/$repo/commits/$commit --jq '.files[] | .filename + " +" + (.additions|tostring) + " -" + (.deletions|tostring)'
```

- 지운 파일·이름 바꾼 파일은 이 스크립트로 못 올린다(tree 항목에 `sha: null` 을 넣어야 함 — 필요할 때 따로).
- 커밋 작성자는 `gh` 로그인 계정이 된다.
- 원본 main 에 바로 넣는 건 PC 1 만(`pc-split.md`). 다른 PC 는 같은 방식으로 자기 포크 브랜치에 올린 뒤 PR.

## git 이 풀린 뒤 할 일
- 로컬 main 은 API 로 올린 커밋을 모른다 → `git pull`(fast-forward). 작업 폴더에 같은 내용이 있어 충돌은 없을 것으로 예상(돌려 보진 않음).
- `git status` 로 남은 변경 확인 — `contracts.lock`(12-02 누가 case·hybrid-query 를 862a1028 로 다시 생성, 미커밋)은 `git diff` 로 보고 넣을지 되돌릴지 정한다.

## 푸는 방법 (사용자 결정)
1. Git 최신 버전으로 다시 설치 — 파일이 바뀌면 판단이 달라질 수 있으나 보장 없음.
2. 스마트 앱 컨트롤 끄기 — 확실하지만 보안이 약해지고, Windows 버전에 따라 다시 켜려면 재설치. 권하지 않음.
3. 기다리기 — 클라우드 평판이 다시 바뀌어 풀릴 수도 있음.
