#!/bin/bash
# images.env 의 모든 앱이 Docker Hub 에 있는지(push.sh: 있으면 "이미 있음", 없으면 올림)
cd ~/pmart-project/pmart-native
bash scripts/push.sh $(cut -d= -f1 runtime/images.env) > /tmp/verify.txt 2>&1
awk '{print $1}' /tmp/verify.txt | sort | uniq -c
grep -vE '^이미 있음' /tmp/verify.txt | head -5
