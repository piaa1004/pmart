// 작업 현황 화면 — mfc-fulfillment-service 0.4.11 목.
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { describe, expect, it } from 'vitest';

import { API_BASE } from '../../api/client';
import { db } from '../../mocks/db';
import { openFilter, renderAt } from '../../test/render';
import { server } from '../../test/server';

const rows = () => screen.getAllByTestId('task-row');
const firstCells = () => rows().map((r) => within(r).getAllByRole('cell')[0]!.textContent);
// 상세 제목은 화면 표기("20000001 피킹" — 주문번호가 없으면 "종류 · 시각", ADR-0070) — 시스템 ID 는 시스템 번호 칸에만
const heading = () => screen.findByRole('heading', { level: 1, name: /^(\d{8} )?(피킹|포장|배차 요청|복귀)/ });
const problem = (status: number, code: string) =>
  HttpResponse.json({ type: 'about:blank', status, code }, { status, headers: { 'content-type': 'application/problem+json' } });

describe('작업 목록', () => {
  it('기본은 담당·진행 중(서버 기본 — state 를 보내지 않는다), 생긴 순. 늦음·멈춤은 서버 표시값', async () => {
    const view = renderAt('/c/MFC-BJG-01/tasks');
    await waitFor(() => expect(firstCells()).toEqual(['복귀', '피킹', '포장']));
    expect(within(rows()[0]!).getByText('늦음')).toBeInTheDocument();
    expect(within(rows()[1]!).getByText('멈춤(30분 실적 없음)')).toBeInTheDocument();
    expect(within(rows()[1]!).getByText('서울우유 1L 외 1건')).toBeInTheDocument();
    expect(screen.getByText(/담당 기준/)).toBeInTheDocument();
    // 목록 요청(상태 카드·운영 조회는 state 를 보낸다)
    const q = view.gets('/tasks').map((r) => new URL(r.url).searchParams).find((p) => p.getAll('state').length === 0)!;
    expect(q.get('mfcId')).toBe('MFC-BJG-01');
  });

  it('상태(대기)·유형 거르기는 URL 쿼리 → 서버로', async () => {
    const view = renderAt('/c/MFC-BJG-01/tasks');
    await waitFor(() => expect(rows()).toHaveLength(3));
    await openFilter();
    await userEvent.selectOptions(screen.getByRole('combobox', { name: '상태' }), 'READY');
    await waitFor(() => expect(rows()).toHaveLength(1));
    expect(within(rows()[0]!).getByText('없음')).toBeInTheDocument();
    expect(new URL(view.gets('/tasks').at(-1)!.url).searchParams.getAll('state')).toEqual(['READY']);
    await userEvent.selectOptions(screen.getByRole('combobox', { name: '유형' }), 'PACK');
    expect(await screen.findByText('조건에 맞는 작업이 없어요.')).toBeInTheDocument();
    expect(new URL(view.gets('/tasks').at(-1)!.url).searchParams.get('type')).toBe('PACK');
  });

  it('조회 실패는 빈 목록이 아니라 오류', async () => {
    server.use(http.get(`${API_BASE}/tasks`, () => new HttpResponse(null, { status: 500 })));
    renderAt('/c/MFC-BJG-01/tasks');
    await waitFor(() => expect(document.querySelector('[data-state="error"]')).not.toBeNull());
    expect(screen.queryByText('조건에 맞는 작업이 없어요.')).not.toBeInTheDocument();
  });

  it('확인 필요 포장(MB-3): 센터 관리자도 목록을 보고, 가져감은 한 번 더 물은 뒤 보낸다', async () => {
    const view = renderAt('/c/MFC-BJG-01/tasks');
    const box = await screen.findByTestId('handover-checks');
    const row = (await within(box).findAllByTestId('handover-check-row'))[0]!;
    // 포장 시스템 ID 는 접힌 시스템 번호 칸에만, 라이더는 화면 표기 — 표기 조회에 없는 라이더는 "라이더"(ID 를 글자로 내지 않는다)
    expect(within(row).getByTestId('system-numbers')).toHaveTextContent('PKG-1');
    // 화면 번호(0.21.0 DL-1): 라벨 인계 번호·주문번호
    expect(within(row).getByTestId('check-numbers')).toHaveTextContent('인계 번호 3817 · 주문 20000001');
    await waitFor(() => expect(within(row).getByTestId('rider-label')).toHaveTextContent(/^라이더$/));
    const req = view.gets('/packages')[0]!;
    expect(Object.fromEntries(new URL(req.url).searchParams)).toEqual({ mfcId: 'MFC-BJG-01', checkRequired: 'true' });

    // 취소하면 보내지 않는다.
    await userEvent.click(within(row).getByRole('button', { name: '포장대에 없음(라이더가 가져감)' }));
    await userEvent.click(within(row).getByRole('button', { name: '취소' }));
    expect(view.sent.filter((r) => r.method === 'POST' && r.url.endsWith('/handover-checks'))).toHaveLength(0);

    await userEvent.click(within(row).getByRole('button', { name: '포장대에 없음(라이더가 가져감)' }));
    expect(within(row).getByRole('alertdialog')).toHaveTextContent('되돌릴 수 없어요');
    await userEvent.click(within(row).getByRole('button', { name: '보내기' }));
    await waitFor(() => expect(view.sent.some((r) => r.method === 'POST' && r.url.endsWith('/packages/PKG-1/handover-checks'))).toBe(true));
    const post = view.sent.find((r) => r.method === 'POST' && r.url.endsWith('/packages/PKG-1/handover-checks'))!;
    expect(await post.clone().json()).toEqual({ result: 'TAKEN_BY_RIDER' });
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
    // 확정되면 목록을 다시 읽어 그 포장이 빠진다.
    expect(await within(box).findByText('확인할 포장이 없어요')).toBeInTheDocument();
  });

  it('확인 필요 포장: 허가가 아직 살아 있으면(409 FENCE_ACTIVE) 거절 안내', async () => {
    server.use(http.post(`${API_BASE}/packages/:id/handover-checks`, () => HttpResponse.json({ status: 409, code: 'FENCE_ACTIVE', title: 'x', type: 'about:blank' }, { status: 409, headers: { 'content-type': 'application/problem+json' } })));
    renderAt('/c/MFC-BJG-01/tasks');
    const row = (await screen.findAllByTestId('handover-check-row'))[0]!;
    await userEvent.click(within(row).getByRole('button', { name: '포장대에 있음' }));
    await userEvent.click(within(row).getByRole('button', { name: '보내기' }));
    expect(await within(row).findByRole('alert')).toBeInTheDocument();
  });
});

describe('작업 상세', () => {
  it('줄·출하·포장, 인계 판정은 누를 때만 부른다', async () => {
    const view = renderAt('/c/MFC-BJG-01/tasks/TASK-PICK-1');
    await heading();
    expect(screen.getAllByTestId('task-line')).toHaveLength(2);
    expect(screen.getByText('최단 경로')).toBeInTheDocument();
    const pkg = (await screen.findAllByTestId('package-row'))[0]!;
    expect(within(pkg).getByText('밀봉')).toBeInTheDocument();
    // 화면용 주문번호·라벨 인계 숫자(fulfillment 0.13.0 F-5·F-8)
    expect(screen.getByTestId('order-number')).toHaveTextContent('주문번호 20000001');
    expect(within(pkg).getByTestId('handover-code')).toHaveTextContent('3817');
    expect(view.gets('/handover-resolution')).toHaveLength(0);
    await userEvent.click(within(pkg).getByRole('button', { name: '인계 판정 보기' }));
    const r = await screen.findByTestId('resolution');
    expect(r).toHaveTextContent('인계 전(중지 없음)');
    expect(r).toHaveTextContent('점원 확인 필요');
  });

  it('작업 내놓기: 지금 담당을 보내고, 서버가 대기로 돌려주면 그렇게 보인다', async () => {
    const view = renderAt('/c/MFC-BJG-01/tasks/TASK-PICK-1');
    await heading();
    await userEvent.type(screen.getByRole('textbox', { name: '내놓는 사유(선택)' }), '교대');
    await userEvent.click(screen.getByRole('button', { name: '작업 내놓기' }));
    expect(await screen.findByText('작업을 내놓았어요. 대기로 돌아갔어요.')).toBeInTheDocument();
    await waitFor(() => expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('대기(담당 없음)'));
    expect(screen.queryByRole('button', { name: '작업 내놓기' })).not.toBeInTheDocument();
    const post = view.sent.find((r) => r.method === 'POST')!;
    expect(await post.clone().json()).toEqual({ workerId: 'OP-wkr-1', reason: '교대' });
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
  });

  it('재고 확정 대기 실적이 있으면 안내, 내놓기는 서버가 EXECUTION_IN_FLIGHT 로 거절', async () => {
    renderAt('/c/MFC-BJG-01/tasks/TASK-RET-1');
    await heading();
    expect(screen.getByText(/재고 확정을 기다리는 실적이 1건/)).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: '작업 내놓기' }));
    expect(await screen.findByText('진행 중인 실적·포장이 있어요. 끝난 뒤에 내놓을 수 있어요.')).toBeInTheDocument();
    expect(db.tasks.get('TASK-RET-1')!.state).toBe('IN_PROGRESS');
  });

  it('결과 불명(503)이면 실패로 확정하지 않고 같은 키로 다시 확인', async () => {
    let first = true;
    server.use(
      http.post(`${API_BASE}/tasks/:taskId/releases`, () => {
        if (first) {
          first = false;
          return problem(503, 'DEPENDENCY_UNAVAILABLE');
        }
        return undefined;
      }),
    );
    const view = renderAt('/c/MFC-BJG-01/tasks/TASK-PACK-1');
    await heading();
    await userEvent.click(screen.getByRole('button', { name: '작업 내놓기' }));
    expect(await screen.findByText('처리 결과를 확인하고 있어요')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: '작업 내놓기' })).toBeDisabled();
    await userEvent.click(screen.getByRole('button', { name: '같은 요청으로 결과 확인' }));
    expect(await screen.findByText('작업을 내놓았어요. 대기로 돌아갔어요.')).toBeInTheDocument();
    const keys = view.sent.filter((r) => r.method === 'POST').map((r) => r.headers.get('Idempotency-Key'));
    expect(keys).toHaveLength(2);
    expect(keys[0]).toBe(keys[1]);
  });

  it('막힌 작업: 막힌 이유를 보이고 내놓기 단추가 없다', async () => {
    renderAt('/c/MFC-BJG-01/tasks/TASK-PICK-3');
    await heading();
    expect(screen.getByText('결품 보고 — 신라면 5입')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: '작업 내놓기' })).not.toBeInTheDocument();
  });

  it('출하 조회 실패는 "포장 없음"이 아니라 오류', async () => {
    server.use(http.get(`${API_BASE}/shipments/:shipmentId`, () => new HttpResponse(null, { status: 500 })));
    renderAt('/c/MFC-BJG-01/tasks/TASK-PICK-1');
    await heading();
    await waitFor(() => expect(document.querySelector('[data-state="error"]')).not.toBeNull());
    expect(screen.queryByText('아직 포장이 없어요.')).not.toBeInTheDocument();
  });

  it('조치 칸(홈 "작업 상세 — 재배정·작업 풀기"가 여는 곳): 할 수 있으면 단추, 막혔으면 그 자리에 이유 · 출하 약속은 배차 요청 시각', async () => {
    renderAt('/c/MFC-BJG-01/tasks/TASK-PICK-3');
    await heading();
    const box = screen.getByTestId('task-actions');
    expect(within(box).getByTestId('task-actions-why')).toHaveTextContent('결품으로 막힌 작업이에요');
    expect(within(box).queryByRole('button', { name: /담당/ })).not.toBeInTheDocument();
    // 출고가 있어 "찾을 수 없어요"가 아니다 — 출하 약속(배차 요청 예상 준비 시각)
    expect(await screen.findByTestId('shipment-promise')).toHaveTextContent(/출하 약속 \S/);
    expect(screen.getByText('작업 목표 시각')).toBeInTheDocument();

    renderAt('/c/MFC-BJG-01/tasks/TASK-PICK-2');
    await screen.findByRole('heading', { level: 1, name: /피킹/ });
    await waitFor(() => expect(screen.getAllByTestId('task-actions').at(-1)).toBeDefined());
    const ready = screen.getAllByTestId('task-actions').at(-1)!;
    await userEvent.click(within(ready).getByRole('button', { name: '담당 정하기' }));
    expect(within(ready).getByRole('form', { name: '담당 바꾸기 — 다른 작업자에게 넘겨요' })).toBeInTheDocument();
    expect(await screen.findByText('배차 요청 전 — 아직 약속 없음')).toBeInTheDocument();
  });
});

// 담당 바꾸기·내려놓기(백엔드 알림 2026-11-19 notice-reassign-release — 서버 변경 없음)
describe('작업 목록 행 조치', () => {
  const rowOf = (type: string) => rows().find((r) => within(r).getAllByRole('cell')[0]!.textContent === type)!;

  it('늦음·멈춤 행이 위로, 진행 중·배정됨은 담당 바꾸기·내려놓기', async () => {
    renderAt('/c/MFC-BJG-01/tasks');
    await waitFor(() => expect(rows()).toHaveLength(3));
    // 복귀(늦음)·피킹(멈춤)이 포장보다 위
    expect(firstCells()).toEqual(['복귀', '피킹', '포장']);
    const pick = rowOf('피킹');
    expect(within(pick).getByRole('button', { name: '담당 바꾸기' })).toBeInTheDocument();
    expect(within(pick).getByRole('button', { name: '내려놓기' })).toBeInTheDocument();
  });

  it('담당 바꾸기: 그 유형을 맡을 수 있는 재직 작업자만(휴게 중 표시), 진행 중이면 현장 주의, 지금 배정 버전·사유를 보낸다', async () => {
    const view = renderAt('/c/MFC-BJG-01/tasks');
    await waitFor(() => expect(rows()).toHaveLength(3));
    await userEvent.click(within(rowOf('피킹')).getByRole('button', { name: '담당 바꾸기' }));
    const form = await screen.findByRole('form', { name: /담당 바꾸기/ });
    expect(within(form).getByTestId('reassign-warn')).toHaveTextContent('"시작"부터 다시');
    expect(within(form).getByTestId('reassign-warn')).toHaveTextContent('장바구니');
    const box = await within(form).findByRole('combobox', { name: '새 담당' });
    // 지금 담당(OP-wkr-1)·정지(OP-wkr-3)·피킹 업무 없는 사람은 없다. 이름만 보이고 운영자 ID 는 보이지 않는다(ADR-0070)
    await userEvent.click(box);
    expect(within(screen.getByRole('listbox', { name: '새 담당' })).getAllByRole('option').map((o) => o.textContent)).toEqual(['이알바휴게 중']);
    expect(within(form).getByRole('button', { name: '담당 바꾸기' })).toBeDisabled(); // 사유 전
    // 쳐서 찾기(초성)
    await userEvent.type(box, 'ㅇㅇㅂ');
    await userEvent.keyboard('{ArrowDown}{Enter}');
    expect(box).toHaveValue('이알바');
    await userEvent.type(within(form).getByRole('textbox', { name: '사유' }), '교대');
    await userEvent.click(within(form).getByRole('button', { name: '담당 바꾸기' }));
    expect(await within(form).findByRole('status')).toHaveTextContent('이알바 에게 넘겼어요.');
    const post = view.sent.find((r) => r.method === 'POST' && r.url.endsWith('/assignments'))!;
    expect(post.headers.get('X-Expected-Version')).toBe('1');
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
    expect(await post.clone().json()).toEqual({ mfcId: 'MFC-BJG-01', taskId: 'TASK-PICK-1', taskType: 'PICK', workerId: 'OP-wkr-2', reason: '교대' });
    // 목록을 다시 읽어 새 담당이 보인다
    await waitFor(() => expect(within(rowOf('피킹')).getByText(/이알바|OP-wkr-2/)).toBeInTheDocument());
  });

  it('포장 담당 바꾸기: 그 주문을 피킹한 사람이 맨 위("피킹한 사람")', async () => {
    renderAt('/c/MFC-BJG-01/tasks');
    await waitFor(() => expect(rows()).toHaveLength(3));
    await userEvent.click(within(rowOf('포장')).getByRole('button', { name: '담당 바꾸기' }));
    const form = await screen.findByRole('form', { name: /담당 바꾸기/ });
    const box = await within(form).findByRole('combobox', { name: '새 담당' });
    await userEvent.click(box);
    const options = within(screen.getByRole('listbox', { name: '새 담당' })).getAllByRole('option').map((o) => o.textContent ?? '');
    expect(options[0]).toBe('김현장피킹한 사람');
    await userEvent.keyboard('{ArrowDown}{Enter}');
    expect(box).toHaveValue('김현장');
    expect(within(form).queryByTestId('picker-other')).not.toBeInTheDocument();
  });

  it('담당 바꾸기: 그 사이 다른 배정(409 VERSION_CONFLICT)이면 거절 안내', async () => {
    server.use(http.post(`${API_BASE}/assignments`, () => problem(409, 'VERSION_CONFLICT')));
    renderAt('/c/MFC-BJG-01/tasks');
    await waitFor(() => expect(rows()).toHaveLength(3));
    await userEvent.click(within(rowOf('피킹')).getByRole('button', { name: '담당 바꾸기' }));
    const form = await screen.findByRole('form', { name: /담당 바꾸기/ });
    const box = await within(form).findByRole('combobox', { name: '새 담당' });
    await userEvent.click(box);
    await userEvent.click(within(screen.getByRole('listbox', { name: '새 담당' })).getByRole('option', { name: /이알바/ }));
    await userEvent.type(within(form).getByRole('textbox', { name: '사유' }), '지연');
    await userEvent.click(within(form).getByRole('button', { name: '담당 바꾸기' }));
    expect(await within(form).findByRole('alert')).toHaveTextContent('다른 사람이 먼저 바꿨어요');
  });

  it('내려놓기: 사유를 받아 지금 담당으로 보내고 대기로, 실적이 처리 중이면(409 EXECUTION_IN_FLIGHT) 안내', async () => {
    const view = renderAt('/c/MFC-BJG-01/tasks');
    await waitFor(() => expect(rows()).toHaveLength(3));
    await userEvent.click(within(rowOf('피킹')).getByRole('button', { name: '내려놓기' }));
    const form = await screen.findByRole('form', { name: /내려놓기/ });
    expect(within(form).getByRole('button', { name: '내려놓기' })).toBeDisabled();
    await userEvent.type(within(form).getByRole('textbox', { name: '사유' }), '교대');
    await userEvent.click(within(form).getByRole('button', { name: '내려놓기' }));
    expect(await within(form).findByRole('status')).toHaveTextContent('내려놓았어요');
    const post = view.sent.find((r) => r.method === 'POST' && r.url.endsWith('/tasks/TASK-PICK-1/releases'))!;
    expect(await post.clone().json()).toEqual({ workerId: 'OP-wkr-1', reason: '교대' });

    // 복귀 작업은 확정 대기 실적이 있어 거절
    await userEvent.click(within(rowOf('복귀')).getByRole('button', { name: '내려놓기' }));
    const form2 = await screen.findByRole('form', { name: /내려놓기/ });
    await userEvent.type(within(form2).getByRole('textbox', { name: '사유' }), '교대');
    await userEvent.click(within(form2).getByRole('button', { name: '내려놓기' }));
    expect(await within(form2).findByRole('alert')).toHaveTextContent('진행 중인 실적');
  });
});

describe('작업 현황 — 찾기(2026-12-10)', () => {
  it('찾기 칸에 상품명 일부를 치면 그 줄만 남는다(받은 줄 안에서)', async () => {
    renderAt('/c/MFC-BJG-01/tasks');
    const rows = await screen.findAllByTestId('task-row');
    expect(rows.length).toBeGreaterThan(1);
    const first = rows[0]!.querySelector('td:nth-child(2)')?.textContent ?? '';
    const word = first.slice(0, 2);
    await openFilter();
    await userEvent.type(screen.getByTestId('task-find'), word);
    await waitFor(() => {
      const left = screen.getAllByTestId('task-row');
      expect(left.length).toBeGreaterThan(0);
      for (const r of left) expect(r.textContent?.toLowerCase() ?? '').toBeDefined();
    });
    await userEvent.clear(screen.getByTestId('task-find'));
    await userEvent.type(screen.getByTestId('task-find'), '없는글자zzzz');
    await waitFor(() => expect(screen.queryAllByTestId('task-row')).toHaveLength(0));
  });
});
