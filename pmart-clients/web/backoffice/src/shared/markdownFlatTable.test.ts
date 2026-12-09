import { describe, expect, it } from 'vitest';

import { parseMarkdown, unflattenTables } from './Markdown';

describe('한 줄로 붙은 표(RAG 색인 본문)', () => {
  const flat =
    '반품·교환 접수 기한은 다음과 같습니다.| 경우 | 접수 기한 | |---|---| | 일반 반품·교환 | 7일 이내 | | 신선식품 | 24시간 이내 | 기한은 한국 시간 기준입니다.';

  it('앞 문장·표·뒤 문장으로 나눈다', () => {
    const blocks = parseMarkdown(flat);
    expect(blocks.map((b) => b.kind)).toEqual(['paragraph', 'table', 'paragraph']);
    const table = blocks[1];
    expect(table).toEqual({
      kind: 'table',
      head: ['경우', '접수 기한'],
      rows: [
        ['일반 반품·교환', '7일 이내'],
        ['신선식품', '24시간 이내'],
      ],
    });
  });

  it('제대로 된 표와 표 없는 글은 그대로', () => {
    expect(unflattenTables('| a | b |')).toBe('| a | b |');
    expect(unflattenTables('|---|---|')).toBe('|---|---|');
    expect(unflattenTables('그냥 문장 a|b')).toBe('그냥 문장 a|b');
  });

  it('한 줄에 표가 둘이어도 둘 다', () => {
    const two = '첫째| x | y | |---|---| | 1 | 2 | 사이 | p | |---| | q | 끝';
    expect(parseMarkdown(two).filter((b) => b.kind === 'table')).toHaveLength(2);
  });
});
