import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/epub_annotation.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart';
import 'package:pgme/core/widgets/epub_notes_panel.dart';

String cfiAt(int chapter, int para) =>
    'epubcfi(/6/${chapter * 2}!/4/${para * 2},/1:0,/1:9)';

EpubAnnotation mark(
  int chapter,
  int para, {
  String type = 'highlight',
  String color = 'yellow',
  String text = 'marked words',
  String? note,
  DateTime? at,
}) =>
    EpubAnnotation(
        cfi: cfiAt(chapter, para),
        type: type,
        color: color,
        text: text,
        note: note,
        createdAt: at);

void main() {
  late EpubAnnotationStore store;
  late ValueNotifier<int> places;

  setUp(() {
    store = EpubAnnotationStore(documentId: null, userId: 'u');
    places = ValueNotifier(0);
  });

  final opened = <EpubNotesEntry>[];
  final edited = <EpubNotesEntry>[];
  var retries = 0;

  Future<void> pump(
    WidgetTester tester, {
    List<EpubNotesEntry> Function()? entries,
    bool dark = false,
    bool loading = false,
    bool failed = false,
    int unsaved = 0,
    EpubNotesSort sort = EpubNotesSort.position,
    Size size = const Size(390, 800),
    double textScale = 1,
  }) async {
    opened.clear();
    edited.clear();
    retries = 0;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
      home: MediaQuery(
        data: MediaQueryData(
            size: size, textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: EpubNotesPanel(
            changes: Listenable.merge([store, places]),
            entries: entries ??
                () => [
                      for (final a in store.items)
                        EpubNotesEntry(
                            annotation: a, chapter: 'Chapter 1', page: 12)
                    ],
            dark: dark,
            accent: AppColors.primaryBlue,
            onOpen: opened.add,
            onEdit: edited.add,
            onDelete: (e) => store.remove([e.annotation]),
            onAdd: () {},
            onUndo: () {},
            onRetry: () => retries++,
            undoCount: () => 0,
            unsavedCount: () => unsaved,
            loading: () => loading,
            loadFailed: () => failed,
            initialSort: sort,
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  Text textOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text));

  testWidgets('each entry: the text in its colour, the note, page and kind',
      (tester) async {
    store.add(
        cfi: cfiAt(2, 3),
        type: 'highlight',
        color: 'green',
        text: 'Biomedical waste',
        note: 'Ask in class');
    await pump(tester);
    final quote = textOf(tester, 'Biomedical waste');
    expect(
        quote.style!.backgroundColor, epubHighlightFill('green', dark: false));
    expect(find.text('Ask in class'), findsOneWidget);
    expect(find.text('Page 12 · Highlight · Note'), findsOneWidget);
    expect(find.text('CHAPTER 1'), findsOneWidget);
  });

  testWidgets('every highlight colour is its own, in light and dark',
      (tester) async {
    for (final dark in [false, true]) {
      store = EpubAnnotationStore(documentId: null, userId: 'u');
      var p = 1;
      for (final color in epubHighlightColors.keys) {
        store.add(
            cfi: cfiAt(1, p++), type: 'highlight', color: color, text: color);
      }
      await pump(tester, dark: dark);
      final fills = {
        for (final color in epubHighlightColors.keys)
          textOf(tester, color).style!.backgroundColor
      };
      expect(fills, hasLength(4));
      for (final color in epubHighlightColors.keys) {
        expect(textOf(tester, color).style!.backgroundColor,
            epubHighlightFill(color, dark: dark));
      }
    }
  });

  testWidgets('the marked text can be read on its colour', (tester) async {
    double contrast(Color a, Color b) {
      final l = [a.computeLuminance(), b.computeLuminance()]..sort();
      return (l[1] + 0.05) / (l[0] + 0.05);
    }

    for (final dark in [false, true]) {
      final sheet = EpubSheetColors.of(dark: dark);
      for (final color in epubHighlightColors.keys) {
        final back = Color.alphaBlend(
            epubHighlightFill(color, dark: dark), sheet.background);
        expect(contrast(sheet.text, back), greaterThan(4.5),
            reason: '$color dark=$dark');
      }
      expect(contrast(sheet.muted, sheet.background), greaterThan(4.5));
    }
  });

  testWidgets('an underline is shown underlined, not filled', (tester) async {
    store.add(cfi: cfiAt(1, 1), type: 'underline', text: 'underlined words');
    await pump(tester);
    final style = textOf(tester, 'underlined words').style!;
    expect(style.backgroundColor, isNull);
    expect(style.decoration, TextDecoration.underline);
    expect(find.text('Page 12 · Underline'), findsOneWidget);
  });

  testWidgets('tapping an entry opens its exact place', (tester) async {
    store
      ..add(cfi: cfiAt(1, 1), type: 'highlight', text: 'first')
      ..add(cfi: cfiAt(1, 2), type: 'highlight', text: 'second');
    await pump(tester);
    await tester.tap(find.text('second'));
    expect(opened.single.annotation.cfi, cfiAt(1, 2));
  });

  testWidgets('the same words twice in a chapter are two entries',
      (tester) async {
    store
      ..add(cfi: cfiAt(1, 1), type: 'highlight', text: 'mitosis', note: 'one')
      ..add(cfi: cfiAt(1, 9), type: 'highlight', text: 'mitosis', note: 'two');
    await pump(tester);
    expect(find.text('mitosis'), findsNWidgets(2));
    await tester.tap(find.text('two'));
    expect(opened.single.annotation.cfi, cfiAt(1, 9));
  });

  testWidgets('editing and deleting show at once', (tester) async {
    final a = store.add(
        cfi: cfiAt(1, 1), type: 'highlight', text: 'words', note: 'before');
    await pump(tester);
    store.setNote(a, 'after');
    await tester.pump();
    expect(find.text('before'), findsNothing);
    expect(find.text('after'), findsOneWidget);
    store.setColor(a, 'pink');
    await tester.pump();
    expect(textOf(tester, 'words').style!.backgroundColor,
        epubHighlightFill('pink', dark: false));
    await tester.tap(find.byTooltip('Edit note'));
    expect(edited.single.annotation, a);
    await tester.tap(find.byTooltip('Delete'));
    await tester.pump();
    expect(find.text('words'), findsNothing);
    expect(find.text('No highlights or notes yet'), findsOneWidget);
  });

  testWidgets('a page found later replaces the unknown one', (tester) async {
    store.add(cfi: cfiAt(1, 1), type: 'highlight', text: 'words');
    int? page;
    await pump(tester,
        entries: () => [
              for (final a in store.items)
                EpubNotesEntry(annotation: a, chapter: 'One', page: page)
            ]);
    expect(find.text('Highlight'), findsOneWidget);
    page = 31;
    places.value++;
    await tester.pump();
    expect(find.text('Page 31 · Highlight'), findsOneWidget);
  });

  testWidgets('sorting by newest, with the chapter on each row',
      (tester) async {
    final list = [
      EpubNotesEntry(
          annotation: mark(1, 1, text: 'old', at: DateTime(2026, 11, 1)),
          chapter: 'Waste',
          page: 3),
      EpubNotesEntry(
          annotation: mark(5, 1, text: 'new', at: DateTime(2026, 11, 20)),
          chapter: 'Labs',
          page: 40),
    ];
    await pump(tester, entries: () => list);
    double y(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(y('old'), lessThan(y('new')));
    expect(find.text('WASTE'), findsOneWidget);
    await tester.tap(find.text('Newest'));
    await tester.pump();
    expect(y('new'), lessThan(y('old')));
    expect(find.text('WASTE'), findsNothing);
    expect(find.text('Page 40 · Labs · Highlight · 20 Nov'), findsOneWidget);
  });

  testWidgets('empty, loading and failed look different', (tester) async {
    await pump(tester);
    expect(find.text('No highlights or notes yet'), findsOneWidget);
    await pump(tester, loading: true);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('No highlights or notes yet'), findsNothing);
    await pump(tester, failed: true);
    expect(find.text('Your notes could not be loaded.'), findsOneWidget);
    expect(find.text('No highlights or notes yet'), findsNothing,
        reason: 'it would look as if the notes were lost');
    await tester.tap(find.text('Retry'));
    expect(retries, 1);
  });

  testWidgets('what is not saved says so, with a retry', (tester) async {
    final a = store.add(
        cfi: cfiAt(1, 1), type: 'highlight', text: 'words', note: 'my note');
    a.state = EpubSaveState.unsaved;
    await pump(tester, unsaved: 1);
    expect(
        find.text('Not saved yet. It is kept on this phone.'), findsOneWidget);
    expect(find.textContaining('1 item is on this phone only'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(retries, 1);
    a
      ..refused = true
      ..saveError = 'Access denied.';
    store.setColor(a, 'green');
    await tester.pump();
    await pump(tester, unsaved: 2);
    expect(find.textContaining('2 items are on this phone'), findsOneWidget);
  });

  testWidgets('right-to-left and Hindi text', (tester) async {
    const arabic = 'تم فحص المريض وتسجيل النتائج';
    const hindi = 'रोगी की जाँच की गई';
    store
      ..add(cfi: cfiAt(1, 1), type: 'highlight', text: arabic, note: arabic)
      ..add(cfi: cfiAt(1, 2), type: 'highlight', text: hindi, note: hindi);
    await pump(tester);
    for (final t in tester.widgetList<Text>(find.text(arabic))) {
      expect(t.textDirection, TextDirection.rtl);
    }
    for (final t in tester.widgetList<Text>(find.text(hindi))) {
      expect(t.textDirection, TextDirection.ltr);
    }
    expect(find.text(arabic), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long note is cut, with a way to read all of it',
      (tester) async {
    final long = List.filled(60, 'a long sentence of notes').join(' ');
    store.add(cfi: cfiAt(1, 1), type: 'highlight', text: 'x', note: long);
    await pump(tester);
    expect(textOf(tester, long).maxLines, 4);
    await tester.tap(find.text('Show more'));
    await tester.pump();
    expect(textOf(tester, long).maxLines, isNull);
    await tester.ensureVisible(find.text('Show less'));
    await tester.pump();
    await tester.tap(find.text('Show less'));
    await tester.pump();
    expect(textOf(tester, long).maxLines, 4);
  });

  testWidgets('500 notes: only what is on screen is built; the last is reached',
      (tester) async {
    final many = [
      for (var i = 0; i < 500; i++)
        EpubNotesEntry(
            annotation: mark(1 + i ~/ 25, 1 + i % 25,
                text: 'same words', note: 'note $i'),
            chapter: 'Chapter ${1 + i ~/ 25}',
            page: i + 1)
    ];
    await pump(tester, entries: () => many);
    expect(find.text('500'), findsOneWidget);
    expect(find.text('same words').evaluate().length, lessThan(40));
    await tester.scrollUntilVisible(find.text('note 499'), 4000,
        maxScrolls: 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('note 499'), findsOneWidget);
    expect(find.text('Page 500 · Highlight · Note'), findsOneWidget);
  });

  testWidgets('a draft that was never saved is listed and opens the editor',
      (tester) async {
    await pump(tester,
        entries: () => [
              EpubNotesEntry(
                  annotation: EpubAnnotation(
                      cfi: cfiAt(1, 1), type: 'note', localId: 'draft-new'),
                  draft: 'half a sentence',
                  draftKey: 'new'),
            ]);
    expect(find.text('half a sentence'), findsOneWidget);
    expect(find.text('Unsaved draft'), findsOneWidget);
    await tester.tap(find.text('half a sentence'));
    expect(edited.single.draftKey, 'new');
    expect(opened, isEmpty);
  });

  testWidgets('a note with no place in the book opens the editor',
      (tester) async {
    store.add(cfi: '', type: 'note', note: 'lost its place');
    await pump(tester);
    expect(find.text('OTHER NOTES'), findsOneWidget);
    await tester.tap(find.text('lost its place'));
    expect(edited, hasLength(1));
    expect(opened, isEmpty);
  });

  testWidgets('fits a small phone with large text', (tester) async {
    store.add(
        cfi: cfiAt(1, 1),
        type: 'highlight',
        text: 'words ' * 30,
        note: 'note ' * 30);
    store.add(cfi: cfiAt(2, 1), type: 'note', note: 'x');
    await pump(tester, size: const Size(320, 568), textScale: 2, unsaved: 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('read out by a screen reader with colour and place',
      (tester) async {
    final handle = tester.ensureSemantics();
    store.add(
        cfi: cfiAt(1, 1),
        type: 'highlight',
        color: 'green',
        text: 'Biomedical waste',
        note: 'Ask');
    store.add(cfi: cfiAt(1, 2), type: 'note', note: 'x');
    await pump(tester);
    expect(find.bySemanticsLabel(RegExp('green highlight: Biomedical waste')),
        findsOneWidget);
    expect(find.bySemanticsLabel('Sort by newest'), findsOneWidget);
    handle.dispose();
  });

  group('order', () {
    List<String> order(List<EpubAnnotation> list, EpubNotesSort sort) => [
          for (final e in sortNotesEntries(
              [for (final a in list) EpubNotesEntry(annotation: a)], sort))
            e.annotation.text
        ];

    test('by place: chapters as numbers, then the place in them', () {
      expect(
          order([
            mark(10, 1, text: 'c10'),
            mark(2, 12, text: 'c2 p12'),
            mark(2, 3, text: 'c2 p3'),
            EpubAnnotation(cfi: '', type: 'note', text: 'nowhere'),
            mark(1, 1, text: 'c1'),
          ], EpubNotesSort.position),
          ['c1', 'c2 p3', 'c2 p12', 'c10', 'nowhere']);
    });

    test('newest first; without a date last; ties keep the later one first',
        () {
      final day = DateTime(2026, 11, 2);
      expect(
          order([
            mark(1, 1, text: 'undated'),
            mark(1, 2, text: 'a', at: day),
            mark(1, 3, text: 'b', at: day),
            mark(1, 4, text: 'newer', at: DateTime(2026, 11, 3)),
          ], EpubNotesSort.newest),
          ['newer', 'b', 'a', 'undated']);
    });

    test('sort names', () {
      expect(notesSortFromName('newest'), EpubNotesSort.newest);
      expect(notesSortFromName(null), EpubNotesSort.position);
      expect(notesSortFromName('nonsense'), EpubNotesSort.position);
    });
  });
}
