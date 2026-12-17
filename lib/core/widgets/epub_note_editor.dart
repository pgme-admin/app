import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show Bidi;
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/epub_annotation.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart';

/// Note editor sheet, shared by page notes and notes on highlights:
/// Cancel / title / Save, as in Apple's apps. Unsaved text is never lost
/// silently: closing asks first, [onDraft] receives what is typed as it is
/// typed, and [draft] puts it back. An existing note can be deleted here.
Future<void> showEpubNoteEditor(
  BuildContext context, {
  required String title,
  required bool dark,
  required Color accent,
  required ValueChanged<String> onSave,
  String initial = '',
  String quote = '',
  Color? quoteFill,
  String? subtitle,
  bool allowEmpty = false,
  String? draft,
  ValueChanged<String?>? onDraft,
}) {
  final colors = EpubSheetColors.of(dark: dark);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: colors.background,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _NoteEditor(
      title: title,
      dark: dark,
      accent: accent,
      onSave: onSave,
      initial: initial,
      quote: quote,
      quoteFill: quoteFill,
      subtitle: subtitle,
      allowEmpty: allowEmpty,
      draft: draft,
      onDraft: onDraft,
    ),
  );
}

/// The direction of [text], from its first letters.
TextDirection noteTextDirection(String text) =>
    Bidi.detectRtlDirectionality(text) ? TextDirection.rtl : TextDirection.ltr;

class _NoteEditor extends StatefulWidget {
  const _NoteEditor({
    required this.title,
    required this.dark,
    required this.accent,
    required this.onSave,
    required this.initial,
    required this.quote,
    required this.quoteFill,
    required this.subtitle,
    required this.allowEmpty,
    required this.draft,
    required this.onDraft,
  });

  final String title;
  final bool dark;
  final Color accent;
  final ValueChanged<String> onSave;
  final String initial;
  final String quote;
  final Color? quoteFill;
  final String? subtitle;
  final bool allowEmpty;
  final String? draft;
  final ValueChanged<String?>? onDraft;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final bool _restored = (widget.draft ?? '').trim().isNotEmpty &&
      widget.draft!.trim() != widget.initial.trim();
  late final TextEditingController _text =
      TextEditingController(text: _restored ? widget.draft : widget.initial);
  late final String _original = widget.initial.trim();
  Timer? _draftTimer;
  bool _finished = false;

  String get _value => _text.text.trim();
  bool get _dirty => _value != _original;
  /// Counted as the server counts (see EpubNoteRules).
  final EpubNoteRules _rules = EpubNoteRules.active;
  int get _over => _rules.lengthOf(_value) - _rules.max;
  bool get _canSave =>
      _dirty &&
      _over <= 0 &&
      (_value.isNotEmpty || (widget.allowEmpty && _original.isNotEmpty));

  @override
  void dispose() {
    _draftTimer?.cancel();
    // Closed by something else (the session ended, the book was closed):
    // keep what was typed.
    if (!_finished) _keepDraft();
    _text.dispose();
    super.dispose();
  }

  void _keepDraft() => widget.onDraft?.call(_dirty ? _text.text : null);

  void _onChanged() {
    setState(() {});
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 300), _keepDraft);
  }

  void _finish(VoidCallback? then) {
    _finished = true;
    _draftTimer?.cancel();
    Navigator.pop(context);
    // Saved first, then the draft goes.
    then?.call();
    widget.onDraft?.call(null);
  }

  Future<void> _close() async {
    if (_dirty && _value.isNotEmpty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Discard changes?'),
          content: const Text('Your note has not been saved.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Keep Editing')),
            TextButton(
                onPressed: () => Navigator.pop(d, true),
                child: const Text('Discard',
                    style: TextStyle(color: AppColors.error))),
          ],
        ),
      );
      if (discard != true) return;
    }
    if (mounted) _finish(null);
  }

  void _save() {
    if (!_canSave) return;
    final value = _value;
    _finish(() => widget.onSave(value));
  }

  @override
  Widget build(BuildContext context) {
    final colors = EpubSheetColors.of(dark: widget.dark);
    final over = _over;
    final quote = widget.quote.trim();
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  // One line, whatever the phone's text size.
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.3,
                    child: Row(children: [
                      TextButton(
                          onPressed: _close,
                          child: Text('Cancel',
                              style: TextStyle(
                                  fontSize: 16, color: colors.muted))),
                      Expanded(
                          child: Text(widget.title,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontFamily: 'SF Pro Display',
                                  fontWeight: FontWeight.w600,
                                  fontSize: 17,
                                  color: colors.text))),
                      TextButton(
                          onPressed: _canSave ? _save : null,
                          child: Text('Save',
                              style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: _canSave
                                      ? widget.accent
                                      : colors.muted.withValues(alpha: 0.5)))),
                    ]),
                  ),
                ),
                if (widget.subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(widget.subtitle!,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: colors.muted)),
                  ),
                if (quote.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: Container(
                      padding: const EdgeInsets.only(left: 10),
                      decoration: BoxDecoration(
                          border: Border(
                              left:
                                  BorderSide(color: widget.accent, width: 3))),
                      child: Text(quote,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          textDirection: noteTextDirection(quote),
                          style: TextStyle(
                              fontSize: 13.5,
                              height: 1.35,
                              fontStyle: FontStyle.italic,
                              backgroundColor: widget.quoteFill,
                              color: widget.quoteFill == null
                                  ? colors.muted
                                  : colors.text)),
                    ),
                  ),
                if (_restored)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                    child: Text('Your unsaved text has been restored.',
                        style: TextStyle(fontSize: 12.5, color: colors.muted)),
                  ),
                Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: TextField(
                        controller: _text,
                        minLines: 4,
                        maxLines: 8,
                        autofocus: true,
                        textCapitalization: TextCapitalization.sentences,
                        textDirection: _text.text.trim().isEmpty
                            ? null
                            : noteTextDirection(_text.text),
                        onChanged: (_) => _onChanged(),
                        style: TextStyle(
                            color: colors.text, fontSize: 15, height: 1.45),
                        decoration: InputDecoration(
                            hintText: 'Write your note…',
                            hintStyle: TextStyle(
                                color: colors.muted.withValues(alpha: 0.7)),
                            // Counted as the server counts: text is never cut
                            // to fit, the reader shortens it.
                            counterText: over > 0
                                ? '${_rules.lengthOf(_value)}/${_rules.max}. '
                                    'Shorten by $over to save.'
                                : '${_rules.lengthOf(_value)}/${_rules.max}',
                            counterStyle: TextStyle(
                                color:
                                    over > 0 ? AppColors.error : colors.muted),
                            filled: true,
                            fillColor: colors.field,
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide.none),
                            focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                    color: over > 0
                                        ? AppColors.error
                                        : widget.accent,
                                    width: 1.5))))),
                if (widget.allowEmpty && _original.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => _finish(() => widget.onSave('')),
                        icon: const Icon(Icons.delete_outline,
                            size: 18, color: AppColors.error),
                        label: const Text('Delete Note',
                            style: TextStyle(color: AppColors.error)),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
