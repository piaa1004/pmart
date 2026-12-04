# VM 루트 CA(runtime/tls/tls.sh 가 VM 에서 만든 것)를 이 PC 의 "신뢰할 수 있는 루트 인증 기관"(현재 사용자)에 넣는다.
# 먼저 Git Bash 에서 ops/run-vm.sh ca 로 받아 둔다(~/.pmart-vm-ca.crt). 사용: powershell -NoProfile -File ops/trust-ca.ps1 [인증서 경로]
# 현재 사용자 저장소라 관리자 권한이 필요 없다(Windows 가 확인 창을 한 번 띄운다). 크롬·엣지가 이 저장소를 쓴다. LAN CA 와 다른 인증서다.
param([string]$Path = (Join-Path $env:USERPROFILE '.pmart-vm-ca.crt'))
if (-not (Test-Path $Path)) { Write-Error "없다: $Path — 먼저 ops/run-vm.sh ca"; exit 1 }
$c = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($Path)
if (Get-ChildItem Cert:\CurrentUser\Root | Where-Object Thumbprint -eq $c.Thumbprint) { "이미 신뢰함: $($c.Subject) ($($c.Thumbprint))" }
else { Import-Certificate -FilePath $Path -CertStoreLocation Cert:\CurrentUser\Root | Out-Null; "신뢰 추가: $($c.Subject) ($($c.Thumbprint))" }
