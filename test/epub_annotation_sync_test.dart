import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/services/highlight_service.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/epub_annotation.dart';
import 'package:pgme/core/widgets/epub_note_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

const offline = HighlightRequestException('offline');
const cfi = 'epubcfi(/6/8!/4/2,/1:0,/1:14)';
const cfi2 = 'epubcfi(/6/10!/4/6,/1:3,/1:40)';

/// The highlights server since 27 Nov 2026, in memory: client ids, colour
/// updates, locations and 2000-character notes. With [v2] off it answers like
/// an older server (no `sync`), although the calls exist.
class SyncServer implements EpubAnnotationSyncApi {
  final rows = <Map<String, dynamic>>[];
  final calls = <String>[];
  final places = <EpubSavePlace>[];
  int _n = 0;
  bool v2 = true;
  bool loseAnswer = false;
  Object? failColor;

  @override
  EpubServerSync? serverSync;

  @override
  Future<List<Map<String, dynamic>>> list(String documentId) async {
    calls.add('list');
    serverSync = v2
        ? EpubServerSync.fromJson({
            'version': 2,
            'client_id': true,
            'style_update': true,
            'location': true,
            'note_max_chars': 2000,
            'note_counted_as': 'code_points',
          })
        : null;
    return [for (final r in rows) jsonDecode(jsonEncode(r)) as Map<String, dynamic>];
  }

  void _checkNote(String? note) {
    final limit = v2 ? EpubNoteRules.v2 : EpubNoteRules.legacy;
    if (note != null && !limit.fits(note)) {
      throw const HighlightRequestException('Note too long', statusCode: 400);
    }
  }

  Map<String, dynamic> _row(EpubAnnotation a, EpubSavePlace place, String? clientId) {
    final id = 'row${++_n}';
    return {
      'highlight_id': id,
      'annotation_type': a.type,
      'note': a.note,
      'color': a.color,
      'highlighted_text': a.text,
      'page_number': place.hasPage ? place.page : 1,
      'created_at': '2026-11-27T00:00:0$_n.000Z',
      'updated_at': '2026-11-27T00:00:0$_n.000Z',
      'bounds_data': [
        {'text': a.cfi, 'page_number': 1}
      ],
      if (v2 && a.hasLocation) 'location': a.cfi,
      if (v2 && clientId != null) 'client_id': clientId,
      if (v2 && place.chapterTitle != null) 'chapter_title': place.chapterTitle,
      if (v2 && place.hasPage) 'page_total': place.pageTotal,
      if (v2 && place.hasPage) 'page_layout': place.layout,
    };
  }

  @override
  Future<String> create(String documentId, EpubAnnotation a, int page) async {
    calls.add('create');
    _checkNote(a.note);
    final row = _row(a, EpubSavePlace(page: page), null);
    rows.add(row);
    if (loseAnswer) throw offline;
    return row['highlight_id'] as String;
  }

  @override
  Future<EpubCreatedRow> createAt(
      String documentId, EpubAnnotation a, EpubSavePlace place) async {
    calls.add('createAt');
    places.add(place);
    _checkNote(a.note);
    EpubCreatedRow answer(Map<String, dynamic> r) => EpubCreatedRow(
        r['highlight_id'] as String,
        note: EpubCreatedRow.cleanNote(r['note']),
        color: r['color'] as String?);
    if (v2) {
      final saved = rows.where((r) => r['client_id'] == a.localId).firstOrNull;
      if (saved != null) {
        calls.add('replay');
        return answer(saved);
      }
    }
    final row = _row(a, place, a.localId);
    rows.add(row);
    if (loseAnswer) throw offline;
    return answer(row);
  }

  Map<String, dynamic>? _find(String id) =>
      rows.where((r) => r['highlight_id'] == id).firstOrNull;

  @override
  Future<void> updateColor(String id, String color) async {
    calls.add('color');
    if (failColor != null) throw failColor!;
    if (!v2) {
      throw const HighlightRequestException('Route not found', statusCode: 404);
    }
    final row = _find(id);
    if (row == null) throw const HighlightRequestException('gone', statusCode: 404);
    row['color'] = color;
  }

  @override
  Future<void> updateNote(String id, String? note) async {
    calls.add('update');
    _checkNote(note);
    final row = _find(id);
    if (row == null) throw const HighlightRequestException('gone', statusCode: 404);
    row['note'] = note;
  }

  @override
  Future<void> delete(String id) async {
    calls.add('delete');
    if (_find(id) == null) throw const HighlightRequestException('gone', statusCode: 404);
    rows.removeWhere((r) => r['highlight_id'] == id);
  }
}

void main() {
  late SyncServer server;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    EpubAnnotationStore.resetForTest();
    server = SyncServer();
  });

  Future<EpubAnnotationStore> open({EpubSavePlace? place}) async {
    final store = EpubAnnotationStore(documentId: 'book1', userId: 'u1', api: server);
    if (place != null) store.placeOf = (_) async => place;
    await store.restoreUnsaved();
    await store.load();
    await store.settle();
    return store;
  }

  const measured = EpubSavePlace(
    page: 12,
    pageTotal: 47,
    layout: 'screen:18|serif|normal|false|false|390|630',
    chapterTitle: 'Chapter 2: Segregation',
    chapterHref: 'OEBPS/ch02.xhtml',
  );

  group('saved with its place and client id', () {
    test('a new highlight sends its local id, location, page and chapter', () async {
      final s = await open(place: measured);
      final a = s.add(cfi: cfi, type: 'highlight', text: 'Segregation at source');
      await s.settle();

      expect(server.calls.where((c) => c.startsWith('create')), ['createAt']);
      final row = server.rows.single;
      expect(row['client_id'], a.localId);
      expect(row['location'], cfi);
      expect(row['page_number'], 12);
      expect(row['page_total'], 47);
      expect(row['chapter_title'], 'Chapter 2: Segregation');
      expect(a.page, 12);
      expect(a.pageIn(measured.layout), 12);
      expect(a.pageIn('screen:21|serif|normal|false|false|390|630'), isNull,
          reason: 'another text size has other pages');
    });

    test('a page past the total is not sent as a real page', () {
      const odd = EpubSavePlace(page: 50, pageTotal: 47, layout: 'screen:x');
      expect(odd.hasPage, isFalse);
      expect(measured.hasPage, isTrue);
      expect(const EpubSavePlace(page: 3, pageTotal: 9).hasPage, isFalse,
          reason: 'no layout');
    });

    test('a create whose answer was lost is sent again, and the server answers the same row', () async {
      final s = await open(place: measured);
      server.loseAnswer = true;
      final a = s.add(cfi: cfi, type: 'highlight', note: 'my note');
      await s.settle();
      expect(a.state, EpubSaveState.unsaved);
      expect(server.rows, hasLength(1), reason: 'it did reach the server');

      server.loseAnswer = false;
      server.calls.clear();
      await s.retry(everything: true);
      await s.settle();

      expect(server.calls, ['createAt', 'replay'],
          reason: 'no list first: the client id makes the retry safe');
      expect(server.rows, hasLength(1));
      expect(a.serverIds, [server.rows.single['highlight_id']]);
      expect(a.state, EpubSaveState.saved);
    });

    test('a note changed while the answer was lost still reaches the server', () async {
      final s = await open();
      server.loseAnswer = true;
      final a = s.add(cfi: cfi, type: 'highlight', note: 'first');
      await s.settle();
      server.loseAnswer = false;
      s.setNote(a, 'first, then more');
      await s.settle();
      expect(server.rows, hasLength(1));
      expect(server.rows.single['note'], 'first, then more');
      expect(server.calls, containsAllInOrder(['replay', 'update']));
      expect(a.state, EpubSaveState.saved);
    });

    test('the offline queue keeps the client id across a restart', () async {
      server.loseAnswer = true;
      final s = await open(place: measured);
      final a = s.add(cfi: cfi2, type: 'note', note: 'page note');
      await s.settle();
      final localId = a.localId;
      server.loseAnswer = false;

      final again = await open(place: measured);
      expect(server.rows, hasLength(1));
      expect(again.items.single.localId, localId);
      expect(again.items.single.serverIds, [server.rows.single['highlight_id']]);
      expect(again.unsavedCount, 0);
    });
  });

  group('colour', () {
    test('a new colour is changed in place: no delete, no second row', () async {
      final s = await open(place: measured);
      final a = s.add(cfi: cfi, type: 'highlight', note: 'keep me');
      await s.settle();
      final id = server.rows.single['highlight_id'];
      server.calls.clear();

      s.setColor(a, 'green');
      await s.settle();

      expect(server.calls, ['color']);
      expect(server.rows.single, containsPair('highlight_id', id));
      expect(server.rows.single['color'], 'green');
      expect(server.rows.single['note'], 'keep me');
      expect(a.state, EpubSaveState.saved);
    });

    test('a colour change that fails stays unsaved and keeps the row', () async {
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', note: 'keep me');
      await s.settle();
      server.failColor = offline;
      s.setColor(a, 'pink');
      await s.settle();
      expect(a.state, EpubSaveState.unsaved);
      expect(server.rows.single['note'], 'keep me');
      server.failColor = null;
      await s.retry(everything: true);
      await s.settle();
      expect(server.rows.single['color'], 'pink');
      expect(server.rows, hasLength(1));
    });

    test('a highlight deleted on another phone is saved again with its new colour', () async {
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', note: 'mine');
      await s.settle();
      server.rows.clear();
      s.setColor(a, 'blue');
      await s.settle();
      expect(server.rows.single['color'], 'blue');
      expect(server.rows.single['note'], 'mine');
    });

    test('an older server (no sync block): delete and create, as before', () async {
      server.v2 = false;
      final s = await open();
      final a = s.add(cfi: cfi, type: 'highlight', note: 'n');
      await s.settle();
      server.calls.clear();
      s.setColor(a, 'green');
      await s.settle();
      expect(server.calls, ['create', 'delete']);
      expect(server.rows.single['color'], 'green');
      expect(server.rows.single['note'], 'n');
    });
  });

  group('reading the server', () {
    test('the server location comes first, the old bounds field is the fallback', () async {
      server.rows.addAll([
        {
          'highlight_id': 'a',
          'annotation_type': 'highlight',
          'color': 'yellow',
          'location': cfi,
          'bounds_data': [
            {'text': 'epubcfi(/6/2!/4/2,/1:0,/1:1)'}
          ],
          'page_number': 9,
          'page_total': 40,
          'page_layout': 'print',
          'chapter_title': 'One',
        },
        {
          'highlight_id': 'b',
          'annotation_type': 'underline',
          'color': 'blue',
          'page_number': 1,
          'bounds_data': [
            {'text': cfi2}
          ],
        },
      ]);
      final s = await open();
      final byId = {for (final a in s.items) a.serverIds.single: a};
      expect(byId['a']!.cfi, cfi);
      expect(byId['a']!.pageIn('print'), 9);
      expect(byId['a']!.chapterTitle, 'One');
      expect(byId['b']!.cfi, cfi2);
      expect(byId['b']!.page, isNull, reason: 'old rows always say page 1');
    });

    test('a row this app made on another phone keeps its local id', () async {
      server.rows.add({
        'highlight_id': 'r1',
        'annotation_type': 'note',
        'note': 'from my tablet',
        'color': 'yellow',
        'location': cfi,
        'client_id': 'tab-1',
        'bounds_data': [],
      });
      final s = await open();
      expect(s.items.single.localId, 'tab-1');
    });
  });

  group('notes of 2000 characters', () {
    test('an older server keeps the 500 limit', () async {
      server.v2 = false;
      await open();
      expect(EpubNoteRules.active, same(EpubNoteRules.legacy));
    });

    test('a new server raises it, counted as code points, and is remembered', () async {
      await open();
      expect(EpubNoteRules.active.max, 2000);
      expect(EpubNoteRules.active.codePoints, isTrue);
      final emoji = '\u{1F4D6}' * 2000;
      expect(EpubNoteRules.active.fits(emoji), isTrue);
      expect(EpubNoteRules.active.fits('$emoji.'), isFalse);

      // The next start knows before any list.
      EpubNoteRules.active = EpubNoteRules.legacy;
      final s = EpubAnnotationStore(documentId: 'book2', userId: 'u1', api: server);
      await s.restoreUnsaved();
      expect(EpubNoteRules.active.max, 2000);
    });

    test('a long Hindi note is saved whole', () async {
      final s = await open();
      final hindi = 'कि' * 900; // 1800 characters
      final a = s.add(cfi: cfi, type: 'highlight', note: hindi);
      await s.settle();
      expect(a.state, EpubSaveState.saved);
      expect(server.rows.single['note'], hindi);
    });

    test('joined notes may be as long as the server takes', () async {
      EpubNoteRules.active = EpubNoteRules.v2;
      expect(joinEpubNotes(['a' * 900, 'b' * 900]), isNotNull);
      EpubNoteRules.active = EpubNoteRules.legacy;
      expect(joinEpubNotes(['a' * 300, 'b' * 300]), isNull);
    });

    testWidgets('the editor counts as the server does', (tester) async {
      EpubNoteRules.active = EpubNoteRules.v2;
      addTearDown(() => EpubNoteRules.active = EpubNoteRules.legacy);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showEpubNoteEditor(context,
                  title: 'Add Note',
                  dark: false,
                  accent: AppColors.primaryBlue,
                  onSave: (_) {}),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '\u{1F4D6}' * 2001);
      await tester.pump();
      expect(find.text('2001/2000. Shorten by 1 to save.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '\u{1F4D6}' * 2000);
      await tester.pump();
      expect(find.text('2000/2000'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
    });
  });
}
