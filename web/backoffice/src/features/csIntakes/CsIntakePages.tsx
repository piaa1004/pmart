// 전화·채팅 접수(case 0.12.0 — 백엔드 PR #68, 요청서 backoffice/2026-11-16-request-cs-intake, BO-11).
// - 상담원(CS_AGENT)·관리자(OPERATOR_ADMIN)가 전화·채팅·메일로 받은 고객 연락을 남긴다 `POST /cs-intakes`. 접수는 명령이 아니다 — 취소·환불은 클레임·주문 메뉴에서.
// - 본인 확인 방법 필수: 주문 내용 대조(주문 번호 필요) / 앱 로그인 채팅(채팅만) / 기타(메모 필수). 고객이 말한 번호·주소는 적지 않는다.
// - 대리(PROXY)는 서버가 막지 않는다 — 화면이 "본인 확인 전에는 취소·환불을 요청하지 마세요" 경고.
// - 기존 건 연결(linkCaseId)이 없으면 서버가 상담원 문의(STAFF_INTAKE — 고객 앱에 안 보임, 답변 알림 없음)를 만든다.
// - 연락 기록 `GET /cs-intakes?caseId|customerRef|subjectRef` — 접수 건·문의 상세에 붙인다. 요약·메모는 화면에만(로그 없음).
// 화면(2026-11-18 사용자 "밋밋하다"): 접수 폼은 번호 단계 카드 4개(다 채우면 체크) + 오른쪽 "남기기 전에 확인" 카드(빈칸 목록·남기기 버튼), 연락 기록은 시간 순 줄(타임라인). 동작은 그대로.
import { OrderNo } from '../../shared/RefNumber';
import { StaffName } from '../lookup/parts';
import { useInfiniteQuery, useQuery, useQueryClient } from '@tanstack/react-query';
import { useState, type FormEvent, type ReactNode } from 'react';
import { Link, useSearchParams } from 'react-router';

import { ProblemFailure, request } from '@pmart/web-core';
import { QueryState, uiStateFromError, useCommand } from '@pmart/web-ui';
import { commandParams } from '../../api/command';
import type { components, paths } from '../../api/generated/case';
import { useApi } from '../../app/ApiContext';
import { useSession } from '../../app/SessionContext';
import { CommandFeedback } from '../../shared/Feedback';
import { LeaveGuard } from '../../shared/LeaveGuard';
import { CaseNumber } from '../../shared/CaseNumber';
import { isCaseNumber, isCustomerNumber, isOrderNumber, useCaseNumber, useOrderNumbers, useResolvedRef } from '../../shared/numberLookups';
import { RefStatus } from '../../shared/RefField';
import { messages } from '../../shared/messages';
import { when } from '../../shared/ops';
import { CodeLabel, PageHeader } from '../../shared/admin';
import { Icon, ICON } from '../inquiries/HelpdeskParts';
import { ConsultGuidePanel } from './ConsultGuide';

const m = messages.csIntake;
type Intake = components['schemas']['Intake'];
type NewIntake = paths['/cs-intakes']['post']['requestBody']['content']['application/json'];
type Channel = 'PHONE' | 'CHAT' | 'EMAIL';
type Method = 'ORDER_DETAILS_MATCH' | 'APP_SIGNED_IN_CHAT' | 'OTHER';
type Relation = 'SELF' | 'PROXY';
type Category = 'ORDER' | 'DELIVERY' | 'PAYMENT' | 'REFUND' | 'PRODUCT' | 'ACCOUNT' | 'OTHER';

const CHANNELS: readonly Channel[] = ['PHONE', 'CHAT', 'EMAIL'];
const METHODS: readonly Method[] = ['ORDER_DETAILS_MATCH', 'APP_SIGNED_IN_CHAT', 'OTHER'];
const CATEGORIES: readonly Category[] = ['ORDER', 'DELIVERY', 'PAYMENT', 'REFUND', 'PRODUCT', 'ACCOUNT', 'OTHER'];
const MAX_SUMMARY = 2000;
const MAX_NOTE = 200;
const MAX_CONSENT = 500;

/** 코드 값 → 한국어 이름(원래 코드는 마우스를 올리면), 값이 없으면 "—" */
const codeOf = (names: Readonly<Record<string, string>>, v: string | null | undefined) => (v ? <CodeLabel code={v} names={names} /> : messages.none);

/** 연락 기록을 볼 수 있는 역할(그 밖은 서버 403 — 칸을 그리지 않는다) */
export const canSeeIntakes = (roles: readonly string[]) => roles.includes('CS_AGENT') || roles.includes('OPERATOR_ADMIN');

interface Draft {
  channel: Channel | '';
  category: Category | '';
  customerRef: string;
  subjectRef: string;
  method: Method | '';
  note: string;
  relation: Relation | '';
  summary: string;
  consentOn: boolean;
  consentType: string;
  consentGiven: boolean;
  consentDetail: string;
  linkCaseId: string;
}

/** 화면에서 먼저 막는 것(서버도 400) — 빈 배열이면 보낼 수 있다 */
function problems(d: Draft): string[] {
  const out: string[] = [];
  if (!d.channel) out.push(m.need.channel);
  if (!d.category) out.push(m.need.category);
  if (!d.customerRef.trim()) out.push(m.need.customer);
  if (!d.method) out.push(m.need.method);
  if (d.method === 'ORDER_DETAILS_MATCH' && !d.subjectRef.trim()) out.push(m.need.orderForMatch);
  if (d.method === 'APP_SIGNED_IN_CHAT' && d.channel !== 'CHAT') out.push(m.need.chatOnly);
  if (d.method === 'OTHER' && !d.note.trim()) out.push(m.need.note);
  if (!d.relation) out.push(m.need.relation);
  if (!d.summary.trim()) out.push(m.need.summary);
  if (d.consentOn && !d.consentType.trim()) out.push(m.need.consentType);
  return out;
}

/**
 * 고객 칸 — 고객번호(6자리)를 넣으면 bff 고객 찾기(완전 일치)로 고객 계정 ID 를 찾는다. 그 밖 값은 고객 계정 ID 로 그대로(고객 상세에서 넘어온 값 등).
 * (2026-11-24 점검 — "고객 계정 ID" 를 직접 쳐 넣어야 했다.) 전화번호로는 찾지 않는다(칸 안내 "전화번호는 넣지 마세요").
 */
// 6자리 숫자인데 계약 모양(1~9 로 시작)이 아니면 조회하지 않고 "없어요"(서버 400 이 "조회 실패"로 보이던 것)
const isSixDigits = (v: string) => /^\d{6}$/.test(v);
function useCustomerRef(input: string) {
  const api = useApi();
  const value = input.trim();
  const byNumber = isCustomerNumber(value);
  const badNumber = isSixDigits(value) && !byNumber;
  const q = useQuery({
    queryKey: ['customers', 'by-number', value],
    enabled: byNumber,
    staleTime: 60_000,
    queryFn: () => request('GET', api.bff.GET('/views/customer-search', { params: { query: { customerNumber: value } } })),
  });
  if (value === '') return { id: null, state: 'empty' as const, label: null };
  if (badNumber) return { id: null, state: 'notFound' as const, label: null };
  if (!byNumber) return { id: value, state: 'id' as const, label: null };
  if (q.isPending) return { id: null, state: 'loading' as const, label: null };
  if (q.isError) return { id: null, state: 'failed' as const, label: null };
  const c = q.data.items?.[0];
  return c ? { id: c.customerId, state: 'found' as const, label: `${c.nameMasked ?? ''} · ${c.customerNumber ?? value}` } : { id: null, state: 'notFound' as const, label: null };
}

/** 연결한 주문의 상태 이름(order 직원 주문 찾기 — 상담 도우미에만 보낸다). 못 읽으면 보내지 않는다 */
function useOrderStatus(orderId: string | null) {
  const api = useApi();
  const q = useQuery({
    queryKey: ['orders', 'status', orderId ?? ''],
    enabled: Boolean(orderId),
    staleTime: 60_000,
    queryFn: async () => (await request('GET', api.orders.GET('/orders/lookups', { params: { query: { orderId: orderId ?? '', page: 0, size: 1 } } }))).items[0]?.status ?? null,
  });
  return orderId ? (q.data ?? null) : null;
}

/**
 * 접수 건 링크 — 이 계정이 사건 상세를 볼 수 있을 때만. 상담원은 고객 문의 건(CS_INQUIRY)의 사건 상세를 못 봐서(계약: 단건 404·403)
 * "번호 확인 불가" + 열리지 않는 링크가 떴다(사용자 2026-12-02). 못 보는 건은 칸을 빼고, 그 밖 실패는 그대로 "번호 확인 불가".
 */
function CaseLinkIfVisible({ caseId }: { readonly caseId: string }) {
  const q = useCaseNumber(caseId);
  if (q.isError && q.error instanceof ProblemFailure && (q.error.problem.status === 404 || q.error.problem.status === 403)) return null;
  return (
    <Link className="link" to={`/cases/${encodeURIComponent(caseId)}`} data-testid="cs-intake-case-link">
      {m.openCaseLabel} <CaseNumber caseId={caseId} />
    </Link>
  );
}

export function NewCsIntakePage() {
  const api = useApi();
  const queryClient = useQueryClient();
  const [search] = useSearchParams();
  const [d, setD] = useState<Draft>({
    channel: '',
    category: '',
    customerRef: search.get('customerRef') ?? '',
    subjectRef: search.get('subjectRef') ?? '',
    method: '',
    note: '',
    relation: '',
    summary: '',
    consentOn: false,
    consentType: '',
    consentGiven: true,
    consentDetail: '',
    linkCaseId: search.get('linkCaseId') ?? '',
  });
  // 고객 문의 상세에서 넘어왔으면 그 문의(남긴 뒤 "문의로 돌아가기" — 상담원은 문의 건의 사건 상세를 못 연다, 2026-12-02)
  const fromInquiry = search.get('fromInquiry');
  const fromInquiryCase = search.get('linkCaseId');
  const set =<K extends keyof Draft>(k: K, v: Draft[K]) => setD((x) => ({ ...x, [k]: v }));
  // 떠날 때 경고(2026-11-18): 연 값과 다르면 "작성 중" — 저장을 누르면 그 값이 새 기준(저장 뒤 폼은 잠긴다)
  const [baseline, setBaseline] = useState(() => JSON.stringify(d));
  // 연결 접수 건 — 접수 건 번호(C-1119-0042)로도, 찾은 ID 로 보낸다(2026-11-19)
  const linkCase = useResolvedRef('case', d.linkCaseId);
  const dirty = JSON.stringify(d) !== baseline;

  const save = useCommand(async (body: NewIntake, key) => {
    const r = await request('POST', api.cases.POST('/cs-intakes', { ...commandParams(key), body }));
    void queryClient.invalidateQueries({ queryKey: ['cs-intakes'] });
    void queryClient.invalidateQueries({ queryKey: ['inquiries'] });
    return r;
  });
  const locked = save.busy || save.phase.kind === 'done';
  // 대상 주문 — 주문번호(8자리)로도(2026-11-19). 넣은 번호를 아직 못 찾았으면 보내지 않는다 — 연결 없이 새 문의가 되거나 다른 주문이 되지 않게
  const subject = useResolvedRef('order', d.subjectRef);
  const customer = useCustomerRef(d.customerRef);
  // 상담 도우미(ADR-0093): 회원 조회 결과(찾음·못 찾음만 — 직접 넣은 ID 는 보내지 않음)와 연결한 주문의 상태 이름
  const memberFound = customer.state === 'found' ? true : customer.state === 'notFound' ? false : undefined;
  const orderStatus = useOrderStatus(subject.id);
  // 문의 상세에서 원문 ID(CU-…·ORD-…)로 넘어오면 칸에는 화면 번호(고객번호 6자리·주문번호 8자리)로 — 보내는 값은 넘어온 ID 그대로,
  // 상담원이 고치면 그 값(백엔드 요청·사용자 2026-12-02, 라이더 컴플레인 0bc4aa65 와 같은 방식)
  const passedCustomer = search.get('customerRef') ?? '';
  const passedSubject = search.get('subjectRef') ?? '';
  const passedCustomerView = useQuery({
    // 고객 상세와 같은 캐시
    queryKey: ['customers', 'detail', passedCustomer],
    enabled: passedCustomer !== '' && !isCustomerNumber(passedCustomer),
    staleTime: 60_000,
    queryFn: () => request('GET', api.bff.GET('/views/customer/{customerId}', { params: { path: { customerId: passedCustomer } } })),
  }).data?.customer;
  const passedSubjectNo = useOrderNumbers([passedSubject && !isOrderNumber(passedSubject) ? passedSubject : null]).get(passedSubject);
  const customerPrefilled = d.customerRef === passedCustomer && Boolean(passedCustomerView?.customerNumber);
  const customerShown = customerPrefilled ? (passedCustomerView?.customerNumber ?? d.customerRef) : d.customerRef;
  const subjectShown = d.subjectRef === passedSubject && passedSubjectNo ? passedSubjectNo : d.subjectRef;
  // 연결 접수 건도 원문 ID(CASE-…) 대신 — 접수 번호(C-…)가 있으면 그것, 문의 건(번호 없음 — 상담원은 사건도 못 연다)이면 그 문의 번호(Q-…)
  const passedCase = search.get('linkCaseId') ?? '';
  const passedCaseNo = useCaseNumber(passedCase && !isCaseNumber(passedCase) ? passedCase : null).data;
  const fromInquiryNo = useQuery({
    queryKey: ['inquiries', 'detail', fromInquiry ?? ''],
    enabled: Boolean(fromInquiry),
    staleTime: 60_000,
    queryFn: () => request('GET', api.cases.GET('/inquiries/{inquiryId}', { params: { path: { inquiryId: fromInquiry ?? '' } } })),
  }).data?.inquiryNumber;
  const linkCaseShown = d.linkCaseId === passedCase ? (passedCaseNo ?? fromInquiryNo ?? d.linkCaseId) : d.linkCaseId;
  // 칸에 보이는 고객번호(넘어온 고객의 번호 또는 상담원이 넣은 6자리) — 고객 찾기 링크에
  const customerNumberShown = isCustomerNumber(customerShown) ? customerShown.trim() : null;
  const unresolved = (r: { readonly state: string }) => r.state === 'loading' || r.state === 'notFound' || r.state === 'failed';
  const missing = [...problems(d), ...(unresolved(linkCase) ? [m.need.linkCaseResolved] : []), ...(unresolved(subject) ? [m.need.subjectResolved] : []), ...(unresolved(customer) ? [m.need.customerResolved] : [])];

  const submit = (e: FormEvent) => {
    e.preventDefault();
    if (missing.length > 0 || locked || !d.channel || !d.category || !d.method || !d.relation) return;
    if (save.phase.kind === 'rejected') save.reset();
    setBaseline(JSON.stringify(d));
    void save.run({
      channel: d.channel,
      category: d.category,
      customerRef: customer.id ?? d.customerRef.trim(),
      ...(subject.id ? { subjectRef: subject.id } : {}),
      summary: d.summary.trim(),
      identityCheck: { method: d.method, ...(d.note.trim() ? { note: d.note.trim() } : {}) },
      callerRelation: d.relation,
      ...(d.consentOn
        ? { consent: { consentType: d.consentType.trim(), given: d.consentGiven, ...(d.consentDetail.trim() ? { detail: d.consentDetail.trim() } : {}) } }
        : {}),
      ...(linkCase.id ? { linkCaseId: linkCase.id } : {}),
    });
  };

  // 고르기(라디오) — 테두리 있는 칸 모양, 고르면 테두리·바탕이 브랜드색
  const radio = <T extends string>(name: string, values: readonly T[], names: Readonly<Record<string, string>>, value: T | '', onPick: (v: T) => void, off?: (v: T) => boolean) => (
    <div className="mt-2 flex flex-wrap gap-2">
      {values.map((v) => (
        <label
          key={v}
          className={`flex cursor-pointer items-center gap-2 rounded-field border px-3 py-2 transition-colors ${value === v ? 'border-primary bg-primary/5 font-medium' : 'border-base-300 hover:border-base-content/30'} ${off?.(v) ? 'cursor-not-allowed opacity-50' : ''}`}
        >
          <input type="radio" className="radio radio-sm radio-primary" name={name} value={v} checked={value === v} disabled={off?.(v)} onChange={() => onPick(v)} />
          {names[v] ?? v}
        </label>
      ))}
    </div>
  );
  // 단계 표시 — 그 단계에 남은 빈칸이 없으면 체크(보기만, 막는 것은 아래 확인 목록)
  const stepDone = (keys: readonly string[]) => !missing.some((x) => keys.includes(x));
  const field = 'mt-1 w-full';

  return (
    <section className="max-w-6xl space-y-4">
      <PageHeader title={m.title} />
      <form className="grid items-start gap-4 text-sm lg:grid-cols-3" onSubmit={submit} aria-label={m.title}>
        <LeaveGuard when={dirty} />
        <div className="space-y-4 lg:col-span-2">
          <Step n={1} title={m.step.who.title} done={stepDone([m.need.channel, m.need.customer, m.need.relation])}>
            <fieldset disabled={locked}>
              <legend className="text-xs font-medium text-base-content/60">{m.channel}</legend>
              {radio('channel', CHANNELS, m.channelName, d.channel, (v) =>
                setD((x) => ({ ...x, channel: v, method: v !== 'CHAT' && x.method === 'APP_SIGNED_IN_CHAT' ? '' : x.method })),
              )}
            </fieldset>
            <div className="grid gap-4 sm:grid-cols-2">
              <div>
                <label className="block text-xs font-medium text-base-content/60">
                  {m.customerRef}
                  <input className={`input input-sm font-mono text-base-content ${field}`} maxLength={64} placeholder={m.customerPlaceholder} value={customerShown} disabled={locked} onChange={(e) => set('customerRef', e.target.value)} />
                </label>
                {customerPrefilled && passedCustomerView && (
                  <span className="text-xs text-success" role="status" data-testid="intake-customer-status" data-state="found">
                    {m.customerFound([passedCustomerView.nameMasked, passedCustomerView.customerNumber].filter(Boolean).join(' · '))}
                  </span>
                )}
                {customer.state !== 'empty' && customer.state !== 'id' && (
                  <span className={`text-xs ${customer.state === 'found' ? 'text-success' : customer.state === 'loading' ? 'text-base-content/50' : 'text-warning'}`} role="status" data-testid="intake-customer-status" data-state={customer.state}>
                    {customer.state === 'found' ? m.customerFound(customer.label ?? '') : customer.state === 'loading' ? messages.refField.loading : customer.state === 'notFound' ? m.customerNotFound : messages.refField.failed}
                  </span>
                )}
                <p className="mt-1 text-xs text-base-content/50">
                  {m.customerHint}{' '}
                  {/* 고객번호를 알면 고객 찾기에 그 번호를 넣어 연다(사용자 2026-12-02) — 번호만 주소에, 이름·연락처는 넣지 않는다 */}
                  <Link className="link link-primary" to={customerNumberShown ? `/customers?customerNumber=${customerNumberShown}` : '/customers'} target="_blank" rel="noreferrer" data-testid="intake-find-customer">
                    {m.findCustomer}
                  </Link>
                </p>
              </div>
              <div>
                <label className="block text-xs font-medium text-base-content/60">
                  {m.subjectRef}
                  <input className={`input input-sm font-mono text-base-content ${field}`} maxLength={64} placeholder={messages.refField.orderHint} value={subjectShown} disabled={locked} onChange={(e) => set('subjectRef', e.target.value)} />
                </label>
                <RefStatus r={subject} kind="order" />
                {subject.id && (
                  <Link className="link link-primary mt-1 inline-block text-xs" to={`/orders/${encodeURIComponent(subject.id)}`} target="_blank" rel="noreferrer">
                    {m.openOrder}
                  </Link>
                )}
              </div>
            </div>
            <fieldset disabled={locked}>
              <legend className="text-xs font-medium text-base-content/60">{m.relation}</legend>
              {radio('relation', ['SELF', 'PROXY'] as const, m.relationName, d.relation, (v) => set('relation', v))}
            </fieldset>
            {d.relation === 'PROXY' && (
              <p role="alert" className="alert alert-warning alert-soft text-sm" data-testid="cs-intake-proxy-warning">
                {m.proxyWarning}
              </p>
            )}
          </Step>

          <Step n={2} title={m.step.identity.title} done={stepDone([m.need.method, m.need.orderForMatch, m.need.chatOnly, m.need.note])}>
            <fieldset disabled={locked}>
              <legend className="text-xs font-medium text-base-content/60">{m.method}</legend>
              {radio('method', METHODS, m.methodName, d.method, (v) => set('method', v), (v) => v === 'APP_SIGNED_IN_CHAT' && d.channel !== 'CHAT')}
              {d.method === 'ORDER_DETAILS_MATCH' && <p className="mt-2 text-xs text-base-content/60">{m.methodHint.ORDER_DETAILS_MATCH}</p>}
              {d.method === 'OTHER' && (
                <label className="mt-3 block text-xs font-medium text-base-content/60">
                  {m.note}
                  <input className={`input input-sm text-base-content ${field}`} maxLength={MAX_NOTE} value={d.note} onChange={(e) => set('note', e.target.value)} />
                </label>
              )}
              <p className="mt-2 text-xs text-warning">{m.identityHint}</p>
            </fieldset>
          </Step>

          <Step n={3} title={m.step.content.title} done={stepDone([m.need.category, m.need.summary])}>
            <div>
              <label className="flex flex-col items-start text-xs font-medium text-base-content/60">
                {m.category}
                <select className={`select select-sm text-base-content ${field} sm:max-w-xs`} value={d.category} disabled={locked} onChange={(e) => set('category', e.target.value as Category | '')}>
                  <option value="">{m.pick}</option>
                  {CATEGORIES.map((c) => (
                    <option key={c} value={c}>
                      {messages.inquiries.categoryName[c] ?? c}
                    </option>
                  ))}
                </select>
              </label>
              <p className="mt-1 text-xs text-base-content/50">
                {m.riderHint}{' '}
                <Link className="link link-primary" to="/rider-complaints/new">
                  {messages.nav.riderComplaints}
                </Link>
              </p>
            </div>
            <div>
              <label className="block text-xs font-medium text-base-content/60">
                {m.summary}
                <textarea className={`textarea text-sm text-base-content ${field}`} rows={5} maxLength={MAX_SUMMARY} value={d.summary} disabled={locked} onChange={(e) => set('summary', e.target.value)} />
              </label>
              <p className="mt-1 flex justify-between gap-2 text-xs text-base-content/50">
                <span>{m.summaryHint}</span>
                <span className="tabular-nums">{`${d.summary.length} / ${MAX_SUMMARY}`}</span>
              </p>
            </div>
          </Step>

          <Step n={4} title={m.step.extra.title} done={stepDone([m.need.consentType])} optional>
            <details className="rounded-box border border-base-300" open={d.consentOn}>
              <summary className="cursor-pointer px-3 py-2 font-medium">{m.consent}</summary>
              <div className="space-y-3 border-t border-base-300 px-3 py-3">
                <label className="flex items-center gap-2">
                  <input type="checkbox" className="checkbox checkbox-sm" checked={d.consentOn} disabled={locked} onChange={(e) => set('consentOn', e.target.checked)} />
                  {m.consentOn}
                </label>
                {d.consentOn && (
                  <div className="space-y-3">
                    <label className="block text-xs font-medium text-base-content/60">
                      {m.consentType}
                      <input className={`input input-sm text-base-content ${field}`} maxLength={50} placeholder={m.consentTypePlaceholder} value={d.consentType} disabled={locked} onChange={(e) => set('consentType', e.target.value)} />
                    </label>
                    <label className="flex items-center gap-2">
                      <input type="checkbox" className="checkbox checkbox-sm" checked={d.consentGiven} disabled={locked} onChange={(e) => set('consentGiven', e.target.checked)} />
                      {m.consentGiven}
                    </label>
                    <label className="block text-xs font-medium text-base-content/60">
                      {m.consentDetail}
                      <input className={`input input-sm text-base-content ${field}`} maxLength={MAX_CONSENT} value={d.consentDetail} disabled={locked} onChange={(e) => set('consentDetail', e.target.value)} />
                    </label>
                    <p className="text-xs text-base-content/50">{m.consentHint}</p>
                  </div>
                )}
              </div>
            </details>
            <div>
              <label className="block text-xs font-medium text-base-content/60">
                {m.linkCaseId}
                <input className={`input input-sm font-mono text-base-content ${field}`} maxLength={64} placeholder={messages.refField.caseHint} value={linkCaseShown} disabled={locked} onChange={(e) => set('linkCaseId', e.target.value)} />
                <RefStatus r={linkCase} kind="case" />
              </label>
            </div>
          </Step>
        </div>

        {/* 오른쪽: 남기기 전 확인 + 남기기 버튼(넓은 화면에서는 따라 내려온다) */}
        <aside className="space-y-3 lg:sticky lg:top-4">
          <div className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm">
            <h2 className="flex items-center gap-2 border-b border-base-300 px-4 py-3 text-sm font-semibold">
              <Icon d={ICON.task} className="h-4 w-4 text-base-content/50" />
              {m.checkTitle}
            </h2>
            <div className="space-y-3 px-4 py-3.5">
              {missing.length > 0 ? (
                <ul className="space-y-1.5 text-xs text-base-content/70" data-testid="cs-intake-missing">
                  {missing.map((x) => (
                    <li key={x} className="flex items-start gap-2">
                      <span className="mt-1.5 h-1.5 w-1.5 shrink-0 rounded-full bg-warning" aria-hidden="true" />
                      {x}
                    </li>
                  ))}
                </ul>
              ) : (
                <p className="flex items-center gap-2 text-xs text-success">
                  <Icon d={ICON.check} />
                  {m.ready}
                </p>
              )}
              <div className="flex justify-end border-t border-base-200 pt-3">
                <button type="submit" className="btn btn-primary btn-sm min-w-28" disabled={missing.length > 0 || locked}>
                  {m.submit}
                </button>
              </div>
              <CommandFeedback command={save} unknown={{ body: m.unknown }}>
                {(r: Intake) => (
                  <div role="status" className="space-y-1 rounded-box bg-success/10 px-3 py-2 text-success" data-testid="cs-intake-saved">
                    <p className="font-medium">{r.linked ? m.savedLinked : m.savedNew}</p>
                    <p className="flex flex-wrap gap-3">
                      {/* 문의 사건(새 문의를 만들었거나 문의에서 넘어와 이은 건)은 사건 상세가 404 라 사건 링크를 두지 않고 문의로만
                          (2026-12-02 PC1 백엔드 요청). 사건 상세에서 넘어와 그 사건(배송 쪽 등)에 이은 건만 사건 링크. */}
                      {r.caseId && !r.inquiryId && !(fromInquiry && r.caseId === fromInquiryCase) && <CaseLinkIfVisible caseId={r.caseId} />}
                      {/* 문의에서 넘어와 그 문의 건에 이었으면 그 문의로 돌아간다 */}
                      {r.linked && fromInquiry && r.caseId === fromInquiryCase && (
                        <Link className="link" to={`/inquiries/${encodeURIComponent(fromInquiry)}`} data-testid="cs-intake-back-inquiry">
                          {m.openInquiry(fromInquiry)}
                        </Link>
                      )}
                      {r.inquiryId && (
                        <Link className="link" to={`/inquiries/${encodeURIComponent(r.inquiryId)}`}>
                          {m.openInquiry(r.inquiryId)}
                        </Link>
                      )}
                    </p>
                  </div>
                )}
              </CommandFeedback>
            </div>
          </div>
          <ConsultGuidePanel category={d.category} memberFound={memberFound} orderStatus={orderStatus} />
        </aside>
      </form>
    </section>
  );
}

/** 단계 카드 — 왼쪽 번호(다 채우면 체크), 제목·도움말, 내용 */
function Step({ n, title, hint, done, optional, children }: { readonly n: number; readonly title: string; readonly hint?: string; readonly done: boolean; readonly optional?: boolean; readonly children: ReactNode }) {
  return (
    <section className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm">
      <div className="flex items-center gap-3 border-b border-base-300 px-4 py-3">
        <span
          className={`flex h-7 w-7 shrink-0 items-center justify-center rounded-full text-xs font-bold ${done && !optional ? 'bg-success text-success-content' : 'bg-base-200 text-base-content/60'}`}
          aria-hidden="true"
        >
          {done && !optional ? <Icon d={ICON.check} className="h-3.5 w-3.5" /> : n}
        </span>
        <div className="min-w-0">
          <h2 className="font-semibold">{title}</h2>
          {hint && <p className="text-xs text-base-content/55">{hint}</p>}
        </div>
      </div>
      <div className="space-y-4 px-4 py-4">{children}</div>
    </section>
  );
}

const CHANNEL_ICON: Readonly<Record<string, string>> = { PHONE: ICON.phone, CHAT: ICON.chat, EMAIL: ICON.mail, APP: ICON.inbox };

/** "이 건/고객/주문의 연락 기록" — 조건 하나로 서버에 묻는다(최근 순). 시간 순 줄(타임라인)로 그린다. */
export function CsIntakeLog({ caseId, customerRef, subjectRef, title }: {
  readonly caseId?: string;
  readonly customerRef?: string;
  readonly subjectRef?: string;
  readonly title: string;
}) {
  const api = useApi();
  const { session } = useSession();
  const filter = { ...(caseId ? { caseId } : {}), ...(customerRef ? { customerRef } : {}), ...(subjectRef ? { subjectRef } : {}) };
  const enabled = canSeeIntakes(session?.roles ?? []) && Object.keys(filter).length > 0;
  const query = useInfiniteQuery({
    queryKey: ['cs-intakes', filter],
    enabled,
    queryFn: ({ pageParam }) => request('GET', api.cases.GET('/cs-intakes', { params: { query: { ...filter, ...(pageParam ? { cursor: pageParam } : {}) } } })),
    initialPageParam: undefined as string | undefined,
    getNextPageParam: (last) => last.page?.nextCursor ?? undefined,
  });
  if (!enabled) return null;
  const items: Intake[] = query.data?.pages.flatMap((p) => p.items ?? []) ?? [];
  return (
    <section className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm" aria-label={title}>
      <h2 className="flex items-center gap-2 border-b border-base-300 px-4 py-3 text-sm font-semibold">
        <Icon d={ICON.phone} className="h-4 w-4 text-base-content/50" />
        {title}
      </h2>
      <div className="px-4 py-3.5">
        {query.isPending ? (
          <QueryState state={{ kind: 'loading' }}>{() => null}</QueryState>
        ) : query.isError && items.length === 0 ? (
          <QueryState state={uiStateFromError(query.error)} onRetry={() => void query.refetch()}>
            {() => null}
          </QueryState>
        ) : items.length === 0 ? (
          <p className="py-3 text-center text-sm text-base-content/55">{m.logEmpty}</p>
        ) : (
          <>
            <ol className="relative space-y-4 text-sm before:absolute before:bottom-2 before:left-[0.9rem] before:top-2 before:w-px before:bg-base-300">
              {items.map((x) => (
                <li key={x.intakeId} className="relative flex gap-3" data-testid="cs-intake-row">
                  <span className="relative z-[1] flex h-7 w-7 shrink-0 items-center justify-center rounded-full border border-base-300 bg-base-100 text-base-content/60" aria-hidden="true">
                    <Icon d={CHANNEL_ICON[x.channel ?? ''] ?? ICON.note} className="h-3.5 w-3.5" />
                  </span>
                  <div className="min-w-0 flex-1 space-y-1">
                    <div className="flex flex-wrap items-center gap-1.5 text-xs">
                      <span className="badge badge-ghost badge-sm">{codeOf(m.channelName, x.channel)}</span>
                      {x.callerRelation === 'PROXY' && <span className="badge badge-warning badge-soft badge-sm">{m.relationName.PROXY}</span>}
                      <span className="font-medium">{codeOf(messages.inquiries.categoryName, x.category)}</span>
                      <span className="ml-auto whitespace-nowrap text-base-content/50">{when(x.receivedAt)}</span>
                    </div>
                    <p className="whitespace-pre-wrap break-words">{x.summary}</p>
                    <p className="flex flex-wrap gap-x-2 text-xs text-base-content/55">
                      <span>{codeOf(m.methodName, x.identityCheck?.method)}</span>
                      {x.subjectRef && <span><OrderNo id={x.subjectRef} /></span>}
                      <span><StaffName id={x.receivedBy} /></span>
                      {x.linked && <span>{m.linkedMark}</span>}
                    </p>
                    {x.consent && <p className="text-xs text-base-content/60">{m.consentLine(x.consent.consentType ?? '', x.consent.given === true)}</p>}
                  </div>
                </li>
              ))}
            </ol>
            {query.isFetchNextPageError && <p className="mt-3 text-sm text-error">{m.moreFailed}</p>}
            {query.hasNextPage && (
              <button type="button" className="btn btn-sm mt-3 w-full" disabled={query.isFetchingNextPage} onClick={() => void query.fetchNextPage()}>
                {m.more}
              </button>
            )}
          </>
        )}
      </div>
    </section>
  );
}
