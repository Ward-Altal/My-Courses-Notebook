import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/notebook_data.dart';
import '../models/course.dart';
import '../models/notebook_entry.dart';
import '../widgets/notebook_widgets.dart';

class EntryFormScreen extends StatefulWidget {
  final NotebookData data;
  final Course course;
  final NotebookEntry? entry;
  const EntryFormScreen({
    super.key,
    required this.data,
    required this.course,
    this.entry,
  });

  @override
  State<EntryFormScreen> createState() => _EntryFormScreenState();
}

class _EntryFormScreenState extends State<EntryFormScreen> {
  final form = GlobalKey<FormState>();
  final title = TextEditingController();
  final content = TextEditingController();
  final eventDate = GlobalKey<FormFieldState<DateTime>>();
  String type = entryTypes[0];
  bool isBookmarked = false;
  bool hasImage = false;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    if (entry != null) {
      title.text = entry.title;
      content.text = entry.content;
      type = entry.type;
      isBookmarked = entry.isBookmarked;
      hasImage = entry.attachmentPath != null;
    }
  }

  @override
  void dispose() {
    title.dispose();
    content.dispose();
    super.dispose();
  }

  Future<void> chooseDate() async {
    final initial =
        eventDate.currentState!.value ?? DateUtils.dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(initial.year < 1900 ? initial.year : 1900),
      lastDate: DateTime(initial.year > 2100 ? initial.year : 2100, 12, 31),
      helpText: 'Choose event date',
    );
    if (mounted && picked != null) eventDate.currentState!.didChange(picked);
  }

  Uint8List? bytes;
  Future<void> pick() async {
    await runRequest(context, () async {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      if (await file.length() > 5242880)
        throw const FormatException('Choose an image up to 5 MB.');
      final b = await file.readAsBytes();
      if (b.length < 12 ||
          !(b[0] == 255 && b[1] == 216 && b[2] == 255 ||
              b[0] == 137 && String.fromCharCodes(b, 1, 4) == 'PNG' ||
              String.fromCharCodes(b, 0, 4) == 'RIFF' &&
                  String.fromCharCodes(b, 8, 12) == 'WEBP')) {
        throw const FormatException('Choose a JPEG, PNG or WebP image.');
      }
      // A file with an image header can still be corrupt or incomplete.
      try {
        final codec = await ui.instantiateImageCodec(b, targetWidth: 1);
        try {
          (await codec.getNextFrame()).image.dispose();
        } finally {
          codec.dispose();
        }
      } catch (_) {
        throw const FormatException(
            'Cannot read this image. Choose another file.');
      }
      if (mounted)
        setState(() {
          bytes = b;
          hasImage = true;
        });
    });
  }

  Future<void> saveEntry() async {
    if (!form.currentState!.validate()) return;
    final saved = await runRequest(
        context,
        () => widget.data.saveEntry(
            old: widget.entry,
            courseId: widget.course.id,
            title: title.text.trim(),
            content: content.text.trim(),
            type: type,
            eventDate: eventDate.currentState!.value,
            bookmarked: isBookmarked,
            keepImage: hasImage,
            bytes: bytes));
    if (mounted && saved) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.entry == null ? 'Add entry' : 'Edit entry'),
      ),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                child: Text(
                  widget.course.name,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              NotebookField(
                controller: title,
                label: 'Title',
                validator: requiredText,
              ),
              NotebookField(
                controller: content,
                label: 'Content',
                maxLines: 5,
                validator: requiredText,
              ),
              const Text('Entry type'),
              Wrap(
                spacing: 8,
                children: [
                  for (final option in entryTypes)
                    ChoiceChip(
                      label: Text(option),
                      selected: type == option,
                      onSelected: (_) => setState(() => type = option),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: FormField<DateTime>(
                  key: eventDate,
                  initialValue: widget.entry?.eventDate,
                  autovalidateMode: AutovalidateMode.always,
                  validator: (date) => type == 'Important date' && date == null
                      ? 'Choose a date for this entry.'
                      : null,
                  builder: (field) => InkWell(
                    onTap: chooseDate,
                    borderRadius: BorderRadius.circular(14),
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: type == 'Important date'
                            ? 'Event date'
                            : 'Event date (optional)',
                        errorText: field.errorText,
                        prefixIcon: const Icon(Icons.calendar_month_outlined),
                        suffixIcon: field.value == null
                            ? null
                            : IconButton(
                                tooltip: 'Clear event date',
                                onPressed: () => field.didChange(null),
                                icon: const Icon(Icons.clear),
                              ),
                      ),
                      child: Text(field.value == null
                          ? 'Choose date'
                          : MaterialLocalizations.of(context)
                              .formatMediumDate(field.value!)),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  Checkbox(
                    value: isBookmarked,
                    onChanged: (value) =>
                        setState(() => isBookmarked = value ?? false),
                  ),
                  const Expanded(child: Text('Bookmark this entry')),
                ],
              ),
              OutlinedButton(
                  onPressed: pick,
                  child: Text(hasImage ? 'Replace image' : 'Attach image')),
              if (hasImage) ...[
                if (bytes != null)
                  Image.memory(bytes!,
                      height: 160,
                      errorBuilder: (_, a, b) =>
                          const Text('Cannot preview image'))
                else
                  Attachment(widget.data, widget.entry!.attachmentPath!),
                TextButton(
                    onPressed: () => setState(() {
                          hasImage = false;
                          bytes = null;
                        }),
                    child: const Text('Remove image'))
              ],
              ElevatedButton(
                onPressed: saveEntry,
                child: const Text('Save entry'),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
