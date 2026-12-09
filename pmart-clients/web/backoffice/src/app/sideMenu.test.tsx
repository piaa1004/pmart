// 왼쪽 메뉴 접기(2026-11-19 — 좁은 화면에서 본문이 답답하다)
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import { as, renderAt } from '../test/render';

beforeEach(() => window.localStorage.clear());
afterEach(() => Object.defineProperty(window, 'innerWidth', { value: 1440, writable: true, configurable: true }));

describe('왼쪽 메뉴 접기', () => {
  it('접기 단추 → 묶음 아이콘만(이름은 마우스를 올리면), 누르면 그 묶음 첫 화면 — 고른 것은 기억', async () => {
    const user = userEvent.setup();
    const first = renderAt('/', as.cs);
    expect(await screen.findByTestId('side-menu')).toHaveAttribute('data-collapsed', 'false');
    await user.click(screen.getByRole('button', { name: '메뉴 접기' }));
    expect(screen.getByTestId('side-menu')).toHaveAttribute('data-collapsed', 'true');
    // 2026-11-19 관제 형식: 아이콘 + 글자, 누르면 하위 메뉴 판 → 메뉴를 누르면 이동하고 판은 닫힘
    const rail = screen.getByTestId('nav-rail-cs');
    expect(rail).toHaveAttribute('title', '고객센터');
    expect(rail).toHaveTextContent('고객센터');
    await user.click(rail);
    const panel = screen.getByTestId('nav-rail-panel');
    expect(rail).toHaveAttribute('aria-expanded', 'true');
    const items = within(panel).getAllByRole('menuitem');
    expect(items.length).toBeGreaterThan(1);
    await user.click(items[0]!);
    await waitFor(() => expect(screen.getByTestId('page-title')).not.toHaveTextContent(/^$/));
    expect(screen.queryByTestId('nav-rail-panel')).not.toBeInTheDocument();
    first.unmount();

    renderAt('/', as.cs);
    expect(await screen.findByTestId('side-menu')).toHaveAttribute('data-collapsed', 'true'); // 기억
    await user.click(screen.getByRole('button', { name: '메뉴 펴기' }));
    expect(screen.getByTestId('side-menu')).toHaveAttribute('data-collapsed', 'false');
  });

  it('하위 메뉴 판은 Esc 로 닫힌다', async () => {
    window.localStorage.setItem('pmart.backoffice.menu', 'collapsed');
    const user = userEvent.setup();
    renderAt('/', as.cs);
    await user.click(await screen.findByTestId('nav-rail-cs'));
    expect(screen.getByTestId('nav-rail-panel')).toBeInTheDocument();
    await user.keyboard('{Escape}');
    expect(screen.queryByTestId('nav-rail-panel')).not.toBeInTheDocument();
  });

  it('머리줄 맥락: 시계 — 위치 줄 역할 꼬리표는 없다(2026-12-10 라이더 백오피스로 통일, 역할은 내 정보 메뉴)', async () => {
    renderAt('/', as.admin);
    await screen.findByTestId('header-clock');
    expect(screen.queryByTestId('header-roles')).not.toBeInTheDocument();
    expect(screen.getByTestId('header-clock')).toHaveTextContent(/\d{2}:\d{2}:\d{2}/);
  });

  it('고른 적이 없으면 좁은 화면(1280px 미만)은 접어서 시작', async () => {
    Object.defineProperty(window, 'innerWidth', { value: 1024, writable: true, configurable: true });
    renderAt('/', as.cs);
    expect(await screen.findByTestId('side-menu')).toHaveAttribute('data-collapsed', 'true');
  });

  it('휴대폰 폭(640px 미만)은 넓은 화면에서 "펴기"를 골라 뒀어도 접어서 시작 — 그때 편 것은 기억하지 않는다(2026-11-23)', async () => {
    const user = userEvent.setup();
    window.localStorage.setItem('pmart.backoffice.menu', 'open');
    const listeners: Array<() => void> = [];
    vi.stubGlobal('matchMedia', (q: string) => ({ matches: q === '(max-width: 639px)', media: q, addEventListener: (_: string, l: () => void) => listeners.push(l), removeEventListener: () => undefined }));
    try {
      renderAt('/', as.cs);
      expect(await screen.findByTestId('side-menu')).toHaveAttribute('data-collapsed', 'true');
      await user.click(screen.getByRole('button', { name: '메뉴 펴기' }));
      expect(screen.getByTestId('side-menu')).toHaveAttribute('data-collapsed', 'false');
      await user.click(screen.getByRole('button', { name: '메뉴 접기' }));
      expect(screen.getByTestId('side-menu')).toHaveAttribute('data-collapsed', 'true');
      expect(window.localStorage.getItem('pmart.backoffice.menu')).toBe('open'); // 넓은 화면에서 고른 값 그대로
    } finally {
      vi.unstubAllGlobals();
    }
  });
});
