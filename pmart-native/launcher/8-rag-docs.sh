#!/usr/bin/env bash
# [문서를 고쳤을 때] RAG 문서(pmart-all-docs)를 색인한다 — 웹훅 대신 손으로(2026-12-07). 다시 돌려도 된다.
# 먼저: 개발자 PC 에서 ops/run-vm.sh upload(문서 폴더도 올라간다), VM 에서 ./2-up.sh ai
. "$(dirname "$0")/_common.sh"
no_build_running
cd "$RT" && ./docs-index.sh
