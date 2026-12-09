// 상품 등록 진행 중(product 0.8.0 `GET /product-drafts`, 2026-12-10 — 예전엔 목록 API 가 없어 초안을 ID 로만 열었다).
// 개별 입력·정보 수정 초안을 최근 바뀐 순으로. 일괄 등록 행은 일괄 등록 화면에서 본다(서버 기본값). 상태 거르기는 주소 state=.
import { useInfiniteQuery } from '@tanstack/react-query';
import { Link, useSearchParams } from 'react-router';

import { request } from '@pmart/web-core';
import { QueryState, toUiState } from '@pmart/web-ui';
import type { ProductDraftSummary } from '../../api/models';
import { useApi } from '../../app/ApiContext';
import { messages } from '../../shared/messages';
import { ListHeader, listCount, refreshOf, StatusBadge, type Tone } from '../../shared/admin';
import { EmptyBox, When } from '../lookup/parts';
import { tableClass } from './parts';

const d = messages.products.draftList;
const STATES = ['DRAFT', 'SUBMITTED', 'APPLIED', 'REJECTED'] as const;
type DraftState = (typeof STATES)[number];
const isState = (v: string | null): v is DraftState => v !== null && (STATES as readonly string[]).includes(v);
const tone = (s: string): Tone => (s === 'APPLIED' ? 'success' : s === 'REJECTED' ? 'error' : s === 'SUBMITTED' ? 'warning' : 'info');

export function ProductDraftListPage() {
  const api = useApi();
  const [params, setParams] = useSearchParams();
  const stateParam = params.get('state');
  const state = isState(stateParam) ? stateParam : undefined;

  const query = useInfiniteQuery({
    queryKey: ['product-drafts', 'list', state],
    queryFn: ({ pageParam }) =>
      request('GET', api.product.GET('/product-drafts', { params: { query: { ...(state ? { state: [state] } : {}), ...(pageParam ? { cursor: pageParam } : {}), size: 50 } } })),
    initialPageParam: undefined as string | undefined,
    getNextPageParam: (last) => last.page?.nextCursor ?? undefined,
  });
  const items: ProductDraftSummary[] = query.data?.pages.flatMap((p) => p.items ?? []) ?? [];
  const tabs: ReadonlyArray<readonly [DraftState | undefined, string]> = [[undefined, d.all], ...STATES.map((s) => [s, d.state[s] ?? s] as const)];

  return (
    <section className="space-y-4">
      <ListHeader
        title={d.title}
        count={listCount(query)}
        refresh={refreshOf(query)}
        actions={
          <Link className="btn btn-sm btn-neutral" to="/products/drafts/new">
            {d.newDraft}
          </Link>
        }
      />
      <div className="overflow-hidden rounded-box border border-base-300 bg-base-100">
        <div role="tablist" aria-label={d.title} className="flex gap-1 overflow-x-auto border-b border-base-300 px-3">
          {tabs.map(([s, label]) => (
            <button
              key={label}
              type="button"
              role="tab"
              aria-selected={s === state}
              className={`-mb-px whitespace-nowrap border-b-2 px-3 py-3 text-sm ${s === state ? 'border-primary font-semibold' : 'border-transparent text-base-content/55 hover:text-base-content'}`}
              onClick={() => setParams(s ? { state: s } : {})}
            >
              {label}
            </button>
          ))}
        </div>
        <QueryState state={toUiState(query, () => items.length === 0)} onRetry={() => void query.refetch()} emptyText={d.empty}>
          {() =>
            items.length === 0 ? (
              <div className="p-4">
                <EmptyBox>{d.empty}</EmptyBox>
              </div>
            ) : (
              <div className="overflow-x-auto">
                <table className={tableClass}>
                  <thead>
                    <tr>
                      <th>{d.col.name}</th>
                      <th>{d.col.kind}</th>
                      <th>{d.col.check}</th>
                      <th>{d.col.state}</th>
                      <th className="text-right">{d.col.updatedAt}</th>
                    </tr>
                  </thead>
                  <tbody>
                    {items.map((x) => (
                      <tr key={x.draftId} data-testid="product-draft-row">
                        <td>
                          <Link to={`/products/drafts/${encodeURIComponent(x.draftId)}`} className="font-medium hover:underline">
                            {x.internalName ?? <span className="text-base-content/50">{d.noName}</span>}
                          </Link>
                        </td>
                        <td className="text-sm">
                          {x.targetProductId ? (
                            <>
                              {d.kindEdit}{' '}
                              <Link to={`/products/${encodeURIComponent(x.targetProductId)}`} className="font-mono text-xs hover:underline">
                                {x.targetProductId}
                              </Link>
                            </>
                          ) : (
                            d.kindNew
                          )}
                        </td>
                        <td className="text-sm">{x.validationState === 'VALID' ? d.valid : <span className="text-warning">{d.problems(x.problemCount)}</span>}</td>
                        <td>
                          <StatusBadge tone={tone(x.state)}>{d.state[x.state] ?? x.state}</StatusBadge>
                        </td>
                        <td className="text-right">
                          <When iso={x.updatedAt} align="right" />
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )
          }
        </QueryState>
      </div>
      {query.hasNextPage && (
        <div className="flex justify-center">
          <button type="button" className="btn btn-sm" disabled={query.isFetchingNextPage} onClick={() => void query.fetchNextPage()}>
            {d.more}
          </button>
        </div>
      )}
    </section>
  );
}
