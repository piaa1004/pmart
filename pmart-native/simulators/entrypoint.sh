#!/bin/sh
# SIM_PORT(밖, 5180·5181·5182) → socat → 127.0.0.1:SIM_INNER_PORT(vite). 둘 중 하나가 죽으면 컨테이너를 끝낸다(compose restart 가 다시 띄움)
set -eu
: "${SIM_PORT:?}" "${SIM_INNER_PORT:?}"
npx vite --host 127.0.0.1 --port "$SIM_INNER_PORT" --strictPort &
VITE=$!
socat "TCP-LISTEN:${SIM_PORT},fork,reuseaddr,bind=0.0.0.0" "TCP:127.0.0.1:${SIM_INNER_PORT}" &
SOCAT=$!
trap 'kill $VITE $SOCAT 2>/dev/null' TERM INT
while kill -0 $VITE 2>/dev/null && kill -0 $SOCAT 2>/dev/null; do sleep 2; done
kill $VITE $SOCAT 2>/dev/null || true
exit 1
