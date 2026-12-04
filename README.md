# pmart — 개인 개발 저장소 (piaa1004/pmart, private)

팀 프로젝트(code-and-pick)의 저장소들을 폴더로 합친 저장소입니다(2026-12-04). 각 폴더의 예전 커밋 이력은 `git subtree add`로 그대로 들어와 있어서,
예전 커밋 번호(예: 백엔드 `862a102`, config `147f141`)도 이 저장소 안에서 찾을 수 있습니다.

| 폴더 | 원래 저장소 | 가져온 판 |
|---|---|---|
| `pmart-native/` | piaa1004/pmart-native (`vm-refactor`) | GCP VM 실행·Native 이미지 빌드 |
| `pmart-backend/` | piaa1004/pmart-backend (`main`) | 백엔드 |
| `pmart-clients/` | piaa1004/pmart-clients (`main` + `vm-fixes-2026-12-04`) | 앱·웹 |
| `pmart-config/` | piaa1004/pmart-config (`main`) | config-server 설정(예전 `pmart-backend/deploy/lan/.config-repo`) |
| `pmart-mfc-simulation/`, `pmart-rider-simulation/`, `pmart-cdc-simulation/` | piaa1004/pmart-*-simulation (`main`) | 시뮬레이터 |
| `pmart-all-docs/` | piaa1004/pmart-all-docs (`main`) | 문서(RAG 원본) |

- 합치지 않은 예전 브랜치는 `archive/<폴더>/<브랜치>` 로 보관했습니다(폴더 없이 예전 저장소 모양 그대로).
- 팀 저장소(code-and-pick) 변경 받기: `pmart-native/ops/upstream-pull.sh <폴더>` (`git subtree pull`, `--squash` 쓰지 않음).
- 저장소 밖 자료(`.pmart-vault/`, `pmart-seed/`, `data/` 등)는 `.gitignore` 에 있습니다.
