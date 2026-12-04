#!/bin/bash
# pmh-gradle·pmh-work 볼륨을 zstd 로 묶어 2GB 씩 나누고 sha256 목록을 만든다
set -eo pipefail
E=~/export; rm -rf $E; mkdir -p $E; cd $E
for v in pmh-gradle pmh-work; do
  S=$(date +%s)
  sudo tar -C /var/lib/docker/volumes/$v/_data -cf - . | zstd -q -T0 -3 | split -b 2000m -d -a 2 - $v.tar.zst.part
  echo "$v: $(( $(date +%s) - S ))초"
done
sha256sum *.part* > SHA256SUMS
ls -la $E | tail -n +2
du -sh $E
