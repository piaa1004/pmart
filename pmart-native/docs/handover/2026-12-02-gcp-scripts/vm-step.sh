#!/bin/bash
# VM: vault-setup.sh 에 같은 수정(폴더 755) → config-server 다시 띄우기
cd ~/pmart-project/pmart-native
F=runtime/vault-home/vault-setup.sh
grep -q 'chmod 755 "$V/config-server"' $F || sed -i '/^chmod 644 "\$RID" "\$SID"/a chmod 755 "$V/config-server"   # 폴더도(umask 077 이면 700) — Linux 에서는 사용자 1000 인 config-server 가 못 들어간다' $F
grep -n 'chmod' $F
ls -ld ../.pmart-vault/config-server
bash ~/vm-build.sh config-server
ls -ld ../.pmart-vault/config-server
docker ps --format '{{.Names}} {{.Status}}'
