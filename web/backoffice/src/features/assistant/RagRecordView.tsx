// 지난 대화의 답 한 건(rag-query 0.9.0 RagAnswerRecord — GET /rag-chat-sessions/{sessionId} 의 messages).
// 서버는 그때 답 문장·근거만 남긴다. 주문 답은 주문 ID 만 남아(상태·도착 시간은 저장 안 함) 주문 화면에서 지금 값을 본다.
import { Link } from 'react-router';

import type { components } from '../../api/generated/hybrid-query';
import { Markdown } from '../../shared/Markdown';
import { messages as m } from '../../shared/messages';
import { when } from '../../shared/ops';

export type RagRecord = components['schemas']['RagAnswerRecord'];
type Citation = RagRecord['citations'][number];

function CitationRow({ c, index }: { readonly c: Citation; readonly index: number }) {
  const type = c.documentType && c.documentType in m.ragSearch.documentType ? m.ragSearch.documentType[c.documentType as keyof typeof m.ragSearch.documentType] : null;
  return (
    <li className="space-y-2 px-5 py-4" data-testid="rag-evidence">
      <div className="flex flex-wrap items-center gap-2">
        <span className="badge badge-sm badge-ghost tabular-nums">{index + 1}</span>
        {type && <span className="badge badge-sm badge-outline">{type}</span>}
        <span className="font-semibold">{c.sectionPath}</span>
      </div>
      {c.content ? <Markdown source={c.content} /> : <p className="text-sm text-base-content/60">{m.ragSearch.noBody}</p>}
      <p className="break-all text-xs text-base-content/50">{m.ragSearch.document(c.documentId)}</p>
    </li>
  );
}

export function RagRecordView({ record }: { readonly record: RagRecord }) {
  if (record.exit === 'ORDER') {
    return (
      <section className="space-y-2 rounded-box border border-base-300 bg-base-100 px-5 py-4 shadow-sm" data-testid="rag-record-order">
        <h2 className="font-semibold">{m.ragSearch.orderAnswer}</h2>
        {record.answer && <p className="whitespace-pre-wrap">{record.answer}</p>}
        {record.orderIds.length > 0 ? (
          <ul className="flex flex-wrap gap-2">
            {record.orderIds.map((id) => (
              <li key={id}>
                <Link className="link text-sm" to={`/orders/${encodeURIComponent(id)}`}>
                  {m.assistant.recordOrder(id)}
                </Link>
              </li>
            ))}
          </ul>
        ) : (
          <p className="text-sm text-base-content/60">{m.assistant.recordNoOrder}</p>
        )}
        <p className="text-xs text-base-content/60">
          {m.assistant.recordOrderNow}
          {record.ordersAsOf ? ` · ${m.ragSearch.asOf(when(record.ordersAsOf))}` : ''}
        </p>
      </section>
    );
  }
  if (record.exit === 'NO_ANSWER' || record.citations.length === 0) {
    return (
      <div role="status" data-state="empty" className="alert">
        {m.ragSearch.notFound}
      </div>
    );
  }
  return (
    <div className="space-y-4">
      {record.answer ? (
        <section className="space-y-2 rounded-box border border-base-300 bg-base-100 px-5 py-4 shadow-sm" data-testid="rag-answer">
          <div className="flex flex-wrap items-center gap-2">
            <h2 className="font-semibold">{m.ragSearch.answer}</h2>
            <span className="badge badge-sm badge-warning">{m.ragSearch.answerCaution}</span>
          </div>
          <p className="whitespace-pre-wrap">{record.answer}</p>
        </section>
      ) : (
        <div role="status" className="alert">
          {m.ragSearch.noGeneratedAnswer}
        </div>
      )}
      <section className="overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm">
        <div className="border-b border-base-300 px-5 py-3">
          <h2 className="font-semibold">{m.ragSearch.evidence(record.citations.length)}</h2>
        </div>
        <ul className="divide-y divide-base-300/60">
          {record.citations.map((c, i) => (
            <CitationRow key={`${c.documentId}-${i}`} c={c} index={i} />
          ))}
        </ul>
      </section>
    </div>
  );
}
