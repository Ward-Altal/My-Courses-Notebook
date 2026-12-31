import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_courses_notebook/appearance.dart';
import 'package:my_courses_notebook/data/notebook_assistant.dart';
import 'package:my_courses_notebook/data/notebook_data.dart';
import 'package:my_courses_notebook/models/notebook_entry.dart';
import 'package:my_courses_notebook/screens/archive.dart';

const original = 'Dart supports single inheritance. Use extends.';
const summary = 'Use extends for single inheritance in Dart.';
const organized = 'Inheritance in Dart\n1. Single inheritance\n2. Use extends';

class _Assistant extends Fake implements NotebookAssistant {
  final requests = <(AssistantAction, int)>[];
  Completer<AssistantResult>? pending;

  @override
  Future<AssistantResult> transform(AssistantAction action, int entryId) async {
    requests.add((action, entryId));
    if (pending != null) return pending!.future;
    return AssistantResult(
      action == AssistantAction.summarize ? summary : organized,
      [entryId],
    );
  }
}

class _Notebook extends NotebookData {
  _Notebook() : super.guest('Student');

  @override
  final _Assistant assistant = _Assistant();
  @override
  bool get isGuest => false;
  final saves = <(int, String, String)>[];

  @override
  Future<void> replaceContent(
      NotebookEntry entry, String before, String after) async {
    saves.add((entry.id, before, after));
    if (entry.content != before) {
      throw const AssistantException('The note changed. Reopen it.');
    }
    entry.content = after;
  }
}

Future<void> openEntry(WidgetTester tester, NotebookData data) async {
  await data.saveCourse(null, 'Mobile development', 'CS201', 'Teacher', '', 0);
  await data.saveEntry(
      old: null,
      courseId: data.courses.single.id,
      title: 'Dart basics',
      content: original,
      type: 'Lecture note',
      eventDate: DateTime(2026, 12, 5),
      bookmarked: true,
      keepImage: false);
  await tester.pumpWidget(MaterialApp(
      theme: notebookTheme(Brightness.light),
      home: EntryDetailsScreen(data: data, entry: data.entries.single)));
}

Future<void> tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('guest notes have no AI actions', (tester) async {
    await openEntry(tester, NotebookData.guest('Student'));
    expect(find.text(original), findsOneWidget);
    expect(find.text('Summarize'), findsNothing);
    expect(find.text('Organize'), findsNothing);
  });

  testWidgets('summary is a preview and dismissal leaves the note intact',
      (tester) async {
    final data = _Notebook();
    await openEntry(tester, data);
    expect(find.textContaining('Groq'), findsOneWidget);
    expect(data.assistant.requests, isEmpty);
    await tap(tester, 'Summarize');
    expect(data.assistant.requests,
        [(AssistantAction.summarize, data.entries.single.id)]);
    expect(find.text(summary), findsOneWidget);
    expect(find.text(original), findsOneWidget);
    await tap(tester, 'Replace original');
    await tap(tester, 'Cancel');
    await tap(tester, 'Keep original');
    expect(find.text('Entry Details'), findsOneWidget);
    expect(find.text(original), findsOneWidget);
    expect(data.saves, isEmpty);
  });

  testWidgets('organized text is saved only after confirmation',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = _Notebook();
    await openEntry(tester, data);
    final entry = data.entries.single;
    await tap(tester, 'Organize');
    expect(data.assistant.requests, [(AssistantAction.organize, entry.id)]);
    expect(find.text(organized), findsOneWidget);
    await tap(tester, 'Replace original');
    expect(data.saves, isEmpty);
    await tap(tester, 'Replace');
    expect(data.saves, [(entry.id, original, organized)]);
    expect(find.text(organized), findsOneWidget);
    expect(find.text('Entry updated.'), findsOneWidget);
  });

  testWidgets('a changed note cannot be overwritten with an old suggestion',
      (tester) async {
    final data = _Notebook();
    await openEntry(tester, data);
    await tap(tester, 'Summarize');
    final entry = data.entries.single..content = 'Newer content';
    await tap(tester, 'Replace original');
    await tap(tester, 'Replace');
    expect(find.text('The note changed. Reopen it.'), findsOneWidget);
    expect(find.text(summary), findsOneWidget);
    expect(entry.content, 'Newer content');
    await tap(tester, 'Keep original');
    expect(find.text('Newer content'), findsOneWidget);
  });

  testWidgets('rate limits show retry without saving or losing the original',
      (tester) async {
    final data = _Notebook();
    final pending = Completer<AssistantResult>();
    data.assistant.pending = pending;
    await openEntry(tester, data);
    await tester.tap(find.text('Summarize'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Replace original'), findsNothing);
    pending.completeError(const AssistantException('Rate limit reached.'));
    await tester.pumpAndSettle();
    expect(find.text('Rate limit reached.'), findsOneWidget);
    expect(find.text(original), findsOneWidget);
    expect(find.text('Replace original'), findsNothing);
    data.assistant.pending = null;
    await tap(tester, 'Retry');
    expect(find.text(summary), findsOneWidget);
    expect(data.assistant.requests.length, 2);
    expect(data.saves, isEmpty);
  });
}
