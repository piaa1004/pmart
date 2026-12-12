import '@testing-library/jest-dom/vitest';
import { cleanup } from '@testing-library/react';
import { afterAll, afterEach, beforeAll } from 'vitest';

import { resetDb } from '../mocks/db';
import { resetDispatchCancels } from '../mocks/dispatchDelayHandlers';
import { resetStockLedger } from '../mocks/stockLedgerHandlers';
import { resetStockStream } from '../mocks/stockStreamHandlers';
import { server } from './server';

// 목에 없는 요청은 테스트 실패로 본다(네트워크로 새지 않게).
beforeAll(() => server.listen({ onUnhandledFrame: 'error' }));
afterEach(() => {
  server.resetHandlers();
  resetDb();
  resetDispatchCancels();
  resetStockStream();
  resetStockLedger();
  cleanup();
  // 세션 복원 보관(refresh token)·로그인 시작 기록이 다음 테스트로 새지 않게
  sessionStorage.clear();
  // 최근 봄·내 보기·안내 상자 접힘(이 브라우저 보관)도 다음 테스트로 새지 않게
  window.localStorage.clear();
});
afterEach(async () => {
  // 화면을 내린 뒤 끊긴 연결(재고 실시간 SSE 등)이 닫힐 틈을 준다. MSW 3 은 소켓 단계에서 가로채는데, 닫히는 중인 연결에
  // 다음 시험 요청이 실리면 다시 열 때 목을 비껴 실제 접속(ECONNREFUSED)으로 나갔다(2026-12-12 inbound 시험).
  await new Promise((resolve) => setTimeout(resolve, 20));
});
afterAll(() => server.close());
