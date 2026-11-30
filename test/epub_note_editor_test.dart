import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/widgets/epub_note_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final saved = <String>[];
  final drafts = <String?>[];

  Future<void> open(
    WidgetTester tester, {
    String initial = '',
    String? draft,
    bool dark = false,
    String quote = 'marked words',
  }) async {
    saved.clear();
    drafts.clear();
    await tester.pumpWidget(MaterialApp(
      theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showEpubNoteEditor(
              context,
              title: 'Add Note',
              dark: dark,
              accent: AppColors.primaryBlue,
              quote: quote,
              initial: initial,
              allowEmpty: true,
              draft: draft,
              onDraft: drafts.add,
              onSave: saved.add,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  bool saveEnabled(WidgetTester tester) =>
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
          .onPressed !=
      null;

  testWidgets('what is typed is kept as it is typed, until it is saved',
      (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'half a sentence');
    await tester.pump(const Duration(milliseconds: 400));
    expect(drafts, ['half a sentence']);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, ['half a sentence']);
    expect(drafts.last, isNull, reason: 'the draft goes once it is saved');
  });

  testWidgets('closed by something else: the text is kept', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'half a sentence');
    // The session ended: the whole screen is replaced at once.
    await tester.pumpWidget(const MaterialApp(home: Text('signed out')));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(drafts.last, 'half a sentence');
  });

  testWidgets('a kept draft comes back, and says so', (tester) async {
    await open(tester, initial: 'saved text', draft: 'unsaved text');
    expect(find.text('unsaved text'), findsOneWidget);
    expect(find.text('Your unsaved text has been restored.'), findsOneWidget);
    expect(saveEnabled(tester), isTrue);
  });

  testWidgets('cancel asks first; keep editing keeps the text', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'text');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep Editing'));
    await tester.pumpAndSettle();
    expect(find.text('text'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(drafts.last, isNull);
    expect(saved, isEmpty);
  });

  testWidgets('a note over the limit is never cut: it has to be shortened',
      (tester) async {
    await open(tester);
    // 260 letters as seen, 520 as the server counts them.
    final hindi = 'कि' * 260;
    await tester.enterText(find.byType(TextField), hindi);
    await tester.pump();
    expect(find.text(hindi), findsOneWidget, reason: 'all of it is there');
    expect(find.text('520/500. Shorten by 20 to save.'), findsOneWidget);
    expect(saveEnabled(tester), isFalse);
    await tester.enterText(find.byType(TextField), 'कि' * 250);
    await tester.pump();
    expect(find.text('500/500'), findsOneWidget);
    expect(saveEnabled(tester), isTrue);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('nothing changed: nothing to save', (tester) async {
    await open(tester, initial: 'same');
    expect(saveEnabled(tester), isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsNothing);
  });

  testWidgets('an existing note can be deleted here', (tester) async {
    await open(tester, initial: 'note');
    await tester.tap(find.text('Delete Note'));
    await tester.pumpAndSettle();
    expect(saved, ['']);
  });

  testWidgets('right-to-left text is written right to left', (tester) async {
    await open(tester, dark: true, quote: 'تم فحص المريض');
    await tester.enterText(find.byType(TextField), 'تم فحص المريض وتسجيل');
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).textDirection,
        TextDirection.rtl);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('small phone, large text, long quote: nothing overflows',
      (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, initial: 'note', quote: 'words ' * 60);
    expect(tester.takeException(), isNull);
  });

  group('drafts on the device', () {
    test('survive closing the app, and go when cleared', () async {
      SharedPreferences.setMockInitialValues({});
      EpubAnnotationStore make() => EpubAnnotationStore(
          documentId: 'b', userId: 'u', retryDelays: const []);
      final first = make();
      await first.restoreUnsaved();
      first.setDraft('highlight|epubcfi(/6/2!/4/2/1:0)', 'half a note');
      first.setDraft(EpubAnnotationStore.newNoteKey, 'new page note',
          cfi: 'epubcfi(/6/4!/4/2/1:0)');
      final second = make();
      await second.restoreUnsaved();
      expect(second.drafts['highlight|epubcfi(/6/2!/4/2/1:0)']!.text,
          'half a note');
      expect(second.drafts['new']!.cfi, 'epubcfi(/6/4!/4/2/1:0)');
      second
        ..setDraft('highlight|epubcfi(/6/2!/4/2/1:0)', null)
        ..setDraft('new', '  ');
      final third = make();
      await third.restoreUnsaved();
      expect(third.drafts, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), isEmpty);
    });
  });
}
