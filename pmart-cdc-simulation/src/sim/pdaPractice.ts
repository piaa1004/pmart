// 서버 없이 PDA 앱 DC 작업을 연습할 때 찍을 코드 — PDA 앱 목 모드(pmart-clients apps/mfc_app `PMART_ENV=mock`, "픽PDA 목업")의 예시 작업과 같은 값.
// 근거: 그 앱의 lib/features/cdc/data/cdc_task_repository.dart·cdc_flow_repository.dart 의 Mock*. 분배 → 검품 → 상차는 앞에서 쓴 박스 번호를 이어 쓴다.
import type { ScanJob, ScanStep } from './scanJobs';

const MILK: [string, string] = ['서울우유 1L', 'SKU-1001'];
const TOFU: [string, string] = ['맛있는 두부 300g', 'SKU-1002'];
const WATER: [string, string] = ['생수 2L 6입', 'SKU-1003'];
const ONION: [string, string] = ['양파 3kg', 'SKU-2001'];

type Draft = Omit<ScanStep, 'id'>;
const goods = ([step, value]: [string, string], hint: string): Draft => ({ step, hint, value });
const at = (step: string, value: string, hint: string): Draft => ({ step, hint, value });
const job = (id: string, tab: string, title: string, steps: Draft[]): ScanJob => ({ id: `practice:${id}`, tab, title, steps: steps.map((s, i) => ({ id: String(i), ...s })) });

export const PRACTICE_JOBS: readonly ScanJob[] = [
  job('pick', '피킹', 'DC 작업 → 피킹 (작업 3개가 차례로)', [
    at('위치 C 5층 61-03', 'CDC01-C-5-61-03-2-1', '첫 번째 작업 · 우유 칸'),
    goods(MILK, '상품 · 24번 찍거나 수량을 직접'),
    at('위치 C 5층 61-04', 'CDC01-C-5-61-04-1-2', '첫 번째 작업 · 두부 칸'),
    goods(TOFU, '상품 · 12번 찍거나 수량을 직접'),
    at('위치 G 5층 63-01', 'CDC01-G-5-63-01-3-1', '두 번째 작업 · 양파 칸'),
    goods(ONION, '상품 · 6번 찍거나 수량을 직접'),
    at('지역 카트 전남', 'JEONNAM', '세 번째 작업 · 지역 카트 먼저'),
    at('위치 A 6층 12-02', 'CDC01-A-6-12-02-1-1', '세 번째 작업 · 생수 칸'),
    goods(WATER, '상품 · 10번 찍거나 수량을 직접'),
  ]),
  job('dist', '분배', 'DC 작업 → 분배 → 묶음 W2611260001', [
    goods(MILK, '상품을 찍고 화면에 나온 칸에 넣기'),
    goods(TOFU, '상품을 찍고 화면에 나온 칸에 넣기'),
    goods(ONION, '상품을 찍고 화면에 나온 칸에 넣기'),
    at('새 박스 1', 'BOX-26112600101', 'PDA 가 BOX 닫기일 때'),
    at('새 박스 2', 'BOX-26112600102', '다른 칸도 BOX 닫기일 때'),
  ]),
  job('pack', '패킹', 'DC 작업 → 분배 → 묶음 W2611260002', [
    at('새 박스', 'BOX-26112600103', '박스 먼저'),
    goods(MILK, '상품 · 24번 찍거나 수량을 직접'),
    goods(TOFU, '상품 · 12번 찍고 BOX 닫기'),
  ]),
  job('inspect', '검품', 'DC 작업 → 검품 → TRF 고르기', [
    at('출고대기 자리', 'CDC01-A-6-91-01-0-1', '박스보다 먼저'),
    at('박스 …0101', 'BOX-26112600101', '분배에서 닫은 박스'),
    at('박스 …0102', 'BOX-26112600102', '분배에서 닫은 박스 · 다른 TRF'),
    at('박스 …0103', 'BOX-26112600103', '패킹에서 닫은 박스'),
  ]),
  job('load', '상차', 'DC 작업 → 상차', [
    at('도크 6층 1번', 'CDC01-A-6-90-01-0-1', '차가 들어와 있는 도크'),
    at('차량 경북12가3456', 'VH-5T-04A', '도크에 선 차'),
    at('박스 …0001', 'BOX-26112600001', '이미 검품된 박스'),
    at('롤테이너 …0001', 'RT-26112600001', '이미 검품된 롤테이너'),
    at('박스 …0101', 'BOX-26112600101', '검품을 마쳤을 때만'),
    at('박스 …0102', 'BOX-26112600102', '검품을 마쳤을 때만'),
  ]),
];
