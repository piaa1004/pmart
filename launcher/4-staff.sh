#!/usr/bin/env bash
# [직원 로그인 전 한 번] 시험 직원 계정을 만든다(Keycloak staff1@pmart.com / pmart-local → 운영자 HOME-STAFF-1).
# 사용: ./4-staff.sh [운영자ID] [역할,역할] [센터,센터]   기본 HOME-STAFF-1 MD
#       ./4-staff.sh login [앱]   — 브라우저 대신 로그인 끝까지 시험(앱: backoffice hr-backoffice mfc-backoffice rider-backoffice cdc-backoffice)
# employee-auth 가 든 묶음(backoffice·mfc·cdc·ai)이 떠 있어야 한다.
. "$(dirname "$0")/_common.sh"
cd "$RT" || exit 1
if [ "${1:-}" = login ]; then python -X utf8 keycloak-login-test.py staff1@pmart.com pmart-local "${2:-backoffice}"; else ./keycloak-staff.sh "$@"; fi
