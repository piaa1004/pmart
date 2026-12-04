#!/bin/bash
docker system df -v 2>/dev/null | sed -n '/VOLUME NAME/,/^$/p'
command -v zstd >/dev/null || { sudo apt-get install -y -qq zstd >/dev/null 2>&1; }
zstd --version | head -1
