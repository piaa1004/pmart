-- 로컬 환경 추가분 — RAG 전용 PostgreSQL(ai-postgres, pgvector, 15433). pmart-native 가 관리(sync-runtime.sh 가 덮어쓰지 않는다). 2026-12-01
-- embedding-service(ADR-0098)의 DB. pmart-config embedding-service-local.yml 이 localhost:15433/embedding_service, 계정 embedding_service(로컬 공개 시험값)를 쓴다.
-- 백엔드 deploy/local 에는 이 DB 를 만드는 파일이 없다(LAN 은 rag-pgvector 의 rag-init-db.sh). vector 확장은 관리 계정으로 먼저 만든다(Flyway V1 은 있으면 그대로).
-- 볼륨이 처음 만들어질 때만 실행된다. 기존 볼륨에는: docker exec -i pmart-home-ai-postgres-1 psql -p 15433 -U pmart -d ai_assistant_service < init/init-ai-db-home.sql
SELECT 'CREATE ROLE embedding_service LOGIN PASSWORD ''embedding_service''' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'embedding_service')\gexec
SELECT 'CREATE DATABASE embedding_service OWNER embedding_service' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'embedding_service')\gexec
\c embedding_service
CREATE EXTENSION IF NOT EXISTS vector;
