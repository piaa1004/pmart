#!/bin/bash
# 지금 도는 빌드(bash vm-build.sh …)가 끝나면 VM 을 끈다. 자기 자신은 안 잡게 [.] 패턴
pkill -f 'while pgrep -f vm-build' 2>/dev/null
nohup bash -c 'while pgrep -f "bash vm-build[.]sh" >/dev/null; do sleep 15; done; sudo shutdown -h now' >/dev/null 2>&1 &
sleep 1
echo "도는 빌드: $(pgrep -fa 'bash vm-build[.]sh' | cut -c1-60)"
echo "자동 종료 대기: $(pgrep -fc 'shutdown -h now')"
