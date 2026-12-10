import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/epub_reader_bridge.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart';
import 'package:pgme/core/widgets/epub_page_indicator.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    String label = 'Page 12 of 47',
    String semantics = 'Page 12 of 47, 3 pages left in chapter',
    int textSize = 15,
    Size size = const Size(390, 844),
    EdgeInsets padding = EdgeInsets.zero,
    double textScale = 1,
    Color color = AppColors.textSecondary,
    Color background = Colors.white,
    VoidCallback? onTap,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
            size: size,
            padding: padding,
            textScaler: TextScaler.linear(textScale)),
        child: Material(
          child: Column(children: [
            const Expanded(child: SizedBox(key: Key('book'))),
            EpubPageIndicator(
              label: label,
              semanticsLabel: semantics,
              textSize: textSize,
              color: color,
              background: background,
              onTap: onTap,
            ),
          ]),
        ),
      ),
    ));
  }

  double bookHeight(WidgetTester tester) =>
      tester.getSize(find.byKey(const Key('book'))).height;

  testWidgets('shows the page under the text, in the single-page view',
      (tester) async {
    await pump(tester);
    expect(find.text('Page 12 of 47'), findsOneWidget);
    final box = tester.getRect(find.text('Page 12 of 47'));
    expect(box.center.dx, closeTo(195, 1));
    expect(box.top, greaterThan(800), reason: 'at the bottom');
  });

  testWidgets('follows page turns', (tester) async {
    await pump(tester);
    await pump(tester, label: 'Page 13 of 47');
    expect(find.text('Page 12 of 47'), findsNothing);
    expect(find.text('Page 13 of 47'), findsOneWidget);
  });

  testWidgets('keeps its height while the book opens, so the book never moves',
      (tester) async {
    await pump(tester, label: '');
    final empty = bookHeight(tester);
    expect(find.byType(Text), findsNothing);
    await pump(tester);
    expect(bookHeight(tester), empty);
    await pump(tester, label: '37%');
    expect(bookHeight(tester), empty);
    await pump(tester, label: 'Pages 1204-1205 of 4489');
    expect(bookHeight(tester), empty);
  });

  testWidgets('grows with the reading text size and the phone text size',
      (tester) async {
    double font(WidgetTester t) =>
        t.widget<Text>(find.text('Page 12 of 47')).style!.fontSize!;
    await pump(tester, textSize: 13);
    final small = font(tester);
    await pump(tester, textSize: 24);
    expect(font(tester), greaterThan(small));
    await pump(tester, textSize: 24, textScale: 1.5);
    expect(tester.takeException(), isNull);
    // The text is not cut by the line it is on.
    final line = tester.getSize(find.byType(EpubPageIndicator)).height;
    expect(tester.getSize(find.text('Page 12 of 47')).height,
        lessThanOrEqualTo(line));
  });

  testWidgets('stays small at the largest phone text size', (tester) async {
    await pump(tester, textSize: 24, textScale: 3.5);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(EpubPageIndicator)).height, lessThan(50));
  });

  testWidgets('landscape: clear of the notch, and thinner', (tester) async {
    await pump(tester);
    final portrait = tester.getSize(find.byType(EpubPageIndicator)).height;
    await pump(tester,
        size: const Size(844, 390),
        padding: const EdgeInsets.only(left: 59, right: 59));
    final box = tester.getRect(find.text('Page 12 of 47'));
    expect(box.left, greaterThan(59));
    expect(box.center.dx, closeTo(422, 1));
    expect(tester.getSize(find.byType(EpubPageIndicator)).height,
        lessThan(portrait));
  });

  testWidgets('a very narrow pane does not overflow', (tester) async {
    await pump(tester,
        size: const Size(120, 500), label: 'Pages 1204-1205 of 4489');
    expect(tester.takeException(), isNull);
  });

  testWidgets('read out as a whole, and a button to go to a page',
      (tester) async {
    final handle = tester.ensureSemantics();
    var taps = 0;
    await pump(tester, onTap: () => taps++);
    final node = tester.getSemantics(
        find.bySemanticsLabel('Page 12 of 47, 3 pages left in chapter'));
    expect(
        node,
        matchesSemantics(
            label: 'Page 12 of 47, 3 pages left in chapter',
            isButton: true,
            isLiveRegion: true,
            hasTapAction: true,
            onTapHint: 'go to a page'));
    await tester.tap(find.text('Page 12 of 47'));
    expect(taps, 1);
    handle.dispose();
  });

  testWidgets('readable on every page colour', (tester) async {
    double contrast(Color a, Color b) {
      final l = [a.computeLuminance(), b.computeLuminance()]..sort();
      return (l[1] + 0.05) / (l[0] + 0.05);
    }

    for (final theme in EpubReadingTheme.values) {
      for (final appDark in [false, true]) {
        final dark = readingThemeIsDark(theme, appDark);
        final page = epubPageColor(theme, appDark);
        final ink =
            dark ? AppColors.darkTextSecondary : AppColors.textSecondary;
        expect(contrast(ink, page), greaterThan(4.2),
            reason: '$theme appDark=$appDark');
      }
    }
  });

  group('label', () {
    test('one page, a spread, an unknown page', () {
      expect(const EpubPageInfo(mode: 'screen', current: 12, total: 47).label,
          'Page 12 of 47');
      expect(
          const EpubPageInfo(mode: 'screen', current: 13, first: 12, total: 47)
              .label,
          'Pages 12-13 of 47');
      expect(
          const EpubPageInfo(mode: 'screen', current: 12, first: 12, total: 47)
              .label,
          'Page 12 of 47');
      expect(const EpubPageInfo(mode: 'screen', current: null, total: 47).label,
          isNull);
    });

    test('comes from what the page reports', () {
      final info = EpubPageInfo.fromJson(
          '{"mode":"screen","current":13,"first":12,"total":47}')!;
      expect(info.label, 'Pages 12-13 of 47');
      expect(
          EpubPageInfo.fromJson(
                  '{"mode":"screen","current":null,"first":null,"total":38}')!
              .label,
          isNull);
    });
  });
}
