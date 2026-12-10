// 포장 인계 현황(bff 0.11.0 packing-handover, 보기만) — 목(MSW) 기준. 실서버 확인은 아니다.
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';

import { renderAt } from '../../test/render';

const calls = (sent: readonly Request[]) =>
  sent.filter((r) => new URL(r.url).pathname.endsWith('/backoffice/views/packing-handover')).map((r) => new URL(r.url).searchParams);

describe('포장 인계 현황(우리 센터)', () => {
  it('주소의 센터로 고정해 끝나지 않은 출고만 — 주문번호·단계·포장별 인계·배송', async () => {
    const view = renderAt('/c/MFC-BJG-01/packing-handover');
    const rows = await screen.findAllByTestId('packing-row');
    expect(rows).toHaveLength(4); // 취소 출고·다른 센터 출고는 없다
    expect(screen.queryByText('10000009')).not.toBeInTheDocument();
    const q = calls(view.sent)[0]!;
    expect([q.get('mfcId'), q.get('size'), q.getAll('state'), q.get('cursor')]).toEqual(['MFC-BJG-01', '50', [], null]);

    const row = (orderNumber: string) => rows.find((r) => r.textContent?.includes(orderNumber))!;
    expect(within(row('10000001')).getByTestId('stage')).toHaveTextContent('출고요청');
    expect(within(row('10000002')).getByTestId('stage')).toHaveTextContent('피킹중');
    // 화면 번호(ADR-0070·0085): 배송은 D + 주문번호, 라이더는 rider display-names(0.18.0 RS-MFC)로 번호만 "R4829"(가린 이름은 title)
    expect(within(row('10000002')).getByTestId('delivery-state')).toHaveAttribute('title', 'D10000002'); // 첫 칸 주문번호와 같은 번호 — 글자로는 한 번만(2026-12-10)
    expect(within(row('10000002')).getByTestId('delivery')).not.toHaveTextContent('D10000002');
    await waitFor(() => expect(within(row('10000002')).getByTestId('delivery')).toHaveTextContent(/배정\s*R4829/));
    expect(within(row('10000002')).getByTestId('rider-label')).toHaveAttribute('title', '김*수');
    expect(within(row('10000002')).getByTestId('delivery')).not.toHaveTextContent('김*수');
    expect(within(row('10000002')).getByTestId('delivery')).not.toHaveTextContent('DLV-');
    expect(within(row('10000002')).getByTestId('system-numbers')).toHaveAttribute('title', expect.stringContaining('DLV-ORD-P-2')); // 칸 글자 대신 마우스 올림(2026-12-10)
    // 단계 규칙에 없는 조합은 추정하지 않고 원천 출고 상태
    expect(within(row('10000003')).getByTestId('stage')).toHaveTextContent('단계 없음 — 출고 준비 중');
    expect(within(row('10000003')).getByTestId('delivery')).toHaveTextContent('배송 없음');
    // 일부 인계: 가져간 포장과 남은 포장
    const partial = row('10000004');
    expect(within(partial).getByTestId('stage')).toHaveTextContent('일부 인계');
    expect(within(partial).getByText('재발송')).toBeInTheDocument();
    expect(within(partial).getByTestId('packages')).toHaveTextContent('밀봉 1 / 2 · 인계 1 · 남음 1');
    // 포장 표기 = 라벨 인계 번호(bff 0.21.0 DL-2, 새 포장 4자리), 원천이 아직 안 주면 출고 안 순서 "포장 2"
    expect(within(partial).getByTestId('packages')).toHaveTextContent(/포장 5902 · 인계됨 · 인계 확정 · .* R5032 인계/);
    expect(within(partial).getByTestId('packages')).toHaveTextContent('포장 2 · 밀봉');
    // 포장 시스템 ID 는 접힌 시스템 번호 칸에만
    expect(within(partial).getByTestId('packages')).not.toHaveTextContent('PKG-4-');
    expect(within(partial).getByTestId('system-numbers')).toHaveAttribute('title', expect.stringContaining('PKG-4-1'));
  });

  it('상태를 고르면 state 로 부르고, 배송 원천을 못 읽으면 "모름(조회 실패)"와 경고(배송 없음과 구분)', async () => {
    const view = renderAt('/c/MFC-BJG-01/packing-handover');
    await screen.findAllByTestId('packing-row');
    await userEvent.selectOptions(screen.getByLabelText('출고 상태'), 'CANCELLED');
    expect(await screen.findByRole('alert')).toHaveTextContent('delivery-execution-service');
    const rows = await screen.findAllByTestId('packing-row');
    expect(rows).toHaveLength(1);
    expect(within(rows[0]!).getByTestId('delivery')).toHaveTextContent('모름(조회 실패)');
    // 주문번호가 없는 옛 주문은 "번호 없음"만(ADR-0070 덧붙임 — 시스템 ID 끝자리도 목록에 내지 않는다)
    expect(within(rows[0]!).getAllByTestId('display-number')[0]).toHaveTextContent(/^번호 없음$/);
    expect(calls(view.sent).at(-1)!.getAll('state')).toEqual(['CANCELLED']);
  });
});
