// 시험(Vitest jsdom)에서 파일을 담은 multipart 요청이 실제 바이트로 가게 한다(2026-12-11 교환 접수 사진).
//
// 까닭: 전역 FormData·File·Blob 은 jsdom 것이고 Request 는 Node(undici) 것이다. Vitest 의 jsdom 환경은 Request 를 감싸
// jsdom FormData 를 Node FormData 로 바꾸지만 파일 칸을 File 이 아닌 Blob 으로 넣는다. 그러면 Node FormData 가 그 Blob 을
// 전역 File(= jsdom File)로 다시 싸는데, jsdom File 은 Node Blob 을 모르고 "[object Blob]" 글자로 만들며 stream() 도 없어
// 본문이 깨진다(목에서 읽으면 AbortError "Premature close"·content-length 불일치, 파일 이름은 "blob").
// 그래서 Request 를 한 겹 더 감싸 jsdom FormData 의 파일 칸을 이름·형식·바이트를 그대로 둔 Node File 로 바꿔 넣는다.
// 화면 코드는 그대로 FormData(파일 한 장)를 보낸다 — 브라우저에서는 이 파일이 쓰이지 않는다.
// 앱 tsconfig 에는 Node 타입이 없어(브라우저 코드) Node 모듈은 process.getBuiltinModule 로 받는다(Node 22.3+)
const node = (globalThis as unknown as { process: { getBuiltinModule: (id: string) => unknown } }).process;
const { File: NodeFile } = node.getBuiltinModule('node:buffer') as { File: typeof File };
const { createRequire } = node.getBuiltinModule('node:module') as { createRequire: (from: string) => (id: string) => unknown };

// jsdom 은 Blob 바이트를 내부 impl 에만 두고 동기로 읽는 공개 방법이 없다 — Vitest 도 같은 길(implForWrapper)로 읽는다
const { implForWrapper } = createRequire(import.meta.url)('jsdom/lib/generated/idl/utils.js') as {
  implForWrapper: (wrapper: unknown) => { _bytes?: Uint8Array } | null;
};

const JsdomFormData = globalThis.FormData;
const JsdomBlob = globalThis.Blob;
const JsdomFile = globalThis.File;
const NodeFormData = (await new Response(new URLSearchParams()).formData()).constructor as typeof FormData;

function toNodeFormData(form: FormData): FormData {
  const out = new NodeFormData();
  form.forEach((value, key) => {
    if (value instanceof JsdomBlob) {
      const bytes = implForWrapper(value)?._bytes;
      if (!bytes) throw new TypeError('jsdom Blob 바이트를 읽지 못했다(jsdom 내부 구조가 바뀜)');
      const name = value instanceof JsdomFile ? value.name : 'blob';
      out.append(key, new NodeFile([bytes as BlobPart], name, { type: value.type }));
    } else {
      out.append(key, value);
    }
  });
  return out;
}

const BaseRequest = globalThis.Request;
class MultipartRequest extends BaseRequest {
  constructor(input: RequestInfo | URL, init?: RequestInit) {
    super(input, init?.body instanceof JsdomFormData ? { ...init, body: toNodeFormData(init.body) } : init);
  }
}
globalThis.Request = MultipartRequest;
