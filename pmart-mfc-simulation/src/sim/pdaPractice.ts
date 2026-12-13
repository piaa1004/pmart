// 서버 없이 PDA 앱을 연습할 때 찍을 코드 — PDA 앱 목 모드(pmart-clients apps/mfc_app `PMART_ENV=mock`, "픽PDA 목업")의 예시 작업과 같은 값.
// 근거: 그 앱의 lib/features/*/data/mock_*_repository.dart. 목 앱은 서버에 아무것도 보내지 않으므로 저절로 넘어가지 않고 "다음"으로 넘긴다.
import type { ScanJob, ScanStep } from './scanJobs';

const MILK: [string, string] = ['서울우유 1L', '8801115114154'];
const YOGURT: [string, string] = ['그릭요거트 플레인 400g', '8801115220015'];
const DUMPLING: [string, string] = ['냉동 왕만두 1kg', '8801007310014'];
const CHIPS: [string, string] = ['감자칩 오리지널 110g', '8801019606557'];
const TOFU: [string, string] = ['국산콩 두부 300g', '8801007001101'];

const goods = ([step, value]: [string, string], hint: string): ScanStep => ({ step, hint, value });
const at = (what: string, code: string, hint: string): ScanStep => ({ step: `${what} ${code}`, hint, value: code });
const job = (id: string, tab: string, title: string, steps: ScanStep[]): ScanJob => ({ id: `practice:${id}`, key: `practice:${id}`, tab, title, steps, at: 0, sig: '' });

export const PRACTICE_JOBS: readonly ScanJob[] = [
  job('pick', '피킹', '업무 선택 → 피패킹', [
    at('장바구니', 'CRT-C-01', '이 주문을 담을 장바구니'),
    at('선반', 'C-S1-01-1-01', '요거트 칸'),
    goods(YOGURT, '상품 · 1번 찍기'),
    at('선반', 'C-S1-02-2-05', '우유 첫 번째 칸'),
    goods(MILK, '상품 · 1번 찍기'),
    at('선반', 'C-S2-04-1-10', '우유 두 번째 칸'),
    goods(MILK, '상품 · 1번 찍기'),
    at('선반', 'F-S1-01-1-03', '냉동 만두 칸'),
    goods(DUMPLING, '상품 · 1번 찍기'),
    at('선반', 'A-S3-01-1-10', '감자칩 칸'),
    goods(CHIPS, '상품 · 1번 찍기'),
  ]),
  job('pack', '패킹', '피킹을 끝내면 이어서 나와요', [
    at('패킹대', 'PAK-C-01', '포장할 패킹대'),
    at('장바구니', 'CRT-C-01', '피킹 때 찍은 장바구니'),
    { step: '배차 요청', hint: '찍을 코드가 없는 단계', note: 'PDA 에서 예상 포장 시간을 고르고 배차 요청을 누르세요', noteKind: 'check' },
    goods(YOGURT, '냉장 봉투 · 1번 찍기'),
    goods(MILK, '냉장 봉투 · 2번 찍고 밀봉'),
    goods(DUMPLING, '냉동 봉투 · 1번 찍고 밀봉'),
    goods(CHIPS, '상온 봉투 · 1번 찍고 밀봉'),
    at('출하대기 랙', 'DSP-A-01', '밀봉한 봉투를 올릴 랙'),
  ]),
  job('inbound', '입고', '업무 선택 → 입고', [
    at('하차 박스', 'BOX-00000001', '먼저 도착 차량 하차에서'),
    at('하차 박스', 'BOX-00000002', '나머지는 비커 단추의 "남은 박스 모두"'),
    at('박스 확인', 'BOX-00000001', '입고 수령의 박스 단계'),
    at('박스 열기', 'BOX-00000001', '낱개 단계에서 열 박스'),
    goods(MILK, '상품 · 12번 찍거나 수량을 직접'),
    at('입고칸', 'RCV-C-01', '확인 단계에서'),
  ]),
  job('inspect', '품질검사', '업무 선택 → 품질검사', [
    at('입고칸', 'RCV-C-01', '첫 번째 검사'),
    goods(YOGURT, '상품 확인 · 1번 찍기'),
    at('입고칸', 'RCV-C-02', '두 번째 검사'),
    goods(TOFU, '상품 확인 · 1번 찍기'),
  ]),
  job('move', '재고 이동', '업무 선택 → 재고 이동', [
    at('카트', 'CRT-C-01', '옮길 때 쓸 카트'),
    at('출발', 'C-R1-01-1-01', '보충할 우유가 있는 칸'),
    goods(MILK, '상품 · 6번 찍거나 수량을 직접'),
    at('도착', 'C-S1-02-2-05', '내려놓을 선반'),
  ]),
  job('return', '취소품 복귀', '재고 이동을 끝내면 이어서 나와요', [
    at('출발', 'PAK-C-03', '취소된 상품이 놓인 패킹대'),
    goods(YOGURT, '상품 · 2번 찍고 "실었어요"'),
    at('선반', 'C-S1-01-1-01', '돌려놓을 칸'),
  ]),
  job('quarantine', '격리 이동', '품질검사에서 격리한 상품이 있으면 이어서 나와요', [
    at('출발', 'RCV-C-01', '격리로 판정한 요거트가 있는 칸'),
    goods(YOGURT, '상품 · 격리한 수량만큼 찍기'),
    at('격리 칸', 'QRT-C-01', '냉장 격리 칸'),
  ]),
  job('count', '재고 실사', '업무 선택 → 재고 실사', [
    at('선반', 'A-S3-01-1-10', '첫 번째 칸'),
    goods(MILK, '찍은 다음 수량을 직접'),
    goods(CHIPS, '찍은 다음 수량을 직접'),
    at('선반', 'C-S1-02-2-05', '두 번째 칸'),
    goods(MILK, '소비기한 묶음을 고르고 세기'),
    goods(CHIPS, '찍은 다음 수량을 직접'),
  ]),
  job('intake', '회수품 반입', '반납 번호 → 회수품 반입', [
    at('반품 칸', 'RTN-A-01', '고객 반품 회수를 고른 다음 · 감자칩 칸'),
    at('반품 칸', 'RTN-C-01', '우유 칸'),
    goods(MILK, '상품 · 2번 찍기'),
    goods(CHIPS, '상품 · 1번 찍기'),
  ]),
];
