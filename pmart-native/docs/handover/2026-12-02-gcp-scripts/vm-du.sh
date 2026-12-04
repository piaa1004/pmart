#!/bin/bash
# VM 디스크에서 실제로 쓰는 용량(읽기만)
echo "== 디스크"; df -h / | tail -1
echo "== Docker"; docker system df
echo "== Docker 볼륨"; sudo du -sh /var/lib/docker/volumes/* 2>/dev/null | sort -h | tail -8
echo "== 홈"; du -sh ~/pmart-project/pmart-native ~/pmart-project/pmart-backend ~/pmart-project/.pmart-vault ~/pmart-keys 2>/dev/null
