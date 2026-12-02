#!/bin/bash
# 떠 있는 pmart-home 컨테이너의 메모리를 Docker VM 의 cgroup 에서 직접 읽는다(docker stats 가 netns 공유 컨테이너에 값을 얹는 문제를 피함).
# 출력(TSV, MiB): 이름 anon(프로세스 메모리) file(페이지 캐시) current(cgroup 합계)
# anon 이 "그 컨테이너가 실제로 차지하는 메모리"에 가장 가깝다. file 은 메모리가 부족하면 커널이 돌려받는다.
# 사용: ./mem-snapshot.sh            (Docker Desktop·WSL2 에서 확인. --privileged --pid=host 로 VM 의 /sys/fs/cgroup 을 읽는다)
list=$(docker ps --filter name=pmart-home --format '{{.ID}} {{.Names}}' | while read s n; do echo "$(docker inspect -f '{{.Id}}' $s) ${n#pmart-home-}"; done)
MSYS_NO_PATHCONV=1 docker run --rm -i --privileged --pid=host alpine:3.22 nsenter -t 1 -m -- sh -c '
while read id name; do [ -n "$id" ] || continue; d=/sys/fs/cgroup/docker/$id; [ -d $d ] || continue
  a=$(awk "\$1==\"anon\"{print \$2}" $d/memory.stat); f=$(awk "\$1==\"file\"{print \$2}" $d/memory.stat); c=$(cat $d/memory.current)
  printf "%s\t%d\t%d\t%d\n" "${name%-1}" $((a/1048576)) $((f/1048576)) $((c/1048576))
done' <<< "$list" | sort -t$'\t' -k2 -nr
