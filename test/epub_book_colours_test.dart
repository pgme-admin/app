import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart';

/// A book may carry its own colours for phones in dark mode. The reader's
/// theme decides which of them show, not the phone (10 Dec 2026: The
/// Essentials of Community Medicine was washed out on a white page).
void main() {
  Map<String, dynamic> page(EpubReadingTheme theme, {bool appDark = false}) =>
      epubReadingTheme(theme, EpubReadingFont.original, appDark)
          .customCss!['html, body'] as Map<String, dynamic>;

  group('the theme tells the page which of the book\'s colours to use', () {
    test('light and warm paper use the book\'s light colours', () {
      expect(page(EpubReadingTheme.light)['color-scheme'], startsWith('light'));
      expect(page(EpubReadingTheme.warm)['color-scheme'], startsWith('light'));
      expect(
          page(EpubReadingTheme.followApp)['color-scheme'], startsWith('light'));
      expect(page(EpubReadingTheme.light, appDark: true)['color-scheme'],
          startsWith('light'));
    });

    test('dark paper uses its dark colours', () {
      expect(page(EpubReadingTheme.dark)['color-scheme'], startsWith('dark'));
      expect(page(EpubReadingTheme.followApp, appDark: true)['color-scheme'],
          startsWith('dark'));
    });

    test('it beats the book\'s own "color-scheme: light dark"', () {
      for (final theme in EpubReadingTheme.values) {
        expect(page(theme)['color-scheme'], endsWith('!important'));
      }
    });
  });

  // The reader page is a vendored package; an upgrade would drop these.
  group('the vendored reader page', () {
    final js = File('vendor/flutter_epub_viewer/lib/assets/webpage/html/'
            'epubView.js')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');

    test('answers the book\'s dark-mode question from the reader\'s theme', () {
      final hook = js.indexOf('rendition.hooks.content.register(followReaderScheme)');
      expect(hook, greaterThan(0));
      expect(hook, lessThan(js.indexOf('displayed = rendition.display(')),
          reason: 'must be in place before the first chapter shows');
      expect(js, contains('rendition.getContents().forEach(followReaderScheme)'));
    });

    test('never loads a theme without the app\'s styling', () {
      final calls = RegExp(r'^\s*updateTheme\((.*)\);', multiLine: true)
          .allMatches(js)
          .map((m) => m.group(1));
      expect(calls, hasLength(2));
      expect(calls, everyElement(contains('customCss')));
    });

    test('a theme replaces the one before it', () {
      expect(js.indexOf('getElementById("epubjs-inserted-css-user-theme")'),
          lessThan(js.indexOf('rendition.themes.select("user-theme")')));
      expect(js, contains('if (old) old.remove();'));
    });
  });
}
