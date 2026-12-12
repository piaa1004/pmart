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
afterEach(async () => {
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
  // 위 cleanup() 으로 화면을 내린 뒤 끊긴 연결(재고 실시간 SSE 등)이 닫힐 틈을 준다. MSW 3 은 소켓 단계에서 가로채는데, 닫히는
  // 중인 연결에 다음 시험 요청이 실리면 다시 열 때 목을 비껴 실제 접속(ECONNREFUSED)으로 나갔다(2026-12-12 inbound 시험).
  // afterEach 를 따로 두지 않는다 — vitest 는 afterEach 를 등록 역순으로 돌려, 나눠 두면 화면을 내리기 전에 기다린다.
  // (Testing Library 가 스스로 등록하는 cleanup 은 먼저 등록돼 맨 나중에 돌고, 그때는 내릴 화면이 없다.)
  await new Promise((resolve) => setTimeout(resolve, 20));
});
afterAll(() => server.close());
