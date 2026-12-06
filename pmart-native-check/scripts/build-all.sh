#!/bin/bash
# 남은 앱을 한 번에 하나씩: native → jvm. 이미 이미지가 있으면 건너뜀. 실패는 summary 에 남기고 계속
. "$(dirname "$0")/common.sh"
APPS="auth-service product-service product-content-service pricing-service storefront-service center-master-service delivery-serviceability-service mfc-inventory-service approval-service backoffice-bff mfc-inbound-service cdc-inventory-service customer-service cart-service api-gateway order-orchestration-service payment-service mfc-capacity-service mfc-fulfillment-service delivery-capacity-service claim-service search-service delivery-dispatch-service delivery-execution-service delivery-tracking-service rider-service mfc-location-service mfc-quality-service fulfillment-routing-service notification-service audit-service case-service eureka-server ai-assistant-service"
for a in $APPS; do
  docker image inspect pmn/$a:native >/dev/null 2>&1 || "$W/scripts/native-build.sh" $a
  docker image inspect pmn/$a:jvm    >/dev/null 2>&1 || "$W/scripts/jvm-build.sh" $a
done
echo "$(date +%T) build-all DONE" | tee -a "$W/logs/summary.txt"
