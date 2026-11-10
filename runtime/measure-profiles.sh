#!/bin/bash
# profile 별 네이티브 메모리 실측: 공통 서비스만 남기고 profile 기동 → 재시작 멈춘 뒤 180초 → 헬스·메모리
cd "$(dirname "$0")"; W=..; OUT=$W/logs/profile-memory.txt
IMAGE_TAG=native ./gen-apps.sh
common="auth-service config-server connect connector-registrar kafka netns postgres"
allsvc=$(COMPOSE_PROFILES=all ./up.sh config --services 2>/dev/null)
nonc=$(for s in $allsvc; do echo " $common " | grep -q " $s " || echo $s; done)
echo "== $(date '+%F %T') 측정 시작" >> $OUT
for p in ${@:-setup shop checkout claim search skeleton ai observability all}; do
  COMPOSE_PROFILES=all ./up.sh rm -sf $nonc >/dev/null 2>&1
  COMPOSE_PROFILES=$p ./up.sh up -d >/dev/null 2>&1
  S=$(date +%s); until [ $(docker ps --filter name=pmart-native --filter status=restarting -q | wc -l) -eq 0 ] && [ $(( $(date +%s)-S )) -gt 60 ]; do sleep 5; done; sleep 180
  svc=$(COMPOSE_PROFILES=$p ./up.sh config --services 2>/dev/null)
  up=0; bad=""; for a in $(echo "$svc" | grep -E 'service$|bff$|gateway$|server$'); do
    pt=$(grep -A1 '^server:' pmart-config/$a.yml 2>/dev/null | grep -oE '[0-9]{4}'); [ $a = config-server ] && pt=8888
    docker exec pmart-native-postgres-1 wget -qO- -T 3 http://localhost:$pt/actuator/health 2>/dev/null | grep -q '"status":"UP"' && up=$((up+1)) || bad="$bad $a"; done
  $W/scripts/mem-snapshot.sh mem-profile-$p >/dev/null
  vm=$(MSYS_NO_PATHCONV=1 docker run --rm --privileged --pid=host alpine:3.22 nsenter -t 1 -m -- free -m | awk 'NR==2{print $3}')
  awk -F, -v p=$p -v up=$up -v bad="$bad" -v vm=$vm 'NR>1{ infra=($1~/^(connect|connector-registrar|elasticsearch|es-init|kafka|postgres|ai-postgres|redis|s3|s3-forward|zipkin|netns|config-server)$/); if(infra){di+=$2;ai+=$3;ni++} else {da+=$2;aa+=$3;n++} } END{printf "%-13s 앱 %2d개(UP %d) 앱 Docker %5.0fMB anon %5.0fMB | 인프라 %2d개 Docker %5.0fMB | 전체 Docker %5.0fMB anon %5.0fMB | VM used %sMB |실패:%s\n", p,n,up,da,aa,ni,di,da+di,aa+ai,vm,bad}' $W/logs/mem-profile-$p.csv | tee -a $OUT
done
