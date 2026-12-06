#!/bin/bash
# 앱별 크기: content=레이어 내용 합(압축 해제, docker history) / desktop=Docker Desktop 표시값 / gz=docker save|gzip -6(레지스트리 전송량 근사)
# 마지막 두 줄: 36개를 한 번에 save → 공유 레이어는 1회만(레지스트리·서버 디스크 실제 저장량 근사)
. "$(dirname "$0")/common.sh"; OUT="$W/logs/sizes.csv"
APPS=$(docker images 'pmn/*' --format '{{.Repository}}' | sort -u | sed 's|pmn/||' | grep -v builder)
mb() { awk '{printf "%.1f", $1/1048576}'; }
content() { docker history --human=false --format '{{.Size}}' "$1" | awk '{s+=$1} END{print s}' | mb; }
echo "app,native_content_mb,native_desktop_mb,native_gz_mb,jvm_content_mb,jvm_desktop_mb,jvm_gz_mb" > "$OUT"
for a in $APPS; do
  n=pmn/$a:native; j=pmn/$a:jvm
  echo "$a,$(content $n),$(docker image inspect $n --format '{{.Size}}' | mb),$(docker save $n | gzip -6 | wc -c | mb),$(content $j),$(docker image inspect $j --format '{{.Size}}' | mb),$(docker save $j | gzip -6 | wc -c | mb)" | tee -a "$OUT"
done
echo "TOTAL_DEDUP_native_gz_mb,$(docker save $(for a in $APPS; do echo pmn/$a:native; done) | gzip -6 | wc -c | mb)" | tee -a "$OUT"
echo "TOTAL_DEDUP_jvm_gz_mb,$(docker save $(for a in $APPS; do echo pmn/$a:jvm; done) | gzip -6 | wc -c | mb)" | tee -a "$OUT"
