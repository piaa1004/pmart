# 백오피스 웹 5개(pmart-clients web/*) + Swagger UI — 빌드한 정적 파일 + nginx 한 컨테이너(GCP VM, docs/web-containers.md)
# 빌드 맥락은 scripts/web-build.sh 가 만든다: src/ = pmart-clients 고정 커밋(git archive — web/·tools/web-tools·루트 package*), contracts/ = 백엔드 고정 커밋의 contracts/openapi.
# 클라이언트 코드는 고치지 않는다. API 주소는 빌드 환경변수 VITE_PMART_API_BASE(앱 코드가 이미 읽는 값)로 — 게이트웨이 https://<VM IP>:8443.
# IP 는 자리 __PMART_PUBLIC_HOST__ 로 넣고 nginx 가 내줄 때 접속 호스트로 바꾼다(webs/pmart/host.conf) — 이미지가 특정 IP 에 묶이지 않는다.
# nginx 는 정적 파일만 준다(API 중계 없음 — CORS 는 게이트웨이).
FROM node:22-slim AS build
WORKDIR /src
COPY src/ ./
RUN npm ci --no-audit --no-fund && npm --prefix tools/web-tools ci --no-audit --no-fund
COPY contracts/ /contracts/
ARG CONTRACTS_SHA
# API 타입 생성(Git 밖 — 빌드마다 만든다). 계약은 백엔드 고정 커밋(versions.env BACKEND_SHA)
#   rider-backoffice 는 만든 타입을 자기 src/api/generated 로 복사하는 단계가 하나 더 있다(그 앱 package.json gen:api)
RUN PMART_CONTRACTS_DIR=/contracts PMART_CONTRACTS_SHA=$CONTRACTS_SHA npm --prefix tools/web-tools run gen:api \
 && cd web/rider-backoffice && node scripts/copy-generated.mjs
# 카카오 지도 키(라이더 관제)는 넣지 않는다 — 공개 이미지에 키가 굳는다. 자리 __PMART_KAKAO_JS_KEY__ 만 넣고 nginx 가 내줄 때 VM 의 키로 바꾼다
#   (webs/pmart/kakao.conf·host.conf, 2026-12-04). VM 에 키가 없으면 빈 값 → 관제가 표로 보인다(앱 동작)
ENV VITE_PMART_API_BASE=https://__PMART_PUBLIC_HOST__:8443/api/v1 VITE_KAKAO_JS_KEY=__PMART_KAKAO_JS_KEY__
RUN for a in backoffice hr-backoffice mfc-backoffice rider-backoffice cdc-backoffice; do npm run build -w web/$a || exit 1; done \
 && grep -rq '__PMART_PUBLIC_HOST__' web/backoffice/dist/assets || { echo "빌드 결과에 API 주소 자리가 없다(VITE_PMART_API_BASE 를 앱이 안 읽는다)"; exit 1; } \
 && grep -rq '__PMART_KAKAO_JS_KEY__' web/rider-backoffice/dist/assets || { echo "라이더 관제 빌드에 카카오 키 자리가 없다(VITE_KAKAO_JS_KEY)"; exit 1; }

FROM node:22-slim AS swagger
RUN mkdir /s && cd /s && npm pack -q swagger-ui-dist@5.17.14 && tar -xzf swagger-ui-dist-5.17.14.tgz

FROM nginx:1.29-alpine
COPY --from=build /src/web/backoffice/dist       /usr/share/nginx/html/backoffice
COPY --from=build /src/web/hr-backoffice/dist    /usr/share/nginx/html/hr-backoffice
COPY --from=build /src/web/mfc-backoffice/dist   /usr/share/nginx/html/mfc-backoffice
COPY --from=build /src/web/rider-backoffice/dist /usr/share/nginx/html/rider-backoffice
COPY --from=build /src/web/cdc-backoffice/dist   /usr/share/nginx/html/cdc-backoffice
COPY --from=swagger /s/package/ /usr/share/nginx/html/api-docs/
COPY swagger-initializer.js /usr/share/nginx/html/api-docs/swagger-initializer.js
COPY default.conf /etc/nginx/conf.d/default.conf
COPY pmart/ /etc/nginx/pmart/
ARG CLIENTS_REF
LABEL pmart.web.revision=$CLIENTS_REF pmart.runtime=nginx
