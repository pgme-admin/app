import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pgme/core/services/highlight_service.dart';
import 'package:pgme/core/utils/epub_annotation.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart'
    show epubHighlightColors;
import 'package:shared_preferences/shared_preferences.dart';

/// The server calls behind [EpubAnnotationStore].
abstract class EpubAnnotationApi {
  Future<List<Map<String, dynamic>>> list(String documentId);

  /// Saves [a] and returns its row id. [page] is the page it is on.
  Future<String> create(String documentId, EpubAnnotation a, int page);
  Future<void> updateNote(String id, String? note);
  Future<void> delete(String id);
}

/// Where an annotation is, measured when it is saved.
class EpubSavePlace {
  const EpubSavePlace(
      {this.page,
      this.pageTotal,
      this.layout,
      this.chapterTitle,
      this.chapterHref});

  /// The page, out of [pageTotal], in [layout]. Sent as a real page only when
  /// all three are known and the page is within the total.
  final int? page;
  final int? pageTotal;
  final String? layout;
  final String? chapterTitle;
  final String? chapterHref;

  bool get hasPage =>
      page != null &&
      page! > 0 &&
      pageTotal != null &&
      page! <= pageTotal! &&
      layout != null &&
      layout!.isNotEmpty;
}

/// What servers since 27 Nov 2026 accept; they describe it in every list.
class EpubServerSync {
  const EpubServerSync(
      {required this.clientId,
      required this.styleUpdate,
      required this.notes});

  /// A create retried with the same client id returns the row it made.
  final bool clientId;

  /// A colour changes in place (no delete and create).
  final bool styleUpdate;
  final EpubNoteRules notes;

  static EpubServerSync? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final max = raw['note_max_chars'];
    return EpubServerSync(
      clientId: raw['client_id'] == true,
      styleUpdate: raw['style_update'] == true,
      notes: max is int && max > 0
          ? EpubNoteRules(max,
              codePoints: raw['note_counted_as'] == 'code_points')
          : EpubNoteRules.legacy,
    );
  }
}

/// The row a create answered with. For a repeated client id it is the row
/// saved earlier, which can hold an older note or colour than was sent.
class EpubCreatedRow {
  const EpubCreatedRow(this.id, {this.note, this.color});
  final String id;
  final String? note;
  final String? color;

  static String? cleanNote(Object? note) =>
      note is String && note.trim().isNotEmpty ? note.trim() : null;
}

/// The calls of a server since 27 Nov 2026. [EpubAnnotationStore] uses them
/// when the api has them and the server said it takes them; otherwise it
/// keeps to [EpubAnnotationApi], which every server takes.
abstract class EpubAnnotationSyncApi implements EpubAnnotationApi {
  /// From the last [list]; null for an older server (or before a list).
  EpubServerSync? get serverSync;

  /// Saves [a] at [place], with [EpubAnnotation.localId] as its client id.
  /// Answers the saved row (for a repeat: the one saved the first time).
  Future<EpubCreatedRow> createAt(
      String documentId, EpubAnnotation a, EpubSavePlace place);

  /// Changes the colour of a saved row in place.
  Future<void> updateColor(String id, String color);
}

class HighlightServiceApi implements EpubAnnotationSyncApi {
  HighlightServiceApi({String? readerEdition})
      : _service = HighlightService(readerEdition: readerEdition);

  final HighlightService _service;

  EpubServerSync? _sync;

  @override
  EpubServerSync? get serverSync => _sync;

  @override
  Future<List<Map<String, dynamic>>> list(String documentId) async {
    final page = await _service.getHighlightsPage(documentId);
    _sync = EpubServerSync.fromJson(page.sync);
    return page.highlights;
  }

  /// A new row with no client id: the old way to change a colour (a new
  /// row replaces the saved one, which has the annotation's client id).
  @override
  Future<String> create(String documentId, EpubAnnotation a, int page) async =>
      (await _add(documentId, a, EpubSavePlace(page: page), clientId: null)).id;

  @override
  Future<EpubCreatedRow> createAt(
          String documentId, EpubAnnotation a, EpubSavePlace place) =>
      _add(documentId, a, place, clientId: a.localId);

  Future<EpubCreatedRow> _add(
      String documentId, EpubAnnotation a, EpubSavePlace place,
      {required String? clientId}) async {
    final text = a.text.length > 2000 ? a.text.substring(0, 2000) : a.text;
    final real = place.hasPage;
    final page = real ? place.page! : (place.page ?? 1);
    final result = await _service.addHighlight(
      documentId: documentId,
      pageNumber: page,
      startOffset: 0,
      endOffset: 0,
      highlightedText: text,
      color: a.isHighlight ? a.color : (a.isPageNote ? 'yellow' : 'blue'),
      note: a.note,
      annotationType: a.type,
      // Apps up to 2.0.8 read the location from the text of the first
      // bounds entry: kept there for them.
      boundsData: a.hasLocation
          ? [
              {
                'left': 0,
                'top': 0,
                'width': 0,
                'height': 0,
                'text': a.cfi,
                'page_number': page,
              }
            ]
          : null,
      // Servers since 27 Nov 2026 (older ones ignore these).
      location: a.hasLocation ? a.cfi : null,
      clientId: clientId,
      chapterHref: _cap(place.chapterHref, 1024),
      chapterTitle: _cap(place.chapterTitle?.trim(), 500),
      pageTotal: real ? place.pageTotal : null,
      pageLayout: real ? _cap(place.layout, 200) : null,
    );
    final id = result['highlight_id'];
    if (id is! String || id.isEmpty) {
      throw const HighlightRequestException('The server sent no id');
    }
    final color = result['color'];
    return EpubCreatedRow(id,
        note: EpubCreatedRow.cleanNote(result['note']),
        color: color is String ? color : null);
  }

  /// Too long for the server: not sent (it only describes the place).
  static String? _cap(String? value, int max) =>
      value == null || value.isEmpty || value.length > max ? null : value;

  @override
  Future<void> updateColor(String id, String color) =>
      _service.updateHighlightStyle(id, color: color);

  @override
  Future<void> updateNote(String id, String? note) =>
      _service.updateHighlightNote(id, note);

  @override
  Future<void> delete(String id) => _service.deleteHighlight(id);
}

/// A saved highlight, underline or note as the server sends it.
class _Row {
  _Row({
    required this.id,
    required this.type,
    required this.cfi,
    required this.color,
    required this.text,
    required this.note,
    required this.created,
    this.clientId,
    this.chapterTitle,
    this.chapterHref,
    this.page,
    this.pageTotal,
    this.pageLayout,
  });

  final String id;
  final String type;
  final String cfi;
  final String color;
  final String text;
  final String? note;
  final DateTime? created;

  /// The local id of the annotation that made the row (newer apps only).
  final String? clientId;
  final String? chapterTitle;
  final String? chapterHref;

  /// A measured page (only with its total and layout).
  final int? page;
  final int? pageTotal;
  final String? pageLayout;

  static _Row? parse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['highlight_id'];
    if (id is! String || id.isEmpty) return null;
    // The server's location first; rows saved by older apps (or by an older
    // server) only have it in the text of the first bounds entry.
    final location = raw['location'];
    final bounds = raw['bounds_data'];
    final first = bounds is List && bounds.isNotEmpty ? bounds.first : null;
    final legacy = first is Map ? first['text'] : null;
    final place = location is String && location.startsWith('epubcfi(')
        ? location
        : legacy;
    final type = raw['annotation_type'];
    final color = raw['color'];
    final note = raw['note'];
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
    final total = raw['page_total'];
    final page = raw['page_number'];
    final layout = text(raw['page_layout']);
    final measured =
        total is int && page is int && page > 0 && page <= total && layout != null;
    return _Row(
      id: id,
      type:
          type == 'note' || type == 'underline' ? type as String : 'highlight',
      cfi: place is String && place.startsWith('epubcfi(') ? place : '',
      color: color is String && epubHighlightColors.containsKey(color)
          ? color
          : 'yellow',
      text: raw['highlighted_text'] is String
          ? raw['highlighted_text'] as String
          : '',
      note: note is String && note.trim().isNotEmpty ? note.trim() : null,
      created: DateTime.tryParse('${raw['created_at'] ?? ''}')?.toLocal(),
      clientId: text(raw['client_id']),
      chapterTitle: text(raw['chapter_title'])?.trim(),
      chapterHref: text(raw['chapter_href']),
      page: measured ? page : null,
      pageTotal: measured ? total : null,
      pageLayout: measured ? layout : null,
    );
  }

  /// Copies where the row says it is onto [a] (never the reader's own text).
  void placeOn(EpubAnnotation a) {
    a.chapterTitle = chapterTitle ?? a.chapterTitle;
    a.chapterHref = chapterHref ?? a.chapterHref;
    if (page != null) {
      a
        ..page = page
        ..pageTotal = pageTotal
        ..pageLayout = pageLayout;
    }
  }
}

/// Text typed in the note editor and not saved yet.
class EpubNoteDraft {
  const EpubNoteDraft(this.text, this.cfi);
  final String text;

  /// Where a new page note was being written.
  final String? cfi;
}

/// Everything marked in one book by one reader, and its way to the server.
///
/// The reader's text is never lost:
/// * every change is kept on the device until the server confirms it, so it
///   survives closing the book, a crash, being offline or signing out;
/// * a server row is deleted only once its replacement is confirmed;
/// * a save that fails stays visible ([unsavedCount], [EpubSaveState.unsaved])
///   and is tried again;
/// * a list that could not be loaded says so ([loadError]) instead of looking
///   like an empty one.
class EpubAnnotationStore extends ChangeNotifier {
  EpubAnnotationStore({
    required this.documentId,
    required this.userId,
    this.readerEdition,
    EpubAnnotationApi? api,
    List<Duration>? retryDelays,
  })  : _api = api ?? HighlightServiceApi(readerEdition: readerEdition),
        _retryDelays = retryDelays ??
            const [
              Duration(seconds: 5),
              Duration(seconds: 15),
              Duration(seconds: 45),
              Duration(minutes: 2),
              Duration(minutes: 5),
            ];

  /// Null for a book that is not in the reader's library: nothing is saved.
  final String? documentId;
  final String userId;
  final String? readerEdition;
  String get _editionSuffix => readerEdition == null ? '' : '_$readerEdition';
  String get _storeKey => '$userId|$documentId$_editionSuffix';
  final EpubAnnotationApi _api;
  final List<Duration> _retryDelays;

  /// The page a location is on, sent along with a new annotation. Set by the
  /// reader while the book is open.
  Future<int?> Function(String cfi)? pageOf;

  /// Where a location is (page, total, layout, chapter), sent along with a
  /// new annotation; used instead of [pageOf] when set.
  Future<EpubSavePlace?> Function(String cfi)? placeOf;

  /// What the server accepts beyond the first API, once a list has said so.
  EpubServerSync? get serverSync {
    final api = _api;
    return api is EpubAnnotationSyncApi ? api.serverSync : null;
  }

  /// A change could not be saved (called once per failure, not per retry).
  void Function(EpubAnnotation a)? onSaveFailed;

  // ── One store per open book ───────────────────────────────────────

  static final Map<String, EpubAnnotationStore> _open = {};
  int _readers = 0;

  /// The store for a book, shared with a save still in progress from the
  /// last time the book was open (two stores would save the same change
  /// twice). Call [release] when done.
  static EpubAnnotationStore acquire({
    required String? documentId,
    required String userId,
    String? readerEdition,
    EpubAnnotationApi? api,
  }) {
    if (documentId == null) {
      return EpubAnnotationStore(documentId: null, userId: userId, api: api)
        .._readers = 1;
    }
    final store = _open.putIfAbsent(
        '$userId|$documentId${readerEdition == null ? '' : '_$readerEdition'}',
        () => EpubAnnotationStore(
            documentId: documentId, userId: userId, readerEdition: readerEdition, api: api));
    store._readers++;
    return store;
  }

  void release() {
    _readers--;
    if (_readers > 0) return;
    pageOf = null;
    placeOf = null;
    onSaveFailed = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _dropWhenIdle();
  }

  void _dropWhenIdle() {
    if (_readers > 0 || _busy) return;
    if (_open[_storeKey] == this) _open.remove(_storeKey);
  }

  bool get _busy => _all.any((a) => a.saving != null) || _loading != null;

  // ── Contents ──────────────────────────────────────────────────────

  final Map<String, EpubAnnotation> _items = {};

  /// Removed here, not yet on the server.
  final List<EpubAnnotation> _removing = [];

  Iterable<EpubAnnotation> get _all => [..._items.values, ..._removing];

  /// Highlights, underlines and page notes, in the order they were made.
  List<EpubAnnotation> get items => List.unmodifiable(_items.values);

  Iterable<EpubAnnotation> get marks =>
      _items.values.where((a) => !a.isPageNote && a.hasLocation);

  EpubAnnotation? operator [](String? key) => key == null ? null : _items[key];

  /// Not on the server: shown to the reader, with a way to try again.
  int get unsavedCount => _items.values
      .where((a) => a.state == EpubSaveState.unsaved && a.needsSave)
      .length;

  bool get loading => _loading != null;
  bool get loaded => _loaded;
  Object? get loadError => _loadError;

  bool _loaded = false;
  bool _restored = false;
  Object? _loadError;
  Future<bool>? _loading;
  Timer? _retryTimer;
  int _failures = 0;

  // ── Changes ───────────────────────────────────────────────────────

  /// Adds a highlight, underline or page note. The same text marked the same
  /// way is one annotation: the existing one is returned (with [color]).
  /// The annotations in [replaces] are removed, on the server only once the
  /// new one is saved.
  EpubAnnotation add({
    required String cfi,
    required String type,
    String? color,
    String text = '',
    String? note,
    List<EpubAnnotation> replaces = const [],
  }) {
    final a = EpubAnnotation(
      cfi: cfi,
      type: type,
      color: color ?? 'yellow',
      text: text,
      note: _clean(note),
      createdAt: DateTime.now(),
    )..noteEdited = _clean(note) != null;
    for (final old in replaces) {
      if (_items[old.key] == old) _items.remove(old.key);
      old
        ..removed = true
        ..deleteAfter = a;
      if (!_removing.contains(old)) _removing.add(old);
    }
    final existing = _items[a.key];
    if (existing != null) {
      for (final old in replaces) {
        old.deleteAfter = existing;
      }
      if (color != null) setColor(existing, color);
      if (a.hasNote) {
        final joined = joinEpubNotes([existing.note, a.note]);
        if (joined != null) {
          setNote(existing, joined);
        } else {
          add(cfi: cfi, type: 'note', text: text, note: a.note);
        }
      }
      return existing;
    }
    a.replaced = List.of(replaces);
    _items[a.key] = a;
    _changed(a);
    return a;
  }

  void setColor(EpubAnnotation a, String color) {
    if (!a.isHighlight || a.color == color) return;
    a.color = color;
    if (!a.removed) _changed(a);
  }

  /// Sets (or, when empty, removes) the note. An annotation removed in the
  /// meantime comes back rather than losing the text.
  void setNote(EpubAnnotation a, String? text) {
    final note = _clean(text);
    if (a.isPageNote && note == null) {
      remove([a]);
      return;
    }
    if (a.removed) {
      if (note == null) return;
      final back = restore(a);
      if (back != a) {
        final joined = joinEpubNotes([back.note, note]);
        if (joined != null) {
          setNote(back, joined);
        } else {
          add(cfi: a.cfi, type: 'note', text: a.text, note: note);
        }
        return;
      }
    }
    if (a.note == note) return;
    a
      ..note = note
      ..noteEdited = true;
    _changed(a);
  }

  void remove(Iterable<EpubAnnotation> list) {
    for (final a in list.toList()) {
      if (a.removed) continue;
      a.removed = true;
      if (_items[a.key] == a) _items.remove(a.key);
      if (a.serverIds.isNotEmpty ||
          a.staleIds.isNotEmpty ||
          a.maybeCreated ||
          a.saving != null) {
        _removing.add(a);
      }
      _changed(a);
    }
  }

  /// Puts back a removed annotation, with its note. If the same text was
  /// marked again in the meantime, that one is returned instead.
  EpubAnnotation restore(EpubAnnotation a) {
    if (!a.removed) return a;
    final other = _items[a.key];
    if (other != null) {
      if (a.hasNote && !other.hasNote) setNote(other, a.note);
      return other;
    }
    a
      ..removed = false
      ..deleteAfter = null;
    _removing.remove(a);
    _items[a.key] = a;
    _changed(a);
    return a;
  }

  static String? _clean(String? note) {
    final text = (note ?? '').trim();
    return text.isEmpty ? null : text;
  }

  void _changed(EpubAnnotation a) {
    a
      ..refused = false
      ..saveError = null;
    _persist();
    unawaited(_push(a));
    _notify();
  }

  // ── To the server ─────────────────────────────────────────────────

  Future<void> _push(EpubAnnotation a) {
    if (documentId == null) return Future.value();
    final running = a.saving;
    if (running != null) return running;
    late final Future<void> work;
    work = a.saving = _run(a).then((done) {
      a.saving = null;
      _dropWhenIdle();
      // A change that arrived just as the work ended.
      if (done && _hasWork(a) && !_isWaiting(a)) return _push(a);
      return null;
    });
    return work;
  }

  bool _hasWork(EpubAnnotation a) => a.needsSave || a.needsDelete;

  /// Replaced by an annotation that is not saved yet: kept on the server.
  bool _isWaiting(EpubAnnotation a) {
    final after = a.deleteAfter;
    return a.removed && after != null && !after.removed && after.needsSave;
  }

  /// False when it failed (and is tried again later).
  Future<bool> _run(EpubAnnotation a) async {
    var done = true;
    // Let a burst of changes made together (highlight, then its colour)
    // become one save.
    await Future<void>.value();
    try {
      while (_hasWork(a) && !_isWaiting(a)) {
        if (a.needsSave) a.state = EpubSaveState.saving;
        _notify();
        await _step(a);
        _persist();
      }
      a
        ..state = EpubSaveState.saved
        ..saveError = null
        ..refused = false;
      _failures = 0;
    } catch (e) {
      debugPrint('[EPUB] annotation not saved: $e');
      done = false;
      final wasUnsaved = a.state == EpubSaveState.unsaved;
      a
        ..refused = e is HighlightRequestException && e.isRefused
        ..saveError = _reason(e)
        ..state = a.needsSave ? EpubSaveState.unsaved : EpubSaveState.saved;
      _persist();
      if (a.needsSave && !wasUnsaved && !_retrying) onSaveFailed?.call(a);
      if (!a.refused) _retryLater();
    }
    if (a.removed && !a.needsDelete) _removing.remove(a);
    // Rows this one replaced can go now.
    if (!a.needsSave) {
      for (final old in List.of(_removing)) {
        if (old.deleteAfter == a) unawaited(_push(old));
      }
    }
    _persist();
    _notify();
    return done;
  }

  String _reason(Object e) {
    if (e is HighlightRequestException) return e.message;
    return 'Could not reach the server';
  }

  /// One request (or lookup) for [a].
  Future<void> _step(EpubAnnotation a) async {
    final id = documentId!;
    if (a.removed) {
      if (a.maybeCreated) {
        final row = _createdRow(await _api.list(id), a);
        if (row != null && !a.serverIds.contains(row.id)) {
          a.serverIds.add(row.id);
        }
        a.maybeCreated = false;
      }
      final rows = {...a.serverIds, ...a.staleIds};
      for (final row in rows) {
        if (!a.removed) return; // put back meanwhile
        await _deleteRow(row);
        a.serverIds.remove(row);
        a.staleIds.remove(row);
      }
      return;
    }
    final sync = serverSync;
    final api = _api;
    // Servers since 27 Nov 2026 change a colour in place.
    final recolor = a.isHighlight &&
        a.savedColor != a.color &&
        a.serverIds.isNotEmpty &&
        sync != null &&
        sync.styleUpdate &&
        api is EpubAnnotationSyncApi;
    if (recolor) {
      final color = a.color;
      try {
        await api.updateColor(a.serverIds.first, color);
        a.savedColor = color;
        // Copies from older app versions still hold the old colour.
        a.staleIds.addAll(a.serverIds.skip(1));
        a.serverIds.removeRange(1, a.serverIds.length);
      } on HighlightRequestException catch (e) {
        if (!e.isGone) rethrow;
        // Deleted on another device: save it again instead of losing it.
        a.serverIds.removeAt(0);
        if (a.serverIds.isEmpty) a.savedNote = null;
      }
      return;
    }
    if (a.serverIds.isEmpty || (a.isHighlight && a.savedColor != a.color)) {
      // The last attempt may have reached the server. A server that takes
      // client ids answers a repeat with that row, so it is simply sent
      // again; older ones are asked first.
      final idempotent = sync != null &&
          sync.clientId &&
          api is EpubAnnotationSyncApi &&
          a.serverIds.isEmpty;
      if (a.maybeCreated && !idempotent) {
        final row = _createdRow(await _api.list(id), a);
        a.maybeCreated = false;
        if (row != null) {
          _adopt(a, row, replace: true);
          return;
        }
      }
      final place =
          a.hasLocation ? await _placeFor(a.cfi) ?? _storedPlace(a) : null;
      if (a.removed) return;
      if (place != null) _measured(a, place);
      final note = a.note;
      final color = a.color;
      a
        ..maybeCreated = true
        ..sentNote = note;
      _persist();
      final EpubCreatedRow created;
      try {
        created = api is EpubAnnotationSyncApi && a.serverIds.isEmpty
            ? await api.createAt(id, a, place ?? const EpubSavePlace())
            : EpubCreatedRow(await _api.create(id, a, place?.page ?? 1),
                note: note, color: color);
      } on HighlightRequestException catch (e) {
        if (e.statusCode != null && e.statusCode! < 500) a.maybeCreated = false;
        rethrow;
      }
      final row = created.id;
      // There is no colour update on the server: the new row replaces the
      // old one, which is deleted only now that the new one exists.
      a.staleIds.addAll(a.serverIds.where((old) => old != row));
      a.serverIds
        ..clear()
        ..add(row);
      // What the server holds: for a repeated client id that is the row
      // saved the first time, so a note or colour changed since is sent next.
      a
        ..maybeCreated = false
        ..sentNote = null
        ..savedNote = created.note
        ..savedColor = created.color ?? color;
      return;
    }
    if (a.savedNote != a.note) {
      final note = a.note;
      try {
        await _api.updateNote(a.serverIds.first, note);
        a.savedNote = note;
        // Copies from older app versions still hold the old text.
        a.staleIds.addAll(a.serverIds.skip(1));
        a.serverIds.removeRange(1, a.serverIds.length);
      } on HighlightRequestException catch (e) {
        if (!e.isGone) rethrow;
        // Deleted on another device: save it again instead of losing it.
        a.serverIds.removeAt(0);
        if (a.serverIds.isEmpty) a.savedNote = null;
      }
      return;
    }
    if (a.staleIds.isNotEmpty) {
      final row = a.staleIds.first;
      await _deleteRow(row);
      a.staleIds.remove(row);
    }
  }

  Future<void> _deleteRow(String row) async {
    try {
      await _api.delete(row);
    } on HighlightRequestException catch (e) {
      if (!e.isGone) rethrow;
    }
  }

  Future<int?> _pageFor(String cfi) async {
    final lookup = pageOf;
    if (lookup == null) return null;
    try {
      final page =
          await lookup(cfi).timeout(const Duration(milliseconds: 1500));
      return page != null && page > 0 ? page : null;
    } catch (_) {
      return null;
    }
  }

  /// Where [cfi] is, from [placeOf] (or just the page, from [pageOf]).
  Future<EpubSavePlace?> _placeFor(String cfi) async {
    final lookup = placeOf;
    if (lookup == null) {
      final page = await _pageFor(cfi);
      return page == null ? null : EpubSavePlace(page: page);
    }
    try {
      return await lookup(cfi).timeout(const Duration(milliseconds: 1500));
    } catch (_) {
      return null;
    }
  }

  /// Where [a] was measured before (kept with it on the device), for a save
  /// sent with no reader open (see [syncAllEditions]).
  EpubSavePlace? _storedPlace(EpubAnnotation a) {
    if (pageOf != null || placeOf != null) return null;
    if (a.page == null && a.chapterTitle == null && a.chapterHref == null) {
      return null;
    }
    return EpubSavePlace(
      page: a.page,
      pageTotal: a.pageTotal,
      layout: a.pageLayout,
      chapterTitle: a.chapterTitle,
      chapterHref: a.chapterHref,
    );
  }

  /// Keeps the place measured at saving on the annotation, for lists.
  void _measured(EpubAnnotation a, EpubSavePlace place) {
    final title = place.chapterTitle?.trim();
    if (title != null && title.isNotEmpty) a.chapterTitle = title;
    if (place.chapterHref != null) a.chapterHref = place.chapterHref;
    if (place.hasPage) {
      a
        ..page = place.page
        ..pageTotal = place.pageTotal
        ..pageLayout = place.layout;
    }
  }

  // ── Trying again ──────────────────────────────────────────────────

  bool _retrying = false;

  void _retryLater() {
    if (_readers <= 0 || _retryTimer != null || _retryDelays.isEmpty) return;
    final delay =
        _retryDelays[_failures.clamp(0, _retryDelays.length - 1).toInt()];
    _failures++;
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(retry());
    });
  }

  /// Tries everything that is not saved again (and the list, if it could not
  /// be loaded). [everything] includes what the server refused.
  Future<void> retry({bool everything = false}) async {
    if (documentId == null) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    if (!_loaded && _restored) {
      await load();
      return;
    }
    _retrying = !everything;
    try {
      await Future.wait([
        for (final a in _all.toList())
          if (_hasWork(a) && !_isWaiting(a) && (everything || !a.refused))
            _push(a)
      ]);
    } finally {
      _retrying = false;
    }
  }

  // ── What the server takes ─────────────────────────────────────────

  static const _rulesKey = 'epub_server_note_rules';

  /// Notes as long as the server takes (2000 characters on servers since 27
  /// Nov 2026), remembered so the next start knows before any list.
  void _useServerRules() {
    final rules = serverSync?.notes;
    if (rules == null) return;
    EpubNoteRules.active = rules;
    unawaited(_prefs?.setString(
        _rulesKey, '${rules.max}${rules.codePoints ? 'cp' : 'u'}'));
  }

  static void _restoreRules(SharedPreferences prefs) {
    final m = RegExp(r'^(\d+)(cp|u)$').firstMatch(prefs.getString(_rulesKey) ?? '');
    if (m == null) return;
    final max = int.parse(m.group(1)!);
    if (max <= 0) return;
    EpubNoteRules.active = EpubNoteRules(max, codePoints: m.group(2) == 'cp');
  }

  // ── Loading ───────────────────────────────────────────────────────

  String get _prefsKey => 'epub_unsaved_notes_${userId}_$documentId$_editionSuffix';

  SharedPreferences? _prefs;

  static final Map<String, Future<void>> _syncing = {};

  /// Sends the changes kept on this device for every edition of a book,
  /// each with its own edition. Changes are kept per edition and otherwise
  /// only sent while that edition is open, so notes made offline in an
  /// edition that has since been replaced would never reach the account.
  /// [except]: editions a reader has open (its store sends them). Stops when
  /// the server cannot be reached; nothing is removed from the device until
  /// the server has it.
  static Future<void> syncAllEditions({
    required String userId,
    required String documentId,
    Set<String?> except = const {},
    @visibleForTesting EpubAnnotationApi Function(String? edition)? api,
  }) {
    final key = '$userId|$documentId|${except.join(',')}';
    return _syncing[key] ??=
        _syncAll(userId, documentId, except, api).whenComplete(() {
      _syncing.remove(key);
    });
  }

  static Future<void> _syncAll(String userId, String documentId,
      Set<String?> except, EpubAnnotationApi Function(String?)? api) async {
    final prefs = await SharedPreferences.getInstance();
    final base = 'epub_unsaved_notes_${userId}_$documentId';
    final editions = <String?>[];
    for (final key in prefs.getKeys()) {
      if (key == base) {
        editions.add(null);
      } else if (key.startsWith('${base}_')) {
        final edition = key.substring(base.length + 1);
        if (RegExp(r'^[0-9a-f]{64}$').hasMatch(edition)) editions.add(edition);
      }
    }
    for (final edition in editions) {
      if (except.contains(edition)) continue;
      final store = acquire(
          documentId: documentId,
          userId: userId,
          readerEdition: edition,
          api: api?.call(edition));
      try {
        // A list that cannot be loaded (offline, refused): nothing is sent.
        if (!await store.load()) return;
        await store.settle();
      } catch (e) {
        debugPrint('[EPUB] notes of an earlier edition not sent yet: $e');
      } finally {
        store.release();
      }
    }
  }

  /// Text that only existed on this device when a new edition was published.
  static Future<List<String>> earlierLocalNotes({
    required String userId,
    required String documentId,
    required String edition,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final pendingKey = 'epub_unsaved_notes_${userId}_$documentId';
    final draftsKey = 'epub_note_drafts_${userId}_$documentId';
    final notes = <String>{};
    for (final key in prefs.getKeys()) {
      final pending = key == pendingKey || key.startsWith('${pendingKey}_');
      final draft = key == draftsKey || key.startsWith('${draftsKey}_');
      if ((!pending && !draft) || key.endsWith('_$edition') || key.endsWith('_unreadable')) continue;
      try {
        final value = jsonDecode(prefs.getString(key) ?? '{}') as Map;
        if (pending) {
          for (final raw in value['items'] as List) {
            final annotation = EpubAnnotation.fromJson(raw);
            if (annotation == null || annotation.removed) continue;
            final text = annotation.note ?? annotation.text;
            if (text.trim().isNotEmpty) notes.add(text);
          }
        } else {
          for (final row in value.values) {
            final text = row['text'];
            if (text is String && text.trim().isNotEmpty) notes.add(text);
          }
        }
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
    return notes.toList();
  }

  /// Brings back what was not saved the last time the book was open. Call
  /// once, before [load].
  Future<void> restoreUnsaved() async {
    if (documentId == null || _restored) {
      _restored = true;
      return;
    }
    final prefs = _prefs = await SharedPreferences.getInstance();
    if (_restored) return;
    _restored = true;
    _restoreRules(prefs);
    _restoreDrafts(prefs);
    final raw = prefs.getString(_prefsKey);
    if (raw != null) {
      final waiting = <EpubAnnotation, String>{};
      try {
        final list = (jsonDecode(raw) as Map)['items'] as List;
        for (final e in list) {
          final a = EpubAnnotation.fromJson(e);
          if (a == null) continue;
          if (a.removed) {
            _removing.add(a);
            final after = e['after'];
            if (after is String) waiting[a] = after;
            continue;
          }
          final live = _items[a.key];
          if (live == null) {
            _items[a.key] = a;
            if (a.needsSave) a.state = EpubSaveState.unsaved;
          } else {
            // Marked again before this was read back.
            live.serverIds.addAll(a.serverIds);
            live.staleIds.addAll(a.staleIds);
            live
              ..savedNote = a.savedNote
              ..savedColor = a.savedColor
              ..maybeCreated = live.maybeCreated || a.maybeCreated;
            final joined = joinEpubNotes([live.note, a.note]);
            if (joined != null && joined.isNotEmpty) {
              live
                ..note = joined
                ..noteEdited = true;
            }
          }
        }
        for (final entry in waiting.entries) {
          entry.key.deleteAfter =
              _items.values.where((a) => a.localId == entry.value).firstOrNull;
        }
      } catch (e) {
        // Never throw the reader's text away: kept under another name.
        debugPrint('[EPUB] unsaved notes unreadable: $e');
        unawaited(prefs.setString('${_prefsKey}_unreadable', raw));
      }
    }
    // Anything changed while this was loading.
    _persist();
    _notify();
  }

  /// Loads the saved annotations. False (and [loadError]) when the server
  /// could not be reached; it is tried again by itself.
  Future<bool> load() {
    if (documentId == null) {
      _loaded = true;
      return Future.value(true);
    }
    final running = _loading;
    if (running != null) return running;
    final work = _loading = _load().whenComplete(() {
      _loading = null;
      _dropWhenIdle();
      _notify();
    });
    _notify();
    return work;
  }

  Future<bool> _load() async {
    await restoreUnsaved();
    try {
      final rows = await _api.list(documentId!);
      _merge(rows);
      _loaded = true;
      _loadError = null;
      _useServerRules();
    } catch (e) {
      debugPrint('[EPUB] highlights unavailable: $e');
      _loadError = e;
      if (!(e is HighlightRequestException && e.isRefused)) _retryLater();
      return false;
    }
    _persist();
    _notify();
    for (final a in _all.toList()) {
      if (_hasWork(a) && !_isWaiting(a)) unawaited(_push(a));
    }
    return true;
  }

  void _merge(List<Map<String, dynamic>> raw) {
    final gone = <String>{
      for (final a in _all) ...a.staleIds,
      for (final a in _removing) ...a.serverIds,
    };
    final owners = <String, EpubAnnotation>{
      for (final a in _items.values)
        for (final id in a.serverIds) id: a
    };
    for (final r in raw) {
      final row = _Row.parse(r);
      if (row == null || gone.contains(row.id)) continue;
      final owner = owners[row.id];
      if (owner != null) {
        // Joined from several rows (see _mergeTwin): kept as it is.
        if (owner.serverIds.length > 1) continue;
        // The server's version, unless it was changed here since.
        final changed = owner.needsSave;
        row.placeOn(owner);
        owner
          ..savedNote = row.note
          ..savedColor = row.color;
        if (!changed) {
          owner
            ..note = row.note
            ..color = row.color;
        }
        continue;
      }
      final removed =
          _removing.where((a) => a.maybeCreated && _isSame(a, row)).firstOrNull;
      if (removed != null &&
          !_items.containsKey(EpubAnnotation.keyFor(row.type, row.cfi))) {
        removed
          ..serverIds.add(row.id)
          ..maybeCreated = false;
        continue;
      }
      final pending = _items.values
          .where((a) =>
              a.serverIds.isEmpty &&
              (a.isPageNote || !a.hasLocation
                  ? a.maybeCreated && _isSame(a, row)
                  : a.key == EpubAnnotation.keyFor(row.type, row.cfi)))
          .firstOrNull;
      if (pending != null) {
        _adopt(pending, row);
        owners[row.id] = pending;
        continue;
      }
      final a = EpubAnnotation(
        cfi: row.cfi,
        type: row.type,
        color: row.color,
        text: row.text,
        note: row.note,
        createdAt: row.created,
        // Made by this app version elsewhere: the same local id everywhere.
        localId: row.clientId ?? row.id,
      )
        ..serverIds.add(row.id)
        ..savedNote = row.note
        ..savedColor = row.color;
      row.placeOn(a);
      final twin = _items[a.key];
      if (twin == null) {
        _items[a.key] = a;
        owners[row.id] = a;
      } else {
        _mergeTwin(twin, a);
        owners[row.id] = twin;
      }
    }
  }

  /// Older app versions could save the same annotation twice, and an old row
  /// can outlive the one that replaced it. One annotation is shown: the
  /// newest colour, and every different text.
  void _mergeTwin(EpubAnnotation kept, EpubAnnotation other) {
    final changed = kept.needsSave;
    final otherNewer = kept.createdAt != null &&
        other.createdAt != null &&
        other.createdAt!.isAfter(kept.createdAt!);
    final joined = joinEpubNotes(
        otherNewer ? [other.note, kept.note] : [kept.note, other.note]);
    if (joined == null) {
      // Too long for one note: listed on its own, so both can be read.
      final extra = EpubAnnotation(
        cfi: other.cfi,
        type: 'note',
        text: other.text,
        note: other.note,
        createdAt: other.createdAt,
        localId: other.localId,
      )
        ..serverIds.addAll(other.serverIds)
        ..savedNote = other.savedNote;
      _items[extra.key] = extra;
      return;
    }
    if (otherNewer) {
      kept.serverIds.insertAll(0, other.serverIds);
      kept.createdAt = other.createdAt;
      kept.savedColor = other.savedColor;
      if (!changed) kept.color = other.color;
    } else {
      kept.serverIds.addAll(other.serverIds);
    }
    if (kept.text.isEmpty) kept.text = other.text;
    if (!changed) {
      kept.note = joined.isEmpty ? null : joined;
      // Nothing is written until the reader changes this annotation.
      kept.savedNote = kept.note;
    } else {
      kept.savedNote = kept.serverIds.first == other.serverIds.first
          ? other.savedNote
          : kept.savedNote;
    }
  }

  /// [row] is the saved form of [a].
  void _adopt(EpubAnnotation a, _Row row, {bool replace = false}) {
    if (replace) {
      a.staleIds.addAll(a.serverIds.where((id) => id != row.id));
      a.serverIds.clear();
    }
    if (!a.serverIds.contains(row.id)) a.serverIds.add(row.id);
    a
      ..maybeCreated = false
      ..sentNote = null
      ..savedNote = row.note
      ..savedColor = row.color;
    // Marked here before the saved ones had loaded: keep the saved note.
    if (a.note == null && !a.noteEdited) a.note = row.note;
    if (a.text.isEmpty) a.text = row.text;
    row.placeOn(a);
  }

  /// [row] was made by a create for [a]. A row with a client id says so
  /// itself; older rows are matched by what they hold.
  bool _isSame(EpubAnnotation a, _Row row) {
    final clientId = row.clientId;
    if (clientId != null) return clientId == a.localId;
    return row.type == a.type &&
        row.cfi == (a.hasLocation ? a.cfi : '') &&
        (!a.isPageNote || row.note == a.sentNote);
  }

  /// The row made by a create request whose answer never arrived.
  _Row? _createdRow(List<Map<String, dynamic>> raw, EpubAnnotation a) {
    final known = {
      for (final o in _all) ...o.serverIds,
      for (final o in _all) ...o.staleIds,
    };
    for (final r in raw.reversed) {
      final row = _Row.parse(r);
      if (row == null || known.contains(row.id)) continue;
      if (_isSame(a, row)) return row;
    }
    return null;
  }

  // ── Text being typed ──────────────────────────────────────────────
  //
  // The note editor keeps what is typed here until it is saved or discarded,
  // so a call, a crash or the session ending mid-sentence loses nothing.

  final Map<String, EpubNoteDraft> _drafts = {};

  /// Drafts by annotation key ([newNoteKey] for a new page note).
  Map<String, EpubNoteDraft> get drafts => Map.unmodifiable(_drafts);

  static const newNoteKey = 'new';

  void setDraft(String key, String? text, {String? cfi}) {
    if (documentId == null) return;
    final value = text?.trim() ?? '';
    if (value.isEmpty) {
      if (_drafts.remove(key) == null) return;
    } else {
      if (_drafts[key]?.text == text) return;
      _drafts[key] = EpubNoteDraft(text!, cfi);
    }
    final prefs = _prefs;
    if (prefs == null) return;
    unawaited(_drafts.isEmpty
        ? prefs.remove(_draftsKey)
        : prefs.setString(
            _draftsKey,
            jsonEncode({
              for (final e in _drafts.entries)
                e.key: {
                  'text': e.value.text,
                  if (e.value.cfi != null) 'cfi': e.value.cfi,
                }
            })));
  }

  String get _draftsKey => 'epub_note_drafts_${userId}_$documentId$_editionSuffix';

  void _restoreDrafts(SharedPreferences prefs) {
    final raw = prefs.getString(_draftsKey);
    if (raw == null) return;
    try {
      for (final e in (jsonDecode(raw) as Map).entries) {
        final text = e.value['text'];
        final cfi = e.value['cfi'];
        if (text is String) {
          _drafts.putIfAbsent('${e.key}',
              () => EpubNoteDraft(text, cfi is String ? cfi : null));
        }
      }
    } catch (e) {
      debugPrint('[EPUB] note drafts unreadable: $e');
    }
  }

  // ── On the device ─────────────────────────────────────────────────

  /// Keeps what the server does not have yet on the device.
  void _persist() {
    final prefs = _prefs;
    if (documentId == null || prefs == null || !_restored) return;
    final pending = [
      for (final a in _all)
        if (_hasWork(a))
          {
            ...a.toJson(),
            if (a.removed && a.deleteAfter != null)
              'after': a.deleteAfter!.localId,
          }
    ];
    final String? value =
        pending.isEmpty ? null : jsonEncode({'v': 1, 'items': pending});
    if (value == _lastPersisted) return;
    _lastPersisted = value;
    unawaited(value == null
        ? prefs.remove(_prefsKey)
        : prefs.setString(_prefsKey, value));
  }

  String? _lastPersisted = '';

  bool _disposed = false;

  void _notify() {
    if (!_disposed && hasListeners) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    super.dispose();
  }

  @visibleForTesting
  static void resetForTest() {
    _open.clear();
    EpubNoteRules.active = EpubNoteRules.legacy;
  }

  /// Waits for the work in progress.
  @visibleForTesting
  Future<void> settle() async {
    while (_busy) {
      await Future.wait<void>([
        for (final a in _all)
          if (a.saving != null) a.saving!,
        if (_loading != null) _loading!,
      ]);
    }
  }
}
