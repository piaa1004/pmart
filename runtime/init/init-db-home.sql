-- 집 환경 추가분(pmart-native 가 관리, sync-runtime.sh 가 덮어쓰지 않는다).
-- 백엔드 deploy/local/init-db.sql(423e19f)에 없지만 pmart-config 의 *-local.yml 이 쓰는 DB.
-- LAN 은 이 서비스들을 따로 만든다. 같은 이름 규칙: 서비스 이름의 하이픈을 밑줄로.
-- 볼륨이 처음 만들어질 때만 실행된다. 기존 볼륨에는: docker exec -i pmart-home-postgres-1 psql -p 15432 -U pmart -d pmart < init/init-db-home.sql
SELECT 'CREATE DATABASE employee_auth_service' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'employee_auth_service')\gexec
SELECT 'CREATE DATABASE hr_service' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'hr_service')\gexec
-- 직원 로그인 Keycloak(profile keycloak, 2026-11-28). LAN 은 계정 keycloak 을 따로 두지만 집은 로컬 고정 계정 pmart 를 쓴다
SELECT 'CREATE DATABASE keycloak' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'keycloak')\gexec
