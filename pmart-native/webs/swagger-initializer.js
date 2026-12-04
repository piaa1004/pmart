// Swagger UI 설정 — 명세 목록은 /specs/swagger-config.json(scripts/sync-runtime.sh 가 백엔드 고정 커밋의 contracts/openapi 로 만든다)
window.onload = function () {
  window.ui = SwaggerUIBundle({
    configUrl: '/specs/swagger-config.json',
    dom_id: '#swagger-ui',
    presets: [SwaggerUIBundle.presets.apis, SwaggerUIStandalonePreset],
    layout: 'StandaloneLayout',
  });
};
