import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_courses_notebook/appearance.dart';
import 'package:my_courses_notebook/data/notebook_assistant.dart';
import 'package:my_courses_notebook/data/notebook_data.dart';
import 'package:my_courses_notebook/screens/assistant.dart';
import 'package:my_courses_notebook/screens/courses.dart';
import 'package:my_courses_notebook/screens/entries.dart';

class _Questions extends Fake implements NotebookAssistant {
  final calls = <(String, int?)>[];
  Future<AssistantResult> reply = Future.value(
    const AssistantResult('The Flutter project is due on 2027-01-07.', [3]),
  );

  @override
  Future<AssistantResult> ask(String question, {int? courseId}) {
    calls.add((question, courseId));
    return reply;
  }
}

class _Data extends NotebookData {
  _Data() : super.guest('Demo');

  @override
  bool get isGuest => false;

  @override
  final _Questions assistant = _Questions();

  @override
  Future<void> load() async {}

  @override
  Future<void> deleteEntry(int id) async {
    entries.removeWhere((entry) => entry.id == id);
    notifyListeners();
  }
}

Future<_Data> sample() async {
  final data = _Data();
  await data.saveCourse(null, 'Flutter', 'MOB201', 'Tutor', '', 0);
  await data.saveCourse(
    null,
    'Object Oriented Programming',
    'OOP101',
    'Tutor',
    '',
    1,
  );
  await data.saveEntry(
    old: null,
    courseId: 1,
    title: 'Project submission',
    content: 'Submit the app and demo.',
    type: 'Important date',
    eventDate: DateTime(2027, 1, 7),
    bookmarked: true,
    keepImage: false,
  );
  await data.saveEntry(
    old: null,
    courseId: 2,
    title: 'Inheritance',
    content: 'Use extends.',
    type: 'Lecture note',
    eventDate: null,
    bookmarked: false,
    keepImage: false,
  );
  return data;
}

Future<void> tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('unavailable AI shows clearly labeled matches and event dates', (
    tester,
  ) async {
    final data = await sample();
    data.assistant.reply = Future.value(
      const AssistantResult('AI replies are unavailable.', [
        3,
      ], matchesOnly: true),
    );
    await tester.pumpWidget(MaterialApp(home: AssistantScreen(data: data)));
    await tester.enterText(find.byType(TextField), 'When is the project due?');
    await tap(tester, 'Ask');
    expect(find.text('Matching entries'), findsOneWidget);
    expect(find.textContaining('2027-01-07'), findsOneWidget);
    expect(find.text('Sources'), findsNothing);
  });

  testWidgets(
    'ask across courses, open a cited entry and invalidate a deleted source',
    (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final data = await sample();
      await tester.pumpWidget(
        MaterialApp(
          theme: notebookTheme(Brightness.light),
          home: CoursesScreen(guest: data),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, 'AI Assistant');
      await tester.enterText(
        find.byType(TextField),
        'When is the Flutter project due?',
      );
      await tap(tester, 'Ask');
      expect(data.assistant.calls, [
        ('When is the Flutter project due?', null),
      ]);
      expect(
        find.text('The Flutter project is due on 2027-01-07.'),
        findsOneWidget,
      );
      await tap(tester, 'Project submission');
      expect(find.text('Submit the app and demo.'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete entry'));
      await tester.pumpAndSettle();
      await tap(tester, 'Delete');
      expect(find.textContaining('A source changed'), findsOneWidget);
      expect(find.text('Sources'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('2 courses   •   1 entry'), findsOneWidget);
    },
  );

  testWidgets(
    'course scope excludes other citations and switching resets the answer',
    (tester) async {
      final data = await sample();
      await tester.pumpWidget(
        MaterialApp(
          home: EntriesScreen(data: data, course: data.courses.last),
        ),
      );
      await tester.tap(find.byTooltip('Ask about this course'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'When is the project due?',
      );
      await tap(tester, 'Ask');
      expect(data.assistant.calls.single.$2, 2);
      expect(find.textContaining('A source is unavailable'), findsOneWidget);
      expect(find.text('Project submission'), findsNothing);
      await tap(tester, 'OOP101 · Object Oriented Programming');
      await tap(tester, 'All courses');
      expect(find.textContaining('A source is unavailable'), findsNothing);
      data.assistant.reply = Future.value(
        const AssistantResult('Not enough information.', []),
      );
      await tap(tester, 'Ask');
      expect(data.assistant.calls.last.$2, isNull);
      expect(find.text('Not enough information.'), findsOneWidget);
      expect(find.text('Sources'), findsNothing);
    },
  );

  testWidgets(
    'empty question rejected and user can retry after a failed request',
    (tester) async {
      final data = await sample();
      await tester.pumpWidget(MaterialApp(home: AssistantScreen(data: data)));
      await tap(tester, 'Ask');
      expect(data.assistant.calls, isEmpty);
      final pending = Completer<AssistantResult>();
      data.assistant.reply = pending.future;
      await tester.enterText(find.byType(TextField), 'Any announcements?');
      await tester.pump();
      await tester.tap(find.text('Ask'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      pending.completeError(const AssistantException('Please wait a minute.'));
      await tester.pumpAndSettle();
      expect(find.text('Please wait a minute.'), findsOneWidget);
      data.assistant.reply = Future.value(
        const AssistantResult('No announcements.', []),
      );
      await tap(tester, 'Try again');
      expect(find.text('No announcements.'), findsOneWidget);
      expect(data.assistant.calls, hasLength(2));
    },
  );

  testWidgets('guest notebook stays local and empty selections cannot submit', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: AssistantScreen(data: NotebookData.guest('Sam'))),
    );
    expect(find.textContaining('Sign in'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(MaterialApp(home: AssistantScreen(data: _Data())));
    expect(find.textContaining('No entries'), findsOneWidget);
    expect(find.text('Ask'), findsNothing);
  });
}
