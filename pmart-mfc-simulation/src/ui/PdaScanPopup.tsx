// PDA 입고 찍을 코드 팝업 — 지금 하는 입고 일의 코드를 PDA 화면 순서대로 하나씩 크게(사용자 2026-11-27 "QR코드 pda작업 흐름에 맞게 팝업창이 뜨고 넘어가면 팝업창도 자동으로 다음 작업으로").
// PDA 안의 스캔(칸·상품 하나하나)은 서버가 모른다 → 한 단계 안에서는 "다음 ›"로 넘기고,
// 서버가 아는 단계 끝(하차 인계·수령 확정·검사·적치 끝·새 작업 받음)이 오면 팝업이 저절로 다음 일의 첫 코드로.
// 순서: 입고 일 → 회수품 반입 → 회수품 검수(PDA 가 코드를 찍지 않아 줄마다 판정 안내만, sim/returnInspectView).
import { useEffect, useState } from 'react';
import { useApp, useTick } from '../app/context';
import { inboundJobs, type InboundJob } from '../sim/inboundTrack';
import { Barcode } from './Barcode';
import { BACKEND_FACTS } from '../config';
import { popupIndex, receiveLead, receiveSteps } from '../sim/receiveSteps';
import type { RealBoard } from '../sim/realBoard';
import { pendingReturnInspection } from '../sim/returnInspectView';
import { returnInspectClaimed } from '../sim/realWorker';

interface Code {
  step: string;
  hint: string;
  /** 찍을 코드 — 없으면(회수품 검수: PDA 가 찍지 않음) 판정 안내만 */
  value?: string;
  caption?: string;
  note?: string;
  noteKind?: 'auto' | 'check' | 'none' | 'submit';
}

const kindOf = (v: string) => (/^\d{13}$/.test(v) ? 'ean13' : 'code128');

/** 지금 일하는 입고 건들(앞이 먼저) — PDA 가 받은 검사·적치 → PDA 하차 → PDA 수령. 앞 건을 닫으면 다음 건이 뜬다 */
function liveJobs(jobs: InboundJob[]): InboundJob[] {
  const of = (stage: InboundJob['stage']) => jobs.filter((j) => j.stage === stage && j.arrival?.mode !== 'VIRTUAL');
  return [...new Set([...jobs.filter((j) => j.pdaBusy), ...of('UNLOAD'), ...of('RECEIVE')])];
}

/** 그 건의 지금 단계 코드 — PDA 화면 순서 */
function codesOf(j: InboundJob): { title: string; key: string; codes: Code[]; lead?: number } {
  const a = j.arrival;
  if (j.stage === 'UNLOAD' && a)
    return {
      title: 'PDA 입고 → 하차',
      // 하차는 정차 하나에 한 번(그 차의 송장 모두) — 송장이 여럿이어도 같은 팝업
      key: `${a.key}:unload`,
      codes: a.boxes.map((b, i) => ({ step: `하차 박스 ${i + 1}/${a.boxes.length}`, hint: '박스를 다 찍으면 PDA 에서 인계', value: b.lpn, caption: b.lpn })),
    };
  if (j.stage === 'RECEIVE' && a)
    // PDA 수령 화면 순서 그대로: 도착(송장 — 도착 등록 전일 때만) → 박스 → 낱개(박스 열기 → 상품) 또는 수령(상품) → 확인(온도대마다 입고칸)
    return {
      title: 'PDA 입고 → 수령',
      // 재고 반영이 거절되면 PDA 는 박스(또는 수령)부터 다시 — 거절된 수령마다 새 키로 처음 코드부터
      key: `${j.key}:receive:${j.trf?.rejectedReceiptId ?? ''}`,
      lead: receiveLead(j.trf),
      codes: receiveSteps(j.trf, a.boxes.filter((b) => b.trfId === j.trfId).map((b) => b.lpn), a.tempClass).flatMap((s) =>
        s.codes.map((c) => ({ step: c.label, hint: c.hint, value: c.value, caption: c.caption, note: c.value ? undefined : c.hint, noteKind: 'none' as const })),
      ),
    };
  const it = j.open.find((x) => !!x.task.assigneeId);
  if (it) {
    const t = it.task;
    const kind = t.taskType === 'INSPECT' ? '품질검사' : t.taskType === 'PUTAWAY' ? '적치' : '격리 이동';
    const bc = t.barcodes?.[0];
    return {
      title: `PDA ${kind} · ${t.productName ?? t.sku} 남은 ${it.remain}`,
      // 작업이 바뀌거나 수량이 줄면(서버 반영) 처음부터
      key: `${t.taskId}:${t.doneQty}`,
      codes: [
        { step: '1 위치 확인', hint: '출발 칸', value: t.locationCode, caption: t.locationCode },
        ...(bc ? [{ step: t.taskType === 'INSPECT' ? '2 상품' : '2 상품 싣기', hint: `${it.remain}개 찍고 "실었어요"`, value: bc, caption: t.productName ?? t.sku }] : []),
        ...(t.taskType === 'INSPECT' ? [] : it.dest.slice(0, 1).map((d) => ({ step: '3 내려놓기', hint: '"도착 칸 스캔" → 적치했어요', value: d.code, caption: d.code }))),
      ],
    };
  }
  return { title: '', key: '', codes: [] };
}

const PURPOSE_KO: Record<string, string> = { CLAIM_RETURN: '고객 반품', MISDELIVERY_RECOVERY: '오배송 회수', FAILED_DELIVERY_RETURN: '전달 실패 반납' };

/**
 * 회수품 반입(PDA 재고 이동 → 회수품 반입, clients return_intake.dart): 반납 도착 대기 중 가장 오래된 건 — 반품 칸 → 상품 확인(수량이 같으면 그대로 반입).
 * 서버가 아는 끝 = 반입(대기에서 빠짐) → 다음 대기 건으로 저절로(사용자 2026-12-02 "회수반입 하는 단계는 그릴수있어?")
 */
function returnCodes(real: RealBoard | null): { title: string; label: string; key: string; codes: Code[] } | null {
  const a = real?.returnArrivals[0];
  if (!real || !a) return null;
  const at = new Date(a.arrivedAt);
  const hm = Number.isNaN(at.getTime()) ? '' : ` ${String(at.getHours()).padStart(2, '0')}:${String(at.getMinutes()).padStart(2, '0')} 도착`;
  const more = real.returnArrivals.length > 1 ? ` · 대기 ${real.returnArrivals.length}건` : '';
  const loc = BACKEND_FACTS.returnIntake.code;
  return {
    title: 'PDA 재고 이동 → 회수품 반입',
    label: `${PURPOSE_KO[a.purpose] ?? '회수품'}${hm}${more}`,
    key: `rtn:${a.arrivalId}`,
    codes: [
      { step: '1 반품 칸', hint: '반납 건을 고르고 반품 칸 스캔', value: loc, caption: loc },
      ...a.lines.flatMap((l, i) => {
        const bc = l.sku ? real.skuBarcodes.get(l.sku) : undefined;
        const v = Array.isArray(bc) && bc.length ? bc[0] : l.sku;
        const name = l.productName ?? l.sku ?? '상품 코드 없음';
        // 상품 코드가 없는 줄은 PDA 에서 줄을 직접 넣는다(서버 400) — 찍을 코드가 없으니 빼고 안내만
        return v ? [{ step: `2 상품 확인 ${i + 1}/${a.lines.length}`, hint: `${name} × ${l.qty} — 수량이 같으면 "반납 수량 그대로"`, value: v, caption: `${name} × ${l.qty}` }] : [];
      }),
    ],
  };
}

/** 회수품 검수(PDA 작업 → 반품 검사 "회수품 상태를 확인하세요"): 찍을 코드 없이 줄마다 판정 안내 → 검사 결과 등록 */
function returnInspectCodes(real: RealBoard | null): { title: string; label: string; key: string; codes: Code[]; done: string } | null {
  const v = real ? pendingReturnInspection(real.returnReceipts, returnInspectClaimed) : null;
  if (!v) return null;
  return {
    title: 'PDA 작업 → 반품 검사',
    label: v.label,
    key: v.key,
    codes: v.steps.map((s) => ({ step: s.step, hint: s.hint, note: s.verdict, noteKind: s.kind })),
    done: 'PDA 에서 검사 결과를 등록하면 → 다음 일로 저절로 넘어가요',
  };
}

export function PdaScanPopup() {
  const { sim } = useApp();
  useTick();
  const jobs = inboundJobs(sim.dcArrivals, sim.inboundScan.items, sim.inboundScan.done);
  const [hidden, setHidden] = useState<ReadonlySet<string>>(new Set());
  const live = liveJobs(jobs)
    .map((job) => ({ job, ...codesOf(job) }))
    .filter((x) => x.codes.length);
  // 닫은 건은 건너뛴다 — 같은 정차에 송장이 여럿이면 다음 송장으로
  const inb = live.find((x) => !hidden.has(x.key)) ?? live[0] ?? null;
  const job = inb?.job ?? null;
  // 입고 일이 먼저, 없으면 회수품 반입 대기, 그것도 없으면 회수품 검수 대기
  const rtn: { title: string; label: string; key: string; codes: Code[]; done?: string } | null = !inb ? (returnCodes(sim.board) ?? returnInspectCodes(sim.board)) : null;
  const cur = rtn ?? inb;
  const key = cur?.key ?? '';
  // 자리는 도착 단계까지 넣어 센다 — 도착 등록으로 송장 코드가 빠져도 다음 코드를 건너뛰지 않는다
  const [pos, setPos] = useState(0);
  const [mini, setMini] = useState(false);
  // 서버가 단계 끝을 알려 오면(키가 바뀜) 처음 코드로 — "자동으로 다음 작업"
  useEffect(() => setPos(0), [key]);
  if (!cur || !cur.codes.length || hidden.has(key)) return null;
  const n = cur.codes.length;
  const lead = rtn ? 0 : (inb?.lead ?? 0);
  const i = popupIndex(pos, lead, n);
  const c = cur.codes[i];
  const trf = !rtn && job?.trfId ? sim.trfInfo(job.trfId) : null;
  return (
    <div className={`psp${mini ? ' mini' : ''}`} role="dialog" aria-label="PDA 로 찍을 코드">
      <div className="psp-h">
        <b>{rtn ? rtn.label : trf ? `${trf.short}${trf.waveNumber ? ` · ${trf.waveNumber}` : ''}` : job?.label}</b>
        <span>{cur.title}</span>
        <button onClick={() => setMini((m) => !m)} title={mini ? '펼치기' : '접기'}>
          {mini ? '▴' : '▾'}
        </button>
        <button onClick={() => setHidden((h) => new Set(h).add(key))} title="이 일은 닫기(다음 송장이나 다음 일이 있으면 그것이 뜸 · 코드는 바코드 탭에)">
          ✕
        </button>
      </div>
      {!mini && (
        <>
          <div className="psp-step">
            <b>{c.step}</b>
            <span>{c.hint}</span>
          </div>
          <div className="psp-code">
            {/* 값은 그림 아래 한 번만 — 위 설명과 같으면 빼서 두 번 보이던 것 */}
            {c.value ? (
              <Barcode value={c.value} kind={kindOf(c.value)} caption={c.caption !== c.value ? c.caption : undefined} height={70} />
            ) : (
              <div className={`psp-note k-${c.noteKind ?? 'check'}`}>{c.note}</div>
            )}
          </div>
          {n > 1 && (
          <div className="psp-nav">
            <button disabled={i === 0} onClick={() => setPos(i - 1 + lead)}>
              ‹ 이전
            </button>
            <span>
              {i + 1} / {n}
            </span>
            <button disabled={i >= n - 1} onClick={() => setPos(i + 1 + lead)}>
              다음 ›
            </button>
          </div>
          )}
          {i >= n - 1 && <div className="psp-wait">{rtn?.done ?? '이것까지 찍고 PDA 에서 마치면 → 다음 일로 저절로 넘어가요'}</div>}
        </>
      )}
    </div>
  );
}
