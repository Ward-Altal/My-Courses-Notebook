import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_courses_notebook/data/notebook_data.dart';
import 'package:my_courses_notebook/screens/add_courses.dart';
import 'package:my_courses_notebook/screens/add_entry.dart';

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> openForm(WidgetTester tester, Widget form) async {
  await tester.pumpWidget(MaterialApp(
      home: Builder(
          builder: (context) => Scaffold(
              body: TextButton(
                  onPressed: () => Navigator.push(
                      context, MaterialPageRoute<bool>(builder: (_) => form)),
                  child: const Text('Open form'))))));
  await tapVisible(tester, find.text('Open form'));
  expect(find.byType(DrawerButton), findsNothing);
}

void main() {
  testWidgets('course validates required fields and saves the selected color',
      (tester) async {
    final data = NotebookData.guest('Sam');
    await openForm(tester, CourseFormScreen(data: data));
    await tapVisible(tester, find.text('Save course'));
    expect(find.text('This field is required'), findsNWidgets(3));
    expect(data.courses, isEmpty);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '  Mobile Development  ');
    await tester.enterText(fields.at(1), ' CS302 ');
    await tester.enterText(fields.at(2), ' Teacher ');
    await tapVisible(tester, find.byTooltip('Teal'));
    await tapVisible(tester, find.text('Save course'));
    final course = data.courses.single;
    expect(course.name, 'Mobile Development');
    expect(course.code, 'CS302');
    expect(course.instructor, 'Teacher');
    expect(course.colorIndex, 1);
    expect(course.description, isEmpty);
  });

  testWidgets('Important date requires a selected date before it can be saved',
      (tester) async {
    final data = NotebookData.guest('Sam');
    await data.saveCourse(null, 'Math', '101', 'Teacher', '', 0);
    await openForm(
        tester, EntryFormScreen(data: data, course: data.courses.single));
    await tester.enterText(find.byType(TextField).first, 'Project due');
    await tester.enterText(find.byType(TextField).last, 'Bring poster');
    await tapVisible(tester, find.text('Important date'));
    await tapVisible(tester, find.text('Save entry'));
    expect(find.text('Choose a date for this entry.'), findsOneWidget);
    expect(data.entries, isEmpty);

    await tapVisible(tester, find.byIcon(Icons.calendar_month_outlined));
    final picked = tester
        .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
        .initialDate;
    await tapVisible(tester, find.text('OK'));
    await tapVisible(tester, find.text('Save entry'));
    expect(data.entries.single.type, 'Important date');
    expect(data.entries.single.eventDate, picked);
  });

  testWidgets(
      'clearing an optional date keeps edits, bookmark and creation time',
      (tester) async {
    final data = NotebookData.guest('Sam');
    await data.saveCourse(null, 'Math', '101', 'Teacher', '', 0);
    final course = data.courses.single;
    await data.saveEntry(
        old: null,
        courseId: course.id,
        title: 'Lesson',
        content: 'Notes',
        type: 'Lecture note',
        eventDate: DateTime(2026, 12, 20),
        bookmarked: true,
        keepImage: false);
    final entry = data.entries.single;
    final createdAt = entry.createdAt;
    await openForm(
        tester, EntryFormScreen(data: data, course: course, entry: entry));
    await tester.enterText(find.byType(TextField).last, 'Edited notes');
    await tapVisible(tester, find.byTooltip('Clear event date'));
    await tapVisible(tester, find.text('Save entry'));
    expect(data.entries.single, same(entry));
    expect(entry.eventDate, isNull);
    expect(entry.content, 'Edited notes');
    expect(entry.isBookmarked, isTrue);
    expect(entry.createdAt, createdAt);
  });
}
