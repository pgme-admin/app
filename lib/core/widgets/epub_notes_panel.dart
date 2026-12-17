import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/epub_annotation.dart';
import 'package:pgme/core/utils/epub_reader_bridge.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart';
import 'package:pgme/core/widgets/epub_note_editor.dart';

/// Order of the notes list: as in the book, or most recent first.
enum EpubNotesSort { position, newest }

EpubNotesSort notesSortFromName(String? name) => EpubNotesSort.values
    .firstWhere((v) => v.name == name, orElse: () => EpubNotesSort.position);

/// One row of the notes list: an annotation and where it is in the book.
class EpubNotesEntry {
  const EpubNotesEntry({
    required this.annotation,
    this.chapter = '',
    this.page,
    this.draft,
    this.draftKey,
  });

  final EpubAnnotation annotation;
  final String chapter;

  /// Worked out from the location for the layout on screen. Null while it is
  /// not known.
  final int? page;

  /// Text typed for it and not saved.
  final String? draft;

  /// Set when this is only a draft (a page note that was never saved).
  final String? draftKey;
}

/// [entries] in the chosen order. A place that is not known goes last, and
/// equal places keep the order they were made in.
List<EpubNotesEntry> sortNotesEntries(
    List<EpubNotesEntry> entries, EpubNotesSort sort) {
  final indexed = entries.indexed.toList();
  final never = DateTime.fromMillisecondsSinceEpoch(0);
  indexed.sort((a, b) {
    final x = a.$2.annotation, y = b.$2.annotation;
    var order = 0;
    if (sort == EpubNotesSort.newest) {
      order = (y.createdAt ?? never).compareTo(x.createdAt ?? never);
      if (order == 0) return b.$1.compareTo(a.$1);
    } else if (x.hasLocation != y.hasLocation) {
      order = x.hasLocation ? -1 : 1;
    } else if (x.hasLocation) {
      order = compareEpubCfi(x.cfi, y.cfi);
    }
    return order != 0 ? order : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// Notes & Highlights: everything marked in the book, with the marked text in
/// its colour, the note, and the page and chapter it is on. Tap an item to go
/// to it.
class EpubNotesPanel extends StatefulWidget {
  const EpubNotesPanel({
    super.key,
    required this.changes,
    required this.entries,
    required this.dark,
    required this.accent,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
    required this.onAdd,
    required this.onUndo,
    required this.onRetry,
    required this.undoCount,
    required this.unsavedCount,
    required this.loading,
    required this.loadFailed,
    this.initialSort = EpubNotesSort.position,
    this.onSortChanged,
    this.controller,
    this.isTablet = false,
  });

  /// Anything shown here changed.
  final Listenable changes;
  final List<EpubNotesEntry> Function() entries;
  final bool dark;
  final Color accent;
  final ValueChanged<EpubNotesEntry> onOpen;
  final ValueChanged<EpubNotesEntry> onEdit;
  final ValueChanged<EpubNotesEntry> onDelete;
  final VoidCallback onAdd;
  final VoidCallback onUndo;

  /// Save what is not saved (and load the list again if that failed).
  final VoidCallback onRetry;
  final int Function() undoCount;
  final int Function() unsavedCount;
  final bool Function() loading;

  /// The saved notes could not be loaded: an empty list means nothing.
  final bool Function() loadFailed;
  final EpubNotesSort initialSort;
  final ValueChanged<EpubNotesSort>? onSortChanged;
  final ScrollController? controller;
  final bool isTablet;

  @override
  State<EpubNotesPanel> createState() => _EpubNotesPanelState();
}

class _EpubNotesPanelState extends State<EpubNotesPanel> {
  late EpubNotesSort _sort = widget.initialSort;
  final Set<String> _expanded = {};

  void _setSort(EpubNotesSort sort) {
    if (_sort == sort) return;
    setState(() => _sort = sort);
    widget.onSortChanged?.call(sort);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.changes,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final colors = EpubSheetColors.of(dark: widget.dark);
    final items = sortNotesEntries(widget.entries(), _sort);
    final failed = widget.loadFailed();
    final unsaved = widget.unsavedCount();

    // Chapter headers between groups, in book order.
    final rows = <Object>[];
    String? chapter;
    for (final item in items) {
      if (_sort == EpubNotesSort.position) {
        final label = !item.annotation.hasLocation
            ? 'Other notes'
            : (item.chapter.isEmpty ? 'This book' : item.chapter);
        if (label != chapter) {
          rows.add(label);
          chapter = label;
        }
      }
      rows.add(item);
    }

    final Widget? notice = failed && !widget.loading()
        ? _notice(
            colors,
            icon: Icons.cloud_off_outlined,
            text: items.isEmpty
                ? 'Your notes could not be loaded.'
                : 'Some of your notes could not be loaded.',
          )
        : unsaved > 0
            ? _notice(
                colors,
                icon: Icons.sync_problem_outlined,
                text: unsaved == 1
                    ? '1 item is on this phone only and not saved to your '
                        'account yet.'
                    : '$unsaved items are on this phone only and not saved to '
                        'your account yet.',
              )
            : null;

    return Column(children: [
      Center(
          child: Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 14),
              decoration: BoxDecoration(
                  color: colors.handle,
                  borderRadius: BorderRadius.circular(2)))),
      Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.isTablet ? 24 : 20),
          child: Row(children: [
            Expanded(
              child: Row(children: [
                Flexible(
                  child: Semantics(
                    header: true,
                    child: Text('Notes & Highlights',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontFamily: 'SF Pro Display',
                            fontWeight: FontWeight.w700,
                            fontSize: 19,
                            color: colors.text)),
                  ),
                ),
                if (items.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text('${items.length}',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: colors.muted)),
                ],
                const SizedBox(width: 8),
              ]),
            ),
            if (widget.undoCount() > 0) ...[
              _headerButton('Undo', Icons.undo, AppColors.error, widget.onUndo),
              const SizedBox(width: 8),
            ],
            _headerButton('Note', Icons.add, widget.accent, widget.onAdd),
          ])),
      if (items.length > 1)
        Padding(
          padding: EdgeInsets.fromLTRB(
              widget.isTablet ? 24 : 20, 10, widget.isTablet ? 24 : 20, 0),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              _sortChip('Position', EpubNotesSort.position, colors),
              _sortChip('Newest', EpubNotesSort.newest, colors),
            ]),
          ),
        ),
      const SizedBox(height: 12),
      Divider(height: 1, color: colors.divider),
      Expanded(
        child: items.isEmpty
            ? _empty(colors, notice)
            : ListView.builder(
                controller: widget.controller,
                padding: const EdgeInsets.only(bottom: 24),
                itemCount: rows.length + (notice == null ? 0 : 1),
                itemBuilder: (_, i) {
                  if (notice != null && i == 0) return notice;
                  final row = rows[notice == null ? i : i - 1];
                  if (row is String) return _chapterHeader(row, colors);
                  return _row(row as EpubNotesEntry, colors);
                },
              ),
      ),
    ]);
  }

  Widget _empty(EpubSheetColors colors, Widget? notice) {
    if (widget.loading()) {
      return Center(
          child: Semantics(
              label: 'Loading your notes',
              child: CircularProgressIndicator(color: widget.accent)));
    }
    // Nothing was loaded: "no notes yet" would look like they were lost.
    if (notice != null) {
      return ListView(controller: widget.controller, children: [notice]);
    }
    return Center(
      child: SingleChildScrollView(
        controller: widget.controller,
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.edit_note_rounded, size: 44, color: colors.muted),
          const SizedBox(height: 10),
          Text('No highlights or notes yet',
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colors.text)),
          const SizedBox(height: 6),
          Text(
              'Touch and hold text to highlight it, or tap Note to write one '
              'for this page.',
              textAlign: TextAlign.center,
              style:
                  TextStyle(fontSize: 13.5, height: 1.4, color: colors.muted)),
        ]),
      ),
    );
  }

  Widget _notice(EpubSheetColors colors,
      {required IconData icon, required String text}) {
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        color: AppColors.warning.withValues(alpha: widget.dark ? 0.16 : 0.12),
        padding: const EdgeInsets.fromLTRB(20, 6, 8, 6),
        child: Row(children: [
          Icon(icon, size: 18, color: colors.text),
          const SizedBox(width: 10),
          Expanded(
              child: Text(text,
                  style: TextStyle(
                      fontSize: 13, height: 1.35, color: colors.text))),
          TextButton(
              onPressed: widget.onRetry,
              child: Text('Retry',
                  style: TextStyle(
                      fontWeight: FontWeight.w700, color: widget.accent))),
        ]),
      ),
    );
  }

  Widget _chapterHeader(String label, EpubSheetColors colors) => Padding(
        padding: EdgeInsets.fromLTRB(widget.isTablet ? 24 : 20, 18, 20, 6),
        child: Semantics(
          header: true,
          child: Text(label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              semanticsLabel: label,
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: colors.muted)),
        ),
      );

  Widget _row(EpubNotesEntry item, EpubSheetColors colors) {
    final a = item.annotation;
    final quote = a.isPageNote ? '' : a.text.trim();
    final note = (item.draftKey != null ? item.draft : a.note ?? '')!.trim();
    final draft = item.draftKey == null ? (item.draft ?? '').trim() : '';
    final ink = epubUnderlineInk(dark: widget.dark);
    final bar = a.isPageNote
        ? widget.accent
        : a.isHighlight
            ? epubHighlightColors[a.color] ?? epubHighlightColors['yellow']!
            : ink;
    final kind = item.draftKey != null
        ? 'Unsaved draft'
        : a.isPageNote
            ? 'Note'
            : '${a.isHighlight ? 'Highlight' : 'Underline'}'
                '${a.hasNote ? ' · Note' : ''}';
    final meta = [
      if (item.page != null) 'Page ${item.page}',
      if (_sort == EpubNotesSort.newest && item.chapter.isNotEmpty)
        item.chapter,
      kind,
      if (_sort == EpubNotesSort.newest && a.createdAt != null)
        DateFormat('d MMM').format(a.createdAt!),
    ].join(' · ');
    final unsaved = a.state == EpubSaveState.unsaved &&
        a.needsSave &&
        item.draftKey == null;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (quote.isNotEmpty)
          Text(
            quote,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textDirection: noteTextDirection(quote),
            semanticsLabel:
                '${a.isHighlight ? '${a.color} highlight' : 'underline'}: $quote',
            style: TextStyle(
              fontSize: 14,
              height: 1.38,
              color: a.isHighlight
                  ? colors.text
                  : colors.text.withValues(alpha: 0.88),
              fontStyle: FontStyle.italic,
              // The text as it is marked on the page.
              backgroundColor: a.isHighlight
                  ? epubHighlightFill(a.color, dark: widget.dark)
                  : null,
              decoration: a.isHighlight
                  ? TextDecoration.none
                  : TextDecoration.underline,
              decorationColor: ink,
              decorationThickness: 1.6,
            ),
          ),
        if (note.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: quote.isEmpty ? 0 : 6),
            child: _noteText(a.localId, note, colors),
          ),
        if (draft.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Unsaved draft: $draft',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textDirection: noteTextDirection(draft),
                style:
                    TextStyle(fontSize: 13, height: 1.38, color: colors.muted)),
          ),
        const SizedBox(height: 6),
        Text(meta, style: TextStyle(fontSize: 11.5, color: colors.muted)),
        if (unsaved)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              Icon(Icons.sync_problem_outlined, size: 14, color: colors.text),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                    a.refused && a.saveError != null
                        ? 'Not saved: ${a.saveError}'
                        : 'Not saved yet. It is kept on this phone.',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: colors.text)),
              ),
            ]),
          ),
      ],
    );

    return InkWell(
      key: ValueKey('note-row-${a.localId}'),
      onTap: () => item.draftKey != null || !a.hasLocation
          ? widget.onEdit(item)
          : widget.onOpen(item),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 6, 10),
        child: Stack(children: [
          // As tall as the text beside it.
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: 4,
            child: DecoratedBox(
                decoration: BoxDecoration(
                    color: bar, borderRadius: BorderRadius.circular(2))),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 16),
            child: Row(children: [
              Expanded(child: content),
              Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton(
                  tooltip: note.isEmpty ? 'Add note' : 'Edit note',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                      note.isEmpty
                          ? Icons.note_add_outlined
                          : Icons.edit_note_rounded,
                      size: 21,
                      color: widget.accent),
                  onPressed: () => widget.onEdit(item),
                ),
                IconButton(
                  tooltip: 'Delete',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.delete_outline,
                      size: 20, color: AppColors.error.withValues(alpha: 0.8)),
                  onPressed: () => widget.onDelete(item),
                ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }

  /// A long note is cut to a few lines, with a way to read all of it here.
  Widget _noteText(String id, String note, EpubSheetColors colors) {
    final style = TextStyle(
        fontSize: 14,
        height: 1.38,
        fontWeight: FontWeight.w500,
        color: colors.text);
    final direction = noteTextDirection(note);
    final expanded = _expanded.contains(id);
    return LayoutBuilder(builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(text: note, style: style),
        textDirection: direction,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 4,
      )..layout(maxWidth: constraints.maxWidth);
      final long = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(note,
              maxLines: expanded ? null : 4,
              overflow: expanded ? TextOverflow.clip : TextOverflow.ellipsis,
              textDirection: direction,
              style: style),
          if (long)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    minimumSize: const Size(48, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                onPressed: () => setState(
                    () => expanded ? _expanded.remove(id) : _expanded.add(id)),
                child: Text(expanded ? 'Show less' : 'Show more',
                    style: TextStyle(fontSize: 12.5, color: widget.accent)),
              ),
            ),
        ],
      );
    });
  }

  Widget _sortChip(String label, EpubNotesSort value, EpubSheetColors colors) {
    final selected = _sort == value;
    final color = selected ? widget.accent : colors.muted;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Sort by ${label.toLowerCase()}',
      onTap: () => _setSort(value),
      child: ExcludeSemantics(
        child: Material(
          color: color.withValues(alpha: selected ? 0.12 : 0.0),
          shape: StadiumBorder(
              side: BorderSide(
                  color: selected
                      ? widget.accent.withValues(alpha: 0.5)
                      : colors.divider)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => _setSort(value),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(label,
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: color)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _headerButton(
      String label, IconData icon, Color color, VoidCallback onTap) {
    return Material(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 4),
            Text(label,
                style: TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w600, color: color)),
          ]),
        ),
      ),
    );
  }
}
