#!/bin/bash
# 토큰이 무엇에 접근할 수 있는지(HTTP 코드만)
T=$(sed -E 's#https://[^:]+:([^@]+)@.*#\1#' ~/.git-credentials)
echo "토큰 길이 ${#T}"   # 값·앞부분은 찍지 않는다
code() { curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $T" "https://api.github.com/$1"; }
echo "user: $(code user) / login: $(curl -s -H "Authorization: Bearer $T" https://api.github.com/user | grep -m1 '"login"')"
for r in pmart-native pmart-backend pmart-config; do echo "repos/code-and-pick/$r: $(code repos/code-and-pick/$r)"; done
echo "orgs/code-and-pick: $(code orgs/code-and-pick)"
