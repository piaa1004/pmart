"""[pmart-native 로컬] mfc_clone_center.py 의 단계를 원본 = 대상(MFC-BJG-01)으로 부른다(2026-11-30).
원본 스크립트 main() 은 원본과 대상이 같으면 멈춘다(실시간 LAN 1호점을 덮어쓰지 않게). 로컬 1호점은 원본을 고정 파일
(seed-template-2026-11-24.json — lan-seed.sh 가 SKU 를 로컬로 바꿔 둠)에서 읽으므로 같은 센터를 대상으로 해도 원본이 바뀌지 않는다.
스크립트 본문은 고치지 않고 같은 단계 함수를 부른다.
사용: PMART_TARGET_MFC=MFC-BJG-01 python local_clone.py <locations|stock|stock-retry|stock-plan> [--apply] [--all] [--max-loads N]
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mfc_clone_center as c  # noqa: E402

if c.SOURCE != "MFC-BJG-01" or c.frozen() is None:
    raise SystemExit("로컬 실행기는 고정 파일 원본(MFC-BJG-01)일 때만 쓴다")
p = argparse.ArgumentParser()
p.add_argument("step", choices=("locations", "stock", "stock-retry", "stock-plan"))
p.add_argument("--apply", action="store_true")
p.add_argument("--all", action="store_true")
p.add_argument("--max-loads", type=int)
p.add_argument("--out")
a = p.parse_args()
if a.step == "locations":
    sys.exit(1 if c.locations_step(a.apply, a.all) else 0)
if a.step == "stock":
    sys.exit(1 if c.stock_step(a.apply, a.max_loads, False) else 0)
if a.step == "stock-retry":
    sys.exit(1 if c.retry_step(a.apply) else 0)
sys.exit(c.stock_plan_step(a.out))
