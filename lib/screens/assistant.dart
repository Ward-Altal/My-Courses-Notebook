import 'package:material_ui/material_ui.dart';

import '../data/notebook_assistant.dart';
import '../data/notebook_data.dart';
import '../models/notebook_entry.dart';
import '../widgets/notebook_widgets.dart';
import 'archive.dart';

Future<void> openAssistant(
  BuildContext context,
  NotebookData data, {
  int? courseId,
}) {
  return Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => AssistantScreen(data: data, courseId: courseId),
    ),
  );
}

class AssistantScreen extends StatefulWidget {
  final NotebookData data;
  final int? courseId;
  const AssistantScreen({super.key, required this.data, this.courseId});

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final question = TextEditingController();
  late int? courseId = widget.courseId;
  bool busy = false;
  String? problem;
  AssistantResult? answer;

  @override
  void dispose() {
    question.dispose();
    super.dispose();
  }

  void clearAnswer() {
    answer = null;
    problem = null;
  }

  NotebookEntry? source(int id) {
    for (final entry in widget.data.entries) {
      if (entry.id == id && (courseId == null || courseId == entry.courseId)) {
        return entry;
      }
    }
    return null;
  }

  Future<void> ask() async {
    if (busy) return;
    final text = question.text.trim();
    if (text.isEmpty || text.length > 500) {
      setState(() => problem = 'Enter a question of up to 500 characters.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      clearAnswer();
    });
    try {
      final result = await widget.data.assistant.ask(text, courseId: courseId);
      if (!mounted) return;
      if (result.sourceIds.any((id) => source(id) == null)) {
        throw const AssistantException(
          'A source is unavailable. Refresh My Courses and ask again.',
        );
      }
      answer = result;
    } catch (error) {
      problem = error is AssistantException
          ? error.message
          : 'Could not reach the assistant. Check your connection and retry.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openSource(NotebookEntry entry) async {
    final before = (entry.title, entry.content, entry.eventDate, entry.type);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => EntryDetailsScreen(data: widget.data, entry: entry),
      ),
    );
    if (!mounted) return;
    if (source(entry.id) == null ||
        before != (entry.title, entry.content, entry.eventDate, entry.type)) {
      setState(() {
        answer = null;
        problem = 'A source changed. Ask again for an updated answer.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final theme = Theme.of(context);
    final hasNotes = data.entries.any(
      (entry) => courseId == null || entry.courseId == courseId,
    );
    final result = answer;
    return Scaffold(
      appBar: AppBar(title: const Text('AI Assistant')),
      body: SafeArea(
        child: data.isGuest
            ? const EmptyMessage(
                message: 'Sign in to ask about your saved notebooks. Guest notes stay on this device.',
              )
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      Text(
                        'Ask your notebook',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Groq receives your question and relevant note excerpts. '
                        'Images stay private. Avoid questions about sensitive information.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 20),
                      DropdownButtonFormField<int>(
                        initialValue: courseId ?? 0,
                        decoration: const InputDecoration(
                          labelText: 'Search in',
                          prefixIcon: Icon(Icons.menu_book_outlined),
                        ),
                        isExpanded: true,
                        items: [
                          const DropdownMenuItem(
                            value: 0,
                            child: Text('All courses'),
                          ),
                          for (final course in data.courses)
                            DropdownMenuItem(
                              value: course.id,
                              child: Text(
                                '${course.code} · ${course.name}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: busy
                            ? null
                            : (value) => setState(() {
                                courseId = value == 0 ? null : value;
                                clearAnswer();
                              }),
                      ),
                      const SizedBox(height: 16),
                      if (!hasNotes)
                        const EmptyMessage(
                          message: 'No entries in this selection. Add a note or choose another course.',
                        )
                      else ...[
                        TextField(
                          controller: question,
                          enabled: !busy,
                          minLines: 2,
                          maxLines: 4,
                          maxLength: 500,
                          decoration: const InputDecoration(
                            labelText: 'Question',
                            alignLabelWithHint: true,
                            hintText: 'What did we cover in the last lecture?',
                          ),
                          onChanged: (_) {
                            if (problem != null || answer != null)
                              setState(clearAnswer);
                          },
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => ask(),
                        ),
                        if (problem != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              problem!,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                        FilledButton.icon(
                          onPressed: busy ? null : ask,
                          icon: const Icon(
                            Icons.auto_awesome_outlined,
                            size: 20,
                          ),
                          label: Text(
                            busy
                                ? 'Checking notes…'
                                : problem == null
                                ? 'Ask'
                                : 'Try again',
                          ),
                        ),
                        const SizedBox(height: 20),
                        if (busy)
                          const LinearProgressIndicator()
                        else if (result != null) ...[
                          Card(
                            margin: EdgeInsets.zero,
                            child: Padding(
                              padding: const EdgeInsets.all(18),
                              child: SelectableText(
                                result.text,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ),
                          if (result.sourceIds.isNotEmpty) ...[
                            const SizedBox(height: 18),
                            Text(
                              result.matchesOnly
                                  ? 'Matching entries'
                                  : 'Sources',
                              style: theme.textTheme.titleMedium,
                            ),
                            for (final id in result.sourceIds)
                              if (source(id) case final entry?)
                                sourceTile(entry, result.matchesOnly),
                          ],
                        ] else if (problem == null) ...[
                          Text(
                            'Try a question',
                            style: theme.textTheme.titleMedium,
                          ),
                          for (final example in const [
                            'What important dates do I have next week?',
                            'What did we cover in the last lecture?',
                            'Did the instructor announce a schedule change?',
                          ])
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(example),
                              trailing: const Icon(Icons.north_west, size: 18),
                              onTap: () => question.text = example,
                            ),
                          const Divider(),
                          const Text(
                            'To summarize or organize a note, open its entry details.',
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget sourceTile(NotebookEntry entry, bool matchesOnly) {
    final course = widget.data.courseById(entry.courseId);
    final date = entry.eventDate;
    final details = [
      course.code,
      entry.type,
      if (matchesOnly && date != null) formatDate(date),
    ].join(' · ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: NotebookIcon(
        courseColors[course.colorIndex],
        Icons.description_outlined,
      ),
      title: Text(entry.title),
      subtitle: Text(
        matchesOnly ? '$details\n${entry.content}' : details,
        maxLines: matchesOnly ? 4 : 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => openSource(entry),
    );
  }
}
