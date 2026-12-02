# 백오피스 웹 5개(pmart-clients web/*) — 빌드한 정적 파일 + nginx 한 컨테이너(2026-12-01 사용자 "웹도 컨테이너로", docs/web-containers.md)
# 빌드 맥락은 scripts/web-build.sh 가 만든다: src/ = pmart-clients 고정 커밋(git archive — web/·tools/web-tools·루트 package*), contracts/ = 백엔드 고정 커밋의 contracts/openapi.
# 클라이언트 코드는 고치지 않는다. 기본 빌드(`npm run build` — mode production)는 API 를 같은 출처 /api 로 부른다 → nginx 가 netns 안 게이트웨이(localhost:8080)로 넘긴다.
FROM node:22-slim AS build
WORKDIR /src
COPY src/ ./
RUN npm ci --no-audit --no-fund && npm --prefix tools/web-tools ci --no-audit --no-fund
COPY contracts/ /contracts/
ARG CONTRACTS_SHA
# API 타입 생성(Git 밖 — PC 마다 만든다). 계약은 백엔드 고정 커밋(versions.env BACKEND_SHA)
#   rider-backoffice 는 만든 타입을 자기 src/api/generated 로 복사하는 단계가 하나 더 있다(그 앱 package.json gen:api)
RUN PMART_CONTRACTS_DIR=/contracts PMART_CONTRACTS_SHA=$CONTRACTS_SHA npm --prefix tools/web-tools run gen:api \
 && cd web/rider-backoffice && node scripts/copy-generated.mjs
# 카카오 지도 키(라이더 관제)는 넣지 않는다 — 공개 이미지에 키가 굳는다. 없으면 관제가 표로 보인다(앱 동작)
RUN for a in backoffice hr-backoffice mfc-backoffice rider-backoffice cdc-backoffice; do npm run build -w web/$a || exit 1; done

FROM nginx:1.29-alpine
COPY --from=build /src/web/backoffice/dist       /usr/share/nginx/html/backoffice
COPY --from=build /src/web/hr-backoffice/dist    /usr/share/nginx/html/hr-backoffice
COPY --from=build /src/web/mfc-backoffice/dist   /usr/share/nginx/html/mfc-backoffice
COPY --from=build /src/web/rider-backoffice/dist /usr/share/nginx/html/rider-backoffice
COPY --from=build /src/web/cdc-backoffice/dist   /usr/share/nginx/html/cdc-backoffice
COPY default.conf /etc/nginx/conf.d/default.conf
ARG CLIENTS_REF
LABEL pmart.web.revision=$CLIENTS_REF pmart.runtime=nginx
