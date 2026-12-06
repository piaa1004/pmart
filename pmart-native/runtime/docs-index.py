"""RAG 문서 수동 색인(2026-12-07) — pmart-all-docs 폴더의 .md 를 chunking-service 에 직접 보낸다.

웹훅(GitHub → smee → integration-service)을 쓰지 않는 개인 개발 환경용. integration-service 가 보내는 것과 같은 본문
(ExtractedDocument: repository·commit·path·status·title·content·contentSha256)을 만들어 POST /api/v1/internal/documents.
- 본문 정리·제목·해시는 integration-service ContentExtraction 과 같다(BOM 제거, CRLF → LF, 앞뒤 공백 제거 + 끝 줄바꿈 하나).
- 경로는 문서 폴더 기준(operator/…·customer/…) — chunking 이 이 경로로 접근 범위(운영자·고객 색인)를 정한다.
- 같은 내용은 chunking 이 UNCHANGED 로 건너뛰므로 매번 전부 보내도 된다(멱등).
- 지운 문서: 지난번에 보낸 목록(상태 파일)에 있는데 지금 없는 경로를 REMOVED 로 보내 색인에서 내린다.
사용(netns 안): python -I docs-index.py <문서 폴더> <상태 파일> [chunking 주소]
"""

import datetime
import hashlib
import json
import os
import sys
import urllib.error
import urllib.request

REPOSITORY = "piaa1004/pmart"
EXCLUDE_NAMES = {"README.md"}  # 폴더마다 있는 작성 규칙 — 문서가 아니다(integration-service 와 같음)


def normalize(raw):
    s = raw[1:] if raw.startswith("﻿") else raw
    s = s.replace("\r\n", "\n").replace("\r", "\n")
    return s.strip() + "\n"


def title(content):
    for line in content.split("\n"):
        if line.strip():
            first = line.strip()
            if not first.startswith("# "):
                return None
            t = first[2:].strip()
            return t or None
    return None


def sha256(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def collect(root):
    docs = {}
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
        for name in sorted(filenames):
            if not name.endswith(".md") or name in EXCLUDE_NAMES:
                continue
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            with open(full, encoding="utf-8") as f:
                docs[rel] = normalize(f.read())
    return docs


def post(url, body):
    req = urllib.request.Request(
        url,
        data=json.dumps(body, ensure_ascii=False).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=120) as r:
        return json.loads(r.read().decode("utf-8"))


def main():
    if len(sys.argv) < 3:
        sys.exit("사용: docs-index.py <문서 폴더> <상태 파일> [chunking 주소]")
    root, state_file = sys.argv[1], sys.argv[2]
    url = sys.argv[3] if len(sys.argv) > 3 else "http://localhost:8515/api/v1/internal/documents"
    docs = collect(root)
    if not docs:
        sys.exit(f"문서가 없다: {root}")

    previous = set()
    if os.path.exists(state_file):
        with open(state_file, encoding="utf-8") as f:
            previous = {line.strip() for line in f if line.strip()}

    # 커밋 자리: 문서 내용 전체의 해시(VM 에는 .git 이 없다). 같은 문서 묶음이면 같은 값
    tree = sha256("".join(f"{p}\0{sha256(c)}\n" for p, c in sorted(docs.items())))
    commit = os.environ.get("RAG_DOCS_COMMIT") or f"docs-{tree[:12]}"
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    delivery = f"manual-{now}"

    counts, failed, removed_failed = {}, [], []
    for path, content in sorted(docs.items()):
        body = {
            "repository": REPOSITORY,
            "commit": commit,
            "path": path,
            "status": "MODIFIED" if path in previous else "ADDED",
            "title": title(content),
            "content": content,
            "contentSha256": sha256(content),
            "deliveryId": delivery,
            "extractedAt": now,
        }
        try:
            res = post(url, body)
            counts[res.get("result", "?")] = counts.get(res.get("result", "?"), 0) + 1
        except (urllib.error.URLError, OSError, ValueError) as e:
            failed.append(path)
            print(f"실패 {path}: {e}", file=sys.stderr)

    for path in sorted(previous - docs.keys()):
        body = {"repository": REPOSITORY, "commit": commit, "path": path, "status": "REMOVED",
                "deliveryId": delivery, "extractedAt": now}
        try:
            res = post(url, body)
            counts[res.get("result", "?")] = counts.get(res.get("result", "?"), 0) + 1
        except (urllib.error.URLError, OSError, ValueError) as e:
            removed_failed.append(path)
            print(f"실패(내림) {path}: {e}", file=sys.stderr)

    # 다음 비교 기준: 지금 있는 문서 + 내리지 못한 문서(다음에 다시 내린다)
    os.makedirs(os.path.dirname(state_file) or ".", exist_ok=True)
    with open(state_file, "w", encoding="utf-8") as f:
        f.write("".join(p + "\n" for p in sorted(set(docs) | set(removed_failed))))

    summary = " · ".join(f"{k} {v}" for k, v in sorted(counts.items()))
    print(f"문서 {len(docs)}개, 커밋 자리 {commit}: {summary or '보낸 것 없음'}")
    if failed or removed_failed:
        print(f"실패 {len(failed) + len(removed_failed)}개 — chunking-service 가 떠 있는지(./2-up.sh ai) 확인 후 다시", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
