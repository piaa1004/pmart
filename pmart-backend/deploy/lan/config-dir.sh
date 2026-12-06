# 설정 저장소(ADR-0027·0029) 위치 — lan.sh·render.sh·watch.sh·config-copies.sh 가 백엔드 루트에서 source 한다. 직접 부르지 않는다.
# - 한 저장소(piaa1004/pmart, 2026-12-04~): 옆 폴더 ../pmart-config — 백엔드와 같은 git 저장소의 폴더(CFG_MONO=1)
# - 예전(백엔드만 clone 한 PC): deploy/lan/.config-repo — GitHub pmart-config 를 따로 clone 한 사본(lan.sh 가 clone 한다)
# - PMART_CONFIG_DIR 로 바꿀 수 있다
# git 명령은 `git -C "$CFG_CLONE" … -- .` 로 이 폴더만 본다 — 따로 clone 한 사본이면 저장소 전체, 한 저장소면 pmart-config/ 폴더만.
if [ -n "${PMART_CONFIG_DIR:-}" ]; then
  CFG_CLONE=$PMART_CONFIG_DIR
elif [ -f ../pmart-config/application.yml ]; then
  CFG_CLONE=../pmart-config
else
  CFG_CLONE=deploy/lan/.config-repo
fi
CFG_MONO=
if [ -d "$CFG_CLONE" ] && [ ! -e "$CFG_CLONE/.git" ] && git -C "$CFG_CLONE" rev-parse -q --git-dir >/dev/null 2>&1; then
  CFG_MONO=1
fi
