// 찾기 전 빈 화면(2026-11-18 — Shopify 빈 화면 참고). 2026-11-20 사용자 "쓸데없는 말 다 지워" — 설명 문장·번호 형식 표는 빼고 최근 본 것만
import { screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it } from 'vitest';

import { as, renderAt } from '../test/render';

beforeEach(() => window.localStorage.clear());

describe('찾기 전 빈 화면', () => {
  it('배송 확인: 찾기 전 안내 대신 바로 최근 배송 목록(2026-12-10 라이더 백오피스처럼)', async () => {
    const user = userEvent.setup();
    renderAt('/deliveries/DLV-MOCK-1', as.csRider);
    await screen.findByTestId('execution-panel');
    await user.click(screen.getByRole('button', { name: '배송 번호 다시 넣기' })); // 제목 왼쪽 ‹ 단추(2026-11-25 화면 기준)
    expect((await screen.findAllByTestId('delivery-row')).length).toBeGreaterThan(0);
    expect(screen.queryByTestId('start-guide')).not.toBeInTheDocument();
  });

  it('통합 조회: 본 것이 없으면 빈 상자도 그리지 않는다', async () => {
    renderAt('/lookup', as.cs);
    await screen.findByRole('heading', { level: 1, name: '통합 조회' });
    expect(screen.queryByTestId('start-guide')).not.toBeInTheDocument();
  });
});
