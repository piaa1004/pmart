#!/bin/bash
cd ~/pmart-project/pmart-native
git ls-files -- '*.sh' | xargs chmod +x
echo "실행 권한 없는 .sh: $(find . -name '*.sh' -not -path './.git/*' ! -perm -u+x | wc -l)"
