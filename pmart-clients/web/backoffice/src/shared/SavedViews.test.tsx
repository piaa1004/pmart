// 목록 "내 보기"(2026-11-18) — 지금 주소 조건을 이름 붙여 이 브라우저에 저장, 누르면 그 조건으로, 지우기, 개인정보·쪽 조건은 빼고 저장
import { screen } from '@testing-library/react';
import { afterEach, describe, expect, it } from 'vitest';

import { as, renderAt } from '../test/render';
import { cleanSearch } from './SavedViews';

afterEach(() => window.localStorage.clear());

describe('내 보기', () => {
  it('저장할 조건에서 쪽·개인정보 조건은 빼고 순서를 맞춘다', () => {
    expect(cleanSearch('?type=PRICE&cursor=C2&reviewState=REVIEW_PENDING')).toBe('?reviewState=REVIEW_PENDING&type=PRICE');
    expect(cleanSearch('?phone=01012345678')).toBe('');
    expect(cleanSearch('')).toBe('');
  });

  it('목록 위에 저장한 보기 칸을 그리지 않는다(2026-12-10 — 라이더 백오피스와 같게)', async () => {
    renderAt('/claims', as.cs);
    expect(await screen.findByRole('heading', { name: /클레임/ })).toBeInTheDocument();
    expect(screen.queryByTestId('saved-views')).not.toBeInTheDocument();
    expect(screen.queryByTestId('saved-views-toggle')).not.toBeInTheDocument();
  });
});
