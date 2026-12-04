# 시뮬레이터(pmart-mfc·cdc·rider-simulation) 컨테이너 — A안: node 에서 vite 개발 서버 그대로(2026-12-01, docs/simulator-containers.md)
# 시뮬레이터 코드는 고치지 않는다. 빌드 맥락은 scripts/sim-build.sh 가 고정 커밋을 git archive 로 풀어 만든다(src/ + 이 폴더 파일).
# socat: 브라우저 → 0.0.0.0:<포트> → 127.0.0.1:<내부 포트>(vite). 시뮬레이터가 "이 PC(루프백)에서 온 요청"만 관제·토큰 발급을 허락하므로
#        (rider server/lanPolicy.ts, mfc server/thisPc.ts) 컨테이너 안에서도 vite 가 보는 상대 주소를 127.0.0.1 로 맞춘다.
#        밖에서는 netns 의 127.0.0.1 포트로만 열리므로(infra.yml) 이 PC 에서만 들어온다 — npm run dev 와 같은 범위.
FROM node:22-slim
RUN apt-get update && apt-get install -y --no-install-recommends socat ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY src/package.json src/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY src/ ./
COPY entrypoint.sh /entrypoint.sh
RUN chmod 755 /entrypoint.sh
ARG SIM_NAME SIM_REF
LABEL pmart.sim.name=$SIM_NAME pmart.sim.revision=$SIM_REF pmart.runtime=node-vite
ENTRYPOINT ["/entrypoint.sh"]
