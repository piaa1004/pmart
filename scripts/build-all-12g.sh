#!/bin/bash
# 16GB PC 흉내: 빌드 컨테이너 12GB 제한(스왑 없음). 힙: 무거운 4개 9g, 나머지 8g. 결과 → logs/mem12g-results.txt
. "$(dirname "$0")/common.sh"; OUT="$W/logs/mem12g-results.txt"
HEAVY=" product-content-service customer-service delivery-tracking-service notification-service "
APPS=${@:-$(docker images 'pmn/*' --format '{{.Repository}}' | sort -u | sed 's|pmn/||' | grep -vxE 'builder|delivery-tracking-service')}
echo "== $(date '+%F %T') 시작 (12g 제한)" >> "$OUT"
for a in $APPS; do
  x=8g; [[ "$HEAVY" == *" $a "* ]] && x=9g
  S="$W/logs/mem12g-sampler-$a.txt"; : > "$S"
  ( sleep 3; while docker ps -q --filter name=pmn-build-$a | grep -q .; do docker stats --no-stream --format '{{.MemUsage}}' pmn-build-$a 2>/dev/null | awk '{print $1}' >> "$S"; sleep 4; done ) &
  SP=$!; T0=$(date +%s)
  MEMLIMIT=12g XMX_OVERRIDE=$x LOGTAG=mem12g "$W/scripts/native-build.sh" $a >/dev/null; RC=$?
  wait $SP 2>/dev/null
  L="$W/logs/$a.native.mem12g.log"
  peak=$(awk '{v=$1; n=v+0; if (v~/GiB/) n*=1024; else if (v~/KiB/) n/=1024; if(n>m)m=n} END{printf "%.0f", m}' "$S")
  rss=$(grep -oE 'Peak RSS: [0-9.]+GB' "$L" | tail -1 | grep -oE '[0-9.]+')
  why=""; [ $RC -ne 0 ] && why=$(grep -oE 'OutOfMemoryError|watchdog|exit value 137|Killed' "$L" | sort -u | tr '\n' ' ')
  printf "%-34s heap=%s rc=%d %4ds peakRSS=%sGB container_max=%sMB %s\n" $a $x $RC $(( $(date +%s)-T0 )) "${rss:--}" "$peak" "$why" | tee -a "$OUT"
done
echo "== $(date '+%F %T') 끝" >> "$OUT"
