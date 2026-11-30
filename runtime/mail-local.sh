#!/bin/bash
# 로컬 사내 메일 맞추기(2026-11-30) — 이미 떠 있는 Keycloak 의 pmart-staff realm 에 메일 발송 설정(SMTP)을 넣는다.
# realm 은 Keycloak DB 에 한 번 들어가면 파일(keycloak/import)을 다시 읽지 않으므로, 메일 설정이 없던 때 만든 realm 은 이것으로 맞춘다.
# 값은 LAN 과 같고 주소만 같은 netns 의 메일 서버(localhost:25, mail 묶음). 관리자 계정은 로컬 공개 시험값(infra.yml).
# 사용: ./mail-local.sh        (mail 묶음과 keycloak 이 떠 있어야 한다. 다시 돌려도 같다)
set -eu
export MSYS_NO_PATHCONV=1
K=pmart-home-keycloak-1
docker exec $K /opt/keycloak/bin/kcadm.sh config credentials --server http://localhost:8180 --realm master --user admin --password pmart-local >/dev/null
docker exec $K /opt/keycloak/bin/kcadm.sh update realms/pmart-staff \
  -s smtpServer.host=localhost -s smtpServer.port=25 -s smtpServer.from=no-reply@pmart.com -s smtpServer.fromDisplayName=PMart \
  -s smtpServer.ssl=false -s smtpServer.starttls=false -s smtpServer.auth=false
echo "Keycloak pmart-staff 메일 발송: localhost:25(no-reply@pmart.com)"
