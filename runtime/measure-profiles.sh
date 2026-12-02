#!/bin/bash
# Per profile: cold start (down → up), then app status and memory. Usage: ./measure-profiles.sh checkout delivery ...  (result: ../logs/profile-memory.txt)
# Volumes stay (data is kept). Takes down every container in the pmart-home project first.
# 메모리: mem-snapshot.sh 로 VM cgroup 을 직접 읽는다(anon = 프로세스 메모리, 캐시 제외). 컨테이너별 값은 ../logs/mem-<profile>.tsv
cd "$(dirname "$0")"; OUT=../logs/profile-memory.txt; mkdir -p ../logs
./gen-apps.sh >/dev/null
for p in "$@"; do
  COMPOSE_PROFILES=all ./up.sh down -t 20 >/dev/null 2>&1
  S=$(date +%s); COMPOSE_PROFILES=$p ./up.sh up -d >/dev/null 2>&1
  n=$(COMPOSE_PROFILES=$p ./up.sh config --services | wc -l)
  timeout 300 sh -c "until [ \$(docker ps --filter name=pmart-home --filter status=restarting -q | wc -l) -eq 0 ] && [ \$(docker ps --filter name=pmart-home -q | wc -l) -ge $((n-2)) ]; do sleep 5; done"
  T=$(( $(date +%s)-S )); sleep 30
  chk=$(./check-apps.sh); bad=$(echo "$chk" | awk '$4!="UP"{print $1}' | tr '\n' ' '); rs=$(echo "$chk" | awk '{sub("r=","",$3); s+=$3} END{print s+0}')
  up=$(echo "$chk" | awk '$4=="UP"' | wc -l); tot=$(echo "$chk" | wc -l)
  ./mem-snapshot.sh > ../logs/mem-$p.tsv   # 컨테이너별(MiB): 이름 anon file current
  mem=$(awk -F'	' '{if($1~/(service|gateway|bff)$/) ap+=$2; else inf+=$2; s+=$2; c+=$4} END{printf "anon: app %d / infra %d / total %d MiB (cgroup current %d)", ap, inf, s, c}' ../logs/mem-$p.tsv)
  printf "%s %-10s apps UP %2d/%-2d restarts %-3s settled %3ss | %s | failed: %s\n" "$(date '+%F %T')" $p $up $tot $rs $T "$mem" "${bad:-none}" | tee -a $OUT
  if [ -n "$bad" ]; then echo "$chk" | awk '$4!="UP"' >> $OUT; fi
done
