/// How long a note may be on the server the app talks to, and how it counts.
class EpubNoteRules {
  const EpubNoteRules(this.max, {required this.codePoints});

  final int max;

  /// Counted in Unicode code points (a Hindi letter or an emoji is one), not
  /// UTF-16 units.
  final bool codePoints;

  int lengthOf(String text) => codePoints ? text.runes.length : text.length;
  bool fits(String text) => lengthOf(text) <= max;

  /// Servers before 27 Nov 2026: 500 UTF-16 units (an emoji takes two).
  static const legacy = EpubNoteRules(500, codePoints: false);

  /// Servers since: 2000 characters, counted as code points. They say so in
  /// every highlights list (`sync.note_max_chars`).
  static const v2 = EpubNoteRules(2000, codePoints: true);

  /// The rules in use: [legacy] until a server has said it takes more
  /// (EpubAnnotationStore sets this, and remembers it on the device).
  static EpubNoteRules active = legacy;
}

/// Whether an annotation has reached the server.
enum EpubSaveState {
  saved,
  saving,

  /// Kept on this device; the server does not have it (yet).
  unsaved,
}

/// A highlight, underline or page note in an EPUB, tracked from the moment
/// it is made.
///
/// Saving to the server happens in the background, one request at a time per
/// annotation (see EpubAnnotationStore). A tap on the annotation works
/// immediately, even before (or without) a server id.
class EpubAnnotation {
  EpubAnnotation({
    required this.cfi,
    required this.type,
    this.color = 'yellow',
    this.text = '',
    this.note,
    this.createdAt,
    String? localId,
  }) : localId = localId ?? newLocalId();

  /// Where it is in the book ('' when the location is not known).
  final String cfi;

  /// 'highlight', 'underline' or 'note' (a page note, not on any text).
  final String type;
  String color;
  String text;
  String? note;
  DateTime? createdAt;

  /// Where it is, as saved with it (from the server, or measured when it
  /// was saved here): for lists shown before the book has placed it.
  String? chapterTitle;
  String? chapterHref;

  /// The page it was on, out of [pageTotal], in [pageLayout] (pages depend
  /// on the text size and the screen). Null when not measured.
  int? page;
  int? pageTotal;
  String? pageLayout;

  /// Its page if it was measured in [layout].
  int? pageIn(String? layout) =>
      layout != null && layout == pageLayout ? page : null;

  /// Stays the same for the life of the annotation, before and after the
  /// server gives it an id.
  final String localId;

  /// Server rows for this annotation, the one that is kept up to date first.
  /// More than one can exist for books annotated twice by older app versions;
  /// removing deletes them all.
  final List<String> serverIds = [];

  /// Server rows that this annotation has replaced and that still have to be
  /// deleted. They are only deleted once the replacement is confirmed.
  final List<String> staleIds = [];

  /// What the server has (meaningful while [serverIds] is not empty).
  String? savedNote;
  String? savedColor;

  /// A create request went out and its answer never arrived: the row may
  /// exist. Looked up before trying again, so it is not made twice.
  bool maybeCreated = false;

  /// The note sent with that request.
  String? sentNote;

  /// The reader changed the note here (as opposed to it coming from the
  /// server), so the server's text never replaces it.
  bool noteEdited = false;

  EpubSaveState state = EpubSaveState.saved;

  /// Why it is not saved, for the reader.
  String? saveError;

  /// Not a connection problem: trying again by itself will not help.
  bool refused = false;

  /// The server work in progress for this annotation, if any.
  Future<void>? saving;
  bool removed = false;

  /// Deleted on the server only once this one (which replaced it) is saved.
  EpubAnnotation? deleteAfter;

  /// Annotations this one replaced when it was merged with the ones it
  /// overlapped; undoing it puts them back.
  List<EpubAnnotation> replaced = const [];

  bool get hasNote => (note ?? '').trim().isNotEmpty;
  bool get isHighlight => type == 'highlight';
  bool get isPageNote => type == 'note';
  bool get hasLocation => cfi.startsWith('epubcfi(');

  /// The server does not have this annotation as it is now.
  bool get needsSave =>
      !removed &&
      (serverIds.isEmpty ||
          note != savedNote ||
          (isHighlight && color != savedColor));

  /// Rows to delete on the server.
  bool get needsDelete =>
      (removed && (serverIds.isNotEmpty || maybeCreated)) ||
      staleIds.isNotEmpty;

  /// Same text marked the same way is one annotation; page notes (and marks
  /// whose location was lost) are each their own.
  String get key =>
      isPageNote || !hasLocation ? '$type|#$localId' : keyFor(type, cfi);

  static String keyFor(String type, String cfi) => '$type|$cfi';

  static int _counter = 0;
  static String newLocalId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '-${(_counter++).toRadixString(36)}';

  /// For the copy kept on the device until the server has it.
  Map<String, dynamic> toJson() => {
        'id': localId,
        'cfi': cfi,
        'type': type,
        'color': color,
        'text': text,
        if (note != null) 'note': note,
        if (createdAt != null) 'at': createdAt!.toUtc().toIso8601String(),
        if (serverIds.isNotEmpty) 'rows': serverIds,
        if (staleIds.isNotEmpty) 'stale': staleIds,
        if (savedNote != null) 'savedNote': savedNote,
        if (savedColor != null) 'savedColor': savedColor,
        if (maybeCreated) 'maybe': true,
        if (sentNote != null) 'sentNote': sentNote,
        if (noteEdited) 'edited': true,
        if (removed) 'removed': true,
        if (chapterTitle != null) 'chapter': chapterTitle,
        if (chapterHref != null) 'href': chapterHref,
        if (page != null) 'page': page,
        if (pageTotal != null) 'pages': pageTotal,
        if (pageLayout != null) 'layout': pageLayout,
      };

  static EpubAnnotation? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final type = raw['type'];
    final cfi = raw['cfi'];
    if (type is! String || cfi is! String) return null;
    List<String> ids(Object? list) => [
          for (final e in (list is List ? list : const []))
            if (e is String) e
        ];
    return EpubAnnotation(
      cfi: cfi,
      type: type,
      color: raw['color'] is String ? raw['color'] as String : 'yellow',
      text: raw['text'] is String ? raw['text'] as String : '',
      note: raw['note'] is String ? raw['note'] as String : null,
      createdAt: DateTime.tryParse('${raw['at'] ?? ''}')?.toLocal(),
      localId: raw['id'] is String ? raw['id'] as String : null,
    )
      ..serverIds.addAll(ids(raw['rows']))
      ..staleIds.addAll(ids(raw['stale']))
      ..savedNote =
          raw['savedNote'] is String ? raw['savedNote'] as String : null
      ..savedColor =
          raw['savedColor'] is String ? raw['savedColor'] as String : null
      ..maybeCreated = raw['maybe'] == true
      ..sentNote = raw['sentNote'] is String ? raw['sentNote'] as String : null
      ..noteEdited = raw['edited'] == true
      ..removed = raw['removed'] == true
      ..chapterTitle = raw['chapter'] is String ? raw['chapter'] as String : null
      ..chapterHref = raw['href'] is String ? raw['href'] as String : null
      ..page = raw['page'] is int ? raw['page'] as int : null
      ..pageTotal = raw['pages'] is int ? raw['pages'] as int : null
      ..pageLayout = raw['layout'] is String ? raw['layout'] as String : null;
  }
}

/// Joins notes that end up on one annotation without losing any text: a note
/// already contained in another is not repeated. Null when they do not fit
/// in one note.
String? joinEpubNotes(Iterable<String?> notes) {
  final kept = <String>[];
  for (final raw in notes) {
    final note = (raw ?? '').trim();
    if (note.isEmpty || kept.any((k) => k.contains(note))) continue;
    kept
      ..removeWhere(note.contains)
      ..add(note);
  }
  if (kept.isEmpty) return '';
  final joined = kept.join('\n\n');
  return EpubNoteRules.active.fits(joined) ? joined : null;
}

/// Where a saved highlight, underline or note row is in an EPUB: the
/// server's `location` (servers since 27 Nov 2026), else the copy older apps
/// keep in the text of the first bounds entry. '' when it has neither.
String epubLocationOfRow(Map<dynamic, dynamic> row) {
  final location = row['location'];
  if (location is String && location.startsWith('epubcfi(')) return location;
  final bounds = row['bounds_data'];
  final first = bounds is List && bounds.isNotEmpty ? bounds.first : null;
  final legacy = first is Map ? first['text'] : null;
  return legacy is String ? legacy : '';
}

/// Where a saved EPUB bookmark is: its `location`, else its note (where
/// apps up to 2.0.8 keep it). '' when it has neither.
String epubLocationOfBookmark(Map<dynamic, dynamic> bookmark) {
  for (final value in [bookmark['location'], bookmark['note']]) {
    if (value is String && value.startsWith('epubcfi(')) return value;
  }
  final note = bookmark['note'];
  return note is String ? note : '';
}
