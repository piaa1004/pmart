#!/bin/bash
# RAG 문서 수동 색인(2026-12-07 사용자 "추천대로" — 웹훅 대신). <pmart-project>/pmart-all-docs 의 .md 를 chunking-service 로 보낸다.
# - 웹훅(GitHub → smee → integration-service)은 쓰지 않는다: smee 는 공개 중계라 한 저장소의 모든 코드 push 내용이 지나가고,
#   VM 에는 중계 컨테이너도 없다. 그래서 GitHub 토큰·웹훅 비밀·smee 주소(rag-docs-*)가 없어도 된다.
# - 문서를 고친 뒤: 개발자 PC 에서 ops/run-vm.sh upload(문서 폴더도 올린다) → VM 에서 launcher/8-rag-docs.sh
# - 필요한 묶음: ai(chunking·embedding·ES·rag-pgvector·ollama) — ./2-up.sh ai
# - netns 안에서 돈다(chunking-service localhost:8515 — 호스트에는 열지 않는 포트). 다시 돌려도 된다(같은 내용은 UNCHANGED).
# - 지운 문서는 지난번 보낸 목록(out/rag-docs/sent.txt, Git 제외)과 비교해 색인에서 내린다.
# 사용: ./docs-index.sh            (문서 폴더를 바꾸려면 PMART_DOCS_DIR=…)
set -eu
cd "$(dirname "$0")"
. ../scripts/common.sh
DOCS="${PMART_DOCS_DIR:-$PROJ/pmart-all-docs}"
[ -d "$DOCS/operator" ] || [ -d "$DOCS/customer" ] || { echo "문서 폴더가 없다: $DOCS (개발자 PC 에서 ops/run-vm.sh upload)"; exit 1; }
docker inspect "$NETNS" >/dev/null 2>&1 || { echo "환경이 떠 있지 않다($NETNS) — ./2-up.sh ai"; exit 1; }
mkdir -p "$W/out/rag-docs"
docker run --rm --network container:$NETNS -e PYTHONIOENCODING=utf-8 -e RAG_DOCS_COMMIT="${RAG_DOCS_COMMIT:-}" \
  -v "$DOCS:/docs:ro" -v "$W/out/rag-docs:/state" -v "$W/runtime/docs-index.py:/s/docs-index.py:ro" \
  python:3.12-alpine python -I -X utf8 /s/docs-index.py /docs /state/sent.txt
