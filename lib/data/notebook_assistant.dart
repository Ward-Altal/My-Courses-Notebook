import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

enum AssistantAction { ask, summarize, organize }

class AssistantResult {
  final String text;
  final List<int> sourceIds;
  final bool matchesOnly;
  const AssistantResult(this.text, this.sourceIds, {this.matchesOnly = false});
}

class AssistantException implements Exception {
  final String message;
  const AssistantException(this.message);
}

class NotebookAssistant {
  final FunctionsClient _functions;
  const NotebookAssistant(this._functions);

  Future<AssistantResult> ask(String question, {int? courseId}) => _invoke({
    'action': AssistantAction.ask.name,
    'courseId': courseId,
    'question': question.trim(),
    'today': DateTime.now().toIso8601String().split('T').first,
  });

  Future<AssistantResult> transform(AssistantAction action, int entryId) async {
    if (action == AssistantAction.ask) throw ArgumentError.value(action);
    final result = await _invoke({'action': action.name, 'entryId': entryId});
    if (result.matchesOnly ||
        result.sourceIds.length != 1 ||
        result.sourceIds.single != entryId) {
      throw const AssistantException(
        'Could not verify the original note. Reopen the entry and try again.',
      );
    }
    return result;
  }

  Future<AssistantResult> _invoke(Map<String, Object?> body) async {
    try {
      final response = await _functions
          .invoke('notebook-assistant', body: body)
          .timeout(const Duration(seconds: 35));
      final data = response.data;
      if (data is Map && data['text'] is String && data['sourceIds'] is List) {
        final text = (data['text'] as String).trim();
        final ids = data['sourceIds'] as List;
        if (text.isNotEmpty && ids.every((id) => id is int && id > 0)) {
          return AssistantResult(
            text,
            ids.cast<int>().toSet().toList(),
            matchesOnly: data['matchesOnly'] == true,
          );
        }
      }
      throw const AssistantException('Invalid assistant response. Try again.');
    } on FunctionException catch (e) {
      final code = e.details is Map ? e.details['error'] : null;
      if (e.status == 404 && code != 'entry_missing' ||
          code == 'not_configured') {
        throw const AssistantException(
          'The assistant needs setup. Check the Edge Function and its secrets.',
        );
      }
      throw AssistantException(switch (e.status) {
        401 || 403 => 'Your session has expired. Please sign in again.',
        404 => 'This entry is no longer available. Refresh your notebook.',
        413 => 'This note is too long. Try a note under 12,000 characters.',
        429 => 'Too many requests. Wait a minute and try again.',
        504 => 'The assistant timed out. Please try again.',
        0 => 'Could not connect. Check your internet connection and retry.',
        _ => 'The assistant is temporarily unavailable. Please try again.',
      });
    } on TimeoutException {
      throw const AssistantException(
        'The assistant timed out. Please try again.',
      );
    } on FormatException {
      throw const AssistantException('Invalid assistant response. Try again.');
    }
  }
}
