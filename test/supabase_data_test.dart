import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_courses_notebook/data/notebook_assistant.dart';
import 'package:my_courses_notebook/data/notebook_data.dart';
import 'package:my_courses_notebook/models/notebook_entry.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const userId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const bucket = '/storage/v1/object/notebook-images';
const course = {
  'id': 7,
  'name': 'Mobile',
  'code': 'CS302',
  'instructor': 'Tutor',
  'description': '',
  'color': 2,
};
const note = {
  'id': 9,
  'course_id': 7,
  'title': 'Layout',
  'content': 'Original',
  'type': 'Lecture note',
  'created_at': '2026-12-01T09:00:00Z',
  'event_date': '2026-12-04',
  'is_bookmarked': false,
};
final png = MockClient.pngResponse().bodyBytes;

http.Response json(Object value, [int status = 200]) =>
    http.Response(jsonEncode(value), status,
        headers: {'content-type': 'application/json'});

// Exercise the real Supabase auth, PostgREST and Storage clients offline.
Future<NotebookData> offlineData(
    http.Response Function(http.Request) reply) async {
  final client = SupabaseClient(
      'https://notebook.invalid', 'sb_publishable_test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
    expect(request.headers['authorization'], 'Bearer sample-session');
    final response = reply(request);
    return http.Response.bytes(response.bodyBytes, response.statusCode,
        request: request, headers: response.headers);
  }));
  addTearDown(client.dispose);
  await client.auth.recoverSession(jsonEncode({
    'access_token': 'sample-session',
    'token_type': 'bearer',
    'user': {'id': userId},
  }));
  return NotebookData(client);
}

Future<void> saveNote(NotebookData data,
        {NotebookEntry? old, Uint8List? bytes}) =>
    data.saveEntry(
        old: old,
        courseId: 7,
        title: 'Layout',
        content: 'Original',
        type: 'Lecture note',
        eventDate: DateTime(2026, 12, 4),
        bookmarked: false,
        keepImage: false,
        bytes: bytes);

void main() {
  test('assistant sends authenticated scope or entry ID and checks sources',
      () async {
    final calls = <Map<String, dynamic>>[];
    final data = await offlineData((request) {
      expect(request.url.path, '/functions/v1/notebook-assistant');
      calls.add(jsonDecode(request.body));
      return json({
        'text': 'Use setState.',
        'sourceIds': [9, 9]
      });
    });
    final result =
        await data.assistant.ask('  What did we cover? ', courseId: 7);
    expect(result.sourceIds, [9]);
    expect(calls.first, {
      'question': 'What did we cover?',
      'today': formatDate(DateTime.now()),
      'action': 'ask',
      'courseId': 7,
    });
    await data.assistant.transform(AssistantAction.summarize, 9);
    expect(calls.last, {'action': 'summarize', 'entryId': 9});
    await expectLater(data.assistant.transform(AssistantAction.organize, 8),
        throwsA(isA<AssistantException>()));
  });

  test('assistant surfaces setup and quota errors and rejects malformed data',
      () async {
    final replies = [
      json({'error': 'not_configured'}, 503),
      json({'error': 'rate_limit'}, 429),
      json({
        'text': 'Unverified',
        'sourceIds': ['9']
      }),
    ];
    final data = await offlineData((request) => replies.removeAt(0));
    for (final message in ['needs setup', 'Wait a minute', 'Invalid']) {
      await expectLater(
          data.assistant.ask('What did we cover?'),
          throwsA(isA<AssistantException>()
              .having((e) => e.message, 'message', contains(message))));
    }
  });

  test(
      'load paginates, parses dates and ignores entries without a visible course',
      () async {
    final offsets = <int>[];
    final data = await offlineData((request) {
      expect(request.method, 'GET');
      if (request.url.path == '/rest/v1/courses') return json([course]);
      expect(request.url.path, '/rest/v1/entries');
      final query = request.url.queryParameters;
      expect(query['limit'], '500');
      final offset = int.parse(query['offset']!);
      offsets.add(offset);
      if (offset == 500) {
        return json([
          {...note, 'id': 501},
          {...note, 'id': 502, 'course_id': 99}
        ]);
      }
      expect(offsets, [0]);
      return json(List.generate(500, (i) => {...note, 'id': i + 1}));
    });
    await data.load();
    expect(offsets, [0, 500]);
    expect(data.courses.single.name, 'Mobile');
    expect(data.entries, hasLength(501));
    expect(data.entries.last.id, 501);
    expect(data.entries.last.eventDate, DateTime(2026, 12, 4));
    expect(data.entries.last.createdAt.toUtc(), DateTime.utc(2026, 12, 1, 9));
  });

  test('course and entry writes use server IDs and persist bookmark changes',
      () async {
    final requests = <http.Request>[];
    final data = await offlineData((request) {
      requests.add(request);
      return json(request.url.path.endsWith('courses') ? course : note);
    });
    await data.saveCourse(null, 'Mobile', 'CS302', 'Tutor', '', 2);
    final created = data.courses.single;
    expect(created.id, 7);
    await data.saveCourse(created, 'Flutter', 'CS302', 'Tutor', '', 2);
    expect(created.name, 'Flutter');
    await saveNote(data);
    final entry = data.entries.single;
    expect(entry.id, 9);
    await data.toggle(entry);
    expect(entry.isBookmarked, isTrue);
    await data.deleteEntry(entry.id);
    await data.deleteCourse(created.id);
    expect(data.entries, isEmpty);
    expect(data.courses, isEmpty);
    expect(
        requests.map((r) =>
            '${r.method} ${r.url.pathSegments.last} ${r.url.queryParameters['id'] ?? "-"}'),
        [
          'POST courses -',
          'PATCH courses eq.7',
          'POST entries -',
          'PATCH entries eq.9',
          'DELETE entries eq.9',
          'DELETE courses eq.7',
        ]);
    expect(jsonDecode(requests[2].body)['event_date'], '2026-12-04');
    expect(jsonDecode(requests[3].body), {'is_bookmarked': true});
  });

  test('private upload, download, replacement and removal use the owner folder',
      () async {
    final uploaded = <String>[];
    final deleted = <String>[];
    final paths = <String?>[];
    final data = await offlineData((request) {
      final path = request.url.path;
      if (path == '/rest/v1/entries') {
        paths.add(jsonDecode(request.body)['attachment_path']);
        return json(note);
      }
      if (request.method == 'DELETE') {
        expect(path, bucket);
        deleted.addAll(
            (jsonDecode(request.body)['prefixes'] as List).cast<String>());
        return json([]);
      }
      expect(path, startsWith('$bucket/$userId/'));
      if (request.method == 'GET') {
        expect(path, '$bucket/${uploaded.single}');
        return http.Response.bytes(png, 200);
      }
      expect(request.method, 'POST');
      uploaded.add(path.substring(bucket.length + 1));
      return json({'Key': 'notebook-images/${uploaded.last}'});
    });
    await saveNote(data, bytes: png);
    final entry = data.entries.single;
    expect(entry.attachmentPath, endsWith('.png'));
    expect(await data.download(entry.attachmentPath!), png);
    await saveNote(data,
        old: entry, bytes: Uint8List.fromList([0xff, 0xd8, 0xff]));
    expect(entry.attachmentPath, endsWith('.jpeg'));
    expect(deleted, [uploaded.first]);
    await saveNote(data, old: entry);
    expect(entry.attachmentPath, isNull);
    expect(paths, [...uploaded, null]);
    expect(deleted, uploaded);
  });

  test('constraint failure cleans up only the newly uploaded image', () async {
    late String uploaded;
    final deleted = <String>[];
    final data = await offlineData((request) {
      if (request.url.path == '/rest/v1/entries') {
        return json({'code': '23503', 'message': 'Course was removed'}, 409);
      }
      if (request.method == 'DELETE') {
        deleted.addAll(
            (jsonDecode(request.body)['prefixes'] as List).cast<String>());
        return json([]);
      }
      uploaded = request.url.path.substring(bucket.length + 1);
      return json({'Key': 'notebook-images/$uploaded'});
    });
    await expectLater(
        saveNote(data, bytes: png), throwsA(isA<PostgrestException>()));
    expect(data.entries, isEmpty);
    expect(deleted, [uploaded]);
  });

  test('approved content changes only after a successful compare-and-set RPC',
      () async {
    final calls = <Map<String, dynamic>>[];
    final data = await offlineData((request) {
      if (request.url.path == '/rest/v1/entries') return json(note);
      expect(request.url.path, '/rest/v1/rpc/replace_entry_content');
      calls.add(jsonDecode(request.body));
      return json(calls.length == 1);
    });
    await saveNote(data);
    final entry = data.entries.single;
    await data.replaceContent(entry, 'Original', 'Summary');
    expect(entry.content, 'Summary');
    expect(calls.single, {
      'p_entry_id': 9,
      'p_original': 'Original',
      'p_replacement': 'Summary',
    });
    for (final original in ['Original', 'Summary']) {
      await expectLater(data.replaceContent(entry, original, 'Stale edit'),
          throwsA(isA<AssistantException>()));
      expect(entry.content, 'Summary');
    }
    expect(calls, hasLength(2));
    expect(calls.last['p_original'], 'Summary');
  });
}
