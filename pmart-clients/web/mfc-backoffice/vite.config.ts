import tailwindcss from '@tailwindcss/vite';
import react from '@vitejs/plugin-react';
import { defineConfig } from 'vitest/config';

// MFC 백오피스(백엔드 handoff mfc-backoffice/2026-11-15-request-mfc-backoffice). 로그인은 모든 모드에서 employee-auth-service(app=mfc-backoffice).
// mode: `mock`(MSW — 로그인은 목 계정 버튼, Keycloak 없음) / `gateway`(npm run dev:local — 게이트웨이 프록시, Vite 8 은 mode 이름 local 을 막아 gateway 로 2026-11-28) / `lan`(게이트웨이 주소로 직접, CORS).
// 주소(백엔드 확정): 개발 http://localhost:5175, LAN https://192.168.0.40:8445 — 복귀 주소 <출처>/auth/callback 이 백엔드 허용 목록에 있다.

export default defineConfig(({ mode }) => {
  const lan = mode === 'lan';
  return {
    plugins: [react(), tailwindcss()],
    define: {
      'import.meta.env.VITE_PMART_ENV': JSON.stringify(mode === 'mock' || mode === 'test' ? 'mock' : 'local'),
      // 비밀값이 아니라 주소라 여기 둔다(다른 두 백오피스와 같은 게이트웨이). 화면이 HTTPS 라 HTTPS 게이트웨이(8443).
      ...(lan ? { 'import.meta.env.VITE_PMART_API_BASE': JSON.stringify('https://192.168.0.40:8443/api/v1') } : {}),
    },
    server: {
      port: 5175,
      strictPort: true,
      // local 모드 게이트웨이 주소: PMART_GATEWAY(없으면 http://localhost:8080 — PC 6 집 Native 환경은 http://localhost:18080, 2026-11-28)
      proxy: mode === 'gateway' ? { '/api': process.env.PMART_GATEWAY ?? 'http://localhost:8080' } : undefined,
    },
    test: {
      environment: 'jsdom',
      globals: true,
      setupFiles: ['./src/test/setup.ts'],
      include: ['src/**/*.test.{ts,tsx}'],
      // 화면 흐름 시험(입력 여러 칸·여러 요청)이 전체를 함께 돌릴 때 5초 기본을 무작위로 넘긴다 — 실패를 숨기지 않게 시간만 넉넉히
      testTimeout: 15_000,
      // 파일마다 jsdom 을 새로 만든다 — 코어 수만큼 함께 돌리면 노트북에서 화면 찾기(findBy)가 시간을 넘겨 실행마다 다른 시험이 실패했다
      maxWorkers: 4,
    },
  };
});
