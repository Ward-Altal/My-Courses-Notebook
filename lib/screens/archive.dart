import 'package:material_ui/material_ui.dart';

import '../data/notebook_assistant.dart';
import '../data/notebook_data.dart';
import '../models/notebook_entry.dart';
import '../widgets/notebook_widgets.dart';
import 'add_entry.dart';
import 'entry_assistant.dart';

class EntryDetailsScreen extends StatefulWidget {
  final NotebookData data;
  final NotebookEntry entry;
  const EntryDetailsScreen({
    super.key,
    required this.data,
    required this.entry,
  });

  @override
  State<EntryDetailsScreen> createState() => _EntryDetailsScreenState();
}

class _EntryDetailsScreenState extends State<EntryDetailsScreen> {
  Future<void> reviewNote(AssistantAction action) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => EntryAssistantScreen(
            data: widget.data, entry: widget.entry, action: action),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (saved == true) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Entry updated.')));
    }
  }

  Future<void> toggle(NotebookEntry entry) async {
    if (await runRequest(context, () => widget.data.toggle(entry)) && mounted)
      setState(() {});
  }

  Future<void> editEntry() async {
    await Navigator.push(
      context,
      MaterialPageRoute<bool>(
        builder: (context) => EntryFormScreen(
          data: widget.data,
          course: widget.data.courseById(widget.entry.courseId),
          entry: widget.entry,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> deleteEntry() async {
    final confirmed = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (context) => DeleteScreen(
          title: 'Delete entry',
          message: 'Delete "${widget.entry.title}"?',
        ),
      ),
    );
    if (!mounted) return;
    if (confirmed == true) {
      if (!await runRequest(
              context, () => widget.data.deleteEntry(widget.entry.id)) ||
          !mounted) return;
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final course = widget.data.courseById(entry.courseId);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Entry Details'),
        actions: [
          IconButton(
            tooltip: 'Edit entry',
            onPressed: editEntry,
            icon: const Icon(Icons.edit),
          ),
          IconButton(
            tooltip: 'Delete entry',
            onPressed: deleteEntry,
            icon: const Icon(Icons.delete),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            course.name,
            style: TextStyle(
              color: accent(context, courseColors[course.colorIndex]),
              fontSize: 17,
            ),
          ),
          Container(
            margin: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              entry.title,
              style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
            ),
          ),
          Text(entry.type),
          Text('Created: ${formatDate(entry.createdAt)}'),
          if (entry.eventDate != null)
            Text(
              'Event date: ${formatDate(entry.eventDate!)}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          Row(
            children: [
              IconButton(
                tooltip: entry.isBookmarked ? 'Remove bookmark' : 'Bookmark',
                icon: Icon(
                  entry.isBookmarked ? Icons.bookmark : Icons.bookmark_border,
                  color: courseColors[course.colorIndex],
                ),
                onPressed: () => toggle(entry),
              ),
              Text(entry.isBookmarked ? 'Bookmarked' : 'Add to bookmarks'),
            ],
          ),
          if (!widget.data.isGuest) ...[
            const Divider(),
            Text('AI Assistant',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            const Text(
              'Groq will receive this entry’s title and text. '
              'Avoid sharing private details.',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => reviewNote(AssistantAction.summarize),
                  icon: const Icon(Icons.short_text),
                  label: const Text('Summarize'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => reviewNote(AssistantAction.organize),
                  icon: const Icon(Icons.format_list_bulleted),
                  label: const Text('Organize'),
                ),
              ],
            ),
            const Divider(),
          ],
          Container(
            margin: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              entry.content,
              style: const TextStyle(fontSize: 17, height: 1.5),
            ),
          ),
          if (entry.attachmentPath != null)
            Attachment(widget.data, entry.attachmentPath!),
        ],
      ),
    );
  }
}
