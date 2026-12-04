#!/usr/bin/env bash
# [끌 때] 컨테이너를 모두 내린다. 데이터(DB·Vault·검색 색인)는 남는다.
# 앱 묶음만 바꾸려면 끄지 말고 ./2-up.sh <다른 묶음> 대신 pmart-native/runtime/switch.sh <묶음>
. "$(dirname "$0")/_common.sh"
cd "$RT" && ./up.sh down
