// Run from the app root. Simulate Supabase's supporting schemas in an
// ephemeral PostgreSQL instance and exercise the app's actual SQL as clients.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const db = new PGlite();
const alice = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const bob = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const image = alice + '/note.png';
const rows = async (sql, args) => (await db.query(sql, args)).rows;
const denied = (sql, args) => assert.rejects(rows(sql, args), { code: '42501' });
const signIn = id => rows("select set_config('request.jwt.claim.sub', $1, false)", [id]);
const replaceSql = 'select public.replace_entry_content($1, $2, $3) as saved';
const addCourse = "insert into courses(name, code, instructor) values ($1, '101', 'Tutor') returning id";
const addImage = "insert into storage.objects values ('notebook-images', $1)";

try {
  await db.exec(`
    create role anon;
    create role authenticated;
    create schema auth;
    create table auth.users(id uuid primary key);
    create function auth.uid() returns uuid stable language sql as $$
      select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    create schema storage;
    create table storage.buckets(id text primary key, name text, public boolean,
      file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects(bucket_id text references storage.buckets(id),
      name text, primary key(bucket_id, name));
    create function storage.foldername(text) returns text[] immutable language sql as $$
      select path[1:cardinality(path)-1] from (select string_to_array($1, '/') path) parts
    $$;
    alter table storage.objects enable row level security;
    grant usage on schema auth, storage, public to anon, authenticated;
    grant select, insert, update, delete on storage.objects to anon, authenticated;
  `);
  await rows('insert into auth.users values ($1), ($2)', [alice, bob]);
  await db.exec(await readFile('schema.sql', 'utf8'));
  await db.exec(await readFile('supabase/migrations/20261230000000_assistant.sql', 'utf8'));

  await db.exec('set role authenticated');
  await signIn(alice);
  const [{ id: course }] = await rows(addCourse, ['Mobile']);
  await rows(addImage, [alice + '/draft.png']);
  assert.deepEqual(await rows('update storage.objects set name = $1 returning name',
    [image]), [{ name: image }]);
  const [{ id: entry }] = await rows(`
    insert into entries(course_id, title, content, type, attachment_path)
    values ($1, 'State', 'Original', 'Lecture note', $2) returning id`, [course, image]);
  await rows("update courses set name = 'Flutter' where id = $1", [course]);
  await rows('update entries set is_bookmarked = true where id = $1', [entry]);
  await assert.rejects(rows("update entries set type = 'Important date' where id = $1",
    [entry]), { code: '23514' });
  await denied('update courses set user_id = $1', [bob]);
  await denied('update entries set attachment_path = $1', [bob + '/photo.png']);
  await denied(addImage, [bob + '/photo.png']);
  await denied(addImage, ['no-folder.png']);
  await denied('update storage.objects set name = $1', [bob + '/photo.png']);
  console.log('PASS  Owner CRUD, date validation and attachment folder checks');

  // now() is stable within this statement so a minute boundary cannot reset the test.
  const quota = await rows(`select public.take_assistant_request() as allowed
    from generate_series(1, 6)`);
  assert.deepEqual(quota.map(r => r.allowed), [true, true, true, true, true, false]);
  await denied('select * from assistant_usage');
  await denied('insert into assistant_usage values ($1, now(), 0)', [bob]);
  await denied('update assistant_usage set requests = 0');
  await denied('delete from assistant_usage');
  await signIn(bob);
  assert.deepEqual(await rows('select public.take_assistant_request() as allowed'), [{ allowed: true }]);
  console.log('PASS  Per-user five-request quota and protected counters');

  for (const table of ['courses', 'entries', 'storage.objects']) {
    assert.deepEqual(await rows(`select * from ${table}`), []);
    assert.deepEqual(await rows(`delete from ${table} returning *`), []);
  }
  assert.deepEqual(await rows("update entries set title = 'Changed' returning id"), []);
  assert.deepEqual(await rows(replaceSql, [entry, 'Original', 'Changed']), [{ saved: false }]);
  await denied(`insert into entries(course_id, title, content, type)
    values ($1, 'Other', 'Note', 'General note')`, [course]);
  const [{ id: other }] = await rows(addCourse, ['Math']);
  await rows(addImage, [bob + '/photo.png']);
  await rows(`insert into entries(course_id, title, content, type)
    values ($1, 'Other', 'Note', 'General note')`, [other]);
  await signIn(alice);
  assert.deepEqual(await rows('select name from courses'), [{ name: 'Flutter' }]);
  assert.deepEqual(await rows('select name from storage.objects'), [{ name: image }]);
  await denied('update entries set course_id = $1', [other]);
  console.log('PASS  Two users see and modify only their own courses, entries and images');

  assert.deepEqual(await rows(replaceSql, [entry, 'Original', 'Summary']), [{ saved: true }]);
  assert.deepEqual(await rows(replaceSql, [entry, 'Original', 'Stale']), [{ saved: false }]);
  assert.deepEqual(await rows('select title, content, is_bookmarked, attachment_path from entries'),
    [{ title: 'State', content: 'Summary', is_bookmarked: true, attachment_path: image }]);
  await db.exec('set role anon');
  await signIn('');
  await denied('select * from courses');
  await denied('select * from entries');
  await denied(replaceSql, [entry, 'Summary', 'Changed']);
  await denied('select public.take_assistant_request()');
  assert.deepEqual(await rows('select * from storage.objects'), []);
  console.log('PASS  Approved replacement, stale content rejection and signed-out access');

  await db.exec('set role authenticated');
  await signIn(alice);
  assert.deepEqual(await rows('delete from courses returning id'), [{ id: course }]);
  assert.deepEqual(await rows('delete from storage.objects returning name'), [{ name: image }]);
  await signIn(bob);
  assert.deepEqual(await rows('delete from entries returning course_id'), [{ course_id: other }]);
  // Inspect as owner since an orphaned entry would be hidden by course RLS.
  await db.exec('reset role');
  assert.deepEqual(await rows('select * from entries'), []);
  await rows('delete from auth.users where id = $1', [bob]);
  assert.deepEqual(await rows('select * from courses'), []);
  console.log('PASS  Explicit deletion and cascading removal of dependent rows');
} finally {
  await db.close();
}
