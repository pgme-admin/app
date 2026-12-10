import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/services/highlight_service.dart';
import 'package:pgme/core/utils/epub_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Notes made offline in an edition that is replaced before the student is
// online again: they are kept per edition and must still reach the account,
// each with its own edition (EpubAnnotationStore.syncAllEditions).

/// The highlights server for one edition of the book.
class _Edition implements EpubAnnotationApi {
  _Edition(this.edition, this.sent);
  final String? edition;
  final List<String> sent;
  bool offline = false;

  @override
  Future<List<Map<String, dynamic>>> list(String documentId) async {
    if (offline) throw const HighlightRequestException('offline');
    return [];
  }

  @override
  Future<String> create(String documentId, EpubAnnotation a, int page) async {
    if (offline) throw const HighlightRequestException('offline');
    sent.add('${edition ?? 'none'}:${a.text}:$page');
    return 'row${sent.length}';
  }

  @override
  Future<void> updateNote(String id, String? note) async {}

  @override
  Future<void> delete(String id) async {}
}

const _cfi = 'epubcfi(/6/8!/4/2,/1:0,/1:14)';
final _old = 'a' * 64;
final _current = 'b' * 64;

void main() {
  late List<String> sent;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    EpubAnnotationStore.resetForTest();
    sent = [];
  });

  /// A highlight made with no connection while [edition] was open.
  Future<void> markOffline(String? edition, String text) async {
    final down = _Edition(edition, sent)..offline = true;
    final store = EpubAnnotationStore.acquire(
        documentId: 'book1', userId: 'u1', readerEdition: edition, api: down);
    await store.restoreUnsaved();
    final a = store.add(cfi: _cfi, type: 'highlight', text: text);
    a
      ..page = 12
      ..pageTotal = 300
      ..pageLayout = 'paged:1';
    await store.settle();
    store.release();
  }

  String key(String? edition) =>
      'epub_unsaved_notes_u1_book1${edition == null ? '' : '_$edition'}';

  test('changes kept for an earlier edition are sent with that edition',
      () async {
    await markOffline(_old, 'kept offline');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(key(_old)), isNotNull);

    await EpubAnnotationStore.syncAllEditions(
      userId: 'u1',
      documentId: 'book1',
      except: {_current},
      api: (edition) => _Edition(edition, sent),
    );
    // Its own edition, and the page measured when it was made.
    expect(sent, ['$_old:kept offline:12']);
    expect(prefs.getString(key(_old)), isNull);
  });

  test('offline: nothing is lost, and it is sent later', () async {
    await markOffline(_old, 'kept offline');
    await EpubAnnotationStore.syncAllEditions(
      userId: 'u1',
      documentId: 'book1',
      api: (edition) => _Edition(edition, sent)..offline = true,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(sent, isEmpty);
    expect(prefs.getString(key(_old)), isNotNull);

    await EpubAnnotationStore.syncAllEditions(
      userId: 'u1',
      documentId: 'book1',
      api: (edition) => _Edition(edition, sent),
    );
    expect(sent, ['$_old:kept offline:12']);
    expect(prefs.getString(key(_old)), isNull);
  });

  test('the edition a reader has open is left to its reader', () async {
    await markOffline(_old, 'old edition');
    await markOffline(_current, 'open edition');
    await EpubAnnotationStore.syncAllEditions(
      userId: 'u1',
      documentId: 'book1',
      except: {_current},
      api: (edition) => _Edition(edition, sent),
    );
    expect(sent, ['$_old:old edition:12']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(key(_current)), isNotNull);
  });
}
