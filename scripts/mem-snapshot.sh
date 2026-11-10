#!/bin/bash
# pmart-native 컨테이너별: docker stats 값(Docker Desktop 표시) + cgroup anon(프로세스 메모리)·file(파일 캐시)
. "$(dirname "$0")/common.sh"; OUT="$W/logs/${1:-mem}.csv"
ids=$(docker ps --filter name=pmart-native --format '{{.ID}} {{.Names}}')
declare -A stat; while IFS=$'\t' read n m; do stat[$n]=$m; done < <(docker stats --no-stream --format '{{.Name}}\t{{.MemUsage}}' | grep pmart-native)
full=$(docker ps -q --no-trunc --filter name=pmart-native | tr '\n' ' ')
cg=$(MSYS_NO_PATHCONV=1 docker run --rm --privileged --pid=host alpine:3.22 nsenter -t 1 -m -- sh -c "for id in $full; do f=\$(find /sys/fs/cgroup -maxdepth 4 -type d -name \"*\$id*\" | head -1); a=\$(awk '/^anon /{print \$2}' \$f/memory.stat); fl=\$(awk '/^file /{print \$2}' \$f/memory.stat); echo \$id \$a \$fl; done")
echo "container,docker_mb,anon_mb,file_mb" > "$OUT"
while read id name; do
  long=$(docker inspect -f '{{.Id}}' $id); line=$(echo "$cg" | grep "^$long ")
  d=$(echo "${stat[$name]}" | awk '{v=$1; n=v+0; if (v~/GiB/) n*=1024; else if (v~/KiB/) n/=1024; printf "%.1f", n}')
  echo "$name" | sed 's/pmart-native-//; s/-1$//' | tr -d '\n'; echo "$line" | awk -v d=$d '{printf ",%s,%.1f,%.1f\n", d, $2/1048576, $3/1048576}'
done <<< "$ids" | sort >> "$OUT"
cat "$OUT"
