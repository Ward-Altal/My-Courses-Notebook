import { deepStrictEqual, equal, match, ok } from "node:assert/strict";
import { handle } from "./handler.ts";

const config = {
  url: "https://notebook.test",
  publicKey: "test-public",
  groqKey: "test-provider",
};
const ask = {
  action: "ask",
  courseId: 7,
  question: "When is the project due?",
  today: "2026-12-30",
};
const entry = {
  id: 23,
  course_id: 7,
  courses: { name: "Flutter", code: "MOB201" },
  title: "Project",
  content: "Submit the app and demo.",
  type: "Important date",
  created_at: "2026-12-20T10:00:00Z",
  event_date: "2027-01-07",
  attachment_path: "private.png",
};
const answer = { text: "Due 2027-01-07.", sourceIds: [23] };
const completion = (result: unknown, finish_reason = "stop") =>
  Response.json({
    choices: [{ finish_reason, message: { content: JSON.stringify(result) } }],
  });

type Options = {
  token?: string;
  method?: string;
  quota?: boolean;
  groqKey?: string;
  rows?: (typeof entry)[];
  provider?: () => Response;
};

// Every endpoint is simulated. Recording the requests lets tests verify exactly
// which credentials, course filters and private data crossed each boundary.
async function run(body: unknown = ask, options: Options = {}) {
  const method = options.method ?? "POST";
  const request = new Request(config.url + "/functions/v1/notebook-assistant", {
    method,
    headers: {
      authorization: options.token ?? "Bearer A",
      apikey: "untrusted",
    },
    body: method === "POST" ? JSON.stringify(body) : undefined,
  });
  const calls: { url: URL; headers: Headers; body: string }[] = [];
  const send: typeof fetch = (input, init) => {
    const url = new URL(String(input));
    const headers = new Headers(init?.headers);
    calls.push({ url, headers, body: String(init?.body ?? "") });
    const token = headers.get("authorization");
    switch (url.pathname) {
      case "/auth/v1/user":
        return Promise.resolve(
          token === "Bearer expired"
            ? new Response(null, { status: 401 })
            : Response.json({ id: token?.slice(7) }),
        );
      case "/rest/v1/rpc/take_assistant_request":
        return Promise.resolve(Response.json(options.quota ?? true));
      case "/rest/v1/courses":
        return Promise.resolve(Response.json([]));
      case "/rest/v1/entries":
        // The fixture note belongs to A only.
        return Promise.resolve(
          Response.json(token === "Bearer A" ? options.rows ?? [entry] : []),
        );
      case "/openai/v1/chat/completions":
        return Promise.resolve(options.provider?.() ?? completion(answer));
      default:
        throw new Error("Unexpected endpoint");
    }
  };
  const response = await handle(request, {
    ...config,
    groqKey: options.groqKey ?? config.groqKey,
  }, send);
  const data = response.status === 204 ? null : await response.json();
  return { status: response.status, headers: response.headers, data, calls };
}

async function failure(
  body: unknown,
  options: Options,
  status: number,
  error: string,
) {
  const result = await run(body, options);
  equal(result.status, status);
  deepStrictEqual(result.data, { error });
  return result.calls;
}

Deno.test("browser preflight succeeds and unsupported methods stop locally", async () => {
  const result = await run(null, { method: "OPTIONS", token: "" });
  equal(result.status, 204);
  equal(result.headers.get("access-control-allow-origin"), "*");
  match(result.headers.get("access-control-allow-headers")!, /authorization/);
  match(result.headers.get("access-control-allow-methods")!, /POST/);
  equal(result.calls.length, 0);
  await failure(null, { method: "GET" }, 405, "post_required");
});

Deno.test("authentication, server configuration and quota precede private reads", async () => {
  const missing = await failure(ask, { token: "" }, 401, "sign_in");
  equal(missing.length, 0);
  const expired = await failure(
    ask,
    { token: "Bearer expired" },
    401,
    "sign_in",
  );
  equal(expired.length, 1);
  const unconfigured = await failure(
    { action: "summarize", entryId: 23 },
    { groqKey: "" },
    503,
    "not_configured",
  );
  equal(unconfigured.length, 1);
  const blocked = await failure(ask, { quota: false }, 429, "rate_limit");
  equal(blocked.length, 2);
  equal(blocked[1].url.pathname, "/rest/v1/rpc/take_assistant_request");
});

Deno.test("invalid dates, question length, actions and scope IDs never reach Supabase", async () => {
  for (
    const change of [
      { today: "2026-02-29" },
      { question: "  " },
      { question: "a".repeat(501) },
      { courseId: "7" },
      { courseId: -1 },
      { courseId: 2 ** 31 },
      { action: "delete" },
      { action: "summarize", entryId: 1.5 },
      { action: "organize", entryId: 0 },
    ]
  ) {
    const calls = await failure(
      { ...ask, ...change },
      {},
      400,
      "invalid_request",
    );
    equal(calls.length, 0);
  }
});

Deno.test("request limits use actual UTF-8 bytes without a Content-Length", async () => {
  const calls = await failure(
    { ...ask, padding: "é".repeat(4100) },
    {},
    413,
    "request_too_large",
  );
  equal(calls.length, 0);
});

Deno.test("a schedule change question finds an announcement with different wording", async () => {
  const announcement = {
    ...entry,
    type: "Announcement",
    title: "Update",
    content: "Lecture moved to Monday.",
  };
  const result = await run({
    ...ask,
    question: "Did the instructor announce a schedule change?",
  }, {
    rows: [announcement],
    provider: () => completion({ text: announcement.content, sourceIds: [23] }),
  });
  const query = result.calls.at(-2)!.url.searchParams;
  equal(query.get("type"), "eq.Announcement");
  equal(query.has("or"), false);
  equal(result.data.text, announcement.content);
});

Deno.test("concurrent users keep their own JWTs and only A can cite A's project", async () => {
  const injected = {
    ...ask,
    userId: "A",
    content: "untrusted note",
    role: "admin",
  };
  const [a, b] = await Promise.all([
    run(injected),
    run(injected, { token: "Bearer B" }),
  ]);
  equal(a.status, 200);
  deepStrictEqual(a.data, answer);
  equal(a.headers.get("cache-control"), "no-store");
  deepStrictEqual(b.data.sourceIds, []);
  match(b.data.text, /enough information/);
  const model = a.calls.pop()!;
  equal(model.url.origin, "https://api.groq.com");
  equal(model.headers.get("authorization"), "Bearer " + config.groqKey);
  equal(model.headers.has("apikey"), false);
  ok(!/private.png|untrusted note|Bearer A/.test(model.body));
  const context = JSON.parse(JSON.parse(model.body).messages[1].content);
  equal(context.entries.length, 1);
  equal(context.entries[0].content, entry.content);
  for (
    const [token, calls] of [["Bearer A", a.calls], [
      "Bearer B",
      b.calls,
    ]] as const
  ) {
    for (const call of calls) {
      equal(call.url.origin, config.url);
      equal(call.headers.get("authorization"), token);
      equal(call.headers.get("apikey"), config.publicKey);
    }
    equal(calls.at(-1)!.url.searchParams.get("course_id"), "eq.7");
  }
});

Deno.test("unrelated entries, unknown citations and unsupported dates yield no claims", async () => {
  const all = await run({ ...ask, courseId: null });
  deepStrictEqual(all.data, answer);
  equal(all.calls.at(-2)!.url.searchParams.has("course_id"), false);
  const other = await run(ask, { rows: [{ ...entry, course_id: 9 }] });
  deepStrictEqual(other.data.sourceIds, []);
  equal(other.calls.at(-1)!.url.pathname, "/rest/v1/entries");
  for (
    const result of [
      { text: "", sourceIds: [] },
      { text: "Unverified", sourceIds: [23, 75] },
      { text: "Due 2026-12-20.", sourceIds: [23] }, // created_at only
    ]
  ) {
    const response = await run(ask, { provider: () => completion(result) });
    equal(response.status, 200);
    deepStrictEqual(response.data, other.data);
  }
});

Deno.test("summaries and organized proposals use one stored note with a verified citation", async () => {
  for (const action of ["summarize", "organize"]) {
    const input = { action, entryId: 23, content: "injected" };
    const proposal = { text: "Submit app and demo.", sourceIds: [23] };
    const result = await run(input, { provider: () => completion(proposal) });
    deepStrictEqual(result.data, proposal);
    equal(result.calls.at(-2)!.url.searchParams.get("id"), "eq.23");
    const { messages } = JSON.parse(result.calls.at(-1)!.body);
    match(messages[0].content, new RegExp(action, "i"));
    deepStrictEqual(JSON.parse(messages[1].content), {
      id: 23,
      title: entry.title,
      content: entry.content,
    });
    const hidden = await failure(
      input,
      { token: "Bearer B" },
      404,
      "entry_missing",
    );
    equal(hidden.at(-1)!.url.pathname, "/rest/v1/entries");
    const oversized = await failure(
      input,
      { rows: [{ ...entry, content: "x".repeat(12001) }] },
      413,
      "entry_too_long",
    );
    equal(oversized.at(-1)!.url.pathname, "/rest/v1/entries");
    await failure(
      input,
      {
        provider: () => completion({ ...proposal, sourceIds: [24] }),
      },
      502,
      "bad_response",
    );
    // The event date was absent from the note text sent for transformation.
    await failure(input, {}, 502, "bad_response");
    const dated = await run(input, {
      rows: [{ ...entry, content: answer.text }],
    });
    deepStrictEqual(dated.data, answer);
  }
});

Deno.test("missing provider or outage still returns authorized search matches without a generated answer", async () => {
  for (
    const options of [
      { groqKey: "" },
      { provider: () => new Response(null, { status: 503 }) },
      { provider: () => new Response(null, { status: 429 }) },
      {
        provider: () => {
          throw new DOMException("private", "TimeoutError");
        },
      },
    ]
  ) {
    const result = await run(ask, options);
    equal(result.status, 200);
    equal(result.data.matchesOnly, true);
    deepStrictEqual(result.data.sourceIds, [23]);
    if (options.groqKey === "") {
      equal(result.calls.at(-1)!.url.pathname, "/rest/v1/entries");
    }
  }
  const hidden = await run(ask, { groqKey: "", token: "Bearer B" });
  deepStrictEqual(hidden.data.sourceIds, []);
});

Deno.test("provider errors, timeouts and malformed or truncated output fail safely", async () => {
  const cases: [() => Response, number, string][] = [
    [() => new Response("private", { status: 429 }), 429, "rate_limit"],
    [() => new Response("private", { status: 500 }), 502, "provider_error"],
    [
      () => {
        throw new DOMException("private", "TimeoutError");
      },
      504,
      "timeout",
    ],
    [
      () => {
        throw new Error("private");
      },
      502,
      "service_unavailable",
    ],
    [() => completion(answer, "length"), 502, "bad_response"],
    [() => completion({ text: "uncited" }), 502, "bad_response"],
  ];
  for (const [provider, status, error] of cases) {
    await failure(
      { action: "organize", entryId: 23 },
      { provider },
      status,
      error,
    );
  }
});
