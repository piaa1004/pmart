#!/bin/bash
# 떠 있는 앱의 컨테이너 상태·재시작 횟수·/actuator/health·기동 시간. 사용: ./check-apps.sh
# Distroless·scratch 이미지에는 셸이 없어서 postgres 컨테이너(같은 netns)에서 wget 으로 부른다.
cd "$(dirname "$0")"; P=pmart-home-postgres-1
{ grep -vE '^\s*(#|$)' profiles.txt | awk '{print $1}'; echo config-server; } | while read a; do
  c=pmart-home-$a-1; st=$(docker inspect -f '{{.State.Status}} r={{.RestartCount}}' $c 2>/dev/null) || continue
  p=$(grep -A1 '^server:' pmart-config/$a.yml 2>/dev/null | grep -oE '[0-9]{4}'); [ $a = config-server ] && p=8888
  h=$(docker exec $P wget -qO- -T 3 http://localhost:$p/actuator/health 2>/dev/null | grep -oE '"status":"[A-Z_]+"' | head -1 | cut -d'"' -f4)
  t=$(docker logs $c 2>&1 | grep -oE 'Started [A-Za-z]+ in [0-9.]+ seconds' | tail -1 | grep -oE '[0-9.]+')
  printf "%-34s %-14s %-10s %s\n" $a "$st" "${h:-NONE}" "${t:+${t}s}"
done
