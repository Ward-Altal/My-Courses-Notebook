import 'package:material_ui/material_ui.dart';

import '../data/notebook_assistant.dart';
import '../data/notebook_data.dart';
import '../models/notebook_entry.dart';

class EntryAssistantScreen extends StatefulWidget {
  final NotebookData data;
  final NotebookEntry entry;
  final AssistantAction action;

  const EntryAssistantScreen({
    super.key,
    required this.data,
    required this.entry,
    required this.action,
  }) : assert(action != AssistantAction.ask);

  @override
  State<EntryAssistantScreen> createState() => _EntryAssistantScreenState();
}

class _EntryAssistantScreenState extends State<EntryAssistantScreen> {
  late final String original;
  late Future<AssistantResult> preview;
  bool saving = false;
  String? saveError;

  @override
  void initState() {
    super.initState();
    original = widget.entry.content;
    preview = generate();
  }

  Future<AssistantResult> generate() =>
      widget.data.assistant.transform(widget.action, widget.entry.id);

  Future<void> replace(String text) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace original text?'),
        content: const Text(
          'This saves the AI suggestion over your original text. '
          'All other entry details stay the same.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    setState(() {
      saving = true;
      saveError = null;
    });
    try {
      await widget.data.replaceContent(widget.entry, original, text);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        saving = false;
        saveError = error is AssistantException
            ? error.message
            : 'Could not save the suggestion. Check your connection and retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = widget.action == AssistantAction.summarize;
    return PopScope<bool>(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !saving,
          title: Text(summary ? 'Review summary' : 'Review organized note'),
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(widget.entry.title, style: theme.textTheme.titleLarge),
                  const SizedBox(height: 12),
                  FutureBuilder<AssistantResult>(
                    future: preview,
                    builder: buildPreview,
                  ),
                  const SizedBox(height: 16),
                  const Divider(),
                  Text('Original text', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  SelectableText(original, style: theme.textTheme.bodyLarge),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget buildPreview(
      BuildContext context, AsyncSnapshot<AssistantResult> snapshot) {
    final theme = Theme.of(context);
    if (snapshot.connectionState != ConnectionState.done) {
      return Column(
        children: [
          const LinearProgressIndicator(),
          const SizedBox(height: 12),
          Text(widget.action == AssistantAction.summarize
              ? 'Summarizing…'
              : 'Organizing…'),
        ],
      );
    }
    final error = snapshot.error;
    if (error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            error is AssistantException
                ? error.message
                : 'Could not generate a suggestion. Try again.',
            style: TextStyle(color: theme.colorScheme.error),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
            onPressed: () => setState(() {
              preview = generate();
            }),
          ),
        ],
      );
    }
    final text = snapshot.requireData.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('AI suggestion', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        SelectableText(text, style: theme.textTheme.bodyLarge),
        const SizedBox(height: 16),
        if (saveError != null)
          Text(saveError!, style: TextStyle(color: theme.colorScheme.error)),
        if (saving)
          const LinearProgressIndicator(semanticsLabel: 'Saving suggestion')
        else
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Keep original'),
              ),
              FilledButton(
                onPressed: () => replace(text),
                child: const Text('Replace original'),
              ),
            ],
          ),
      ],
    );
  }
}
