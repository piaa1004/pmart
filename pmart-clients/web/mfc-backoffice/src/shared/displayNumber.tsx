// 화면 번호(ADR-0070, bff 0.14.0·0.15.0 — 백엔드 알림 clients/all/2026-11-18-notice-display-numbers). web/backoffice displayNumber.tsx 와 같은 규칙.
// - 목록·표에는 화면 번호만: 주문 orderNumber(8자리), 배송 deliveryNumber("D74939255", 같은 주문 두 번째부터 "D74939255-2") + 종류, 라이더는 번호만 "R4785"(ADR-0085 — 가린 이름은 마우스를 올리면).
// - 시스템 ID(orderId·deliveryId·riderId·packageId)는 접힌 "시스템 번호" 칸에만(복사 단추).
// - 화면 번호가 null(옛 기록·번호 전 주문)이면 "번호 없음"만(ADR-0070 덧붙임 2026-11-19 — 끝 8자리도 쓰지 않는다). 번호를 화면에서 만들지 않는다.
// - 라이더: bff 가 번호를 주면 그대로. 없으면(센터 관리자는 bff 가 null — 0.15.0) rider 0.18.0 `GET /riders/display-names`(RS-MFC,
//   MFC_SUPERVISOR 허용 — 회신 clients/mfc-backoffice/2026-11-20-reply-rider-display-names)를 한 화면 모아 묻는다.
//   모르는 ID "라이더", 조회 실패 "라이더 조회 실패", 탈퇴로 이름이 지워졌으면 번호만. 라이더 ID 는 글자로 내지 않는다(title 에만).
import { useQuery } from '@tanstack/react-query';

import type { components } from '../api/generated/backoffice-bff';
import { useApi } from '../app/ApiContext';
import { loadRiderName } from './riderNames';
import { CopyButton } from './CopyButton';
import { messages } from './messages';

const m = messages.displayNumber;

export type RiderDisplay = components['schemas']['RiderDisplay'];

/** 번호가 없을 때 — 시스템 ID 도 "끝 8자리 회색"도 보이지 않는다(ADR-0070 덧붙임 2026-11-19). 시스템 ID 는 상세의 시스템 번호 칸에서 */
function Fallback({ note, kind }: { readonly note: string; readonly kind: string }) {
  return (
    <span data-testid="display-number" data-fallback={kind} className="text-xs text-base-content/50">
      {note}
    </span>
  );
}

/** 주문·배송 화면 번호 한 칸. 번호를 읽는 원천이 실패했으면(failed) "번호 확인 불가" — 없는 것과 못 읽은 것을 섞지 않는다 */
export function DisplayNumber({ number, systemId, failed = false }: { readonly number?: string | null | undefined; readonly systemId?: string | null | undefined; readonly failed?: boolean }) {
  if (number)
    return (
      <span className="font-mono" data-testid="display-number">
        {number}
      </span>
    );
  if (!systemId) return <span>{messages.none}</span>;
  return failed ? <Fallback note={m.failed} kind="failed" /> : <Fallback note={m.missing} kind="missing" />;
}

/** 라이더 한 칸 — 번호만 "R4785"(ADR-0085, 사용자 2026-11-22 "R4785 만"), 가린 이름은 title 에. 번호가 없는 옛 기록이면 가린 이름. bff 값이 없으면 rider display-names 로 채운다. 라이더가 없으면 부르는 쪽이 정한다. */
export function RiderLabel({ rider, riderId }: { readonly rider?: RiderDisplay | null | undefined; readonly riderId?: string | null | undefined }) {
  const api = useApi();
  const id = rider?.riderId ?? riderId ?? null;
  const known = !!rider?.riderNumber;
  const q = useQuery({
    queryKey: ['rider-name', id],
    enabled: !!id && !known,
    staleTime: 10 * 60_000,
    retry: false,
    queryFn: () => loadRiderName(api, id ?? ''),
  });
  const shown = known ? { nameMasked: rider?.nameMasked ?? null, riderNumber: rider?.riderNumber ?? null } : q.data;
  if (shown?.riderNumber || shown?.nameMasked)
    return (
      <span data-testid="rider-label" title={shown.riderNumber ? (shown.nameMasked ?? undefined) : undefined}>
        {shown.riderNumber ? <span className="font-mono">{shown.riderNumber}</span> : shown.nameMasked}
      </span>
    );
  if (!id) return <span>{messages.none}</span>;
  return (
    <span data-testid="rider-label" title={id}>
      {q.isError ? <Fallback note={m.riderFailed} kind="failed" /> : q.isSuccess ? <Fallback note={m.riderUnknown} kind="unknown" /> : <Fallback note="…" kind="loading" />}
    </span>
  );
}

/** 접힌 "시스템 번호" 칸 — 값이 있는 것만 */
/** 목록 줄용 — 시스템 ID 를 칸 글자 대신 마우스 올림(title)으로(2026-12-10 사용자 "번호 칸에 다른 글이 같이 있어") */
export function systemTitle(ids: ReadonlyArray<{ readonly label: string; readonly id: string | null | undefined }>): string | undefined {
  const shown = ids.filter((x) => typeof x.id === 'string' && x.id !== '');
  return shown.length === 0 ? undefined : shown.map((x) => `${x.label} ${x.id ?? ''}`).join(' · ');
}

export function SystemNumbers({ ids }: { readonly ids: ReadonlyArray<{ readonly label: string; readonly id: string | null | undefined }> }) {
  const shown = ids.filter((x): x is { readonly label: string; readonly id: string } => typeof x.id === 'string' && x.id !== '');
  if (shown.length === 0) return null;
  return (
    <details className="text-xs" data-testid="system-numbers">
      <summary className="cursor-pointer text-base-content/60">{m.systemNumbers}</summary>
      <dl className="mt-1 grid grid-cols-[4rem_1fr] gap-x-3 gap-y-0.5">
        {shown.map((x) => (
          <div key={`${x.label}:${x.id}`} className="contents">
            <dt className="text-base-content/60">{x.label}</dt>
            <dd className="flex items-center gap-1 break-all font-mono">
              {x.id}
              <CopyButton value={x.id} label={`${x.label} ${x.id}`} />
            </dd>
          </div>
        ))}
      </dl>
    </details>
  );
}
