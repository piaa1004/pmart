# [pmart-native 로컬] 백엔드 deploy/vault/config/listener-local.hcl 와 같고 cluster 포트만 8201 → 8291(2026-12-01).
# 이유: 로컬 환경은 모든 컨테이너가 netns 하나를 같이 쓰는데 order-service 가 8201 이라 Vault cluster 포트와 겹쳐
#       order-service 가 BindException(Address in use)으로 못 뜬다. 단일 노드라 cluster 포트는 안 쓰이지만 Vault 가 항상 연다.
# cluster_addr(vault.hcl 의 8201)는 infra.yml 의 VAULT_CLUSTER_ADDR 로 덮는다. 백엔드 원본(sync-runtime.sh 가 vault/ 로 복사)은 고치지 않는다.
listener "tcp" {
  address         = "0.0.0.0:8200"
  cluster_address = "0.0.0.0:8291"
  tls_disable     = true
}
