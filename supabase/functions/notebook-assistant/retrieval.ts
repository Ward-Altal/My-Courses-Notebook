export type AssistantRequest =
  | { action: "ask"; question: string; courseId: number | null; today: string }
  | { action: "summarize" | "organize"; entryId: number };

export type Source = {
  id: number;
  courseId: number;
  course: string;
  title: string;
  content: string;
  type: string;
  createdAt: string;
  eventDate: string | null;
};

type Options = {
  url: string;
  headers: Record<string, string>;
  signal: AbortSignal;
  fetch?: typeof fetch;
};
type Course = { id: number; name: string; code: string };
type Entry = {
  id: number;
  course_id: number;
  courses: Pick<Course, "name" | "code">;
  title: string;
  content: string;
  type: string;
  created_at: string;
  event_date: string | null;
};

export class EntryTooLongError extends Error {}

// Use the caller's JWT on every read so both tables enforce their RLS policies.
async function read<T>(
  table: "courses" | "entries",
  params: URLSearchParams,
  options: Options,
): Promise<T[]> {
  const endpoint = new URL(`/rest/v1/${table}`, options.url);
  endpoint.search = params.toString();
  const response = await (options.fetch ?? fetch)(endpoint, {
    headers: options.headers,
    signal: options.signal,
    redirect: "error",
  });
  if (!response.ok) throw new Error("Notebook lookup failed");
  return await response.json();
}

const ignore = new Set(
  ("about all an and any are at be by can change class coming could course courses " +
    "cover covered date dates did do does due entries find for from give have how " +
    "important in instructor is it last latest list me mention mentioned most my " +
    "next note notes of on or our please recent record recorded say says show " +
    "summarize summary tell that the there this to today tomorrow up upcoming us " +
    "was we week were what when where which who why will with would you wrote " +
    "lecture lectures announce announced announcement announcements")
    .split(" "),
);

// Only literal letters and numbers reach PostgREST's filter grammar.
function words(text: string): string[] {
  return text.toLowerCase().match(/[\p{L}\p{N}]+/gu) ?? [];
}

function containsAny(fields: string[], terms: string[]) {
  const clauses = fields.flatMap((field) =>
    terms.map((term) => `${field}.ilike.*${term}*`)
  );
  return `(${clauses.join(",")})`;
}

function dateRange(query: URLSearchParams, question: string, today: string) {
  // Use calendar dates from the device. UTC arithmetic avoids DST transitions.
  const date = new Date(today + "T00:00:00Z");
  const offset = (days: number) =>
    new Date(date.getTime() + days * 86400000).toISOString().slice(0, 10);
  if (/\b(next|this) week\b/.test(question)) {
    const monday = 1 - (date.getUTCDay() || 7) +
      (question.includes("next week") ? 7 : 0);
    query.set("event_date", `gte.${offset(monday)}`);
    query.append("event_date", `lt.${offset(monday + 7)}`);
  } else if (/\b(today|tomorrow)\b/.test(question)) {
    query.set(
      "event_date",
      "eq." + offset(question.includes("tomorrow") ? 1 : 0),
    );
  } else if (/\b(upcoming|next)\b/.test(question)) {
    query.set("event_date", "gte." + today);
  } else if (/\bimportant dates?\b/.test(question)) {
    query.set("event_date", "not.is.null");
  }
  if (query.has("event_date")) query.set("order", "event_date.asc,id.asc");
}

function excerpt(content: string, terms: string[]) {
  const limit = 1400;
  if (content.length <= limit) return content;
  const lower = content.toLowerCase();
  const hits = terms.map((t) => lower.indexOf(t)).filter((i) => i >= 0);
  const start = hits.length ? Math.max(0, Math.min(...hits) - 300) : 0;
  return content.slice(start, start + limit).toWellFormed();
}

export async function retrieve(
  request: AssistantRequest,
  options: Options,
): Promise<Source[]> {
  const query = new URLSearchParams({
    select:
      "id,course_id,courses!inner(name,code),title,content,type,created_at,event_date",
    order: "created_at.desc,id.desc",
    limit: "8",
  });
  let terms: string[] = [];
  if (request.action === "ask") {
    const question = request.question.toLowerCase().replace(/\s+/g, " ");
    const tokens = words(question);
    if (!tokens.length) return [];
    if (request.courseId !== null) {
      query.set("course_id", `eq.${request.courseId}`);
    }
    terms = [...new Set(tokens)].filter((t) =>
      t.length > 1 && t.length <= 40 && !ignore.has(t)
    ).slice(0, 8);

    dateRange(query, question, request.today);
    if (/\b(announce|announced|announcements?)\b/.test(question)) {
      query.set("type", "eq.Announcement");
      // "Lecture moved to Monday" need not contain the word "schedule".
      terms = terms.filter((term) => term !== "schedule");
    } else if (/\blectures?\b/.test(question)) {
      query.set("type", "eq.Lecture note");
      if (/\b(last|latest|most recent)\b/.test(question)) {
        query.set("limit", "1");
      }
    }

    // "OOP project" can refer to a course code absent from the entry text.
    if (terms.length) {
      const lookup = new URLSearchParams({
        select: "id,name,code",
        or: containsAny(["name", "code"], terms),
        limit: "32",
      });
      if (request.courseId !== null) lookup.set("id", `eq.${request.courseId}`);
      const courses = await read<Course>("courses", lookup, options);
      const matches = (course: Course, term: string) =>
        words(course.name).includes(term) ||
        words(course.code).some((c) =>
          c === term || c.replace(/\d+$/, "") === term
        );
      const named = courses.filter((c) => terms.some((t) => matches(c, t)));
      if (named.length && request.courseId === null) {
        query.set("course_id", `in.(${named.map((c) => c.id).join(",")})`);
      }
      terms = terms.filter((t) => !named.some((c) => matches(c, t)));
    }

    if (terms.length) query.set("or", containsAny(["title", "content"], terms));
  } else {
    query.set("id", `eq.${request.entryId}`);
    query.set("limit", "1");
  }

  const rows = await read<Entry>("entries", query, options);
  const scoped = rows.filter((row) =>
    request.action === "ask"
      ? request.courseId === null || row.course_id === request.courseId
      : row.id === request.entryId
  );
  return scoped.slice(0, Number(query.get("limit"))).map((row) => {
    if (request.action !== "ask" && row.content.length > 12000) {
      throw new EntryTooLongError(
        "Choose a note with up to 12,000 characters.",
      );
    }
    return {
      id: row.id,
      courseId: row.course_id,
      course: `${row.courses.code} — ${row.courses.name}`.slice(0, 160)
        .toWellFormed(),
      title: row.title.slice(0, 200).toWellFormed(),
      content: request.action === "ask"
        ? excerpt(row.content, terms)
        : row.content,
      type: row.type,
      createdAt: row.created_at,
      eventDate: row.event_date,
    };
  });
}
