import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/services/highlight_service.dart';
import 'package:pgme/core/utils/epub_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const offline = HighlightRequestException('offline');

/// The highlights server, in memory, with the failures a phone meets.
class FakeServer implements EpubAnnotationApi {
  final rows = <Map<String, dynamic>>[];
  final calls = <String>[];
  final pages = <int>[];
  int _n = 0;
  Object? failList, failCreate, failUpdate, failDelete;

  /// The row is saved but the answer is lost (timeout).
  bool loseAnswer = false;

  /// Held until completed, to make races.
  Completer<void>? holdCreate, holdList;

  String addRow(String cfi,
      {String type = 'highlight',
      String? note,
      String color = 'yellow',
      String text = '',
      String? at}) {
    final id = 'row${++_n}';
    rows.add({
      'highlight_id': id,
      'annotation_type': type,
      'note': note,
      'color': color,
      'highlighted_text': text,
      'page_number': 1,
      'created_at': at ?? '2026-11-01T00:00:0$_n.000Z',
      'bounds_data': cfi.isEmpty
          ? <dynamic>[]
          : [
              {'text': cfi, 'page_number': 1}
            ],
    });
    return id;
  }

  Map<String, dynamic> get only => rows.single;

  @override
  Future<List<Map<String, dynamic>>> list(String documentId) async {
    calls.add('list');
    final snapshot = [
      for (final r in rows) jsonDecode(jsonEncode(r)) as Map<String, dynamic>
    ];
    await holdList?.future;
    if (failList != null) throw failList!;
    return snapshot;
  }

  @override
  Future<String> create(String documentId, EpubAnnotation a, int page) async {
    calls.add('create');
    pages.add(page);
    final note = a.note, color = a.color, cfi = a.cfi, text = a.text;
    await holdCreate?.future;
    if (failCreate != null) throw failCreate!;
    if ((note ?? '').length > 500) {
      throw const HighlightRequestException('Note cannot exceed 500 characters',
          statusCode: 400);
    }
    final id = addRow(cfi, type: a.type, note: note, color: color, text: text);
    if (loseAnswer) throw offline;
    return id;
  }

  @override
  Future<void> updateNote(String id, String? note) async {
    calls.add('update');
    if (failUpdate != null) throw failUpdate!;
    final row = rows.where((r) => r['highlight_id'] == id).firstOrNull;
    if (row == null) {
      throw const HighlightRequestException('gone', statusCode: 404);
    }
    row['note'] = note;
  }

  @override
  Future<void> delete(String id) async {
    calls.add('delete');
    if (failDelete != null) throw failDelete!;
    if (!rows.any((r) => r['highlight_id'] == id)) {
      throw const HighlightRequestException('gone', statusCode: 404);
    }
    rows.removeWhere((r) => r['highlight_id'] == id);
  }
}

const cfi = 'epubcfi(/6/8!/4/2,/1:0,/1:14)';
const cfi2 = 'epubcfi(/6/8!/4/4,/1:0,/1:9)';

void main() {
  late FakeServer server;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    EpubAnnotationStore.resetForTest();
    server = FakeServer();
  });

  EpubAnnotationStore make({List<Duration> retry = const []}) =>
      EpubAnnotationStore(
          documentId: 'book1', userId: 'u1', api: server, retryDelays: retry);

  Future<EpubAnnotationStore> open() async {
    final store = make();
    await store.restoreUnsaved();
    await store.load();
    await store.settle();
    return store;
  }

  List<String> notes(EpubAnnotationStore s) => [
        for (final a in s.items)
          if (a.hasNote) a.note!
      ];

  group('the lost note', () {
    test('a note on a new highlight is saved and is there on reopening',
        () async {
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', text: 'test highlight');
      s.setNote(a, 'my note');
      await s.settle();
      expect(a.state, EpubSaveState.saved);
      final again = await open();
      expect(notes(again), ['my note']);
      expect(again.items.single.text, 'test highlight');
    });

    test('recolouring while the save fails never deletes the saved note',
        () async {
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight');
      s.setNote(a, 'my note');
      await s.settle();
      server.failCreate = offline;
      s.setColor(a, 'green');
      await s.settle();
      expect(server.only['note'], 'my note', reason: 'still on the server');
      expect(a.state, EpubSaveState.unsaved);
      // Reopened after the connection is back: one row, new colour, note kept.
      server.failCreate = null;
      final again = await open();
      expect(notes(again), ['my note']);
      expect(again.items.single.color, 'green');
      expect(server.rows, hasLength(1));
      expect(server.only['color'], 'green');
    });

    test('a page note that cannot be saved is listed, and saved later',
        () async {
      server.failCreate = offline;
      final s = await open();
      var failures = 0;
      s.onSaveFailed = (_) => failures++;
      s.add(cfi: cfi2, type: 'note', note: 'typed for five minutes');
      await s.settle();
      expect(notes(s), ['typed for five minutes']);
      expect(s.unsavedCount, 1);
      expect(failures, 1);
      server.failCreate = null;
      await s.retry(everything: true);
      await s.settle();
      expect(s.unsavedCount, 0);
      expect(server.only['note'], 'typed for five minutes');
    });

    test('a highlight and note made offline survive closing the app', () async {
      server
        ..failList = offline
        ..failCreate = offline;
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', text: 'test highlight');
      s.setNote(a, 'my note');
      await s.settle();
      server
        ..failList = null
        ..failCreate = null;
      final again = await open();
      expect(notes(again), ['my note']);
      expect(server.only['note'], 'my note');
      expect(again.unsavedCount, 0);
      // Nothing left behind on the device.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), isEmpty);
    });

    test('a list that fails to load says so and is loaded again', () async {
      server.addRow(cfi, note: 'my note');
      server.failList = offline;
      final s = await open();
      expect(s.loaded, isFalse);
      expect(s.loadError, isNotNull);
      server.failList = null;
      await s.retry();
      expect(s.loaded, isTrue);
      expect(s.loadError, isNull);
      expect(notes(s), ['my note']);
    });

    test('a note whose location is missing is still listed', () async {
      server.addRow('', note: 'my note', text: 'words');
      final s = await open();
      expect(notes(s), ['my note']);
      expect(s.items.single.hasLocation, isFalse);
      expect(s.marks, isEmpty, reason: 'nothing to draw on the page');
    });

    test('duplicate rows: the edit is kept, the copy is removed', () async {
      server
        ..addRow(cfi, note: 'old')
        ..addRow(cfi, note: 'old');
      final s = await open();
      s.setNote(s.items.single, 'new text');
      await s.settle();
      server.rows.setAll(0, server.rows.reversed.toList());
      expect(notes(await open()), ['new text']);
      expect(server.rows, hasLength(1));
    });

    test('duplicate rows with different notes show both texts', () async {
      server
        ..addRow(cfi, note: 'first')
        ..addRow(cfi, note: 'second');
      final s = await open();
      expect(s.items, hasLength(1));
      expect(s.items.single.note, allOf(contains('first'), contains('second')));
      // Reading changes nothing on the server.
      expect(server.calls, ['list']);
    });

    test('duplicate rows too long for one note are both listed', () async {
      server
        ..addRow(cfi, note: 'a' * 400)
        ..addRow(cfi, note: 'b' * 400);
      final s = await open();
      expect(notes(s), containsAll(['a' * 400, 'b' * 400]));
    });

    test('a note on a highlight deleted on another device is saved again',
        () async {
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight');
      await s.settle();
      server.rows.clear();
      s.setNote(a, 'my note');
      await s.settle();
      expect(server.only['note'], 'my note');
      expect(a.state, EpubSaveState.saved);
    });

    test('a note edited offline survives closing the app', () async {
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', note: 'before');
      await s.settle();
      server.failUpdate = offline;
      s.setNote(a, 'after');
      await s.settle();
      expect(server.only['note'], 'before');
      server.failUpdate = null;
      expect(notes(await open()), ['after']);
      expect(server.only['note'], 'after');
    });

    test('a note saved for a highlight removed meanwhile brings it back',
        () async {
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight');
      await s.settle();
      s.remove([a]);
      s.setNote(a, 'typed while it was removed');
      await s.settle();
      expect(notes(s), ['typed while it was removed']);
      expect(notes(await open()), ['typed while it was removed']);
    });

    test('a refused save keeps the text and is not repeated by itself',
        () async {
      server.failCreate =
          const HighlightRequestException('Not allowed', statusCode: 403);
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', note: 'my note');
      await s.settle();
      expect(a.refused, isTrue);
      expect(a.saveError, 'Not allowed');
      final before = server.calls.where((c) => c == 'create').length;
      await s.retry();
      expect(server.calls.where((c) => c == 'create').length, before);
      server.failCreate = null;
      await s.retry(everything: true);
      await s.settle();
      expect(server.only['note'], 'my note');
    });
  });

  group('races', () {
    test('a note saved while the highlight is still being created', () async {
      final s = await open();
      server.holdCreate = Completer();
      final a = s.add(cfi: cfi, type: 'highlight');
      await Future<void>.delayed(Duration.zero);
      s.setNote(a, 'my note');
      server.holdCreate!.complete();
      server.holdCreate = null;
      await s.settle();
      expect(server.only['note'], 'my note');
      expect(server.calls, ['list', 'create', 'update']);
    });

    test('removed while it is being created: the row is deleted', () async {
      final s = await open();
      server.holdCreate = Completer();
      final a = s.add(cfi: cfi, type: 'highlight');
      await Future<void>.delayed(Duration.zero);
      s.remove([a]);
      server.holdCreate!.complete();
      server.holdCreate = null;
      await s.settle();
      expect(server.rows, isEmpty);
    });

    test('removed and put back at once keeps one row with its note', () async {
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', note: 'my note');
      await s.settle();
      s.remove([a]);
      expect(s.items, isEmpty);
      s.restore(a);
      await s.settle();
      expect(server.only['note'], 'my note');
      expect(notes(await open()), ['my note']);
    });

    test('highlighted before the saved ones had loaded: not doubled', () async {
      final id = server.addRow(cfi, note: 'saved earlier');
      server.holdList = Completer();
      final s = make();
      await s.restoreUnsaved();
      final loading = s.load();
      server.holdCreate = Completer();
      final a = s.add(cfi: cfi, type: 'highlight');
      server.holdList!.complete();
      await loading;
      server.holdCreate!.complete();
      await s.settle();
      expect(s.items, hasLength(1));
      expect(a.note, 'saved earlier');
      expect(server.rows, hasLength(1));
      expect(notes(await open()), ['saved earlier']);
      expect(id, isNotNull);
    });

    test('an answer that never arrives does not save it twice', () async {
      server.loseAnswer = true;
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', note: 'my note');
      await s.settle();
      expect(a.state, EpubSaveState.unsaved);
      expect(server.rows, hasLength(1));
      server.loseAnswer = false;
      await s.retry();
      await s.settle();
      expect(server.rows, hasLength(1));
      expect(a.state, EpubSaveState.saved);
    });

    test('the same for a page note, across a restart', () async {
      server.loseAnswer = true;
      final s = await open();
      s.add(cfi: cfi2, type: 'note', note: 'page note');
      await s.settle();
      server.loseAnswer = false;
      final again = await open();
      expect(notes(again), ['page note']);
      expect(server.rows, hasLength(1));
      expect(again.unsavedCount, 0);
    });

    test('closing and reopening during a save shares it', () async {
      server.holdCreate = Completer();
      final first = EpubAnnotationStore.acquire(
          documentId: 'book1', userId: 'u1', api: server);
      await first.restoreUnsaved();
      await first.load();
      first.add(cfi: cfi, type: 'highlight', note: 'my note');
      await Future<void>.delayed(Duration.zero);
      first.release();
      final second = EpubAnnotationStore.acquire(
          documentId: 'book1', userId: 'u1', api: server);
      expect(identical(first, second), isTrue);
      server.holdCreate!.complete();
      server.holdCreate = null;
      await second.load();
      await second.settle();
      expect(server.rows, hasLength(1));
      second.release();
      final third = EpubAnnotationStore.acquire(
          documentId: 'book1', userId: 'u1', api: server);
      expect(identical(second, third), isFalse);
      third.release();
    });

    test('another account on the same phone does not see unsaved notes',
        () async {
      server.failCreate = offline;
      final s = await open();
      s.add(cfi: cfi, type: 'highlight', note: 'private');
      await s.settle();
      final other = EpubAnnotationStore(
          documentId: 'book1',
          userId: 'u2',
          api: server,
          retryDelays: const []);
      await other.restoreUnsaved();
      expect(other.items, isEmpty);
    });

    test('a failed clean-up of the old colour does not loop or hide the note',
        () async {
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', note: 'my note');
      await s.settle();
      server.failDelete = offline;
      s.setColor(a, 'pink');
      await s.settle();
      expect(a.state, EpubSaveState.saved, reason: 'the note itself is saved');
      expect(server.rows, hasLength(2));
      expect(server.calls.where((c) => c == 'delete').length, 1);
      // Reopened: the old row does not come back as a second highlight.
      server.failDelete = null;
      final again = await open();
      expect(again.items, hasLength(1));
      expect(again.items.single.color, 'pink');
      expect(server.rows, hasLength(1));
    });
  });

  group('merged highlights', () {
    test('the old rows go only once the new one is saved', () async {
      final s = await open();
      final old = s.add(cfi: cfi, type: 'highlight', note: 'one');
      await s.settle();
      server.failCreate = offline;
      final merged =
          s.add(cfi: cfi2, type: 'highlight', note: 'one', replaces: [old]);
      await s.settle();
      expect(s.items, [merged]);
      expect(server.only['note'], 'one', reason: 'old row still there');
      server.failCreate = null;
      await s.retry();
      await s.settle();
      expect(server.rows, hasLength(1));
      expect(server.only['bounds_data'][0]['text'], cfi2);
    });

    test('and after a restart', () async {
      final s = await open();
      final old = s.add(cfi: cfi, type: 'highlight', note: 'one');
      await s.settle();
      server.failCreate = offline;
      s.add(cfi: cfi2, type: 'highlight', note: 'one', replaces: [old]);
      await s.settle();
      server.failList = offline;
      var again = await open();
      expect(notes(again), ['one']);
      server
        ..failCreate = null
        ..failList = null;
      again = await open();
      expect(notes(again), ['one']);
      expect(server.rows, hasLength(1));
    });

    test('undoing the merge gives the old marks back', () async {
      final s = await open();
      final old = s.add(cfi: cfi, type: 'highlight', note: 'one');
      await s.settle();
      final merged =
          s.add(cfi: cfi2, type: 'highlight', note: 'one', replaces: [old]);
      await s.settle();
      s.remove([merged]);
      for (final o in merged.replaced) {
        s.restore(o);
      }
      await s.settle();
      expect(notes(s), ['one']);
      expect(server.only['bounds_data'][0]['text'], cfi);
      expect(server.only['note'], 'one');
    });

    test('notes are joined without losing or repeating text', () {
      expect(joinEpubNotes(['a', 'b']), 'a\n\nb');
      expect(joinEpubNotes(['hello', 'hello world']), 'hello world');
      expect(joinEpubNotes(['hello world', 'hello']), 'hello world');
      expect(joinEpubNotes([null, ' ', 'x']), 'x');
      expect(joinEpubNotes([]), '');
      expect(joinEpubNotes(['a' * 300, 'b' * 300]), isNull);
      // The limit is what the server counts, not the letters seen.
      expect(joinEpubNotes(['कि' * 260]), isNull);
    });
  });

  test('duplicate text in a chapter: each place is its own annotation',
      () async {
    final s = await open();
    s
      ..add(cfi: cfi, type: 'highlight', text: 'mitosis', note: 'first')
      ..add(cfi: cfi2, type: 'highlight', text: 'mitosis', note: 'second');
    await s.settle();
    final again = await open();
    expect(notes(again), ['first', 'second']);
    expect(again.items.map((a) => a.cfi), [cfi, cfi2]);
  });

  test('a highlight and an underline on the same words are two', () async {
    final s = await open();
    s
      ..add(cfi: cfi, type: 'highlight')
      ..add(cfi: cfi, type: 'underline');
    await s.settle();
    expect((await open()).items, hasLength(2));
  });

  test('the real page is sent, and 1 when it is not known', () async {
    final s = await open();
    s.pageOf = (c) async => c == cfi ? 12 : null;
    s.add(cfi: cfi, type: 'highlight');
    s.add(cfi: cfi2, type: 'highlight');
    await s.settle();
    expect(server.pages..sort(), [1, 12]);
  });

  test('500 notes load, and stay in order', () async {
    for (var i = 0; i < 500; i++) {
      server.rows.add({
        'highlight_id': 'n$i',
        'annotation_type': 'highlight',
        'note': 'note $i',
        'color': 'green',
        'highlighted_text': 'same words',
        'created_at': '2026-11-01T00:00:00.000Z',
        'bounds_data': [
          {'text': 'epubcfi(/6/${2 + i * 2}!/4/2,/1:0,/1:5)'}
        ],
      });
    }
    final s = await open();
    expect(s.items, hasLength(500));
    expect(s.items[499].note, 'note 499');
  });

  test('odd rows from the server are skipped, not fatal', () async {
    server.rows.addAll([
      {'highlight_id': null},
      {'highlight_id': 'x', 'bounds_data': 'nonsense', 'note': 5},
    ]);
    server.addRow(cfi, note: 'fine');
    expect(notes(await open()), ['fine']);
  });

  test('unreadable unsaved notes are kept aside, never thrown away', () async {
    SharedPreferences.setMockInitialValues(
        {'epub_unsaved_notes_u1_book1': '{broken'});
    await open();
    final prefs = await SharedPreferences.getInstance();
    expect(
        prefs.getString('epub_unsaved_notes_u1_book1_unreadable'), '{broken');
  });

  test('an unsaved note is tried again by itself', () {
    fakeAsync((async) {
      SharedPreferences.setMockInitialValues({});
      server.failCreate = offline;
      final s = EpubAnnotationStore.acquire(
          documentId: 'book1', userId: 'u1', api: server);
      s.restoreUnsaved();
      s.load();
      async.flushMicrotasks();
      s.add(cfi: cfi, type: 'highlight', note: 'my note');
      async.flushMicrotasks();
      expect(s.unsavedCount, 1);
      server.failCreate = null;
      async.elapse(const Duration(seconds: 6));
      expect(s.unsavedCount, 0);
      expect(server.only['note'], 'my note');
      s.release();
    });
  });

  test('a book outside the library keeps notes in memory only', () async {
    final s = EpubAnnotationStore.acquire(
        documentId: null, userId: 'u1', api: server);
    await s.restoreUnsaved();
    await s.load();
    s.add(cfi: cfi, type: 'highlight', note: 'x');
    await s.settle();
    expect(server.calls, isEmpty);
    expect(s.unsavedCount, 0);
    s.release();
  });
}
