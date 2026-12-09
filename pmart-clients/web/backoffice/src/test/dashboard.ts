// 대시보드 "지금 처리할 일" 한 줄을 찾는다(2026-12-10 — 예전 "내 할 일" 숫자 칸 대신). 줄이 나타날 때까지 기다린다.
import { waitFor } from '@testing-library/react';

export async function actionRow(id: string): Promise<HTMLElement> {
  let row: HTMLElement | null = null;
  await waitFor(
    () => {
      row = document.querySelector<HTMLElement>(`[data-testid="dash-action"][data-id="${id}"]`);
      if (!row) throw new Error(`처리할 일 줄 없음: ${id}`);
    },
    { timeout: 4000 },
  );
  return row!;
}

/** 그 줄의 건수 글자("7", "50+", "?") */
/** 줄은 건수를 읽은 뒤 등급 묶음을 옮겨 다시 그려질 수 있어(문의: 확인 → 주의) 기다릴 때마다 새로 찾는다 */
export async function actionCount(id: string): Promise<string> {
  await actionRow(id);
  let text = '';
  await waitFor(
    () => {
      const row = document.querySelector<HTMLElement>(`[data-testid="dash-action"][data-id="${id}"]`);
      text = row?.querySelector('[data-testid="dash-action-count"]')?.firstChild?.textContent ?? '';
      if (text === '…' || text === '') throw new Error('읽는 중');
    },
    { timeout: 4000 },
  );
  return text;
}
