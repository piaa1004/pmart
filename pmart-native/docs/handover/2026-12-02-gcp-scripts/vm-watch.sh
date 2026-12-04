#!/bin/bash
# 빌드 진행 보기(읽기만)
cd ~/pmart-project/pmart-native
docker ps --format '{{.Names}} {{.Status}}' | grep -E 'pmh-build|netns|config' || echo "(빌드 컨테이너 없음)"
docker stats --no-stream --format '{{.Name}} cpu={{.CPUPerc}} mem={{.MemUsage}}' 2>/dev/null | grep pmh-build
L=$(ls -t logs/*.log 2>/dev/null | head -1); echo "== 최근 로그: $L ($(wc -l < "$L" 2>/dev/null) 줄)"
tail -6 "$L" 2>/dev/null | cut -c1-160
echo "== summary"; tail -3 logs/summary.txt
echo "== images.env"; cat runtime/images.env
uptime
