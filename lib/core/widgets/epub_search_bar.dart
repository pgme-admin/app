import 'package:flutter/material.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart';

/// The reader's search field when the reader is the pane beside a video: a
/// bar that sits above the keyboard, as the note editor does, because the
/// pane itself can be under the keyboard (and must not change size, or the
/// book would re-lay out its pages). Answers what was typed, or null when
/// the bar is closed.
Future<String?> showEpubSearchBar(
  BuildContext context, {
  required bool dark,
  required Color accent,
  required String hint,
}) {
  final colors = EpubSheetColors.of(dark: dark);
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: colors.background,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (_) => _EpubSearchBar(dark: dark, accent: accent, hint: hint),
  );
}

class _EpubSearchBar extends StatefulWidget {
  const _EpubSearchBar(
      {required this.dark, required this.accent, required this.hint});

  final bool dark;
  final Color accent;
  final String hint;

  @override
  State<_EpubSearchBar> createState() => _EpubSearchBarState();
}

class _EpubSearchBarState extends State<_EpubSearchBar> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    // After the first frame (TextField's own autofocus races the sheet).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _submit(String value) {
    if (value.trim().isEmpty) return;
    Navigator.pop(context, value.trim());
  }

  @override
  Widget build(BuildContext context) {
    final colors = EpubSheetColors.of(dark: widget.dark);
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _text,
                focusNode: _focus,
                textInputAction: TextInputAction.search,
                onSubmitted: _submit,
                style: TextStyle(fontSize: 14, color: colors.text),
                cursorColor: widget.accent,
                decoration: InputDecoration(
                  hintText: widget.hint,
                  hintStyle: TextStyle(color: colors.muted),
                  prefixIcon: Icon(Icons.search, size: 18, color: colors.muted),
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  filled: true,
                  fillColor: colors.field,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Close search',
              onPressed: () => Navigator.pop(context),
              icon: Icon(Icons.close, color: colors.muted),
            ),
          ]),
        ),
      ),
    );
  }
}
