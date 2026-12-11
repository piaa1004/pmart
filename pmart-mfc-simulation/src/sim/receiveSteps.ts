// PDA 입고 → 수령에서 찍을 코드를 PDA 화면 순서대로(clients mfc_app inbound_screen.dart — 2026-12-12 다시 맞춤).
// PDA 단계: 박스 목록(입고 예정 packages 의 lpn)이 있으면 도착 → 박스 → 낱개 → 확인 → 반영, 없으면 도착 → 수령 → 확인 → 반영.
//  - 도착: 송장(TRF 라벨) 스캔
//  - 박스: 예정 박스를 하나씩 스캔(박스째 파손은 격리)
//  - 낱개: 박스를 하나씩 — 박스 바코드로 열고 그 안의 상품 바코드를 낱개마다(섞인 박스면 상품마다)
//  - 수령(박스 목록 없을 때): 상품 바코드로 수량
//  - 확인: 줄의 온도대마다 입고칸 위치 바코드 한 번 → 수령 등록(반영은 서버)
// 전에는 송장 → 박스 → 입고칸 → 상품 순서로 띄워 PDA 와 어긋났다(입고칸은 마지막 확인 화면에서 찍는다).
import { TEST_INBOUND } from '../config';
import type { InboundTemp } from '../domain/testInbound';
import type { DcArrivalTrf } from './inboundTrack';

export interface ReceiveCode {
  /** 한 줄 단계 이름(팝업 "1 / n" 위) */
  label: string;
  hint: string;
  /** 찍을 값 — 없으면(상품 바코드 없음) 안내만 */
  value?: string;
  caption: string;
}

export interface ReceiveStep {
  n: number;
  /** PDA 단계 이름(도착·박스·낱개·수령·확인) */
  title: string;
  hint: string;
  codes: ReceiveCode[];
}

const TEMP_KO: Record<InboundTemp, string> = { AMBIENT: '상온', CHILLED: '냉장', FROZEN: '냉동' };

/**
 * @param trf 그 TRF 의 입고 예정(읽기 전이면 null — 운행의 박스만으로)
 * @param arrivalBoxes 정차 박스(상차 스캔 LPN) — 입고 예정 박스 목록이 없을 때 박스 단계 대신
 * @param tempClass 차량 온도대 — 줄 온도대를 모를 때 입고칸
 */
export function receiveSteps(trf: DcArrivalTrf | null, arrivalBoxes: string[], tempClass: InboundTemp): ReceiveStep[] {
  const steps: ReceiveStep[] = [];
  steps.push({
    n: 1,
    title: '도착',
    hint: '송장 스캔 — 도착 등록',
    codes: trf ? [{ label: '1 도착 · 송장', hint: '송장 스캔', value: trf.label, caption: trf.label }] : [],
  });
  const products = trf?.products ?? [];
  const barcodeOf = (sku: string) => products.find((p) => p.sku === sku)?.barcodes[0];
  const nameOf = (sku: string) => products.find((p) => p.sku === sku)?.name ?? sku;
  // 박스 = 고유 LPN, 한 박스에 상품이 여럿일 수 있다(섞인 박스) — PDA 와 같이 LPN 으로 묶는다
  const boxes = new Map<string, { sku: string; qty: number }[]>();
  for (const b of trf?.boxes ?? []) boxes.set(b.lpn, [...(boxes.get(b.lpn) ?? []), { sku: b.sku, qty: b.qty }]);
  if (boxes.size) {
    const lpns = [...boxes.keys()];
    const n = lpns.length;
    steps.push({
      n: 2,
      title: '박스',
      hint: `예정 박스 ${n}개를 하나씩 스캔(박스째 파손은 격리)`,
      codes: lpns.map((lpn, i) => ({ label: `2 박스 ${i + 1}/${n}`, hint: '박스를 다 찍으면 낱개 단계로', value: lpn, caption: lpn })),
    });
    steps.push({
      n: 3,
      title: '낱개',
      hint: '박스를 하나씩 열어 상품 바코드를 낱개마다',
      codes: lpns.flatMap((lpn, i) => [
        { label: `3 낱개 · 박스 ${i + 1}/${n} 열기`, hint: '열 박스 스캔', value: lpn, caption: lpn },
        ...boxes.get(lpn)!.map((x) => {
          const bc = barcodeOf(x.sku);
          const what = `${nameOf(x.sku)} × ${x.qty}`;
          return bc
            ? { label: `3 낱개 · 박스 ${i + 1}/${n} 상품`, hint: `${what} — ${x.qty}번 찍기`, value: bc, caption: what }
            : { label: `3 낱개 · 박스 ${i + 1}/${n} 상품`, hint: `${what} — 상품 바코드 없음, PDA 에서 수량 직접`, caption: what };
        }),
      ]),
    });
  } else if (products.length) {
    steps.push({
      n: 2,
      title: '수령',
      hint: '상품 바코드로 수량',
      codes: products.map((p) =>
        p.barcodes[0]
          ? { label: '2 수령 · 상품', hint: `${p.name} × ${p.expected}`, value: p.barcodes[0], caption: `${p.name} × ${p.expected}` }
          : { label: '2 수령 · 상품', hint: `${p.name} × ${p.expected} — 상품 바코드 없음, PDA 에서 수량 직접`, caption: `${p.name} × ${p.expected}` },
      ),
    });
  } else if (arrivalBoxes.length) {
    // 입고 예정을 아직 못 읽음 — 운행 박스만(PDA 박스 단계와 같은 값)
    steps.push({
      n: 2,
      title: '박스',
      hint: `박스 ${arrivalBoxes.length}개`,
      codes: arrivalBoxes.map((lpn, i) => ({ label: `2 박스 ${i + 1}/${arrivalBoxes.length}`, hint: '박스 스캔', value: lpn, caption: lpn })),
    });
  }
  // 확인 — 줄 온도대마다 입고칸(모르면 차량 온도대)
  const zones = trf?.zones?.length ? trf.zones : [tempClass];
  const last = steps.length + 1;
  steps.push({
    n: last,
    title: '확인',
    hint: '확인 화면에서 온도대마다 입고칸 스캔 → 수령 등록',
    codes: zones.map((z) => {
      const code = TEST_INBOUND.receivingByTemp[z];
      return { label: `${last} 확인 · ${TEMP_KO[z]} 입고칸`, hint: `${TEMP_KO[z]} 입고칸 스캔 → 수령 등록(다른 코드는 서버가 거절)`, value: code, caption: code };
    }),
  });
  return steps;
}
