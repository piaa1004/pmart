<div align="center">

<sub><a href="../README.md">PMart</a> · AI 상담 문서</sub>

# 📚 PMart RAG Docs

**AI 상담이 답할 때 근거로 삼는 회사 정책 · 고객 안내 문서 88편**

<a href="../README.md"><img src="https://img.shields.io/badge/PMart_%EC%86%8C%EA%B0%9C-7C5CFF?style=for-the-badge&logo=github&logoColor=white" alt="PMart 소개"></a> <a href="../pmart-backend"><img src="https://img.shields.io/badge/%EB%B0%B1%EC%97%94%EB%93%9C-2B3150?style=for-the-badge&logo=springboot&logoColor=white" alt="백엔드"></a> <a href="../pmart-clients"><img src="https://img.shields.io/badge/%EC%95%B1%C2%B7%EC%9B%B9-2B3150?style=for-the-badge&logo=flutter&logoColor=white" alt="앱·웹"></a>

</div>

<br>

## 🤖 누가 읽나요

| 문서 | 읽는 AI | 예 |
|---|---|---|
| 🧑‍💼 [`operator/`](operator) | 백오피스 **업무 도우미** (직원용) | "전달 실패는 누가 확정하나요?" |
| 📱 [`customer/customer_app/`](customer/customer_app) | **고객 앱 AI 상담** + 업무 도우미 | "반품은 언제까지 되나요?" |
| ❓ [`customer/faq/`](customer/faq) | **고객 앱 AI 상담** · FAQ 화면 | "배달팁은 얼마인가요?" |

## 🗂️ 문서 구성

<table>
<tr><th>직원용 정책 <sub>operator/</sub></th><th>편</th><th>고객용 <sub>customer/</sub></th><th>편</th></tr>
<tr><td>백오피스 · 계정 · 승인</td><td align="center">9</td><td>고객 앱 안내</td><td align="center">16</td></tr>
<tr><td>주문 · 클레임</td><td align="center">9</td><td>고객센터 FAQ</td><td align="center">13</td></tr>
<tr><td>커머스 · 배송 · MFC</td><td align="center">8 · 8 · 8</td><td></td><td></td></tr>
<tr><td>라이더 앱 · 간선 운송(TMS)</td><td align="center">5 · 5</td><td></td><td></td></tr>
<tr><td>DC 재고 · 공통 · 공급(SCM)</td><td align="center">4 · 2 · 1</td><td></td><td></td></tr>
</table>

## 🔄 고치면 이렇게 반영돼요

```mermaid
flowchart LR
    A["문서 수정 · push"] --> B["GitHub 웹훅"]
    B --> C["바뀐 문서만<br/>다시 색인"]
    C --> D["검색<br/>ES BM25 → pgvector"]
    D --> E["AI 답변"]
```

- 고객용 문서(`customer/`)를 바꾸면 고객 앱 AI 답과 FAQ 화면이 바로 바뀝니다.

## ✍️ 쓰는 법

- 첫 줄은 `# 제목`, 조항은 `## 제N조 (제목)` — 약관과 같은 형식
- 정해진 내용만 씁니다(정책 문서에 "가정" · "설계안" 표현 없음)
- 폴더마다 있는 `README.md` 는 작성 근거라 색인하지 않습니다
