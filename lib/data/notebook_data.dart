import 'dart:typed_data';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/course.dart';
import '../models/notebook_entry.dart';
import 'notebook_assistant.dart';

String formatDate(DateTime date) => date.toIso8601String().split('T').first;

class NotebookData extends ChangeNotifier {
  final SupabaseClient? _client;
  final String? guestName;
  NotebookData(SupabaseClient client)
      : _client = client,
        guestName = null;
  NotebookData.guest(String name)
      : _client = null,
        guestName = name;
  bool get isGuest => guestName != null;
  SupabaseClient get db => _client!;
  NotebookAssistant get assistant => NotebookAssistant(db.functions);
  int _nextId = 1;
  final _guestImages = <String, Uint8List>{};
  Future<Uint8List> download(String path) async {
    if (isGuest) return _guestImages[path]!;
    return images.download(path);
  }

  final courses = <Course>[];
  final entries = <NotebookEntry>[];
  Course courseById(int id) => courses.firstWhere((c) => c.id == id);
  StorageFileApi get images => db.storage.from('notebook-images');

  Future<List<Map<String, dynamic>>> _rows(String table) async {
    final result = <Map<String, dynamic>>[];
    while (true) {
      final page = await db
          .from(table)
          .select()
          .order('id')
          .range(result.length, result.length + 499);
      result.addAll(page);
      if (page.length < 500) return result;
    }
  }

  Future<void> load() async {
    if (isGuest) return;
    final rows = await _rows('courses');
    final notes = await _rows('entries');
    courses
      ..clear()
      ..addAll(rows.map((r) => Course(
          id: r['id'],
          name: r['name'],
          code: r['code'],
          instructor: r['instructor'],
          description: r['description'],
          colorIndex: r['color'])));
    final ids = courses.map((c) => c.id).toSet();
    entries
      ..clear()
      ..addAll(notes.where((r) => ids.contains(r['course_id'])).map((r) =>
          NotebookEntry(
              id: r['id'],
              courseId: r['course_id'],
              title: r['title'],
              content: r['content'],
              type: r['type'],
              createdAt: DateTime.parse(r['created_at']).toLocal(),
              eventDate: r['event_date'] == null
                  ? null
                  : DateTime.parse(r['event_date']),
              isBookmarked: r['is_bookmarked'],
              attachmentPath: r['attachment_path'])));
    notifyListeners();
  }

  Future<void> saveCourse(Course? old, String name, String code,
      String instructor, String description, int color) async {
    final values = {
      'name': name,
      'code': code,
      'instructor': instructor,
      'description': description,
      'color': color
    };
    final table = _client?.from('courses');
    if (old == null) {
      final row = await table?.insert(values).select().single();
      courses.add(Course(
          id: row?['id'] ?? _nextId++,
          name: name,
          code: code,
          instructor: instructor,
          description: description,
          colorIndex: color));
    } else {
      await table?.update(values).eq('id', old.id).select().single();
      old
        ..name = name
        ..code = code
        ..instructor = instructor
        ..description = description
        ..colorIndex = color;
    }
    notifyListeners();
  }

  Future<void> saveEntry(
      {required NotebookEntry? old,
      required int courseId,
      required String title,
      required String content,
      required String type,
      required DateTime? eventDate,
      required bool bookmarked,
      required bool keepImage,
      Uint8List? bytes}) async {
    final previous = old?.attachmentPath;
    String? path = keepImage ? previous : null;
    if (bytes != null && isGuest) {
      path = 'guest-${_nextId++}';
      _guestImages[path] = bytes;
    } else if (bytes != null) {
      final ext = bytes.first == 0xff
          ? 'jpeg'
          : bytes.first == 0x89
              ? 'png'
              : 'webp';
      path =
          '${db.auth.currentUser!.id}/${DateTime.now().microsecondsSinceEpoch}.$ext';
      await images.uploadBinary(path, bytes,
          fileOptions: FileOptions(contentType: 'image/$ext'));
    }
    final values = {
      'course_id': courseId,
      'title': title,
      'content': content,
      'type': type,
      'event_date': eventDate == null ? null : formatDate(eventDate),
      'is_bookmarked': bookmarked,
      'attachment_path': path
    };
    final table = _client?.from('entries');
    Map<String, dynamic>? row;
    try {
      if (old == null) {
        row = await table?.insert(values).select().single();
      } else {
        await table?.update(values).eq('id', old.id).select().single();
      }
    } on PostgrestException catch (e) {
      // Only clean up on a definite database rejection. A network timeout
      // could have happened after the database committed the new path.
      if (bytes != null && path != null && e.code?.startsWith('23') == true) {
        await _cleanup([path]);
      }
      rethrow;
    }
    if (old == null) {
      entries.add(NotebookEntry(
          id: row?['id'] ?? _nextId++,
          courseId: courseId,
          title: title,
          content: content,
          type: type,
          eventDate: eventDate,
          createdAt: row == null
              ? DateTime.now()
              : DateTime.parse(row['created_at']).toLocal(),
          isBookmarked: bookmarked,
          attachmentPath: path));
    } else {
      old
        ..title = title
        ..content = content
        ..type = type
        ..eventDate = eventDate
        ..isBookmarked = bookmarked
        ..attachmentPath = path;
    }
    notifyListeners();
    if (previous != null && previous != path) await _cleanup([previous]);
  }

  Future<void> replaceContent(
      NotebookEntry entry, String original, String replacement) async {
    if (isGuest || replacement.trim().isEmpty) {
      throw const AssistantException('Cannot apply this suggestion.');
    }
    if (entry.content != original ||
        !entries.contains(entry) ||
        await db.rpc('replace_entry_content', params: {
              'p_entry_id': entry.id,
              'p_original': original,
              'p_replacement': replacement,
            }).timeout(const Duration(seconds: 20)) !=
            true) {
      throw const AssistantException(
          'The note changed or was deleted. Refresh your notebook and try again.');
    }
    entry.content = replacement;
    notifyListeners();
  }

  Future<void> toggle(NotebookEntry entry) async {
    final value = !entry.isBookmarked;
    await _client
        ?.from('entries')
        .update({'is_bookmarked': value})
        .eq('id', entry.id)
        .select()
        .single();
    entry.isBookmarked = value;
    notifyListeners();
  }

  Future<void> _cleanup(List<String> paths) async {
    if (paths.isEmpty) return;
    if (isGuest) {
      paths.forEach(_guestImages.remove);
      return;
    }
    // A failed storage cleanup must not cause a committed write to be retried.
    try {
      await images.remove(paths);
    } on Exception {
      return;
    }
  }

  Future<void> deleteCourse(int id) async {
    await _client?.from('courses').delete().eq('id', id).select().single();
    final paths = entries
        .where((e) => e.courseId == id)
        .map((e) => e.attachmentPath)
        .whereType<String>()
        .toList();
    entries.removeWhere((e) => e.courseId == id);
    courses.removeWhere((c) => c.id == id);
    notifyListeners();
    await _cleanup(paths);
  }

  Future<void> deleteEntry(int id) async {
    if (isGuest) {
      final path = entries.firstWhere((e) => e.id == id).attachmentPath;
      _guestImages.remove(path);
      entries.removeWhere((e) => e.id == id);
      notifyListeners();
      return;
    }
    final row =
        await db.from('entries').delete().eq('id', id).select().single();
    entries.removeWhere((e) => e.id == id);
    notifyListeners();
    if (row['attachment_path'] != null)
      await _cleanup([row['attachment_path']]);
  }
}
