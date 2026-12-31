import { deepStrictEqual, equal, match, ok, rejects } from "node:assert/strict";
import { EntryTooLongError, retrieve } from "./retrieval.ts";

const course = { id: 7, name: "Flutter", code: "MOB201" };
const entry = {
  id: 23,
  course_id: course.id,
  courses: course,
  title: "State management",
  content: "setState schedules a rebuild.",
  type: "Lecture note",
  created_at: "2026-12-30T14:00:00Z",
  event_date: null,
  attachment_path: "must never leave the notebook",
};

// Stub only the database boundary. Check the actual PostgREST filters and JWT
// forwarding, independent of the answer-generation tests.
function database(entries: (typeof entry)[], courses = [course]) {
  const queries: URLSearchParams[] = [];
  const headers = { Authorization: "Bearer student", apikey: "publishable" };
  const signal = new AbortController().signal;
  const mock: typeof fetch = (input, init) => {
    const url = new URL(String(input));
    equal(url.origin, "https://notebook.test");
    deepStrictEqual(init?.headers, headers);
    equal(init?.signal, signal);
    queries.push(url.searchParams);
    match(url.pathname, /^\/rest\/v1\/(courses|entries)$/);
    const rows = url.pathname.endsWith("/courses") ? courses : entries;
    return Promise.resolve(Response.json(rows));
  };
  return {
    queries,
    options: { url: "https://notebook.test", headers, signal, fetch: mock },
  };
}

function ask(question: string, courseId: number | null = null) {
  return { action: "ask" as const, question, courseId, today: "2026-12-30" };
}

Deno.test("latest Flutter lecture uses course metadata and one recent entry", async () => {
  const db = database([entry]);
  const sources = await retrieve(
    ask("What did we cover in the last Flutter lecture?"),
    db.options,
  );
  const [lookup, query] = db.queries;
  match(lookup.get("or")!, /name.ilike.\*flutter\*/);
  equal(query.get("course_id"), "in.(7)");
  equal(query.get("type"), "eq.Lecture note");
  equal(query.get("limit"), "1");
  equal(query.get("order"), "created_at.desc,id.desc");
  equal(query.has("or"), false);
  equal(query.get("select")!.includes("attachment_path"), false);
  deepStrictEqual(sources, [{
    id: 23,
    courseId: 7,
    course: "MOB201 — Flutter",
    title: entry.title,
    content: entry.content,
    type: "Lecture note",
    createdAt: entry.created_at,
    eventDate: null,
  }]);
});

Deno.test("OOP in a course code scopes a project date search", async () => {
  const db = database([], [{
    id: 2,
    name: "Object Oriented Programming",
    code: "OOP101",
  }]);
  const result = await retrieve(
    ask("When is the OOP project submission date?"),
    db.options,
  );
  const query = db.queries[1];
  equal(query.get("course_id"), "in.(2)");
  match(query.get("or")!, /title.ilike.\*project\*/);
  match(query.get("or")!, /content.ilike.\*submission\*/);
  deepStrictEqual(result, []);
});

Deno.test("selected course stays fixed and excerpts include late topic matches", async () => {
  const text = "x".repeat(4000) + " inheritance " + "y".repeat(4000);
  const db = database([
    { ...entry, course_id: 9 },
    ...Array(10).fill({ ...entry, content: text }),
  ], []);
  const sources = await retrieve(
    ask("What did I record about inheritance?", 7),
    db.options,
  );
  equal(db.queries[0].get("id"), "eq.7");
  const query = db.queries[1];
  equal(query.get("course_id"), "eq.7");
  equal(
    query.get("or"),
    "(title.ilike.*inheritance*,content.ilike.*inheritance*)",
  );
  equal(query.get("limit"), "8");
  equal(sources.length, 8);
  for (const source of sources) {
    equal(source.courseId, 7);
    equal(source.content.length, 1400);
    match(source.content, /inheritance/);
  }
});

Deno.test("next week crosses the year boundary and includes all courses", async () => {
  const db = database([]);
  await retrieve(ask("What important dates do I have next week?"), db.options);
  const [query] = db.queries;
  equal(query.has("course_id"), false);
  deepStrictEqual(query.getAll("event_date"), [
    "gte.2027-01-04",
    "lt.2027-01-11",
  ]);
  equal(query.get("order"), "event_date.asc,id.asc");

  await retrieve(ask("List my upcoming important dates", 7), db.options);
  equal(db.queries[1].get("course_id"), "eq.7");
  equal(db.queries[1].get("event_date"), "gte.2026-12-30");
  equal(db.queries[1].has("or"), false);
});

Deno.test("schedule changes announced by the instructor use the announcement filter", async () => {
  const db = database([]);
  await retrieve(
    ask("Did the instructor announce a change to the lecture schedule?"),
    db.options,
  );
  const query = db.queries.at(-1)!;
  equal(query.get("type"), "eq.Announcement");
  equal(query.has("or"), false);
});

Deno.test("user punctuation cannot introduce additional PostgREST operators", async () => {
  const db = database([], []);
  await retrieve(
    ask("Flutter*),course_id.eq.9&limit=999,(_% مقرر", 7),
    db.options,
  );
  const query = db.queries[1];
  deepStrictEqual(query.getAll("course_id"), ["eq.7"]);
  deepStrictEqual(query.getAll("limit"), ["8"]);
  for (const item of query.get("or")!.slice(1, -1).split(",")) {
    match(item, /^(title|content)\.ilike\.\*[\p{L}\p{N}]+\*$/u);
  }
  ok(query.get("or")!.includes("مقرر"));
});

Deno.test("transforms request exactly one full entry and reject oversized input", async () => {
  const content = "x".repeat(12000);
  const db = database([{ ...entry, id: 99 }, { ...entry, content }]);
  const result = await retrieve(
    { action: "organize", entryId: 23 },
    db.options,
  );
  equal(db.queries.length, 1);
  equal(db.queries[0].get("id"), "eq.23");
  equal(db.queries[0].get("limit"), "1");
  equal(result.length, 1);
  equal(result[0].content, content);
  const hidden = database([]);
  deepStrictEqual(
    await retrieve({ action: "summarize", entryId: 23 }, hidden.options),
    [],
  );
  const tooLong = database([{ ...entry, content: content + "x" }]);
  await rejects(
    retrieve({ action: "summarize", entryId: 23 }, tooLong.options),
    EntryTooLongError,
  );
});
