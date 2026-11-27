#!/bin/bash
# Per profile: cold start (down → up), then app status and memory. Usage: ./measure-profiles.sh checkout delivery ...  (result: ../logs/profile-memory.txt)
# Volumes stay (data is kept). Takes down every container in the pmart-home project first.
# Memory = docker stats sum. Memory can show up on a single container sharing the netns (netns, s3-forward, etc.),
# so look at the totals rather than per-container values.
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
  mem=$(docker stats --no-stream --format "{{.Name}}\t{{.MemUsage}}" | grep pmart-home | sed 's/pmart-home-//; s/-1\t/\t/' | awk -F'\t' '{split($2,a," / "); v=a[1]; m=v~/GiB/?v*1024:v+0; s+=m; if($1~/(service|gateway|bff)$/) ap+=m; else inf+=m} END{printf "app %.0f MiB / infra %.0f MiB / total %.0f MiB", ap, inf, s}')
  printf "%s %-10s apps UP %2d/%-2d restarts %-3s settled %3ss | %s | failed: %s\n" "$(date '+%F %T')" $p $up $tot $rs $T "$mem" "${bad:-none}" | tee -a $OUT
  if [ -n "$bad" ]; then echo "$chk" | awk '$4!="UP"' >> $OUT; fi
done
